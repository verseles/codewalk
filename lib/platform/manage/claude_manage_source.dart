import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../shared/manage/server_manage.dart';
import '../sessions/claude/claude_servers.dart';

/// What a Claude Code server lets a person manage: the MCP servers of a
/// project (#725).
final class ClaudeManageSource implements ServerManageSource {
  ClaudeManageSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    ClaudeServers? servers,
  }) {
    try {
      _lease = (servers ?? ClaudeServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  late final ClaudeLease? _lease;
  ClaudeMcp? _mcp;
  final _writes = <Future<void>>{};
  bool _closed = false;

  @override
  SavedApprovalsPort? get approvals => null;
  @override
  AutomationsPort? get automations => null;
  @override
  late final McpServersPort? mcpServers = _ClaudeMcpServers(this);

  Future<ClaudeMcp> _of(String directory) async {
    final lease = _lease;
    if (lease == null) {
      throw const ManageException(ManageFailure.authenticationRequired);
    }
    if (_closed) throw const ManageException(ManageFailure.unavailable);
    try {
      await lease.server.ready();
    } on Object {
      throw ManageException(switch (lease.server.assessment?.status) {
        EndpointStatus.authenticationRequired ||
        EndpointStatus.credentialUnusable =>
          ManageFailure.authenticationRequired,
        _ => ManageFailure.offline,
      });
    }
    final path = lease.server.claudePath;
    if (path == null || _closed) {
      throw const ManageException(ManageFailure.unavailable);
    }
    if (_mcp case final mcp? when mcp.directory == directory) return mcp;
    _mcp?.close();
    return _mcp = ClaudeMcp(
      lease.server.runs.shell,
      claudePath: path,
      directory: directory,
    );
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _mcp?.close();
    if (_writes.isEmpty) {
      _lease?.release();
    } else {
      Future.wait(_writes.toList()).whenComplete(() => _lease?.release());
    }
  }
}

final class _ClaudeMcpServers implements McpServersPort {
  const _ClaudeMcpServers(this._source);

  final ClaudeManageSource _source;

  @override
  Future<List<McpServer>> read(String directory) async {
    final mcp = await _source._of(directory);
    try {
      return await mcp.list();
    } on ClaudeMcpException catch (error) {
      throw ManageException(switch (error.failure) {
        ClaudeMcpFailure.folderMissing => ManageFailure.folderMissing,
        ClaudeMcpFailure.unsupported => ManageFailure.unsupported,
        ClaudeMcpFailure.timeout => ManageFailure.timeout,
        ClaudeMcpFailure.ended => ManageFailure.unavailable,
      });
    } on ClaudeRunException {
      throw const ManageException(ManageFailure.offline);
    } on SshException {
      throw const ManageException(ManageFailure.offline);
    }
  }

  @override
  Future<ManageResult> setConnected(
    McpServer server, {
    required String directory,
    required bool connected,
  }) async {
    final ClaudeMcp mcp;
    try {
      mcp = await _source._of(directory);
    } on ManageException {
      return const ManageResult(ManageOutcome.notSent);
    }
    if (_source._closed) return const ManageResult(ManageOutcome.notSent);
    final sent = mcp.setEnabled(server.name, enabled: connected);
    final done = sent.then<void>((_) {}, onError: (Object _) {});
    _source._writes.add(done);
    try {
      final (:change, :detail) = await sent;
      return ManageResult(switch (change) {
        ClaudeMcpChange.done => ManageOutcome.done,
        ClaudeMcpChange.refused => ManageOutcome.refused,
        ClaudeMcpChange.uncertain => ManageOutcome.uncertain,
        ClaudeMcpChange.notSent => ManageOutcome.notSent,
      }, detail: detail);
    } finally {
      _source._writes.remove(done);
    }
  }

  // Signing in is Claude Code's own `/mcp`, on the server's computer: no
  // server says it can be done from here, and none has a sign-in to remove.
  @override
  Future<ManageResult> signOut(McpServer server) async =>
      const ManageResult(ManageOutcome.notSent);

  @override
  Future<McpSignInStart> startSignIn(
    McpServer server, {
    required String directory,
    required bool Function() wanted,
  }) async =>
      (result: const ManageResult(ManageOutcome.notSent), attempt: null);

  @override
  Future<McpSignInState> signInState(
    McpSignInAttempt attempt, {
    required String directory,
  }) async => throw const ManageException(ManageFailure.unsupported);

  @override
  Future<ManageOutcome> finishSignIn(
    McpSignInAttempt attempt, {
    required String directory,
    required String address,
  }) async => ManageOutcome.notSent;

  @override
  Future<void> cancelSignIn(
    McpSignInAttempt attempt, {
    required String directory,
  }) async {}
}
