import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/manage/server_manage.dart';
import '../endpoints/connect_options.dart';
import '../endpoints/endpoint_transport.dart';
import '../endpoints/opencode_transport.dart';
import '../endpoints/ssh_harness.dart';
import '../sessions/claude/claude_entry.dart';

typedef ManageTransportFactory =
    EndpointHttpTransport Function(Uri endpoint, EndpointHeaders headers);

ServerManage createServerManage({ManageTransportFactory? transport}) =>
    _ServerManage(transport ?? _defaultTransport);

/// The transport drops a request that waits longer than this for its answer,
/// and a program an automation runs answers when it ends. Every request has a
/// deadline of its own.
const _headerTimeout = Duration(hours: 6);

EndpointHttpTransport _defaultTransport(
  Uri endpoint,
  EndpointHeaders headers,
) => createEndpointTransport(
  endpoint: endpoint,
  headers: headers,
  headerTimeout: _headerTimeout,
);

final class _ServerManage implements ServerManage {
  const _ServerManage(this._transport);

  final ManageTransportFactory _transport;

  static bool _claude(EndpointProfile profile) =>
      !kIsWeb &&
      (!profile.isLocal || isLocalHarnessAllowed(profile.harnessKind)) &&
      runsOnHost(profile) &&
      sshHarnessOf(profile.harnessKind) == SshHarness.claude;

  /// OpenCode, also in the profiles saved before a harness was chosen.
  static bool _known(EndpointProfile profile) =>
      (!profile.isLocal || isLocalHarnessAllowed(profile.harnessKind)) &&
      !runsOnHost(profile) &&
      (profile.harnessKind == null || profile.harnessKind == 'opencode');

  @override
  Map<String, Capability> capabilities(
    EndpointProfile profile, {
    required String? version,
  }) => _known(profile)
      ? openCodeManageCapabilities(version)
      : _claude(profile) && version != null
      ? {
          ManageCapabilities.mcp: _claudeMcp,
          ManageCapabilities.mcpKept: _claudeMcp,
        }
      : const {};

  /// By the control requests of the Agent SDK, whose names on the wire are
  /// not documented (recorded with 2.1.358). One that does not know them says
  /// so, and the list tells it.
  static final _claudeMcp = Capability(
    support: const OpenValue.known(Support.experimental),
    verified: true,
    semantics:
        'mcp_status, mcp_toggle and mcp_reconnect of a Claude Code without a '
        'prompt; the choice is kept in the project settings',
  );

  @override
  ServerManageSource open(
    EndpointProfile profile,
    EndpointCredential credential, {
    required String version,
  }) =>
      (_claude(profile) ? claudeManageSource(profile, credential) : null) ??
      _OpenCodeManageSource(
        profile.isLocal
            ? createOpenCodeTransport(
                endpoint: profile.endpoint,
                secret: () => credential.secret,
                headerTimeout: _headerTimeout,
              )
            : _transport(
                profile.endpoint,
                basicEndpointHeaders(
                  endpoint: profile.endpoint,
                  username: 'opencode',
                  secret: () => credential.secret,
                ),
              ),
        harness: HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
        version: version,
        capabilities: capabilities(profile, version: version),
      );
}

final class _OpenCodeManageSource implements ServerManageSource {
  _OpenCodeManageSource(
    this._transport, {
    required this.harness,
    required this.version,
    required this.capabilities,
  }) : _locations = OpenCodeLocationReader(_transport, harness: harness);

  final EndpointHttpTransport _transport;
  final HarnessRef harness;
  final String version;
  final OpenCodeLocationReader _locations;
  final Map<String, Capability> capabilities;
  final _closers = <void Function()>[];
  final _writes = <Future<void>>{};
  bool _closed = false;

  bool _has(String capability) =>
      capabilities[capability]?.isAvailable ?? false;

  @override
  late final SavedApprovalsPort? approvals = () {
    if (!_has(ManageCapabilities.savedApprovals)) return null;
    final client = OpenCodeSavedPermissionClient(_transport);
    _closers.add(client.dispose);
    return _SavedApprovals(this, client);
  }();

  @override
  late final AutomationsPort? automations = () {
    if (!_has(ManageCapabilities.automations)) return null;
    final client = OpenCodeAutomationClient(
      _transport,
      harness: harness,
      connectedVersion: version,
    );
    _closers.add(client.dispose);
    return _Automations(this, client);
  }();

  @override
  late final McpServersPort? mcpServers = () {
    if (!_has(ManageCapabilities.mcp)) return null;
    final client = OpenCodeMcpClient(_transport);
    _closers.add(client.dispose);
    return _McpServers(this, client);
  }();

  /// The project the server attributes [directory] to.
  Future<ProjectRef> project(String directory) => read(
    () => _locations.readLocation(directory: directory),
    missing: ManageFailure.folderMissing,
  );

  /// Runs one read; [missing] says what a route that is not there means.
  Future<T> read<T>(
    Future<T> Function() read, {
    ManageFailure missing = ManageFailure.unsupported,
  }) async {
    if (_closed) throw const ManageException(ManageFailure.unavailable);
    try {
      return await read();
    } on OpenCodeSessionReadException catch (error) {
      throw ManageException(switch (error.failure) {
        OpenCodeSessionReadFailure.authenticationRequired =>
          error.statusCode == 403
              ? ManageFailure.notAllowed
              : ManageFailure.authenticationRequired,
        OpenCodeSessionReadFailure.notFound => missing,
        // A page where the route would be: the server has no such route.
        OpenCodeSessionReadFailure.incompatibleResponse
            when error.statusCode == 200 =>
          ManageFailure.unsupported,
        OpenCodeSessionReadFailure.connection => ManageFailure.offline,
        OpenCodeSessionReadFailure.timeout => ManageFailure.timeout,
        OpenCodeSessionReadFailure.rateLimited => ManageFailure.rateLimited,
        OpenCodeSessionReadFailure.unavailable ||
        OpenCodeSessionReadFailure.closed ||
        OpenCodeSessionReadFailure.cancelled => ManageFailure.unavailable,
        _ => ManageFailure.unreadable,
      });
    }
  }

  /// Runs one action, which [close] waits for.
  Future<ManageResult> write(Future<ManageResult> Function() send) =>
      hold(send, const ManageResult(ManageOutcome.notSent));

  /// Runs [send], which [close] waits for, or answers [closed] after it.
  Future<T> hold<T>(Future<T> Function() send, T closed) async {
    if (_closed) return closed;
    final result = send();
    final done = result.then<void>((_) {}, onError: (Object _) {});
    _writes.add(done);
    try {
      return await result;
    } finally {
      _writes.remove(done);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _locations.dispose();
    for (final close in _closers) {
      close();
    }
    if (_writes.isEmpty) {
      _transport.close();
    } else {
      unawaited(Future.wait(_writes.toList()).whenComplete(_transport.close));
    }
  }
}

ManageResult _result(OpenCodeWriteAnswer answer) =>
    ManageResult(switch (answer.state) {
      OpenCodeWriteState.accepted => ManageOutcome.done,
      OpenCodeWriteState.refused => ManageOutcome.refused,
      OpenCodeWriteState.uncertain => ManageOutcome.uncertain,
      OpenCodeWriteState.notSent => ManageOutcome.notSent,
    }, detail: answer.reason);

final class _SavedApprovals implements SavedApprovalsPort {
  const _SavedApprovals(this._source, this._client);

  final _OpenCodeManageSource _source;
  final OpenCodeSavedPermissionClient _client;

  @override
  Future<List<SavedApproval>> read(String directory) async {
    final project = await _source.project(directory);
    return _source.read(
      () => _client.list(
        directory: project.canonicalDirectory,
        projectId: project.upstreamProjectId!,
      ),
    );
  }

  @override
  Future<ManageResult> remove(SavedApproval approval) =>
      _source.write(() async => _result(await _client.remove(approval.id)));
}

final class _Automations implements AutomationsPort {
  const _Automations(this._source, this._client);

  final _OpenCodeManageSource _source;
  final OpenCodeAutomationClient _client;

  @override
  Future<List<Automation>> read(String directory) async {
    final near = _near(directory);
    final rows = await _source.read(() => _client.list(directory: directory));
    final groups = <String>{
      ?await near,
      for (final row in rows) row.groupKey,
    }.toList();
    final places = [
      for (final (index, row) in rows.indexed)
        (groups.indexOf(row.groupKey), _rank(row), index, row),
    ];
    places.sort((a, b) {
      if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
      return a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3);
    });
    return [for (final place in places) place.$4];
  }

  static int _rank(Automation row) =>
      row.status.known?.index ?? AutomationStatus.values.length;

  /// The group of [directory]. The list is of the whole server, so it does
  /// not fail with a folder that is gone.
  Future<String?> _near(String directory) async {
    try {
      final project = await _source.project(directory);
      return openCodeAutomationGroup(
        project.upstreamProjectId,
        project.canonicalDirectory,
      );
    } on ManageException {
      return null;
    }
  }

  @override
  Future<ManageResult> pause(Automation automation) =>
      _source.write(() async => _result(await _client.pause(automation.id)));

  @override
  Future<ManageResult> resume(Automation automation) =>
      _source.write(() async => _result(await _client.resume(automation.id)));

  @override
  Future<ManageResult> run(Automation automation) =>
      _source.write(() async => _result(await _client.run(automation.id)));

  @override
  Future<ManageResult> remove(Automation automation) =>
      _source.write(() async => _result(await _client.remove(automation.id)));
}

final class _McpServers implements McpServersPort {
  const _McpServers(this._source, this._client);

  final _OpenCodeManageSource _source;
  final OpenCodeMcpClient _client;

  @override
  Future<List<McpServer>> read(String directory) => _source.read(
    () => _client.list(directory: directory),
    missing: ManageFailure.folderMissing,
  );

  @override
  Future<ManageResult> setConnected(
    McpServer server, {
    required String directory,
    required bool connected,
  }) => _source.write(
    () async => _result(
      await _client.setConnected(
        server.name,
        directory: directory,
        connected: connected,
      ),
    ),
  );

  @override
  Future<ManageResult> signOut(McpServer server) => _source.write(
    () async => _result(
      await _client.signOut([
        for (final account in server.accounts) account.id,
      ]),
    ),
  );

  @override
  Future<McpSignInStart> startSignIn(
    McpServer server, {
    required String directory,
    required bool Function() wanted,
  }) => _source.hold(() async {
    final (:answer, :attempt) = await _client.startSignIn(
      server.name,
      directory: directory,
      wanted: wanted,
    );
    return (result: _result(answer), attempt: attempt);
  }, (result: const ManageResult(ManageOutcome.notSent), attempt: null));

  @override
  Future<McpSignInState> signInState(
    McpSignInAttempt attempt, {
    required String directory,
  }) => _source.read(() => _client.signInState(attempt, directory: directory));

  @override
  Future<ManageOutcome> finishSignIn(
    McpSignInAttempt attempt, {
    required String directory,
    required String address,
  }) => _source.hold(
    () async => _result(
      await _client.finishSignIn(
        attempt,
        directory: directory,
        address: address,
      ),
    ).outcome,
    ManageOutcome.notSent,
  );

  @override
  Future<void> cancelSignIn(
    McpSignInAttempt attempt, {
    required String directory,
  }) => _source.hold(
    () async => _client.cancelSignIn(attempt, directory: directory),
    null,
  );
}
