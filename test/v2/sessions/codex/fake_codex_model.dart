part of 'fake_codex.dart';

base mixin _FakeModeOptions {
  /// Has no collaboration modes at all, and tells none.
  bool noModes = false;

  /// Answers a change of the settings without telling it to anybody.
  bool quietSettings = false;

  /// What `collaborationMode/list` answers as its data, whatever it is.
  (Object?,)? modeRows;

  /// The model a new thread says it has, whatever was asked for.
  String? startsWithModel;
}

extension _FakeQueueGoals on FakeCodex {
  // --- queue ---------------------------------------------------------------

  void _queueAdd(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final entry = <String, Object?>{
      'id': _nextId('q'),
      'clientUserMessageId': p['clientUserMessageId'],
      'input': _content(p['input']),
      'responsesapiClientMetadata': null,
    };
    t.queue.add(entry);
    _reply(conn, id, {'queuedSubmission': _copy(entry)});
    _notify('thread/queue/changed', {'threadId': t.id});
  }

  void _queueList(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    _reply(conn, id, {
      'data': [for (final entry in t.queue) _copy(entry)],
      'nextCursor': null,
    });
  }

  void _queueDelete(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final wanted = p['queuedSubmissionId'];
    final before = t.queue.length;
    t.queue.removeWhere((entry) => entry['id'] == wanted);
    final deleted = t.queue.length != before;
    _reply(conn, id, {'deleted': deleted});
    if (deleted) _notify('thread/queue/changed', {'threadId': t.id});
  }

  void _goOn(_FakeThread t) {
    if (t.queue.isEmpty) {
      if (t.goal case {
        'status': 'active',
        'objective': final String objective,
      }) {
        final turn = _newTurn(t, objective, refuseInterrupt: false);
        _announceTurn(t, turn);
        _runScript(t, turn, objective);
      }
      return;
    }
    final next = t.queue.removeAt(0);
    _notify('thread/queue/changed', {'threadId': t.id});
    final content = _content(next['input']);
    final turn = _newTurn(t, '', refuseInterrupt: false);
    _storeUserItem(t, turn, next['clientUserMessageId'] as String?, content);
    _announceTurn(t, turn);
    _runScript(t, turn, _inputText(content));
  }

  // --- goals and side questions --------------------------------------------

  void _goalGet(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    _reply(conn, id, {'goal': t.goal == null ? null : _copy(t.goal!)});
  }

  void _goalSet(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    final now = _secs();
    final old = t.goal;
    final goal = <String, Object?>{
      'threadId': t.id,
      'objective': p['objective'] ?? old?['objective'] ?? '',
      'status': p['status'] ?? old?['status'] ?? 'active',
      'tokenBudget': null,
      'tokensUsed': 0,
      'timeUsedSeconds': 0,
      'createdAt': old?['createdAt'] ?? now,
      'updatedAt': now,
    };
    t.goal = goal;
    _reply(conn, id, {'goal': _copy(goal)});
    _notify(
      'thread/goal/updated',
      {'threadId': t.id, 'turnId': t.activeTurn?.id, 'goal': _copy(goal)},
      thread: t,
      subscribedOnly: true,
    );
    if (goal['status'] == 'active' && t.activeTurn == null) {
      final objective = goal['objective'] as String? ?? '';
      final turn = _newTurn(
        t,
        objective,
        preview: objective,
        refuseInterrupt: false,
      );
      _announceTurn(t, turn);
      _runScript(t, turn, objective);
    }
  }

  void _goalClear(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    t.goal = null;
    _reply(conn, id, {'cleared': true});
    _notify('thread/goal/cleared', {'threadId': t.id});
  }

  void _threadSample(_FakeConn conn, Object? id, Map<String, Object?> p) {
    final t = _find(p);
    if (t == null) {
      _noThread(conn, id);
      return;
    }
    _reply(conn, id, {
      'sourceTurnId': p['expectedTurnId'],
      'responseId': _nextId('resp'),
      'text': sampled,
      'inputTokens': 1000,
      'cachedInputTokens': 400,
      'outputTokens': 50,
    });
  }
}

final class _FakeConn {
  _FakeConn(this._codex) {
    server.answer = (_) => null;
    server.onFrame = _onFrame;
  }

  final FakeCodex _codex;
  final FakeAppServer server = FakeAppServer();
  final subscribed = <String>{};
  bool closed = false;

  void _onFrame(Map<String, Object?> frame) {
    if (closed) return;
    final method = frame['method'];
    final id = frame['id'];
    if (method is! String) {
      if (id != null) _codex._onReply(id, frame);
      return;
    }
    if (id == null) return;
    final params = switch (frame['params']) {
      final Map<String, Object?> params => params,
      _ => const <String, Object?>{},
    };
    _codex._handle(this, id, method, params);
  }

  void say(Map<String, Object?> frame) {
    if (closed) return;
    server.say(frame);
  }

  void reply(Object? id, Map<String, Object?> result) =>
      say({'id': id, 'result': result});

  void error(Object? id, int code, String message) => say({
    'id': id,
    'error': {'code': code, 'message': message},
  });

  void drop() {
    if (closed) return;
    closed = true;
    _codex._removeConn(this);
    unawaited(server.close());
  }

  Future<void> shut() async {
    if (closed) return;
    closed = true;
    _codex._removeConn(this);
    await server.close();
  }
}

const _fakeWorkspaceWrite = {
  'type': 'workspaceWrite',
  'writableRoots': <Object?>[],
  'networkAccess': false,
  'excludeTmpdirEnvVar': false,
  'excludeSlashTmp': false,
};

final class _FakeThread {
  _FakeThread({
    required this.id,
    required this.cwd,
    required this.model,
    required this.approvalPolicy,
    required this.createdSec,
  }) : updatedSec = createdSec;

  final String id;
  final String cwd;
  Object approvalPolicy;
  Json sandbox = _fakeWorkspaceWrite;
  Json? permissionProfile;
  final int createdSec;
  int updatedSec;
  String model;
  String modelProvider = 'openai';
  String effort = 'low';
  String mode = 'default';
  String? name;
  String? preview;
  String? forkedFromId;
  String? parentThreadId;

  Object get source => parentThreadId == null
      ? 'vscode'
      : {
          'subAgent': {
            'thread_spawn': {'parent_thread_id': parentThreadId, 'depth': 1},
          },
        };

  /// Whether `thread/list` returns it for the request [p]. As the real one, it
  /// leaves out a thread without a preview.
  bool listed(Map<String, Object?> p) {
    final cwd = p['cwd'];
    final kinds = p['sourceKinds'];
    final parent = p['parentThreadId'];
    final included = p['includedThreadIds'];
    final term = (p['searchTerm'] as String?)?.toLowerCase();
    return !deleted &&
        archived == (p['archived'] == true) &&
        (preview ?? '').isNotEmpty &&
        (cwd is! String || this.cwd == cwd) &&
        (cwd is! List || cwd.contains(this.cwd)) &&
        (kinds is! List ||
            kinds.contains(parentThreadId == null ? 'vscode' : 'subAgent')) &&
        (parent is! String || parentThreadId == parent) &&
        (included is! List || included.contains(id)) &&
        (term == null ||
            (name ?? '').toLowerCase().contains(term) ||
            preview!.toLowerCase().contains(term));
  }

  /// A list not asked for the children of [parent] tells it in [source] only.
  Map<String, Object?> indexed(Object? parent) => {
    if (parent == null) 'parentThreadId': null,
  };
  bool archived = false;
  bool deleted = false;
  bool rolledOut = false;
  String? waitingFlag;
  final List<_FakeTurn> turns = [];
  _FakeTurn? activeTurn;
  Map<String, Object?>? goal;
  final List<Map<String, Object?>> queue = [];
  final List<Map<String, Object?>> background = [];
  Map<String, Object?>? readState;
  final Set<_FakeConn> subscribers = {};
}

final class _FakeTurn {
  _FakeTurn({required this.id, required this.startedSec});
  final String id;
  final int startedSec;
  int? completedSec;
  String status = 'inProgress';
  String? error;
  int refusals = 0;
  final List<Map<String, Object?>> items = [];
  final steeredIds = <String>{};
  bool get active => status == 'inProgress';
}
