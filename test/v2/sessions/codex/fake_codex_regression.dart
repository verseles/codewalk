part of 'fake_codex.dart';

void _seedTurns(
  FakeCodex codex,
  String threadId,
  int count, {
  String prefix = 'message',
}) {
  final t = codex._threads[threadId];
  if (t == null) return;
  t.rolledOut = true;
  for (var index = 0; index < count; index++) {
    final started = codex._stamp();
    final secs = started ~/ 1000;
    final turn = _FakeTurn(id: codex._nextId('turn'), startedSec: secs)
      ..status = 'completed'
      ..completedSec = secs;
    final text = '$prefix $index';
    final ms = codex._stamp();
    turn.items.add({
      'type': 'userMessage',
      'id': codex._nextId('user'),
      'clientId': null,
      'content': [
        {'type': 'text', 'text': text, 'text_elements': const []},
      ],
      'startedAtMs': ms,
      'completedAtMs': ms,
    });
    t.turns.add(turn);
    t.preview = text;
  }
}

String _seedThread(FakeCodex codex, String cwd, String? name) {
  final thread = _FakeThread(
    id: codex._nextId('t'),
    cwd: cwd,
    model: 'gpt-6-luna',
    approvalPolicy: 'on-request',
    createdSec: codex._secs(),
  )..name = name;
  codex._threads[thread.id] = thread;
  return thread.id;
}

void _scriptPermissions(FakeCodex codex, _FakeThread t, _FakeTurn turn) {
  if (!turn.active) return;
  const command = 'echo outside';
  final now = codex._stamp();
  final itemId = codex._nextId('exec');
  final item = <String, Object?>{
    'type': 'commandExecution',
    'id': itemId,
    'pluginId': null,
    'scriptPath': null,
    'command': "/usr/bin/bash -lc '$command'",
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
  codex._addItem(turn, item);
  t.waitingFlag = 'waitingOnApproval';
  codex._notify('thread/status/changed', {
    'threadId': t.id,
    'status': codex._status(t),
  });
  codex._emitItemStart(t, turn, item);
  final requestId = codex._serverRequestId++;
  codex._pending[requestId] = (
    threadId: t.id,
    turnId: turn.id,
    run: (result) {
      t.waitingFlag = null;
      codex._resolveRequest(t.id, requestId);
      if (!turn.active) return;
      codex._notify('thread/status/changed', {
        'threadId': t.id,
        'status': codex._status(t),
      });
      final done = codex._stamp();
      final decision = result['decision'];
      final cancelled = decision == 'cancel';
      final completed = <String, Object?>{
        ...item,
        'status': cancelled ? 'declined' : 'completed',
        'aggregatedOutput': cancelled ? null : 'outside\n',
        'exitCode': cancelled ? null : 0,
        'completedAtMs': done,
      };
      codex._replaceItem(turn, itemId, completed);
      codex._emitItemDone(t, turn, completed);
      if (cancelled) {
        codex._finishTurn(t, turn, 'interrupted');
        return;
      }
      codex._addAgentMessage(t, turn, 'end', const ['end']);
      codex._emitTokenUsage(t, turn);
      codex._finishTurn(t, turn, 'completed');
    },
  );
  codex._sendRequest(t, requestId, 'item/commandExecution/requestApproval', {
    'kind': 'command',
    'threadId': t.id,
    'turnId': turn.id,
    'itemId': itemId,
    'startedAtMs': now,
    'environmentId': 'local',
    'reason': 'needs wider access',
    'command': "/usr/bin/bash -lc '$command'",
    'cwd': t.cwd,
    'commandActions': [
      {'type': 'unknown', 'command': command},
    ],
    'proposedExecpolicyAmendment': ['echo', 'outside'],
    'availableDecisions': ['accept', 'decline', 'cancel'],
    'additionalPermissions': {
      'fileSystem': {
        'write': ['/outside.txt'],
        'read': ['/etc/hosts'],
      },
      'network': {'enabled': true},
    },
  });
}
