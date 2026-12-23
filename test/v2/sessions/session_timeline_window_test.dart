import 'package:codewalk/features/sessions/session_message_turn.dart';
import 'package:codewalk/features/sessions/session_timeline_projection.dart';
import 'package:codewalk/features/sessions/session_timeline_signature.dart';
import 'package:codewalk/features/sessions/session_timeline_window.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _harness = HarnessRef(HostId('h'), HarnessInstanceId('fake'));

ItemMeta _meta(
  String id, {
  MessageContext? message,
  bool done = true,
}) => ItemMeta(
  id: ItemId(id),
  generation: 'g',
  status: OpenValue.known(done ? ItemStatus.completed : ItemStatus.streaming),
  source: SourceProvenance(harness: _harness, version: '1', nativeType: 'fake'),
  message: message,
);

UserInput _prompt(
  String id, {
  bool automatic = false,
  bool confirmed = true,
  List<AttachmentRef> attachments = const [],
}) => UserInput(
  meta: _meta(id),
  text: 'prompt $id',
  delivery: const OpenValue.known(DeliveryState.delivered),
  confirmed: confirmed,
  automatic: automatic,
  attachments: attachments,
);

AssistantText _answer(String id, {String? text, MessageContext? message}) =>
    AssistantText(
      meta: _meta(id, message: message),
      text: text ?? 'answer $id',
      complete: true,
    );

ToolCall _tool(
  String id, {
  ToolKind kind = ToolKind.read,
  MessageContext? message,
  bool done = true,
}) => ToolCall(
  meta: _meta(id, message: message, done: done),
  kind: OpenValue.known(kind),
  rawName: kind.name,
);

MessageContext _step(String id, int second) => MessageContext(
  message: MessageRef(id),
  created: DateTime.utc(2026, 1, 1, 0, 0, second),
  completed: DateTime.utc(2026, 1, 1, 0, 0, second + 2),
  streamed: DateTime.utc(2026, 1, 1, 0, 0, second + 2),
  tokens: TokenBreakdown(input: 1, output: 20),
);

/// What a row shows of itself, apart from the items' own content.
(Object, String, Object?) _shape(SessionTimelineRow row) => (
  row.key,
  [for (final item in row.items) item.id.value].join(' '),
  switch (row) {
    SessionItemRow(:final messageHeader) => messageHeader,
    SessionActivityStretchRow(
      :final expanded,
      :final settled,
      :final runningCount,
      :final failedCount,
      :final messageHeaders,
    ) =>
      '$expanded $settled $runningCount $failedCount $messageHeaders',
    _ => null,
  },
);

void main() {
  group('the unit', () {
    test(
      'a message is a prompt or an answer with text, never a message ref',
      () {
        // One harness message holding a whole turn counts each of its texts.
        final step = _step('m', 0);
        expect(isTimelineMessage(_prompt('u')), isTrue);
        expect(isTimelineMessage(_answer('a', message: step)), isTrue);
        expect(isTimelineMessage(_answer('b', message: step)), isTrue);
        expect(isTimelineMessage(_answer('c', text: ' \n')), isFalse);
        expect(isTimelineMessage(_tool('t', message: step)), isFalse);
        expect(isTimelineMessage(_prompt('x', automatic: true)), isFalse);
        expect(
          isTimelineMessage(
            _prompt(
              'y',
              automatic: true,
              attachments: [
                AttachmentRef(
                  id: 'f',
                  mimeType: 'image/png',
                  content: OutputRef(id: 'f', mimeType: 'image/png'),
                ),
              ],
            ),
          ),
          isTrue,
        );
      },
    );

    test('twenty messages load, with the work around them', () {
      final items = [
        for (var i = 0; i < 30; i++) ...[_tool('t$i'), _answer('a$i')],
      ];
      expect(timelineLoadedFrom(items, end: items.length), const ItemId('a10'));
      // The next load ends where this one starts, and takes what is left.
      expect(
        timelineLoadedFrom(
          items,
          end: timelineIndexOf(items, const ItemId('a10')),
        ),
        isNull,
      );
      expect(timelineLoadedFrom(items.sublist(20), end: 40), isNull);
      expect(timelineLoadedFrom(items, end: items.length, units: 2), isNull);
    });

    test('a few messages with much work load by their items', () {
      final items = [
        for (var i = 0; i < 10; i++) ...[
          _answer('a$i'),
          for (var j = 0; j < 50; j++) _tool('t$i-$j'),
        ],
      ];
      // 153 items back is the first message with at least 120 behind it.
      expect(timelineLoadedFrom(items, end: items.length), const ItemId('a7'));
      expect(timelineOverloaded(items, const ItemId('a7')), isFalse);
      expect(timelineOverloaded(items, null), isTrue);
    });

    test('a single run of work longer than a load is cut in the middle', () {
      final items = [_prompt('u'), for (var i = 0; i < 300; i++) _tool('t$i')];
      final from = timelineLoadedFrom(items, end: items.length)!;
      expect(from, const ItemId('t180'));
      expect(timelineOverloaded(items, null), isTrue);
      expect(timelineOverloaded(items, from), isFalse);
      // Its rest loads back too, to the first item.
      expect(
        timelineLoadedFrom(items, end: timelineIndexOf(items, from)),
        isNull,
      );
    });

    test('forty messages or 240 items may load before an unload', () {
      List<TimelineItem> answers(int n) => [
        for (var i = 0; i < n; i++) _answer('a$i'),
      ];
      expect(timelineOverloaded(answers(40), null), isFalse);
      expect(timelineOverloaded(answers(41), null), isTrue);
      expect(timelineOverloaded(answers(60), const ItemId('a20')), isFalse);
      expect(timelineOverloaded(answers(60), const ItemId('a19')), isTrue);
      expect(timelineOverloaded(answers(60), null, units: 2), isFalse);
      List<TimelineItem> tools(int n) => [
        for (var i = 0; i < n; i++) _tool('t$i'),
      ];
      expect(timelineOverloaded(tools(240), null), isFalse);
      expect(timelineOverloaded(tools(241), null), isTrue);
    });

    test('a turn starts at its confirmed prompt', () {
      final items = [
        _tool('t0'),
        _prompt('u1'),
        _answer('a1'),
        _prompt('goal', automatic: true),
        _prompt('sending', confirmed: false),
        _answer('a2'),
      ];
      expect(timelineTurnStart(items, const ItemId('a2')), 1);
      expect(timelineTurnStart(items, const ItemId('u1')), 1);
      expect(timelineTurnStart(items, const ItemId('t0')), 0);
      expect(timelineTurnStart(items, null), 0);
    });
  });

  group('the rows of a loaded end', () {
    final items = <TimelineItem>[
      ShellRun(
        meta: _meta('shell'),
        command: 'ls',
        shellId: 'sh',
        shellStatus: const OpenValue.known(ShellStatus.exited),
        exitCode: 0,
        outputText: '',
      ),
      _prompt('u1'),
      Reasoning(meta: _meta('r1'), text: 'think', complete: true),
      _tool('t1', message: _step('m1', 0)),
      _tool('t2', message: _step('m1', 0)),
      _answer('a1', message: _step('m1', 0)),
      _tool('p1', kind: ToolKind.plan),
      _tool('t3', message: _step('m2', 5)),
      _answer('a2', message: _step('m2', 5)),
      _prompt('u2'),
      // The echo of a shell the user ran turns before.
      Notice(
        meta: _meta('echo'),
        kind: const OpenValue.known(NoticeKind.system),
        text: '',
        shellReport: ShellReport(shellId: 'sh', exitCode: 0),
      ),
      _tool('s1', kind: ToolKind.subagent),
      _tool('s2', kind: ToolKind.subagent),
      _answer('a3', message: _step('m3', 10)),
      for (final id in ['n1', 'n2'])
        Notice(
          meta: _meta(id),
          kind: const OpenValue.known(NoticeKind.system),
          text: 'report',
          report: const SubagentReport(outcome: OutcomeKind.succeeded),
        ),
      _answer('a4', message: _step('m4', 15)),
      _prompt('u3'),
      _answer('a5', message: _step('m5', 20)),
      _tool('t4', message: _step('m6', 25)),
      _tool('t5', message: _step('m6', 25), done: false),
    ];

    for (final mode in ChatRenderMode.values) {
      for (final settled in [true, false]) {
        for (final expand in [true, false]) {
          test('equal the end of all of them: $mode $settled $expand', () {
            List<SessionTimelineRow> project(int start) =>
                (SessionTimelinePresentation()..toggle('work-r1')).project(
                  items.sublist(start),
                  before: items.take(start),
                  settled: settled,
                  expandTools: expand,
                  renderMode: mode,
                );
            final all = project(0);
            final tps = resolveTurnTokensPerSecondByAnswer(
              items,
              trailingTurnClosed: settled,
            );
            List<TimelineItem> singles(List<SessionTimelineRow> rows) => [
              for (final row in rows)
                if (row case SessionItemRow(:final item)) item,
            ];
            final turns = messageTurns(singles(all));
            expect(tps, isNotEmpty);
            for (final item in items.where(isTimelineMessage)) {
              final row = timelineRowOf(all, item.id);
              if (row < 0) continue;
              final start = timelineTurnStart(items, item.id);
              final part = project(start);
              final loaded = part.sublist(timelineRowOf(part, item.id));
              expect(
                loaded.map(_shape).toList(),
                all.sublist(row).map(_shape).toList(),
              );
              final partTps = resolveTurnTokensPerSecondByAnswer(
                items.sublist(start),
                trailingTurnClosed: settled,
              );
              final partTurns = messageTurns(singles(part));
              for (final shown in singles(loaded)) {
                expect(partTps[shown.id], tps[shown.id]);
                final (a, b) = (partTurns[shown.id], turns[shown.id]);
                expect(a?.owner, same(b?.owner));
                expect(a?.next, same(b?.next));
                expect(a?.latest, b?.latest);
              }
            }
          });
        }
      }
    }
  });

  group('arrivals', () {
    List<TimelineItemSignature> seen(List<int> ids, {String text = 'x'}) =>
        timelineSignature([for (final i in ids) _answer('a$i', text: text)]);

    test('what loads or unloads above is not one', () {
      expect(timelineArrived(null, seen([1])), isFalse);
      expect(timelineArrived(seen([1, 2, 3]), seen([2, 3])), isFalse);
      expect(timelineArrived(seen([2, 3]), seen([1, 2, 3])), isFalse);
      expect(timelineArrived(seen([1, 2, 3]), seen([1, 2])), isFalse);
    });

    test('what an undo leaves is not one', () {
      final known = [for (var i = 0; i < 10; i++) _answer('a$i', text: 'x')];
      // Every loaded row went, and older ones took their place.
      expect(timelineArrived(seen([8, 9]), seen([1, 2]), known: known), isFalse);
      expect(
        timelineArrived(seen([8, 9]), seen([1, 2, 77]), known: known),
        isTrue,
      );
      // The first of them alone went, with older ones loaded above.
      expect(timelineArrived(seen([5, 6, 7]), seen([1, 2, 6, 7])), isFalse);
    });

    test('what comes with an unload is', () {
      expect(timelineArrived(seen([1, 2, 3]), seen([2, 3, 4])), isTrue);
      expect(timelineArrived(seen([1, 2, 3]), seen([3, 4])), isTrue);
      expect(timelineArrived(seen([1, 2, 3]), seen([2, 3], text: 'y')), isTrue);
      // A conversation that replaced everything seen, even with fewer rows.
      expect(timelineArrived(seen([1, 2, 3]), seen([8, 9])), isTrue);
    });
  });
}
