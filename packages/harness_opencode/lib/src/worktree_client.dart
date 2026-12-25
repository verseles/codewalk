import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'json_writes.dart';
import 'session_projection.dart';
import 'session_reader.dart';

/// The worktrees of a repository and where a new one can start (#699). A
/// creation or a removal is sent exactly once; when its answer is lost,
/// [list] tells what happened. The transport is borrowed.
final class OpenCodeWorktreeClient {
  OpenCodeWorktreeClient(
    this.transport, {
    this.deadline = const Duration(seconds: 20),
    this.createDeadline = const Duration(minutes: 20),
    this.removeDeadline = const Duration(minutes: 2),
    this.maxBodyBytes = 1024 * 1024,
    this.maxWorktrees = 1000,
    Future<void> Function(Duration)? wait,
  }) : _wait = wait ?? Future<void>.delayed;

  final EndpointHttpTransport transport;
  final Duration deadline;

  /// The answer comes only after the project's setup script ran.
  final Duration createDeadline;
  final Duration removeDeadline;
  final int maxBodyBytes;
  final int maxWorktrees;
  static const branchLimit = 50;
  final Future<void> Function(Duration) _wait;

  /// The endpoint answers for a folder it is still loading as for one without
  /// version control, so that answer is believed only after these waits.
  static const _loading = [Duration(seconds: 1), Duration(seconds: 3)];

  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  late final _writes = OpenCodeJsonWrites(transport);
  bool _disposed = false;

  void _checkOpen() {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  static String _path(
    String path,
    String directory, [
    Map<String, String>? q,
  ]) => Uri(
    path: path,
    queryParameters: {'location[directory]': directory, ...?q},
  ).toString();

  /// Where [directory] stands: its repository's identity, the top of its
  /// checkout and the checkout that one was made from. One read.
  Future<({String id, String root, String origin})> place(String directory) {
    _checkOpen();
    return _reads.read(_path('api/location', directory), (value) {
      if (value case {
        'directory': final String answered,
        'project': {
          'id': final String id,
          'directory': final String root,
          'canonical': final String origin,
        },
      } when answered == directory && id.isNotEmpty) {
        return (id: id, root: root, origin: origin);
      }
      throw const FormatException('Malformed location.');
    }, null);
  }

  /// What [directory] is: two reads, and up to two more while the endpoint
  /// loads it.
  Future<CheckoutInfo> checkout(String directory) async {
    final project = await place(directory);
    var vcs = await _vcs(directory);
    for (final delay in _loading) {
      if (vcs.provider != null) break;
      await _wait(delay);
      _checkOpen();
      vcs = await _vcs(directory);
    }
    return CheckoutInfo(
      directory: directory,
      projectId: project.id,
      root: project.root,
      origin: project.origin,
      repository: vcs.provider == 'git',
      branch: vcs.branch,
    );
  }

  Future<({String? provider, String? branch})> _vcs(String directory) =>
      _reads.read(_path('api/vcs', directory), (value) {
        if (value case {
          'location': {'directory': final Object? answered},
          'data': final Map<String, Object?> data,
        } when answered == directory) {
          return (
            provider: switch (data['provider']) {
              final String provider when provider.isNotEmpty => provider,
              _ => null,
            },
            branch: switch (data['branch']) {
              {'current': final String name} when name.isNotEmpty => name,
              _ => null,
            },
          );
        }
        throw const FormatException('Malformed version control state.');
      }, null);

  /// The branches of [directory] that match [search], with the suggested base
  /// when nothing is searched for.
  Future<BranchChoices> branches(String directory, {String search = ''}) async {
    _checkOpen();
    final query = search.trim();
    if (query.isEmpty) {
      final (base, found) = await (_base(directory), _branches(directory)).wait;
      return BranchChoices(base: base, branches: found);
    }
    // 2.0.20 searches only the last part of a name, so `feat` misses
    // `feature/x`: what the first page holds is matched here, and the endpoint
    // is asked only for what that page left out.
    final first = await _branches(directory);
    final needle = query.toLowerCase();
    return BranchChoices(
      branches: [
        ...{
          for (final name in first)
            if (name.toLowerCase().contains(needle)) name,
          if (first.length >= branchLimit) ...await _branches(directory, query),
        },
      ],
    );
  }

  Future<List<String>> _branches(String directory, [String? search]) =>
      _reads.read(
        _path('api/vcs/branch', directory, {
          'limit': '$branchLimit',
          'search': ?search,
        }),
        (value) => switch (value) {
          {
            'location': {'directory': final Object? answered},
            'data': final List<Object?> rows,
          }
              when answered == directory =>
            [
              for (final row in rows.take(branchLimit))
                if (row is String && row.isNotEmpty) row,
            ],
          _ => throw const FormatException('Malformed branches.'),
        },
        null,
      );

  /// Only a suggestion, so an unread one is none.
  Future<String?> _base(String directory) async {
    try {
      return await _reads.read(
        _path('api/vcs/base', directory),
        (value) => switch (value) {
          {'data': {'name': final String name}} when name.isNotEmpty => name,
          _ => null,
        },
        null,
      );
    } on OpenCodeSessionReadException {
      return null;
    }
  }

  /// Every checkout the endpoint keeps for the repository [projectId].
  Future<List<Worktree>> list(String projectId) async {
    _checkOpen();
    return _reads.read(
      Uri(
        path: 'api/worktree',
        queryParameters: {'projectID': projectId},
      ).toString(),
      (value) {
        if (value is! List || value.length > maxWorktrees) {
          throw const FormatException('Malformed worktrees.');
        }
        return [
          for (final row in value)
            if (row case {
              'directory': final String directory,
            } when directory.isNotEmpty)
              // A checkout the user made has no strategy.
              Worktree(
                directory: directory,
                removable: row['strategy'] is String,
              )
            else
              throw const FormatException('Malformed worktree.'),
        ];
      },
      null,
    );
  }

  /// Has the endpoint look for worktrees made outside it.
  Future<bool> refresh(String projectId) async {
    final answer = await _writes.send(
      method: 'POST',
      path: const ['api', 'worktree', 'refresh'],
      body: {'projectID': projectId},
      expected: 204,
      deadline: removeDeadline,
    );
    return answer.state == OpenCodeWriteState.accepted;
  }

  /// Makes a worktree called [name] from the checkout [from], detached at
  /// [branch] or at its current commit. When the name is taken the endpoint
  /// adds a number to it.
  Future<WorktreeCreation> create({
    required String projectId,
    required String from,
    required String name,
    String? branch,
  }) async {
    final answer = await _writes.send(
      method: 'POST',
      path: const ['api', 'worktree'],
      body: {
        'projectID': projectId,
        'from': from,
        'name': name,
        'branch': ?branch,
      },
      expected: 200,
      deadline: createDeadline,
    );
    final outcome = _outcome(answer);
    if (outcome != WorktreeOutcome.done) {
      return WorktreeCreation(outcome, reason: answer.reason);
    }
    return switch (answer.json) {
      {'directory': final String directory} when directory.isNotEmpty =>
        WorktreeCreation(WorktreeOutcome.done, directory: directory),
      _ => const WorktreeCreation(WorktreeOutcome.uncertain),
    };
  }

  static const _useLimit = 200;

  /// What is in the worktree [directory] now: its conversations, whether one
  /// runs, and its branch.
  Future<WorktreeUse> use(String directory) async {
    _checkOpen();
    final sessions = _reads.read(
      Uri(
        path: 'api/session',
        queryParameters: {'directory': directory, 'limit': '$_useLimit'},
      ).toString(),
      (value) {
        if (value case {'data': final List<Object?> rows}) {
          final listed = <String, bool>{};
          for (final row in rows) {
            if (row case {
              'id': final String id,
              'location': {'directory': final Object? at},
            } when at == directory) {
              listed[id] = row['parentID'] == null;
            } else {
              throw const FormatException('Malformed session row.');
            }
          }
          return listed;
        }
        throw const FormatException('Malformed sessions.');
      },
      null,
    );
    final (listed, vcs) = await (sessions, _vcs(directory)).wait;
    // Read last, so a turn begun meanwhile is seen.
    final active = await _reads.read(
      'api/session/active',
      openCodeActiveSessions,
      null,
    );
    final complete = listed.length < _useLimit;
    return WorktreeUse(
      conversations: listed.values.where((root) => root).length,
      complete: complete,
      running: active.any(listed.containsKey)
          ? true
          : complete || active.isEmpty
          ? false
          : null,
      branch: vcs.branch,
    );
  }

  /// Deletes the folder of a worktree. [force] also discards its changes.
  Future<WorktreeRemoval> remove({
    required String projectId,
    required String directory,
    required bool force,
  }) async {
    final answer = await _writes.send(
      method: 'DELETE',
      path: const ['api', 'worktree'],
      body: {'projectID': projectId, 'directory': directory, 'force': force},
      expected: 204,
      deadline: removeDeadline,
    );
    return WorktreeRemoval(
      _outcome(answer),
      reason: answer.reason,
      needsForce: switch (answer.json) {
        {'data': {'forceRequired': true}} =>
          answer.state == OpenCodeWriteState.refused,
        _ => false,
      },
    );
  }

  static WorktreeOutcome _outcome(OpenCodeWriteAnswer answer) =>
      switch (answer.state) {
        OpenCodeWriteState.accepted => WorktreeOutcome.done,
        OpenCodeWriteState.refused => WorktreeOutcome.refused,
        OpenCodeWriteState.uncertain => WorktreeOutcome.uncertain,
        OpenCodeWriteState.notSent => WorktreeOutcome.unavailable,
      };
}
