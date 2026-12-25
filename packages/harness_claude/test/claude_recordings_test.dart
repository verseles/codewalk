import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

void main() {
  var root = Directory.current;
  while (!Directory(
    '${root.path}/test/contract/fixtures/claude',
  ).existsSync()) {
    if (root.path == root.parent.path) {
      throw StateError('Could not locate Claude contract fixtures');
    }
    root = root.parent;
  }
  final recordings =
      Directory('${root.path}/test/contract/fixtures/claude')
          .listSync(recursive: true)
          .whereType<File>()
          .where(
            (file) =>
                file.path.contains('/scenarios-linux/') &&
                file.path.endsWith('.jsonl'),
          )
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  test('both versions have all recorded scenarios', () {
    for (final version in ['2.1.322', '2.1.350']) {
      expect(
        recordings.where((file) => file.path.contains('/$version/')),
        hasLength(17),
      );
    }
  });
  for (final file in recordings) {
    final parts = file.uri.pathSegments;
    final scenario = parts.last.replaceFirst('.jsonl', '');
    test('${parts[parts.length - 3]} $scenario', () {
      final replay = _Replay(file);
      expect(replay.frames, isNotEmpty);
      expect(replay.frames.whereType<Unknown>(), isEmpty);
      expect(replay.events.whereType<UnknownEvent>(), isEmpty);
      expect(replay.items.whereType<UnknownItem>(), isEmpty);
      _verify(scenario, replay);
    });
  }
}

final class _Replay {
  _Replay(File file) {
    final rows = file.readAsLinesSync().map((line) {
      final row = jsonDecode(line) as ClaudeJson;
      return (
        connection: row['c'] as String,
        sent: row['d'] == '>',
        raw: row['m'] as ClaudeJson,
      );
    }).toList();
    final sessionId = rows
        .map((row) => row.raw['session_id'])
        .whereType<String>()
        .firstWhere((id) => id.isNotEmpty);
    final session = SessionRef(
      const HostId('host'),
      const HarnessInstanceId('harness'),
      sessionId,
    );
    final reducers = <String, ClaudeEvents>{};
    var seq = BigInt.zero;
    for (final row in rows) {
      final reducer = reducers.putIfAbsent(
        row.connection,
        () => ClaudeEvents(session: session),
      );
      if (row.sent && row.raw['type'] != 'user') {
        sentControls.add(row.raw);
        continue;
      }
      final frame = ClaudeFrame.parse(jsonEncode(row.raw));
      if (row.sent) {
        final input = frame as UserMessage;
        sentInputs.add(input);
        reducer.rememberInput(input);
        continue;
      }
      frames.add(frame);
      final projected = reducer.project(
        frame,
        next: () => StreamPosition(
          id: sessionId,
          epoch: row.connection,
          seq: seq += BigInt.one,
        ),
        receivedAt: frame.writtenAt ?? DateTime.utc(2026),
      );
      events.addAll(projected);
      byConnection.putIfAbsent(row.connection, () => []).addAll(projected);
    }
  }

  final frames = <ClaudeFrame>[];
  final events = <SessionEvent>[];
  final sentInputs = <UserMessage>[];
  final sentControls = <ClaudeJson>[];
  final byConnection = <String, List<SessionEvent>>{};
  Iterable<TimelineItem> get items =>
      events.whereType<ItemUpserted>().map((e) => e.item);
  Iterable<ToolCall> get tools => items.whereType<ToolCall>();
  Iterable<InteractionRequest> get opened =>
      events.whereType<InteractionOpened>().map((event) => event.request);
  Iterable<InteractionResolution> get resolved =>
      events.whereType<InteractionResolved>().map((event) => event.resolution);
  Iterable<ClaudeInitialize> get initializations => frames
      .whereType<ControlAnswer>()
      .map(ClaudeInitialize.fromAnswer)
      .nonNulls;
}

void _verify(String scenario, _Replay r) {
  switch (scenario) {
    case 'text':
      final init = r.initializations.single;
      expect(init.models, isNotEmpty);
      expect(
        init.models.first,
        isA<ClaudeModel>()
            .having((m) => m.supportsEffort, 'supportsEffort', isTrue)
            .having((m) => m.supportedEffortLevels, 'levels', contains('low')),
      );
      expect(init.commands.map((c) => c.name), contains('compact'));
      expect(init.agents, isNotEmpty);
      expect(init.currentPermissionMode, 'default');
      expect(init.sessionState, 'idle');
      expect(init.capabilities, isNotEmpty);
      expect(
        init.account.keys,
        unorderedEquals(['apiKeySource', 'apiProvider', 'tokenSource']),
      );
      final complete = r.items.whereType<AssistantText>().last;
      expect(complete.complete, isTrue);
      expect(complete.text, '17*23 is **391**.');
      final fragments = r.events
          .whereType<ItemDelta>()
          .where((event) => event.itemId == complete.id)
          .toList();
      expect(fragments.map((e) => e.text).join(), complete.text);
      expect(
        fragments.map((e) => e.generation),
        everyElement(complete.generation),
      );
      final input = r.items.whereType<UserInput>().last;
      expect(input.id.value, r.sentInputs.single.id);
      expect(input.confirmed, isTrue);
      expect(input.delivery.known, DeliveryState.delivered);
      expect(r.frames.whereType<CommandLifecycle>().map((f) => f.state), [
        'queued',
        'started',
        'completed',
      ]);
      expect(
        r.items.whereType<TurnOutcome>().single.kind.known,
        OutcomeKind.succeeded,
      );
    case 'interrupt':
      final partial = r.items.whereType<AssistantText>().last;
      expect(partial.complete, isTrue);
      expect(partial.text, 'word0 ');
      expect(
        r.items.whereType<TurnOutcome>().single.kind.known,
        OutcomeKind.interrupted,
      );
      expect(
        r.items.whereType<UserInput>().last.delivery.known,
        DeliveryState.delivered,
      );
      expect(
        r.events
            .whereType<ExecutionChanged>()
            .last
            .state
            .lastOutcome
            ?.kind
            .known,
        ExecutionOutcomeKind.interrupted,
      );
    case 'queue':
      final second = r.sentInputs[1].id;
      final third = r.sentInputs[2].id;
      final inputs = r.items.whereType<UserInput>();
      expect(
        inputs
            .where((input) => input.id.value == second)
            .map((i) => i.delivery.known),
        containsAllInOrder([DeliveryState.queued, DeliveryState.delivered]),
      );
      final cancelled = inputs.lastWhere((item) => item.id.value == third);
      expect(cancelled.delivery.known, DeliveryState.cancelled);
      expect(cancelled.text, r.sentInputs[2].text);
      expect(cancelled.confirmed, isFalse);
      expect(r.events.whereType<PendingInputChanged>().last.items, isEmpty);
      final usage = r.events
          .whereType<UsageObserved>()
          .map((e) => e.observation)
          .toList();
      expect(usage, hasLength(2));
      expect(usage.map((o) => o.cost?.amount), [0.0025, 0.0025]);
      expect(usage.every((o) => o.cost!.estimated), isTrue);
      expect(usage.first.tokens?.input, 1000);
    case 'approval-allow' || 'initialize-pending':
      final request = r.frames.whereType<PermissionRequest>().single;
      expect(autoApprovable(request), isTrue);
      expect(request.permissionSuggestions, isNotEmpty);
      final allow = r.sentControls.last;
      expect(jsonDecode(allowLine(request.requestId, request.input)), allow);
      expect(r.opened.single.kind.known, InteractionKind.permission);
      expect(r.opened.single.automaticChoice?.id, 'allow');
      if (scenario == 'approval-allow') {
        expect(r.opened.single.title, 'Make a file');
        // The description is the title already.
        expect(r.opened.single.subject?.toJson(), {
          'tool': 'Bash',
          'toolUseId': request.toolUseId,
          'command': 'touch made.txt && echo made',
          'input': <String, Object?>{},
          // The path that made it ask.
          'resources': ['/recording/project/made.txt'],
        });
      }
      expect(r.resolved.single.id, r.opened.single.id);
      expect(
        r.resolved.single.response,
        isA<ApprovalResponse>().having(
          (answer) => answer.choiceId,
          'choice',
          'allow',
        ),
      );
      expect(
        r.tools.last,
        isA<ToolCall>()
            .having((tool) => tool.status.known, 'status', ItemStatus.completed)
            .having((tool) => tool.output?.toJson(), 'output', 'made'),
      );
      if (scenario == 'initialize-pending') {
        final pending = r.initializations.last;
        expect(pending.sessionState, 'requires_action');
        expect(
          pending.workInFlight['busy'],
          pending.version == '2.1.322' ? isNull : isTrue,
        );
        expect(pending.pendingPermissions.single.requestId, request.requestId);
        expect(pending.pendingUserDialogs, isEmpty);
      }
    case 'approval-deny':
      final tool = r.tools.last;
      expect(tool.status.known, ItemStatus.failed);
      expect(tool.error?.rawMessage, 'Keep the project unchanged.');
      final request = r.frames.whereType<PermissionRequest>().single;
      expect(
        jsonDecode(denyLine(request.requestId, tool.error!.rawMessage)),
        r.sentControls.last,
      );
    case 'question':
      final request = r.frames.whereType<PermissionRequest>().single;
      expect(autoApprovable(request), isFalse);
      expect(r.opened.single.kind.known, InteractionKind.form);
      final field = r.opened.single.form!.fields.single;
      expect(field.title, 'Color');
      expect(field.description, 'Which color?');
      expect(field.kind.known, FormFieldKind.singleSelect);
      expect(field.options.map((option) => option.label), ['Blue', 'Red']);
      expect(field.options.map((option) => option.description), [
        'Cool',
        'Warm',
      ]);
      final answer = r.resolved.single.response as FormResponse;
      expect(answer.answers.toJson(), {'Which color?': 'Blue'});
      expect(
        jsonDecode(
          answerQuestionLine(
            request.requestId,
            request.input,
            answer.answers.toJson(),
          ),
        ),
        r.sentControls.last,
      );
    case 'plan':
      final request = r.frames.whereType<PermissionRequest>().single;
      expect(request.input, isEmpty);
      expect(autoApprovable(request), isFalse);
      expect(r.opened.single.kind.known, InteractionKind.planApproval);
      expect(
        r.opened.single.subject?.toJson(),
        containsPair('plan', '1. Read a.txt\n2. Append a line'),
      );
      expect(r.resolved.single.id, r.opened.single.id);
    case 'interrupt-pending':
      final cancel = r.frames.whereType<ControlCancel>().single;
      expect(cancel.requestId, r.opened.single.id.value);
      expect(r.resolved.single.kind.known, InteractionResolutionKind.cancelled);
    case 'resume':
      expect(r.sentInputs.map((input) => input.id).toSet(), hasLength(1));
      final items = r.byConnection['b']!.whereType<ItemUpserted>().map(
        (e) => e.item,
      );
      final input = items.whereType<UserInput>().last;
      expect(input.id.value, r.sentInputs.first.id);
      expect(input.delivery.known, DeliveryState.delivered);
      expect(input.confirmed, isTrue);
      expect(items.whereType<TurnOutcome>(), isEmpty);
      expect(r.byConnection['b']!.whereType<ExecutionChanged>(), isEmpty);
    case 'controls':
      final answers = r.frames.whereType<ControlAnswer>().toList();
      expect(
        answers.any((answer) => answer.body['model'] == 'claude-haiku-5-5'),
        isTrue,
      );
      expect(answers.any((answer) => answer.body['mode'] == 'plan'), isTrue);
      expect(answers.last.success, isFalse);
      expect(
        answers.last.error,
        contains('Unsupported control request subtype'),
      );
      expect(
        answers.last.errorCode,
        r.initializations.single.version == '2.1.322'
            ? null
            : 'unsupported_request',
      );
      final context = r.events
          .whereType<UsageObserved>()
          .single
          .observation
          .context!;
      expect(context.limit, greaterThan(0));
      expect(context.measurement.known, ContextMeasurement.measured);
    case 'write-edit':
      final done = r.tools
          .where((tool) => tool.status.known == ItemStatus.completed)
          .toList();
      expect(done.map((tool) => tool.kind.known), [
        ToolKind.write,
        ToolKind.edit,
      ]);
      expect(done.first.output?.toJson(), contains('--- /dev/null'));
      expect(done.first.output?.toJson(), contains('+before'));
      expect(done.last.output?.toJson(), contains('-before\n+after'));
    case 'todo':
      final tool = r.tools.last;
      expect(tool.rawName, 'TodoWrite');
      expect(tool.status.known, ItemStatus.failed);
      expect(r.events.whereType<PlanChanged>(), isEmpty);
    case 'task':
      final parent = r.tools.lastWhere(
        (tool) => tool.kind.known == ToolKind.subagent,
      );
      expect(parent.child, isNotNull);
      expect(parent.childEvidenceValid, isTrue);
      final childEvents = r.events.whereType<ItemUpserted>().where(
        (event) =>
            event.meta.owner is SessionOwner &&
            (event.meta.owner as SessionOwner).session == parent.child,
      );
      expect(
        childEvents.map((event) => event.item).whereType<AssistantText>(),
        isNotEmpty,
      );
      for (final event in childEvents) {
        expect((event.meta.owner as SessionOwner).origin, isNotNull);
      }
      final work = r.events.whereType<WorkChanged>().expand(
        (event) => event.items,
      );
      final related = work.where((item) => item.child == parent.child);
      expect(
        related.map((item) => item.status.known),
        containsAllInOrder([WorkStatus.running, WorkStatus.completed]),
      );
      expect(r.items.whereType<TurnOutcome>(), hasLength(2));
    case 'compact':
      final notice = r.items.whereType<Notice>().single;
      expect(notice.kind.known, NoticeKind.compaction);
      expect(notice.compaction?.trigger?.known, CompactionTrigger.requested);
      expect(notice.text, isEmpty);
      expect(r.items.whereType<UserInput>().last.text, '/compact');
      expect(
        r.items.whereType<UserInput>().map((item) => item.id.value).toSet(),
        hasLength(2),
      );
    case 'goal':
      expect(r.items.whereType<AssistantText>().first.text, contains('Goal'));
      final notice = r.frames.whereType<SystemNotice>().singleWhere(
        (notice) => notice.subtype == 'notification',
      );
      expect(notice.data['key'], 'stop-hook-error');
      expect(r.events.whereType<GoalChanged>(), isEmpty);
    case 'error':
      final retry = r.events.whereType<RetryScheduled>().single;
      expect(retry.attempt, 1);
      expect(retry.error.kind.known, ErrorKind.rateLimit);
      expect(
        r.items.whereType<TurnOutcome>().single.kind.known,
        OutcomeKind.succeeded,
      );
    default:
      fail('No assertions for $scenario');
  }
}
