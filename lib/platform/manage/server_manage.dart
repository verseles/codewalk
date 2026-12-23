import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/manage/server_manage.dart';
import '../endpoints/endpoint_transport.dart';

typedef ManageTransportFactory =
    EndpointHttpTransport Function(Uri endpoint, EndpointHeaders headers);

ServerManage createServerManage({ManageTransportFactory? transport}) =>
    _ServerManage(transport ?? _defaultTransport);

EndpointHttpTransport _defaultTransport(
  Uri endpoint,
  EndpointHeaders headers,
) => createEndpointTransport(endpoint: endpoint, headers: headers);

final class _ServerManage implements ServerManage {
  const _ServerManage(this._transport);

  final ManageTransportFactory _transport;

  /// OpenCode, also in the profiles saved before a harness was chosen. No
  /// other adapter has proven an equivalent.
  static bool _known(EndpointProfile profile) =>
      profile.endpoint.scheme != 'ssh' &&
      (profile.harnessKind == null || profile.harnessKind == 'opencode');

  @override
  Map<String, Capability> capabilities(
    EndpointProfile profile, {
    required String? version,
  }) => _known(profile) ? openCodeManageCapabilities(version) : const {};

  @override
  ServerManageSource open(
    EndpointProfile profile,
    EndpointCredential credential, {
    required String version,
  }) => _OpenCodeManageSource(
    _transport(
      profile.endpoint,
      basicEndpointHeaders(
        endpoint: profile.endpoint,
        username: 'opencode',
        secret: () => credential.secret,
      ),
    ),
    harness: HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
    capabilities: capabilities(profile, version: version),
  );
}

final class _OpenCodeManageSource implements ServerManageSource {
  _OpenCodeManageSource(
    this._transport, {
    required HarnessRef harness,
    required this.capabilities,
  }) : _locations = OpenCodeLocationReader(_transport, harness: harness);

  final EndpointHttpTransport _transport;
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
  Future<ManageResult> write(Future<ManageResult> Function() send) async {
    if (_closed) return const ManageResult(ManageOutcome.notSent);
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
