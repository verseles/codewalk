part of 'fake_codex.dart';

void _scriptBg(FakeCodex codex, _FakeThread t, _FakeTurn turn) {
  if (!turn.active) return;
  const command = 'sleep 20; echo bgdone';
  final processId = codex._nextId('p');
  final itemId = codex._nextId('exec');
  final now = codex._stamp();
  final item = <String, Object?>{
    'type': 'commandExecution',
    'id': itemId,
    'pluginId': null,
    'scriptPath': null,
    'command': "/usr/bin/bash -lc '$command'",
    'cwd': t.cwd,
    'processId': processId,
    'source': 'unifiedExecStartup',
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
  codex._addItem(turn, item);
  t.background.add({
    'itemId': itemId,
    'processId': processId,
    'command': command,
    'cwd': t.cwd,
  });
  codex._emitItemStart(t, turn, item);
  codex._emitTokenUsage(t, turn);
  codex._addAgentMessage(t, turn, 'left it running', const [
    'left ',
    'it ',
    'running',
  ]);
  codex._finishTurn(t, turn, 'completed');
}

Map<String, Object?> _backgroundJson(Map<String, Object?> entry) => {
  'itemId': entry['itemId'],
  'processId': entry['processId'],
  'command': entry['command'],
  'cwd': entry['cwd'],
  'osPid': null,
  'cpuPercent': null,
  'rssKb': null,
};

void _backgroundList(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final t = codex._find(p);
  if (t == null) {
    codex._noThread(conn, id);
    return;
  }
  codex._reply(conn, id, {
    'data': [for (final entry in t.background) _backgroundJson(entry)],
    'nextCursor': null,
  });
}

void _terminateBackground(
  FakeCodex codex,
  _FakeThread t,
  Map<String, Object?> entry,
) {
  final itemId = entry['itemId'] as String?;
  if (itemId == null) return;
  for (final turn in t.turns) {
    final index = turn.items.indexWhere((item) => item['id'] == itemId);
    if (index < 0) continue;
    final item = turn.items[index];
    final done = codex._stamp();
    final completed = <String, Object?>{
      ...item,
      'status': 'failed',
      'exitCode': -1,
      'aggregatedOutput': null,
      'completedAtMs': done,
      'durationMs': done - ((item['startedAtMs'] as int?) ?? done),
    };
    codex._replaceItem(turn, itemId, completed);
    codex._emitItemDone(t, turn, completed);
    return;
  }
}

void _backgroundTerminate(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final t = codex._find(p);
  if (t == null) {
    codex._noThread(conn, id);
    return;
  }
  final processId = p['processId'];
  final index = t.background.indexWhere(
    (entry) => entry['processId'] == processId,
  );
  if (index < 0) {
    codex._reply(conn, id, {'terminated': false});
    return;
  }
  final entry = t.background.removeAt(index);
  codex._reply(conn, id, {'terminated': true});
  _terminateBackground(codex, t, entry);
}

void _backgroundClean(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final t = codex._find(p);
  if (t == null) {
    codex._noThread(conn, id);
    return;
  }
  final entries = [...t.background];
  t.background.clear();
  codex._reply(conn, id, const {});
  for (final entry in entries) {
    _terminateBackground(codex, t, entry);
  }
}

String _runUserCommand(FakeCodex codex, _FakeThread t, String command) {
  final trimmed = command.trim();
  if (trimmed.startsWith('cat ')) {
    final path = trimmed.substring(4).trim();
    final full = path.startsWith('/') ? path : '${t.cwd}/$path';
    return _fsText(codex, full);
  }
  if (trimmed.startsWith('echo ')) {
    return '${_processEcho(trimmed.substring(5))}\n';
  }
  return '';
}

void _threadShellCommand(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final t = codex._find(p);
  if (t == null) {
    codex._noThread(conn, id);
    return;
  }
  final command = p['command'] as String? ?? '';
  codex._reply(conn, id, const {});
  final turn = codex._newTurn(t, '');
  codex._announceTurn(t, turn);
  final itemId = codex._nextId('shell');
  final started = codex._stamp();
  final commandLine = "/usr/bin/bash -lc '${command.replaceAll("'", "'\\''")}'";
  final item = <String, Object?>{
    'type': 'commandExecution',
    'id': itemId,
    'pluginId': null,
    'scriptPath': null,
    'command': commandLine,
    'cwd': t.cwd,
    'processId': null,
    'source': 'userShell',
    'status': 'inProgress',
    'commandActions': [
      {'type': 'unknown', 'command': command},
    ],
    'aggregatedOutput': null,
    'exitCode': null,
    'durationMs': null,
    'startedAtMs': started,
    'completedAtMs': null,
  };
  codex._emitItemStart(t, turn, item);
  final output = _runUserCommand(codex, t, command);
  final done = codex._stamp();
  final completed = <String, Object?>{
    ...item,
    'status': 'completed',
    'aggregatedOutput': output,
    'exitCode': 0,
    'durationMs': done - started,
    'completedAtMs': done,
  };
  codex._addItem(turn, completed);
  codex._emitItemDone(t, turn, completed);
  codex._finishTurn(t, turn, 'completed');
}

void _threadRevert(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final t = codex._find(p);
  if (t == null) {
    codex._noThread(conn, id);
    return;
  }
  final before = p['beforeTurnId'];
  final index = t.turns.indexWhere((turn) => turn.id == before);
  if (index < 0) {
    conn.error(id, -32600, 'turn not found');
    return;
  }
  t.turns.removeRange(index, t.turns.length);
  if (t.activeTurn != null && !t.turns.contains(t.activeTurn)) {
    t.activeTurn = null;
    t.waitingFlag = null;
  }
  final result = <String, Object?>{
    'thread': codex._threadJson(t),
    'turnsBackwardsCursor': null,
    'itemsBackwardsCursor': null,
  };
  void notice() {
    codex._notify('thread/status/changed', {
      'threadId': t.id,
      'status': codex._status(t),
    });
    codex._notify('thread/reverted', {'threadId': t.id});
  }

  if (codex.revertNoticeFirst) notice();
  codex._reply(conn, id, result);
  if (!codex.revertNoticeFirst) notice();
}

void _threadCompactStart(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final t = codex._find(p);
  if (t == null) {
    codex._noThread(conn, id);
    return;
  }
  codex._reply(conn, id, const {});
  final turn = codex._newTurn(t, '');
  codex._announceTurn(t, turn);
  final itemId = codex._nextId('compact');
  final started = codex._stamp();
  final opening = <String, Object?>{
    'type': 'contextCompaction',
    'id': itemId,
    'startedAtMs': started,
    'completedAtMs': null,
  };
  codex._addItem(turn, opening);
  codex._emitItemStart(t, turn, opening);
  late final Timer timer;
  timer = Timer(const Duration(milliseconds: 20), () {
    codex._timers.remove(timer);
    if (!turn.active) return;
    codex._emitTokenUsage(t, turn);
    final completed = <String, Object?>{
      ...opening,
      'completedAtMs': codex._stamp(),
    };
    codex._replaceItem(turn, itemId, completed);
    codex._emitItemDone(t, turn, completed);
    codex._finishTurn(t, turn, 'completed');
  });
  codex._timers.add(timer);
}

void _skillsList(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final cwds = switch (p['cwds']) {
    final List<Object?> list when list.isNotEmpty =>
      list.whereType<String>().toList(),
    _ => <String>[codex.project],
  };
  codex._reply(conn, id, {
    'data': [
      for (final cwd in cwds)
        {
          'cwd': cwd,
          'skills': [
            {
              'name': 'demo-skill',
              'description': 'Demonstrates the skills list',
              'shortDescription': 'Demo skill',
              'interface': null,
              'path': '/fake/home/skills/demo/SKILL.md',
              'scope': 'user',
              'enabled': true,
              'pluginId': null,
              'dependencies': null,
            },
            {
              'name': 'plain-skill',
              'description': 'Only a long description',
              'interface': null,
              'path': '/fake/home/skills/plain/SKILL.md',
              'scope': 'user',
              'enabled': true,
              'pluginId': null,
              'dependencies': null,
            },
          ],
          'errors': const <Object?>[],
        },
    ],
  });
}

void _accountRead(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  codex._reply(conn, id, {
    'account': codex.signedIn
        ? {
            'type': 'chatgpt',
            'email': 'me@example.com',
            'planType': 'pro',
            'workspaceName': null,
          }
        : null,
    'userId': codex.signedIn ? 'user-fake' : null,
    'requiresOpenaiAuth': false,
    'workspaceRouting': null,
  });
}

void _accountRateLimitsRead(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  if (!codex.signedIn) {
    conn.error(
      id,
      -32600,
      'codex account authentication required to read rate limits',
    );
    return;
  }
  final limits = <String, Object?>{
    'limitId': 'codex',
    'limitName': null,
    'normalModelSlug': null,
    'primary': {
      'usedPercent': 42,
      'windowDurationMins': 300,
      'resetsAt': 1900000000,
    },
    'secondary': {
      'usedPercent': 7.5,
      'windowDurationMins': 10080,
      'resetsAt': 1900500000,
    },
    'credits': null,
    'individualLimit': null,
    'spendControlReached': false,
    'planType': 'pro',
    'rateLimitReachedType': null,
  };
  codex._reply(conn, id, {
    'ordinaryUsageAllowed': true,
    'rateLimits': limits,
    'rateLimitsByLimitId': null,
    'rateLimitResetCredits': null,
    'accountId': 'account-fake',
    'rateLimitUpsell': null,
  });
}
