import 'package:codewalk/features/sessions/session_script_details.dart';
import 'package:codewalk/features/sessions/session_timeline_projection.dart';
import 'package:codewalk/features/sessions/session_timeline_signature.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/features/sessions/session_tool_details_dialog.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/render_code_block.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _harness = HarnessRef(HostId('h'), HarnessInstanceId('test'));

NestedCall _call(int index, String name, ItemStatus status, [Object? input]) =>
    NestedCall(
      index: index,
      name: name,
      status: status,
      input: input == null ? null : CanonicalValue(input),
    );

ToolCall _script(
  List<NestedCall>? calls, {
  ItemStatus status = ItemStatus.completed,
  int? total,
  Object? input = const {'code': 'const a = await tools.x();'},
}) => ToolCall(
  meta: ItemMeta(
    id: const ItemId('s'),
    generation: 'g',
    status: OpenValue.known(status),
    source: SourceProvenance(
      harness: _harness,
      version: '2.6.7',
      nativeType: 'test',
    ),
  ),
  kind: const OpenValue.known(ToolKind.other),
  rawName: 'execute',
  input: CanonicalValue(input),
  output: CanonicalValue(const [
    {'type': 'text', 'text': 'the result'},
  ]),
  nested: calls == null
      ? null
      : NestedCalls(
          calls: calls,
          total: total ?? calls.length,
          failed: calls.where((c) => c.status == ItemStatus.failed).length,
          language: 'typescript',
        ),
);

final _mixed = [
  _call(0, 'github.search_issues', ItemStatus.completed, const {'q': 'bug'}),
  _call(1, 'github.get_issue', ItemStatus.failed, const {'n': 7}),
  _call(2, 'github.search_issues', ItemStatus.interrupted),
];

Future<void> _pump(
  WidgetTester tester,
  ValueListenable<List<TimelineItem>> items, {
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        body: SessionTimelineScope(
          items: items,
          onReaderToggle: (_) {},
          onReaderResize: (_, _) {},
          child: ValueListenableBuilder(
            valueListenable: items,
            builder: (context, items, _) => ListView(
              children: [
                for (final item in items) SessionTimelineTile(item: item),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  final l10n = lookupV2Localizations(const Locale('en'));

  test('the row counts the calls and names each one once', () {
    final item = _script(_mixed);
    expect(
      toolCompactSummary(item, l10n),
      'Script · 3 calls · github.search_issues, github.get_issue',
    );
    // Hidden characters of a name are written out.
    expect(
      toolCompactSummary(
        _script([_call(0, 'a\u202Eb', ItemStatus.completed)]),
        l10n,
      ),
      contains('⟨U+202E⟩'),
    );
    // Without calls it stays the tool it was.
    expect(toolCompactSummary(_script(null), l10n), 'execute');
  });

  test('a failed call marks the script, however it ended', () {
    String? label(ToolCall item) => toolStatusLabel(item, l10n);
    expect(label(_script(_mixed)), '1 failed');
    expect(toolFailed(_script(_mixed)), isTrue);
    expect(
      label(_script(_mixed, status: ItemStatus.streaming)),
      'Running · 1 failed',
    );
    expect(label(_script(_mixed, status: ItemStatus.failed)), 'Failed');
    final fine = _script([_mixed.first]);
    expect((label(fine), toolFailed(fine)), (null, false));
    final cut = _script([_mixed.last]);
    expect((label(cut), toolFailed(cut)), (null, false));
  });

  test('a new state of a call is an arrival, the same again is not', () {
    List<TimelineItemSignature> of(ItemStatus status) => timelineSignature([
      _script([_call(0, 'a', status)]),
    ]);
    expect(
      timelineArrived(of(ItemStatus.streaming), of(ItemStatus.streaming)),
      isFalse,
    );
    expect(
      timelineArrived(of(ItemStatus.streaming), of(ItemStatus.failed)),
      isTrue,
    );
  });

  testWidgets('the details list the failed calls first, then the script', (
    tester,
  ) async {
    final items = ValueNotifier<List<TimelineItem>>([
      _script(_mixed, total: 15),
    ]);
    addTearDown(items.dispose);
    await _pump(tester, items);
    await tester.tap(find.byKey(const ValueKey('tool-toggle-s')));
    await tester.pumpAndSettle();
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    Finder call(int index) => find.byKey(ValueKey('script-call-$index'));
    expect(top(call(1)), lessThan(top(call(2))));
    expect(top(call(2)), lessThan(top(call(0))));
    expect(find.text('+12 more'), findsOneWidget);
    expect(find.byType(HighlightedCode), findsOneWidget);
    // The code is all the script was given, so there is no other input.
    expect(find.text('Input'), findsNothing);
    expect(find.text('the result'), findsOneWidget);

    await tester.tap(call(1));
    await tester.pumpAndSettle();
    expect(find.textContaining('"n": 7'), findsOneWidget);
    // One whose arguments are not known does not open.
    expect(
      tester
          .widget<InkWell>(
            find.descendant(of: call(2), matching: find.byType(InkWell)),
          )
          .onTap,
      isNull,
    );
  });

  testWidgets('the details follow a script that goes on', (tester) async {
    final items = ValueNotifier<List<TimelineItem>>([
      _script([
        _call(0, 'a.one', ItemStatus.streaming),
      ], status: ItemStatus.streaming),
    ]);
    addTearDown(items.dispose);
    await _pump(tester, items);
    await tester.tap(find.byKey(const ValueKey('tool-toggle-s')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Script · 1 call · a.one'), findsWidgets);
    items.value = [
      _script([
        _call(0, 'a.one', ItemStatus.completed),
        _call(1, 'a.two', ItemStatus.streaming),
      ], status: ItemStatus.streaming),
    ];
    await tester.pump();
    expect(find.text('Script · 2 calls · a.one, a.two'), findsWidgets);
    expect(find.byType(ScriptCalls), findsOneWidget);
  });

  testWidgets('it fits Arabic, and the names read from the left', (
    tester,
  ) async {
    final items = ValueNotifier<List<TimelineItem>>([_script(_mixed)]);
    addTearDown(items.dispose);
    await _pump(tester, items, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('tool-toggle-s')));
    await tester.pumpAndSettle();
    expect(find.byType(ScriptCalls), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
