import 'dart:async';
import 'dart:convert';

import 'package:harness_codex/harness_codex.dart';

import '../../../../packages/harness_codex/test/support/fake_app_server.dart';
import '../../../../packages/harness_codex/test/support/real_codex.dart';
import 'codex_target.dart';

part 'fake_codex_model.dart';
part 'fake_codex_dispatch.dart';
part 'fake_codex_fs.dart';
part 'fake_codex_process.dart';
part 'fake_codex_tools.dart';
part 'fake_codex_regression.dart';

/// A failure a test injects for the next call of a method.
enum FakeFailure {
  /// The server refuses the call.
  refused,

  /// The server does not know the method.
  unsupported,

  /// The server hangs up instead of answering.
  drop,
}

/// An in-memory Codex app-server for the 0.173.0 scenarios.
final class FakeCodex implements CodexUnderTest {
  FakeCodex({this.version = '0.173.0', this.signedIn = false}) {
    _seedFakeFs(this);
  }

  final String version;
  final bool signedIn;

  /// Makes thread/revert tell clients before answering the call.
  bool revertNoticeFirst = false;

  /// Makes thread/turns/list never reach its end.
  bool endlessTurnPages = false;

  /// Holds the next thread/resume without an answer.
  bool holdNextResume = false;

  /// What thread/sample answers with.
  String sampled = '17*23 is **391**. Done.';

  Json? configRequirements;
  final configsByDirectory = <String, Json>{};
  bool loseNextSettingsAnswer = false;

  /// Delays thread/search answers while an earlier list fails.
  bool delayThreadSearch = false;

  /// Ignores replies to server requests, leaving their requests open.
  bool holdClientReplies = false;

  /// Tells no file sizes, as older servers.
  bool hidesFileSizes = false;

  /// Holds the next process/spawn until completed.
  Completer<void>? spawnGate;

  /// Holds the next turn/start until it completes.
  Completer<void>? turnGate;

  /// Exits the next spawned process before answering spawn.
  int? spawnExitBeforeAnswer;

  bool _loseTurnSteer = false;

  /// Processes currently alive in the fake terminal server.
  int get activeProcesses => _processes.length;

  void loseNextTurnSteer() => _loseTurnSteer = true;

  /// Seeds [count] finished turns in [threadId].
  void seedTurns(String threadId, int count, {String prefix = 'message'}) =>
      _seedTurns(this, threadId, count, prefix: prefix);

  /// Tells every connection the status of thread [id].
  void tellStatus(String id) => _notify('thread/status/changed', {
    'threadId': id,
    'status': _status(_threads[id]!),
  });

  /// Seeds a thread in [cwd] without the protocol and returns its id.
  /// [waiting] leaves it on an approval; [updatedAfter] its creation.
  String seedThread(
    String cwd, {
    String? name,
    String? parent,
    bool waiting = false,
    Duration updatedAfter = Duration.zero,
  }) {
    final id = _seedThread(this, cwd, name);
    final thread = _threads[id]!
      ..parentThreadId = parent
      ..updatedSec += updatedAfter.inSeconds;
    if (waiting) {
      thread
        ..activeTurn = _FakeTurn(id: 'turn-$id', startedSec: thread.createdSec)
        ..waitingFlag = 'waitingOnApproval';
    }
    return id;
  }

  @override
  bool get isFake => true;
  @override
  String get project => '/fake/project';
  @override
  List<int> get backoff => const [0];

  final _connections = <_FakeConn>[];
  final _threads = <String, _FakeThread>{};
  final _fs = <String, _FsNode>{};
  final _processes = <String, _FakeProcess>{};
  final _timers = <Timer>[];
  final _failures = <String, List<FakeFailure>>{};
  final _pending =
      <int, ({String threadId, String turnId, void Function(Json) run})>{};
  int _seq = 0;
  int _clockMs = 1797526384000;
  int _serverRequestId = 0;
  int _turnStartsReceived = 0;
  bool? _loseTurnStart;

  /// How many `turn/start` frames this server received.
  int get turnStartFrames => _turnStartsReceived;

  /// Every frame of [method] the connections sent, oldest first.
  List<Map<String, Object?>> framesOf(String method) => [
    for (final conn in _connections)
      for (final frame in conn.server.frames)
        if (frame['method'] == method) frame,
  ];

  /// How many frames of [method] every connection sent.
  int receivedCount(String method) => framesOf(method).length;

  void failNext(String method, FakeFailure failure) =>
      _failures.putIfAbsent(method, () => []).add(failure);

  /// Drops the connection around the next `turn/start`, with or without
  /// taking the message.
  void loseNextTurnStart({required bool take}) => _loseTurnStart = take;

  @override
  DateTime now() => DateTime.fromMillisecondsSinceEpoch(_clockMs, isUtc: true);
  @override
  void advanceTime(Duration by) => _clockMs += by.inMilliseconds;
  @override
  Future<void> pause(Duration real) =>
      Future<void>.delayed(const Duration(milliseconds: 10));

  int _stamp([int step = 1]) {
    _clockMs += step;
    return _clockMs;
  }

  int _secs() => _stamp() ~/ 1000;

  String _nextId(String prefix) =>
      '$prefix-${(++_seq).toString().padLeft(6, '0')}';

  @override
  String escalated(String command) => RealCodex.escalated(command);

  Future<String> Function(List<String>, Duration)? runIcons;

  @override
  Future<CodexLine> dial() async {
    final conn = _FakeConn(this);
    _connections.add(conn);
    return (
      channel: conn.server as ByteChannel,
      runIcons: runIcons,
      close: () async => conn.shut(),
    );
  }

  @override
  void dropLastConnection() => _connections.last.drop();

  /// Announces a message of 4 GiB, which no client takes.
  void sendTooLarge() =>
      _connections.last.server.raw(const [129, 127, 0, 0, 0, 1, 0, 0, 0, 0]);

  @override
  Future<void> stop() async {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    for (final conn in _connections) {
      conn.drop();
    }
    _pending.clear();
  }

  // --- connection plumbing -------------------------------------------------

  void _removeConn(_FakeConn conn) {
    for (final thread in _threads.values) {
      thread.subscribers.remove(conn);
    }
    conn.subscribed.clear();
    _dropFakeProcesses(this, conn);
  }

  /// Seeds a file in the server's in-memory filesystem.
  void putFile(String path, List<int> bytes) => _fsPut(this, path, bytes);

  /// Seeds a symbolic link in the server's in-memory filesystem.
  void putSymlink(String path, String target) => _fsLink(this, path, target);

  Map<String, Object?> _environment(String cwd) => {
    'environmentId': 'local',
    'cwd': cwd,
    'runtimeWorkspaceRoots': [cwd],
  };

  List<Object?> _modelList() => [
    {
      'id': 'gpt-6.2-sol',
      'model': 'gpt-6.2-sol',
      'displayName': 'GPT-6.2-Sol',
      'hidden': false,
      'isDefault': true,
      'defaultReasoningEffort': 'low',
      'inputModalities': ['text', 'image'],
      'supportedReasoningEfforts': [
        {'reasoningEffort': 'low'},
        {'reasoningEffort': 'medium'},
        {'reasoningEffort': 'high'},
        {'reasoningEffort': 'xhigh'},
      ],
    },
    {
      'id': 'gpt-6.2-astra',
      'model': 'gpt-6.2-astra',
      'displayName': 'GPT-6.2-Astra',
      'hidden': false,
      'isDefault': false,
      'defaultReasoningEffort': 'high',
      'inputModalities': ['text', 'image'],
      'supportedReasoningEfforts': [
        {'reasoningEffort': 'high'},
        {'reasoningEffort': 'medium'},
      ],
    },
    {
      'id': 'gpt-6.2-text',
      'model': 'gpt-6.2-text',
      'displayName': 'GPT-6.2-Text',
      'hidden': false,
      'isDefault': false,
      'defaultReasoningEffort': 'low',
      'inputModalities': ['text'],
      'supportedReasoningEfforts': [
        {'reasoningEffort': 'low'},
        {'reasoningEffort': 'medium'},
      ],
    },
    {
      'id': 'gpt-6-luna',
      'model': 'gpt-6-luna',
      'displayName': 'GPT-6-Luna',
      'hidden': false,
      'isDefault': false,
      'defaultReasoningEffort': 'low',
      'inputModalities': ['text', 'image'],
      'supportedReasoningEfforts': [
        {'reasoningEffort': 'low'},
        {'reasoningEffort': 'medium'},
      ],
    },
  ];

  // --- JSON shapes ---------------------------------------------------------

  Map<String, Object?> _collab(_FakeThread t) => {
    'mode': t.mode,
    'settings': {
      'model': t.model,
      'reasoning_effort': t.effort,
      'developer_instructions': null,
    },
  };

  Map<String, Object?> _threadJson(
    _FakeThread t, {
    bool startPreview = false,
    bool includeTurns = false,
  }) => {
    'id': t.id,
    'sessionId': t.id,
    'forkedFromId': t.forkedFromId,
    'attachedToThreadId': null,
    'parentThreadId': t.parentThreadId,
    'agentNickname': null,
    'agentRole': null,
    'preview': startPreview ? (t.preview ?? '') : t.preview,
    'ephemeral': false,
    'section': null,
    'sectionEnteredAt': null,
    'projectId': null,
    'historyMode': 'paginated',
    'modelProvider': t.modelProvider,
    'model': t.model,
    'reasoningEffort': t.effort,
    'createdAt': t.createdSec,
    'updatedAt': t.updatedSec,
    'recencyAt': t.updatedSec,
    'status': _status(t),
    'path': '/fake/home/sessions/rollout-${t.id}.jsonl',
    'cwd': t.cwd,
    'cliVersion': version,
    'originator': 'codewalk',
    'source': t.source,
    'canAcceptDirectInput': true,
    'threadSource': null,
    'gitInfo': null,
    'name': t.name,
    'daybreakEnabled': null,
    'daybreakProgramPropagationEnrolled': false,
    'environments': [_environment(t.cwd)],
    'extra': null,
    'turns': includeTurns
        ? [for (final turn in t.turns) _turnHistory(turn)]
        : const <Object?>[],
  };

  Map<String, Object?> _status(_FakeThread t) => t.activeTurn == null
      ? {'type': 'idle'}
      : {
          'type': 'active',
          'activeFlags': [if (t.waitingFlag != null) t.waitingFlag!],
        };

  Map<String, Object?> _settingsResult(_FakeThread t) => {
    'thread': _threadJson(t),
    'model': t.model,
    'modelProvider': t.modelProvider,
    'serviceTier': null,
    'disabledPluginIds': const <Object?>[],
    'cwd': t.cwd,
    'runtimeWorkspaceRoots': [t.cwd],
    'instructionSources': const <Object?>[],
    'approvalPolicy': t.approvalPolicy,
    'approvalsReviewer': 'user',
    'sandbox': t.sandbox,
    'activePermissionProfile': t.permissionProfile,
    'reasoningEffort': t.effort,
    'multiAgentMode': 'explicitRequestOnly',
  };

  Map<String, Object?> _threadSettings(_FakeThread t) => {
    'disabledPluginIds': const <Object?>[],
    'cwd': t.cwd,
    'environments': [_environment(t.cwd)],
    'approvalPolicy': t.approvalPolicy,
    'approvalsReviewer': 'user',
    'sandboxPolicy': t.sandbox,
    'activePermissionProfile': t.permissionProfile,
    'model': t.model,
    'modelProvider': t.modelProvider,
    'serviceTier': null,
    'effort': t.effort,
    'summary': null,
    'collaborationMode': _collab(t),
  };

  Map<String, Object?> _turnStarted(_FakeTurn turn) => {
    'id': turn.id,
    'rootTurnId': turn.id,
    'items': const <Object?>[],
    'itemsView': 'notLoaded',
    'status': 'inProgress',
    'error': null,
    'startedAt': turn.startedSec,
    'completedAt': null,
    'durationMs': null,
  };

  Map<String, Object?> _turnStartResult(_FakeTurn turn) => {
    ..._turnStarted(turn),
    'startedAt': null,
  };

  Map<String, Object?> _turnHistory(_FakeTurn turn) => {
    'id': turn.id,
    'rootTurnId': turn.id,
    'items': [
      for (final item in turn.items)
        if (turn.status != 'inProgress' ||
            !turn.steeredIds.contains(item['id']))
          _copy(item),
    ],
    'itemsView': 'full',
    'status': turn.status,
    'error': turn.error,
    'startedAt': turn.startedSec,
    'completedAt': turn.completedSec,
    'durationMs': turn.completedSec == null
        ? null
        : (turn.completedSec! - turn.startedSec) * 1000 + 100,
  };

  Map<String, Object?> _turnCompleted(_FakeTurn turn) => {
    'id': turn.id,
    'rootTurnId': turn.id,
    'items': turn.status == 'completed'
        ? [for (final item in turn.items) _copy(item)]
        : const <Object?>[],
    'itemsView': turn.status == 'completed' ? 'summary' : 'notLoaded',
    'status': turn.status,
    'error': turn.error,
    'startedAt': turn.startedSec,
    'completedAt': turn.completedSec,
    'durationMs': turn.completedSec == null
        ? null
        : (turn.completedSec! - turn.startedSec) * 1000 + 50,
  };

  Map<String, Object?> _copy(Map<String, Object?> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, Object?>;

  // --- ranges --------------------------------------------------------------

  void _reply(_FakeConn conn, Object? id, Map<String, Object?> result) =>
      conn.say({'id': id, 'result': result});

  void _replyLater(
    _FakeConn conn,
    Object? id,
    Map<String, Object?> result,
    void Function() then,
  ) {
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 15), () {
      _timers.remove(timer);
      _reply(conn, id, result);
      then();
    });
    _timers.add(timer);
  }

  void _notify(
    String method,
    Map<String, Object?> params, {
    _FakeThread? thread,
    bool subscribedOnly = false,
  }) {
    final frame = {'method': method, 'params': params, 'emittedAtMs': _stamp()};
    for (final conn in _connections) {
      if (conn.closed) continue;
      if (subscribedOnly &&
          thread != null &&
          !conn.subscribed.contains(thread.id)) {
        continue;
      }
      conn.say(frame);
    }
  }

  void _sendRequest(_FakeThread t, int id, String method, Json params) {
    final frame = {'id': id, 'method': method, 'params': params};
    for (final conn in _connections) {
      if (conn.closed || !conn.subscribed.contains(t.id)) continue;
      conn.say(frame);
    }
  }

  void _resolveRequest(String threadId, int id) => _notify(
    'serverRequest/resolved',
    {'threadId': threadId, 'requestId': id},
  );

  void _onReply(Object? id, Map<String, Object?> frame) {
    if (holdClientReplies) return;
    final pending = _pending.remove(id);
    if (pending == null) return;
    final result = frame['result'];
    pending.run(result is Map ? result.cast<String, Object?>() : const {});
  }

  // --- dispatch ------------------------------------------------------------

  void _handle(
    _FakeConn conn,
    Object? id,
    String method,
    Map<String, Object?> params,
  ) {
    final queued = _failures[method];
    if (queued != null && queued.isNotEmpty) {
      final failure = queued.removeAt(0);
      switch (failure) {
        case FakeFailure.refused:
          conn.error(id, -32600, 'refused by the fake');
          return;
        case FakeFailure.unsupported:
          conn.error(
            id,
            -32600,
            'Invalid request: unknown variant `$method`, expected one of '
            '`initialize`',
          );
          return;
        case FakeFailure.drop:
          conn.drop();
          return;
      }
    }
    _dispatchRpc(conn, id, method, params);
  }
  // --- threads -------------------------------------------------------------

  _FakeThread? _find(Map<String, Object?> params) {
    final id = params['threadId'];
    final t = id is String ? _threads[id] : null;
    return t == null || t.deleted ? null : t;
  }

  void _noThread(_FakeConn conn, Object? id) {
    conn.error(id, -32600, 'thread not found');
  }

  void _threadStart(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final created =
        _FakeThread(
            id: _nextId('t'),
            cwd: p['cwd'] as String? ?? project,
            model: p['model'] as String? ?? 'gpt-6-luna',
            approvalPolicy: p['approvalPolicy'] ?? 'on-request',
            createdSec: _secs(),
          )
          ..modelProvider = p['modelProvider'] as String? ?? 'openai'
          ..sandbox = switch (p['sandbox']) {
            'danger-full-access' => const {'type': 'dangerFullAccess'},
            'read-only' => const {'type': 'readOnly'},
            _ => _fakeWorkspaceWrite,
          };
    _threads[created.id] = created;
    created.subscribers.add(conn);
    conn.subscribed.add(created.id);
    final result = _settingsResult(created);
    result['thread'] = _threadJson(created, startPreview: true);
    _reply(conn, id, result);
    _notify('thread/started', {
      'thread': _threadJson(created, startPreview: true),
    });
  }

  void _threadList(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final archived = p['archived'] == true;
    final cwd = p['cwd'];
    final kinds = p['sourceKinds'];
    final parent = p['parentThreadId'];
    final term = (p['searchTerm'] as String?)?.toLowerCase();
    final included = p['includedThreadIds'] is List
        ? (p['includedThreadIds']! as List).whereType<String>().toSet()
        : null;
    final all =
        _threads.values
            .where(
              (t) =>
                  !t.deleted &&
                  (archived ? t.archived : !t.archived) &&
                  (cwd is! String || t.cwd == cwd) &&
                  (cwd is! List || cwd.contains(t.cwd)) &&
                  (kinds is! List ||
                      kinds.contains('subAgent') ||
                      t.parentThreadId == null) &&
                  (parent is! String || t.parentThreadId == parent) &&
                  (included == null || included.contains(t.id)) &&
                  (term == null ||
                      (t.name ?? '').toLowerCase().contains(term) ||
                      (t.preview ?? '').toLowerCase().contains(term)),
            )
            .toList()
          ..sort((a, b) {
            final byTime = b.updatedSec.compareTo(a.updatedSec);
            return byTime != 0 ? byTime : a.id.compareTo(b.id);
          });
    final limit = p['limit'] as int? ?? 50;
    final cursor = p['cursor'];
    final offset = cursor is String && cursor.startsWith('list-')
        ? int.tryParse(cursor.substring(5)) ?? 0
        : 0;
    final rows = all.skip(offset).take(limit).toList();
    final next = offset + rows.length < all.length
        ? 'list-${offset + rows.length}'
        : null;
    _reply(conn, id, {
      'data': [
        for (final t in rows)
          {..._threadJson(t), 'preview': t.preview ?? '', ...t.indexed(parent)},
      ],
      'nextCursor': next,
      'backwardsCursor': null,
      'readStates': {
        for (final t in rows)
          if (t.readState != null) t.id: _copy(t.readState!),
      },
    });
  }

  void _threadSearch(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final term = (p['searchTerm'] as String?)?.toLowerCase() ?? '';
    final limit = p['limit'] as int? ?? 20;
    final rows = _threads.values
        .where(
          (t) =>
              !t.deleted &&
              !t.archived &&
              ((t.name ?? '').toLowerCase().contains(term) ||
                  (t.preview ?? '').toLowerCase().contains(term)),
        )
        .take(limit);
    void reply() => _reply(conn, id, {
      'data': [
        for (final t in rows) {'thread': _threadJson(t)},
      ],
      'nextCursor': null,
      'backwardsCursor': null,
    });
    if (!delayThreadSearch) {
      reply();
      return;
    }
    late final Timer timer;
    timer = Timer(const Duration(milliseconds: 15), () {
      _timers.remove(timer);
      if (!conn.closed) reply();
    });
    _timers.add(timer);
  }

  void _threadRead(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    _reply(conn, id, {
      'thread': _threadJson(t),
      if (t.readState != null) 'readState': _copy(t.readState!),
    });
  }

  void _threadResume(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    if (holdNextResume) {
      holdNextResume = false;
      return;
    }
    if (!t.rolledOut) {
      conn.error(id, -32600, 'no rollout found for thread');
      return;
    }
    t.subscribers.add(conn);
    conn.subscribed.add(t.id);
    final spec = p['initialTurnsPage'];
    final limit = spec is Map ? spec['limit'] as int? ?? 20 : 20;
    final desc = spec is! Map || spec['sortDirection'] != 'asc';
    final all = t.turns.toList();
    final ordered = desc ? all.reversed.toList() : all;
    final data = ordered.take(limit).toList();
    final result = _settingsResult(t);
    result['thread'] = _threadJson(t);
    result['collaborationMode'] = _collab(t);
    result['initialTurnsPage'] = spec == null
        ? null
        : {
            'data': [for (final turn in data) _turnHistory(turn)],
            'nextCursor': all.length > limit ? 'turns-$limit' : null,
          };
    _reply(conn, id, result);
  }

  void _threadUnsubscribe(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final threadId = p['threadId'];
    if (threadId is String) {
      _threads[threadId]?.subscribers.remove(conn);
      conn.subscribed.remove(threadId);
    }
    _reply(conn, id, const {});
  }

  void _turnsList(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    if (endlessTurnPages) {
      final started = _secs();
      final fakeId = _nextId('turn');
      _reply(conn, id, {
        'data': [
          {
            'id': fakeId,
            'rootTurnId': fakeId,
            'items': const <Object?>[],
            'itemsView': 'full',
            'status': 'completed',
            'error': null,
            'startedAt': started,
            'completedAt': started,
            'durationMs': 1,
          },
        ],
        'nextCursor': 'turns-${_stamp()}',
        'backwardsCursor': null,
      });
      return;
    }
    final desc = p['sortDirection'] != 'asc';
    final limit = p['limit'] as int? ?? 20;
    final cursor = p['cursor'];
    final offset = cursor is String && cursor.startsWith('turns-')
        ? int.tryParse(cursor.substring(6)) ?? 0
        : 0;
    final all = t.turns.toList();
    final ordered = desc ? all.reversed.toList() : all;
    final page = ordered.skip(offset).take(limit).toList();
    final next = offset + page.length < ordered.length
        ? 'turns-${offset + page.length}'
        : null;
    _reply(conn, id, {
      'data': [for (final turn in page) _turnHistory(turn)],
      'nextCursor': next,
      'backwardsCursor': null,
    });
  }

  void _threadFork(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final source = _find(p);
    if (source == null) return _noThread(conn, id);
    final before = p['beforeTurnId'] as String?;
    final cut = before == null
        ? source.turns.length
        : source.turns.indexWhere((turn) => turn.id == before);
    final kept = cut < 0 ? source.turns.length : cut;
    final fork =
        _FakeThread(
            id: _nextId('t'),
            cwd: source.cwd,
            model: source.model,
            approvalPolicy: source.approvalPolicy,
            createdSec: _secs(),
          )
          ..modelProvider = source.modelProvider
          ..effort = source.effort
          ..mode = source.mode
          ..sandbox = source.sandbox
          ..permissionProfile = source.permissionProfile
          ..name = source.name
          ..preview = source.preview
          ..forkedFromId = source.id
          ..rolledOut = source.rolledOut;
    for (final turn in source.turns.take(kept)) {
      fork.turns.add(_cloneTurn(turn));
    }
    _threads[fork.id] = fork;
    final result = _settingsResult(fork);
    result['thread'] = _threadJson(fork);
    _reply(conn, id, result);
    _notify('thread/started', {
      'thread': _threadJson(fork, startPreview: true),
    });
  }

  _FakeTurn _cloneTurn(_FakeTurn source) =>
      _FakeTurn(id: source.id, startedSec: source.startedSec)
        ..status = source.status
        ..completedSec = source.completedSec
        ..error = source.error
        ..items.addAll([for (final item in source.items) _copy(item)]);

  void _threadDelete(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final referenced = _threads.values.any(
      (other) =>
          !other.deleted && other.id != t.id && other.forkedFromId == t.id,
    );
    if (referenced) {
      conn.error(id, -32600, 'thread has a fork that references its history');
      return;
    }
    t.deleted = true;
    t.activeTurn = null;
    t.subscribers.clear();
    _reply(conn, id, const {});
    _notify('thread/deleted', {'threadId': t.id});
  }

  void _threadArchive(
    _FakeConn conn,
    Object? id,
    Map<String, Object?> p, {
    required bool archived,
  }) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    t.archived = archived;
    _reply(conn, id, archived ? const {} : {'thread': _threadJson(t)});
    _notify(archived ? 'thread/archived' : 'thread/unarchived', {
      'threadId': t.id,
    });
  }

  void _threadName(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final name = p['name'] as String? ?? '';
    t.name = name.trim();
    t.updatedSec = _secs();
    _reply(conn, id, const {});
    _notify('thread/name/updated', {
      'threadId': t.id,
      'threadName': t.name ?? '',
    });
  }

  void _threadSettingsUpdate(
    _FakeConn conn,
    Object? id,
    Map<String, Object?> p,
  ) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    if (p['model'] case final String model) t.model = model;
    if (p['effort'] case final String effort) t.effort = effort;
    if (p['approvalPolicy'] case final Object policy) t.approvalPolicy = policy;
    if (jsonObject(p['sandboxPolicy']) case final sandbox?) {
      t.sandbox = sandbox;
      t.permissionProfile = null;
    }
    if (p['permissions'] case final String profile) {
      t.permissionProfile = {'id': profile};
      t.sandbox = const {'type': 'readOnly'};
    }
    if (p['collaborationMode'] case final Map collab) {
      if (collab['mode'] case final String mode) t.mode = mode;
      if (collab['settings'] case final Map settings) {
        if (settings['model'] case final String model) t.model = model;
        if (settings['reasoning_effort'] case final String effort) {
          t.effort = effort;
        }
      }
    }
    t.updatedSec = _secs();
    if (loseNextSettingsAnswer) {
      loseNextSettingsAnswer = false;
      conn.drop();
      return;
    }
    _reply(conn, id, const {});
    _notify('thread/settings/updated', {
      'threadId': t.id,
      'threadSettings': _threadSettings(t),
    });
  }

  void _threadReadState(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    t.readState = {'firstUnread': null, 'revision': _nextId('rev')};
    _reply(conn, id, const {});
    _notify('thread/readState/changed', {
      'threadId': t.id,
      'readState': _copy(t.readState!),
    });
  }

  // --- turns ---------------------------------------------------------------

  List<Map<String, Object?>> _content(Object? input) => [
    for (final part in input is List ? input : const [])
      if (part is Map)
        if (part['type'] == 'text' && !part.containsKey('text_elements'))
          {...part.cast<String, Object?>(), 'text_elements': const []}
        else
          part.cast<String, Object?>(),
  ];

  String _inputText(List<Map<String, Object?>> content) => content
      .where((p) => p['type'] == 'text')
      .map((p) => p['text'])
      .whereType<String>()
      .join('\n');

  void _turnStart(_FakeConn conn, Object? id, Map<String, Object?> p) {
    if (turnGate case final gate?) {
      turnGate = null;
      unawaited(gate.future.then((_) => _turnStart(conn, id, p)));
      return;
    }
    _turnStartsReceived++;
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    // A client writing to the thread follows it.
    t.subscribers.add(conn);
    conn.subscribed.add(t.id);
    final content = _content(p['input']);
    final text = _inputText(content);
    final clientId = p['clientUserMessageId'] as String?;

    final lost = _loseTurnStart;
    if (lost != null) {
      _loseTurnStart = null;
      if (lost) {
        final turn = _newTurn(
          t,
          text,
          preview: text,
          refuseInterrupt: clientId == null,
        );
        _storeUserItem(t, turn, clientId, content);
        _announceTurn(t, turn);
        _runScript(t, turn, text);
      }
      conn.drop();
      return;
    }

    if (t.activeTurn case final active?) {
      // A message sent while a turn runs joins it without starting another.
      final item = _storeUserItem(t, active, clientId, content);
      _reply(conn, id, {'turn': _turnStarted(active)});
      _emitItemStart(t, active, {...item, 'completedAtMs': null});
      _emitItemDone(t, active, item);
      return;
    }

    final turn = _newTurn(
      t,
      text,
      preview: text,
      refuseInterrupt: clientId == null,
    );
    final item = _storeUserItem(t, turn, clientId, content);
    _replyLater(conn, id, {'turn': _turnStartResult(turn)}, () {
      _announceTurn(t, turn);
      _emitItemStart(t, turn, {...item, 'completedAtMs': null});
      _emitItemDone(t, turn, item);
      _runScript(t, turn, text);
    });
  }

  _FakeTurn _newTurn(
    _FakeThread t,
    String text, {
    String? preview,
    bool refuseInterrupt = true,
  }) {
    final turn = _FakeTurn(id: _nextId('turn'), startedSec: _secs())
      ..refusals = refuseInterrupt ? 1 : 0;
    t.turns.add(turn);
    t.activeTurn = turn;
    t.rolledOut = true;
    if (preview != null) t.preview ??= preview;
    return turn;
  }

  Map<String, Object?> _storeUserItem(
    _FakeThread t,
    _FakeTurn turn,
    String? clientId,
    List<Map<String, Object?>> content,
  ) {
    final ms = _stamp();
    final item = <String, Object?>{
      'type': 'userMessage',
      'id': _nextId('user'),
      'clientId': clientId,
      'content': content,
      'startedAtMs': ms,
      'completedAtMs': ms,
    };
    turn.items.add(item);
    return item;
  }

  void _announceTurn(_FakeThread t, _FakeTurn turn) {
    _notify('thread/status/changed', {'threadId': t.id, 'status': _status(t)});
    _notify(
      'turn/started',
      {'threadId': t.id, 'turn': _turnStarted(turn)},
      thread: t,
      subscribedOnly: true,
    );
  }

  Map<String, Object?> _addItem(_FakeTurn turn, Map<String, Object?> item) {
    turn.items.add(item);
    return item;
  }

  void _replaceItem(_FakeTurn turn, String id, Map<String, Object?> item) {
    final index = turn.items.indexWhere((one) => one['id'] == id);
    if (index < 0) {
      turn.items.add(item);
    } else {
      turn.items[index] = item;
    }
  }

  void _emitItemStart(_FakeThread t, _FakeTurn turn, Json item) => _notify(
    'item/started',
    {
      'item': item,
      'threadId': t.id,
      'turnId': turn.id,
      'startedAtMs': item['startedAtMs'],
    },
    thread: t,
    subscribedOnly: true,
  );

  void _emitItemDone(_FakeThread t, _FakeTurn turn, Json item) => _notify(
    'item/completed',
    {
      'item': item,
      'threadId': t.id,
      'turnId': turn.id,
      if (item['type'] != 'commandExecution') 'contentTokenCount': null,
      'completedAtMs': item['completedAtMs'],
    },
    thread: t,
    subscribedOnly: true,
  );

  void _emitDelta(_FakeThread t, _FakeTurn turn, String itemId, String delta) =>
      _notify(
        'item/agentMessage/delta',
        {'threadId': t.id, 'turnId': turn.id, 'itemId': itemId, 'delta': delta},
        thread: t,
        subscribedOnly: true,
      );

  void _runScript(_FakeThread t, _FakeTurn turn, String text) {
    if (!turn.active) return;
    final name = RegExp(r'SCRIPT:(\w+)').firstMatch(text)?.group(1) ?? 'slow';
    switch (name) {
      case 'text':
        _scriptText(t, turn);
      case 'slow':
        _scriptSlow(t, turn);
      case 'ask':
        _scriptAsk(t, turn);
      case 'raw':
        _scriptRaw(t, turn, text);
      case 'bg':
        _scriptBg(this, t, turn);
      case 'permissions':
        _scriptPermissions(this, t, turn);
      default:
        _scriptSlow(t, turn);
    }
  }

  void _scriptText(_FakeThread t, _FakeTurn turn) {
    final now = _stamp();
    final rsId = _nextId('rs');
    final rsStart = <String, Object?>{
      'type': 'reasoning',
      'id': rsId,
      'summary': const <Object?>[],
      'content': const <Object?>[],
      'startedAtMs': now,
      'completedAtMs': null,
    };
    _emitItemStart(t, turn, rsStart);
    _notify(
      'item/reasoning/summaryPartAdded',
      {'threadId': t.id, 'turnId': turn.id, 'itemId': rsId, 'summaryIndex': 0},
      thread: t,
      subscribedOnly: true,
    );
    for (final delta in ['Multiplying ', '17 ', 'by ', '23.']) {
      _notify(
        'item/reasoning/summaryTextDelta',
        {
          'threadId': t.id,
          'turnId': turn.id,
          'itemId': rsId,
          'delta': delta,
          'summaryIndex': 0,
        },
        thread: t,
        subscribedOnly: true,
      );
    }
    final rsDone = <String, Object?>{
      ...rsStart,
      'summary': ['Multiplying 17 by 23.'],
      'completedAtMs': _stamp(),
    };
    _addItem(turn, rsDone);
    _emitItemDone(t, turn, rsDone);
    _addAgentMessage(t, turn, '17*23 is **391**. Done.', const [
      '17*23 ',
      'is ',
      '**391**. ',
      'Done.',
    ]);
    _emitTokenUsage(t, turn);
    _finishTurn(t, turn, 'completed');
  }

  void _scriptSlow(_FakeThread t, _FakeTurn turn) {
    final now = _stamp();
    final id = _nextId('msg');
    final item = <String, Object?>{
      'type': 'agentMessage',
      'id': id,
      'text': '',
      'startedAtMs': now,
      'completedAtMs': null,
    };
    _addItem(turn, item);
    _emitItemStart(t, turn, item);
    item['text'] = 'word0 ';
    _emitDelta(t, turn, id, 'word0 ');
  }

  void _scriptAsk(_FakeThread t, _FakeTurn turn) {
    t.waitingFlag = 'waitingOnUserInput';
    _notify('thread/status/changed', {'threadId': t.id, 'status': _status(t)});
    final requestId = _serverRequestId++;
    final itemId = _nextId('call');
    _pending[requestId] = (
      threadId: t.id,
      turnId: turn.id,
      run: (_) {
        t.waitingFlag = null;
        _resolveRequest(t.id, requestId);
        if (!turn.active) return;
        _notify('thread/status/changed', {
          'threadId': t.id,
          'status': _status(t),
        });
        _addAgentMessage(t, turn, 'thanks', const ['thanks']);
        _emitTokenUsage(t, turn);
        _finishTurn(t, turn, 'completed');
      },
    );
    _sendRequest(t, requestId, 'item/tool/requestUserInput', {
      'threadId': t.id,
      'turnId': turn.id,
      'itemId': itemId,
      'questions': [
        {
          'id': 'q1',
          'header': 'Color',
          'question': 'Which color?',
          'isOther': true,
          'isSecret': false,
          'options': [
            {'label': 'Red (Recommended)', 'description': 'warm'},
            {'label': 'Blue', 'description': 'cool'},
          ],
        },
      ],
      'isBlocking': true,
      'autoResolutionMs': null,
    });
  }

  String _rawCommand(String text) {
    final at = text.indexOf('SCRIPT:raw');
    if (at < 0) return text;
    final rest = text.substring(at + 'SCRIPT:raw'.length).trim();
    try {
      final found = _findCommand(jsonDecode(rest));
      if (found != null) return found;
    } on FormatException {
      // Below.
    }
    final match = RegExp(r'cmd\\?":\s*\\?"([^"\\]*)').firstMatch(rest);
    return match?.group(1) ?? '';
  }

  String? _findCommand(Object? value) {
    if (value is String) {
      if (!value.contains('tools.exec_command')) return null;
      final match = RegExp(
        r'"cmd"\s*:\s*"((?:[^"\\]|\\.)*)"',
      ).firstMatch(value);
      if (match == null) return null;
      try {
        return jsonDecode('"${match.group(1)}"') as String;
      } on FormatException {
        return match.group(1);
      }
    }
    if (value is List) {
      for (final one in value) {
        final found = _findCommand(one);
        if (found != null) return found;
      }
    }
    return null;
  }

  void _scriptRaw(_FakeThread t, _FakeTurn turn, String text) {
    final command = _rawCommand(text);
    final now = _stamp();
    final itemId = _nextId('exec');
    final commandLine =
        "/usr/bin/bash -lc '${command.replaceAll("'", "'\\''")}'";
    final item = <String, Object?>{
      'type': 'commandExecution',
      'id': itemId,
      'pluginId': null,
      'scriptPath': null,
      'command': commandLine,
      'cwd': t.cwd,
      'processId': null,
      'source': 'agent',
      'status': 'inProgress',
      'commandActions': [
        {'type': 'unknown', 'command': command},
      ],
      'aggregatedOutput': null,
      'exitCode': null,
      'durationMs': null,
      'startedAtMs': now,
      'completedAtMs': null,
    };
    _addItem(turn, item);
    t.waitingFlag = 'waitingOnApproval';
    _notify('thread/status/changed', {'threadId': t.id, 'status': _status(t)});
    _emitItemStart(t, turn, item);
    final requestId = _serverRequestId++;
    final words = command.split(' ').where((word) => word.isNotEmpty).toList();
    _pending[requestId] = (
      threadId: t.id,
      turnId: turn.id,
      run: (result) {
        t.waitingFlag = null;
        _resolveRequest(t.id, requestId);
        if (!turn.active) return;
        _notify('thread/status/changed', {
          'threadId': t.id,
          'status': _status(t),
        });
        final done = _stamp();
        final decision = result['decision'];
        if (decision == 'cancel') {
          final declined = <String, Object?>{
            ...item,
            'status': 'declined',
            'completedAtMs': done,
          };
          _replaceItem(turn, itemId, declined);
          _emitItemDone(t, turn, declined);
          _finishTurn(t, turn, 'interrupted');
          return;
        }
        final allowed =
            decision == 'accept' ||
            decision == 'acceptForSession' ||
            (decision is Map &&
                decision.keys.first == 'acceptWithExecpolicyAmendment');
        if (allowed) {
          final output = command.startsWith('echo ')
              ? '${command.substring(5)}\n'
              : '';
          final completed = <String, Object?>{
            ...item,
            'status': 'completed',
            'source': 'unifiedExecStartup',
            'processId': '1000',
            'aggregatedOutput': output,
            'exitCode': 0,
            'durationMs': 1,
            'completedAtMs': done,
          };
          _replaceItem(turn, itemId, completed);
          _emitItemDone(t, turn, completed);
          _addAgentMessage(t, turn, 'end', const ['end']);
          _emitTokenUsage(t, turn);
          _finishTurn(t, turn, 'completed');
        } else {
          final declined = <String, Object?>{
            ...item,
            'status': 'declined',
            'completedAtMs': done,
          };
          _replaceItem(turn, itemId, declined);
          _emitItemDone(t, turn, declined);
          _addAgentMessage(t, turn, 'end', const ['end']);
          _emitTokenUsage(t, turn);
          _finishTurn(t, turn, 'completed');
        }
      },
    );
    _sendRequest(t, requestId, 'item/commandExecution/requestApproval', {
      'kind': 'command',
      'threadId': t.id,
      'turnId': turn.id,
      'itemId': itemId,
      'startedAtMs': now,
      'environmentId': 'local',
      'reason': 'recording',
      'command': commandLine,
      'cwd': t.cwd,
      'commandActions': [
        {'type': 'unknown', 'command': command},
      ],
      'proposedExecpolicyAmendment': words,
      'availableDecisions': [
        'accept',
        {
          'acceptWithExecpolicyAmendment': {'execpolicy_amendment': words},
        },
        'cancel',
      ],
    });
  }

  void _addAgentMessage(
    _FakeThread t,
    _FakeTurn turn,
    String full,
    List<String> deltas,
  ) {
    final now = _stamp();
    final id = _nextId('msg');
    final start = <String, Object?>{
      'type': 'agentMessage',
      'id': id,
      'text': '',
      'startedAtMs': now,
      'completedAtMs': null,
    };
    _emitItemStart(t, turn, start);
    for (final delta in deltas) {
      _emitDelta(t, turn, id, delta);
    }
    final done = <String, Object?>{
      ...start,
      'text': full,
      'completedAtMs': _stamp(),
    };
    _addItem(turn, done);
    _emitItemDone(t, turn, done);
  }

  var _tokenTotal = 0;

  void _emitTokenUsage(_FakeThread t, _FakeTurn turn) {
    _tokenTotal += 1050;
    _notify(
      'thread/tokenUsage/updated',
      {
        'threadId': t.id,
        'turnId': turn.id,
        'tokenUsage': {
          'total': {
            'totalTokens': _tokenTotal,
            'inputTokens': _tokenTotal ~/ 1050 * 1000,
            'cachedInputTokens': _tokenTotal ~/ 1050 * 400,
            'cacheWriteInputTokens': 0,
            'outputTokens': _tokenTotal ~/ 1050 * 50,
            'reasoningOutputTokens': _tokenTotal ~/ 1050 * 10,
          },
          'last': {
            'totalTokens': 1050,
            'inputTokens': 1000,
            'cachedInputTokens': 400,
            'cacheWriteInputTokens': 0,
            'outputTokens': 50,
            'reasoningOutputTokens': 10,
          },
          'modelContextWindow': 258400,
        },
      },
      thread: t,
      subscribedOnly: true,
    );
  }

  void _finishTurn(_FakeThread t, _FakeTurn turn, String status) {
    if (!turn.active) return;
    if (status == 'interrupted') {
      turn.items.removeWhere((item) => item['completedAtMs'] == null);
    }
    turn.status = status;
    turn.completedSec = _secs();
    t.activeTurn = null;
    t.waitingFlag = null;
    if (status == 'completed') {
      final previous = t.readState?['firstUnread'];
      t.readState = {
        'firstUnread': previous ?? {'type': 'turn', 'turnId': turn.id},
        'revision': _nextId('rev'),
      };
      _notify('thread/readState/changed', {
        'threadId': t.id,
        'readState': _copy(t.readState!),
      });
    }
    _notify('thread/status/changed', {
      'threadId': t.id,
      'status': {'type': 'idle'},
    });
    _notify(
      'turn/completed',
      {'threadId': t.id, 'turn': _turnCompleted(turn)},
      thread: t,
      subscribedOnly: true,
    );
  }

  void _turnSteer(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final expected = p['expectedTurnId'];
    final active = t.activeTurn;
    if (active == null || active.id != expected) {
      conn.error(
        id,
        -32600,
        'expected active turn id `$expected` but found `${active?.id}`',
      );
      return;
    }
    final content = _content(p['input']);
    final item = _storeUserItem(
      t,
      active,
      p['clientUserMessageId'] as String?,
      content,
    );
    active.steeredIds.add(item['id']! as String);
    if (_loseTurnSteer) {
      _loseTurnSteer = false;
      conn.drop();
      return;
    }
    _reply(conn, id, {'turnId': active.id});
    _emitItemStart(t, active, {...item, 'completedAtMs': null});
    _emitItemDone(t, active, item);
  }

  void _turnInterrupt(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final active = t.activeTurn;
    if (active == null || active.id != p['turnId']) {
      conn.error(id, -32600, 'no active turn to interrupt');
      return;
    }
    if (active.refusals > 0) {
      active.refusals--;
      conn.error(id, -32600, 'no active turn to interrupt');
      return;
    }
    _reply(conn, id, const {});
    _finishTurn(t, active, 'interrupted');
  }
}
