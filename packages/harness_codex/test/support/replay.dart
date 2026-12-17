import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import 'recordings.dart';

const harnessRef = HarnessRef(HostId('desk'), HarnessInstanceId('desk'));

/// One client's view of the first thread it started or resumed in a recorded
/// scenario, built from nothing but the recorded frames.
final class Replay {
  Replay(String scenario, {this.client = 'a'}) {
    for (final line in recording(scenario)) {
      if (line.client == client) _frame(line.sent, line.frame);
    }
  }

  final String client;
  final _calls = <Object?, String>{};
  final answers = <String, List<Map<String, Object?>>>{};
  final requests = <CodexInteraction>[];
  final states = <SessionState>[];
  late CodexEvents events;
  SessionState? _state;
  int _seq = 0;

  SessionState get state => _state!;

  StreamPosition next() =>
      StreamPosition(id: 's', epoch: 'e', seq: BigInt.from(++_seq));

  void _frame(bool sent, Map<String, Object?> frame) {
    final method = frame['method'];
    if (sent) {
      if (method is String) _calls[frame['id']] = method;
      return;
    }
    if (method is! String) {
      final call = _calls[frame['id']];
      final result = frame['result'];
      if (call == null || result is! Map<String, Object?>) return;
      answers.putIfAbsent(call, () => []).add(result);
      if (_state == null &&
          (call == 'thread/start' || call == 'thread/resume')) {
        final id = (result['thread']! as Map)['id']! as String;
        final ref = SessionRef(harnessRef.host, harnessRef.harness, id);
        events = CodexEvents(session: ref, version: '0.173.0')
          ..model = result['model'] as String?;
        _state = SessionState(ref, streamPosition: next());
      }
      return;
    }
    final params = frame['params']! as Map<String, Object?>;
    if (_state == null || params['threadId'] != state.ref.nativeId) return;
    if (frame['id'] case final Object id) {
      final known = codexInteraction(
        method,
        params,
        id: InteractionId('$id'),
        session: state.ref,
      );
      if (known != null) requests.add(known);
      return;
    }
    for (final event in events.project(
      method,
      params,
      state,
      next: next,
      receivedAt: DateTime.utc(2026, 12, 17),
      emittedAt: jsonMillis(frame['emittedAtMs']),
    )) {
      _state = reduce(state, event).state;
    }
    states.add(state);
  }
}

/// What a row says, short enough to compare whole conversations.
String rowText(TimelineItem item) => switch (item) {
  UserInput(:final text) => 'user: $text',
  AssistantText(:final text, :final complete) =>
    'text${complete ? '' : '…'}: $text',
  Reasoning(:final text) => 'thought: $text',
  ToolCall(:final kind, :final status, :final output) =>
    '${kind.value} ${status.value}: ${'${output?.value ?? ''}'.trim()}',
  ShellRun(:final command, :final outputText) =>
    r'$ '
        '$command: ${(outputText ?? '').trim()}',
  Notice(:final kind) => 'notice: ${kind.value}',
  TurnOutcome(:final kind) => 'end: ${kind.value}',
  UnknownItem(:final rawType) => 'unknown: $rawType',
};
