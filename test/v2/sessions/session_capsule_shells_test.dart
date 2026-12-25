import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_subagent_capsule.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_shells.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'live_fakes.dart';

final class _FakeShellPort implements SessionShellPort {
  _FakeShellPort({this.canObserve = true, this.canStop = true});

  @override
  bool canObserve;

  @override
  bool canStop;

  final stopping = <String>{};
  final stopCalls = <String>[];
  final readCalls = <(String, int?, int)>[];
  final cancellations = <SessionShellCancellation>[];
  Future<ShellOutputPage?> Function(
    String shellId,
    int? cursor,
    int limit,
    SessionShellCancellation? cancellation,
  )?
  onReadOutput;
  Future<SessionShellStopOutcome> Function(String shellId)? onStop;

  @override
  bool isStopping(String shellId) => stopping.contains(shellId);

  @override
  Future<void> refresh() async {}

  @override
  Future<ShellOutputPage?> readOutput(
    String shellId, {
    int? cursor,
    int limit = 16 * 1024,
    SessionShellCancellation? cancellation,
  }) {
    readCalls.add((shellId, cursor, limit));
    if (cancellation != null) cancellations.add(cancellation);
    return onReadOutput?.call(shellId, cursor, limit, cancellation) ??
        Future.value(null);
  }

  @override
  Future<SessionShellStopOutcome> stop(String shellId, {CommandId? id}) {
    stopCalls.add(shellId);
    return onStop?.call(shellId) ??
        Future.value(SessionShellStopOutcome.accepted);
  }
}

Future<
  ({
    SessionLiveController live,
    LiveHandle handle,
    SessionRef parent,
    List<SessionRef> opened,
  })
>
_mount(
  WidgetTester tester, {
  SessionShellPort? shellPort,
  DateTime Function()? clock,
  Locale locale = const Locale('en'),
  double scale = 1.0,
  Size size = const Size(390, 844),
  ValueListenable<bool>? capsuleVisible,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final catalog = CatalogRig();
  await catalog.save('a');
  await catalog.sessions.initialize();
  final directory = LiveDirectory();
  final summary = CatalogSource(profile('a')).row('one');
  final live = SessionLiveController(
    hosts: catalog.hosts,
    profile: profile('a'),
    summary: summary,
    directory: directory,
    now: clock ?? () => DateTime.utc(2026, 11, 19, 1, 0, 10),
  );
  final opened = <SessionRef>[];
  addTearDown(catalog.dispose);
  addTearDown(live.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox()));
  final opening = live.start();
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: scale,
        maxScaleFactor: scale,
        child: child!,
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              const Expanded(child: SizedBox()),
              if (capsuleVisible == null)
                SessionSubagentCapsule(live: live, onOpen: opened.add)
              else
                ValueListenableBuilder<bool>(
                  valueListenable: capsuleVisible,
                  builder: (context, visible, _) => visible
                      ? SessionSubagentCapsule(live: live, onOpen: opened.add)
                      : const SizedBox.shrink(),
                ),
              const SizedBox(height: 120),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  final handle = directory.grant(summary.info.ref)..shells = shellPort;
  await opening;
  await tester.pump();
  return (live: live, handle: handle, parent: summary.info.ref, opened: opened);
}

ShellWork _shellWork(
  SessionRef parent,
  String id, {
  String command = 'npm run dev',
  ShellStatus status = ShellStatus.running,
  DateTime? startedAt,
  DateTime? completedAt,
  int? exitCode,
}) => ShellWork(
  id: id,
  owner: SessionOwner(parent),
  command: command,
  status: OpenValue.known(status),
  startedAt: startedAt ?? DateTime.utc(2026, 11, 19, 1, 0, 0),
  completedAt: completedAt,
  exitCode: exitCode,
);

ToolCall _shellTool(
  SessionRef parent,
  String itemId, {
  String? shellId,
  String command = 'npm run dev',
  ShellStatus shellStatus = ShellStatus.running,
  int? exitCode,
  bool background = false,
  bool streaming = false,
}) => ToolCall(
  meta: streaming
      ? ItemMeta(
          id: ItemId(itemId),
          generation: 'g1',
          status: const OpenValue.known(ItemStatus.streaming),
          source: SourceProvenance(
            harness: parent.harnessRef,
            version: '2.0.22',
            nativeType: 'tool',
          ),
        )
      : liveMeta(parent, itemId),
  kind: const OpenValue.known(ToolKind.shell),
  rawName: 'shell',
  input: CanonicalValue({'command': command}),
  output: CanonicalValue(const [
    {'type': 'text', 'text': 'timeline shell output'},
  ]),
  runFacts: ToolRunFacts(
    shellId: shellId,
    shellStatus: OpenValue.known(shellStatus),
    exitCode: exitCode,
    background: background,
  ),
);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Opens a pop-in tab, scrolling the bar first: the test font is wider than
/// a real one, so the last tabs may sit past the edge (#589).
Future<void> _openTab(WidgetTester tester, String key) async {
  final tab = find.byKey(ValueKey('activity-tab-$key'));
  await tester.ensureVisible(tab);
  await _settle(tester);
  await tester.tap(tab);
  await _settle(tester);
}

void main() {
  testWidgets(
    'unified capsule counts active subagents + running shells, deduplicates by shellId, ticks elapsed timer while open, and stops cleanly',
    (tester) async {
      var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
      final port = _FakeShellPort();
      final rig = await _mount(tester, shellPort: port, clock: () => now);
      final child = SessionRef(rig.parent.host, rig.parent.harness, 'ses_c1');
      final subagent = WorkItem(
        id: const WorkId('w1'),
        owner: SessionOwner(child, origin: rig.parent),
        child: child,
        parent: rig.parent,
        status: const OpenValue.known(WorkStatus.running),
        completionScope: const OpenValue.known(CompletionScope.child),
        title: 'Analyzer',
      );

      // Running shell sh_1 has a matching timeline twin -> deduplicated to Active ONLY.
      // Completed timeline shell sh_done goes to Completed.
      void emit({
        required List<ShellWork> shells,
        required List<TimelineItem> items,
      }) {
        rig.handle.emit(
          SessionLiveView(
            session: rig.parent,
            phase: SessionLivePhase.live,
            state: liveState(
              rig.parent,
              work: [subagent],
              shells: shells,
              items: items,
            ),
          ),
        );
      }

      final runningShell = _shellWork(
        rig.parent,
        'sh_1',
        command: 'make watch',
      );
      final runningTwin = _shellTool(
        rig.parent,
        'item_sh1',
        shellId: 'sh_1',
        command: 'make watch',
        shellStatus: ShellStatus.running,
        background: true,
      );
      final completedTool = _shellTool(
        rig.parent,
        'item_sh2',
        shellId: 'sh_2',
        command: 'git status',
        shellStatus: ShellStatus.exited,
        exitCode: 0,
      );
      emit(shells: [runningShell], items: [runningTwin, completedTool]);
      await _settle(tester);

      // Badge counts 1 active subagent + 1 running shell = 2.
      expect(find.byKey(const ValueKey('subagent-capsule')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('subagent-count'))).data,
        '2',
      );

      // Open pop-in: active sub-agents show Analyzer; active shells show
      // sh_1 with elapsed time + Stop (#589).
      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await _settle(tester);
      expect(find.text('Analyzer'), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-row-sh_1')), findsNothing);
      await _openTab(tester, 'shells-active');
      expect(find.byKey(const ValueKey('shell-row-sh_1')), findsOneWidget);
      expect(find.textContaining('10s'), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-stop-sh_1')), findsOneWidget);

      // Advance clock by 2 seconds: live timer updates elapsed display.
      now = DateTime.utc(2026, 11, 19, 1, 0, 12);
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('12s'), findsOneWidget);

      // Completed tab contains ONLY sh_2 (sh_1 is NOT duplicated there).
      await _openTab(tester, 'shells-completed');
      expect(find.byKey(const ValueKey('shell-row-sh_2')), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-row-sh_1')), findsNothing);

      // Return to Active and tap Stop -> triggers single-flight stop on port.
      await _openTab(tester, 'shells-active');
      await tester.tap(find.byKey(const ValueKey('shell-stop-sh_1')));
      await tester.pump();
      expect(port.stopCalls, ['sh_1']);

      // Simulate shell exit: sh_1 moves out of Active, timer cancels cleanly.
      emit(
        shells: [
          _shellWork(
            rig.parent,
            'sh_1',
            command: 'make watch',
            status: ShellStatus.killed,
            completedAt: DateTime.utc(2026, 11, 19, 1, 0, 12),
          ),
        ],
        items: [runningTwin, completedTool],
      );
      await _settle(tester);
      expect(find.byKey(const ValueKey('shell-row-sh_1')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('subagent-count'))).data,
        '1',
      );
    },
  );

  testWidgets(
    'a background command that is work of its own shows among the shells (#713)',
    (tester) async {
      final rig = await _mount(tester, shellPort: _FakeShellPort());
      WorkItem work(
        String id,
        WorkKind kind, {
        ItemId? tool,
        WorkStatus status = WorkStatus.running,
      }) => WorkItem(
        id: WorkId(id),
        owner: SessionOwner(rig.parent),
        parent: rig.parent,
        status: OpenValue.known(status),
        completionScope: const OpenValue.known(CompletionScope.work),
        title: 'title $id',
        canStop: true,
        kind: kind,
        tool: tool,
      );
      void emit(WorkStatus status) => rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(
            rig.parent,
            work: [
              work(
                'cmd',
                WorkKind.command,
                tool: const ItemId('call_1'),
                status: status,
              ),
              work('flow', WorkKind.workflow),
            ],
            items: [
              _shellTool(
                rig.parent,
                'call_1',
                shellStatus: ShellStatus.exited,
                exitCode: 0,
              ),
            ],
          ),
        ),
      );
      emit(WorkStatus.running);
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('work-row-flow')), findsOneWidget);
      expect(find.byKey(const ValueKey('work-row-cmd')), findsNothing);
      await _openTab(tester, 'shells-active');
      expect(find.byKey(const ValueKey('work-row-cmd')), findsOneWidget);
      // The call that only started it is not listed as finished.
      await _openTab(tester, 'shells-completed');
      expect(find.byType(ListTile), findsNothing);

      // Once it ends, its call is what stays.
      emit(WorkStatus.completed);
      await _settle(tester);
      expect(find.byType(ListTile), findsOneWidget);
      await _openTab(tester, 'shells-active');
      expect(find.byKey(const ValueKey('work-row-cmd')), findsNothing);
    },
  );

  testWidgets('a background command opens what it prints (#730)', (
    tester,
  ) async {
    final rig = await _mount(tester);
    final port = _FakeShellPort()
      ..onReadOutput = (_, _, _, _) async => ShellOutputPage(
        output: 'token=mysecretvalue12345\nline 1\n',
        cursor: 32,
        size: 32,
        truncated: false,
      );
    void emit(WorkStatus status) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(
          rig.parent,
          work: [
            WorkItem(
              id: const WorkId('cmd'),
              owner: SessionOwner(rig.parent),
              parent: rig.parent,
              status: OpenValue.known(status),
              completionScope: const OpenValue.known(CompletionScope.work),
              title: 'Build it',
              canStop: status == WorkStatus.running,
              kind: WorkKind.command,
            ),
          ],
        ),
      ),
    );
    emit(WorkStatus.running);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    await _openTab(tester, 'shells-active');
    final row = find.byKey(const ValueKey('work-row-cmd'));
    expect(tester.widget<ListTile>(row).onTap, isNull, reason: 'no output');

    rig.handle.workOutput = port;
    emit(WorkStatus.running);
    await _settle(tester);
    await tester.tap(row);
    await _settle(tester);
    expect(port.readCalls.single.$1, 'cmd');
    expect(find.textContaining('line 1'), findsOneWidget);
    expect(find.textContaining('mysecretvalue12345'), findsNothing);
    expect(find.text('Build it'), findsOneWidget);

    // A secret cut between two pages stays hidden.
    port.onReadOutput = (_, cursor, _, _) async => cursor == 0
        ? ShellOutputPage(
            output: 'token=mysecret',
            cursor: 14,
            size: 25,
            truncated: false,
          )
        : ShellOutputPage(
            output: 'value12345\n',
            cursor: 25,
            size: 25,
            truncated: false,
          );
    await tester.tap(find.byKey(const ValueKey('shell-output-refresh-cmd')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('shell-output-more-cmd')));
    await _settle(tester);
    expect(find.textContaining('value12345'), findsNothing);
    expect(find.textContaining('[redacted]'), findsOneWidget);
    port.onReadOutput = (_, _, _, _) async => ShellOutputPage(
      output: 'line 1\n',
      cursor: 7,
      size: 7,
      truncated: false,
    );
    await tester.tap(find.byKey(const ValueKey('shell-output-refresh-cmd')));
    await _settle(tester);

    // Output that cannot be read now takes neither Stop nor Refresh away.
    port.onReadOutput = (_, _, _, _) async => null;
    final refresh = find.byKey(const ValueKey('shell-output-refresh-cmd'));
    await tester.tap(refresh);
    await _settle(tester);
    expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('shell-output-stop-cmd')));
    await _settle(tester);
    expect(port.stopCalls, ['cmd']);
    expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);

    // It ends with the window open: the output stays and says how it went.
    emit(WorkStatus.failed);
    await _settle(tester);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.textContaining('line 1'), findsOneWidget);

    // Not told of anymore: no Stop, and what it printed can still be read.
    rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent),
      ),
    );
    await _settle(tester);
    expect(find.byKey(const ValueKey('shell-output-stop-cmd')), findsNothing);
    expect(tester.widget<IconButton>(refresh).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'running shell opens cursor-paged redacted output dialog, handles truncation/404, and cancels read on dispose',
    (tester) async {
      final port = _FakeShellPort();
      final pendingPage = Completer<ShellOutputPage?>();
      var call = 0;
      port.onReadOutput = (id, cursor, limit, cancel) {
        call++;
        if (call == 1) {
          return Future.value(
            ShellOutputPage(
              output: 'token=mysecretvalue12345\nline 1\n',
              cursor: 32,
              size: 64,
              truncated: false,
            ),
          );
        }
        if (call == 2) {
          return Future.value(
            ShellOutputPage(
              output: 'line 2\n',
              cursor: 64,
              size: 64,
              truncated: true,
            ),
          );
        }
        return pendingPage.future;
      };
      final rig = await _mount(tester, shellPort: port);
      rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(
            rig.parent,
            shells: [_shellWork(rig.parent, 'sh_tail', command: 'tail -f log')],
          ),
        ),
      );
      await _settle(tester);

      // Running shell alone activates the sweeping activity border (#525).
      expect(
        tester
            .widget<CustomPaint>(
              find.byKey(const ValueKey('subagent-capsule-activity-border')),
            )
            .foregroundPainter,
        isNotNull,
      );
      expect(tester.binding.hasScheduledFrame, isTrue);

      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('shell-row-sh_tail')));
      await _settle(tester);

      expect(
        find.byKey(const ValueKey('shell-output-dialog-sh_tail')),
        findsOneWidget,
      );
      expect(find.textContaining('mysecretvalue12345'), findsNothing);
      expect(find.textContaining('[redacted]'), findsOneWidget);
      expect(find.textContaining('line 1'), findsOneWidget);

      // Tap Load more output -> fetches page 2 at raw cursor=32, shows
      // truncated notice, and hides Load more once cursor==size.
      await tester.tap(find.byKey(const ValueKey('shell-output-more-sh_tail')));
      await _settle(tester);
      expect(port.readCalls[1], ('sh_tail', 32, 16 * 1024));
      expect(find.textContaining('line 2'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shell-output-truncated')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shell-output-more-sh_tail')),
        findsNothing,
      );

      // Trigger another refresh and close dialog -> cancellation token is cancelled!
      await tester.tap(
        find.byKey(const ValueKey('shell-output-refresh-sh_tail')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('shell-output-close')));
      await _settle(tester);
      expect(port.cancellations.last.isCancelled, isTrue);
    },
  );

  testWidgets(
    'without shell.observe or shell.stop capabilities, live shells and Stop are omitted while completed timeline shells still open details',
    (tester) async {
      final port = _FakeShellPort(canObserve: false, canStop: false);
      final rig = await _mount(tester, shellPort: port);
      final completedTool = _shellTool(
        rig.parent,
        'item_hist',
        shellId: 'sh_hist',
        command: 'echo done',
        shellStatus: ShellStatus.exited,
        exitCode: 0,
      );
      rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(
            rig.parent,
            shells: [_shellWork(rig.parent, 'sh_hidden', command: 'sleep 99')],
            items: [completedTool],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Badge is absent because sh_hidden is omitted without shell.observe.
      expect(find.byKey(const ValueKey('subagent-capsule')), findsOneWidget);
      expect(find.byKey(const ValueKey('subagent-count')), findsNothing);
      expect(
        tester
            .widget<CustomPaint>(
              find.byKey(const ValueKey('subagent-capsule-activity-border')),
            )
            .foregroundPainter,
        isNull,
      );

      // Opens directly on Completed tab showing only timeline shell sh_hist.
      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shell-row-sh_hidden')), findsNothing);
      expect(find.byKey(const ValueKey('shell-row-sh_hist')), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-stop-sh_hidden')), findsNothing);

      // Tapping completed timeline shell opens showToolDetailsDialog.
      await tester.tap(find.byKey(const ValueKey('shell-row-sh_hist')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('tool-details-item_hist')),
        findsOneWidget,
      );
      expect(port.readCalls, isEmpty);
    },
  );

  testWidgets('unified capsule renders cleanly in RTL at 2x text scale', (
    tester,
  ) async {
    final port = _FakeShellPort();
    final rig = await _mount(
      tester,
      shellPort: port,
      locale: const Locale('ar'),
      scale: 2.0,
      size: const Size(320, 640),
    );
    rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(
          rig.parent,
          shells: [
            _shellWork(
              rig.parent,
              'sh_rtl',
              command: 'flutter test --no-pub test/v2/sessions',
            ),
          ],
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('shell-row-sh_rtl')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settled background shell ToolCall leaves Active when absent from state.shells, canObserve=false omits running timeline shells, unknown ShellWork stays Active, and non-sh_ ShellRun deduplicates',
    (tester) async {
      var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
      final port = _FakeShellPort(canObserve: true, canStop: true);
      final rig = await _mount(tester, shellPort: port, clock: () => now);

      // Settled background ToolCall whose shellId sh_bg is NOT in state.shells
      // must land in Completed rather than sticking in Active.
      final settledBgTool = _shellTool(
        rig.parent,
        'item_bg',
        shellId: 'sh_bg',
        command: 'tail -f app.log',
        shellStatus: ShellStatus.running,
        background: true,
      );
      // Streaming timeline-only shell without ShellWork stays Active but gets NO Stop button.
      final streamingTimelineOnly = ToolCall(
        meta: ItemMeta(
          id: const ItemId('item_stream_only'),
          generation: 'g1',
          status: const OpenValue.known(ItemStatus.streaming),
          source: SourceProvenance(
            harness: rig.parent.harnessRef,
            version: '2.0.22',
            nativeType: 'tool',
          ),
        ),
        kind: const OpenValue.known(ToolKind.shell),
        rawName: 'shell',
        input: CanonicalValue(const {'command': 'make build'}),
        runFacts: ToolRunFacts(
          shellStatus: const OpenValue.known(ShellStatus.running),
        ),
      );
      // Unrecognized ShellWork status stays in Active with Unknown label (never Done / never Stop).
      final unknownWork = ShellWork(
        id: 'sh_mystery',
        owner: SessionOwner(rig.parent),
        command: 'weird-job',
        status: OpenValue<ShellStatus>.unknown('paused'),
      );
      // Non-sh_ harness-neutral ShellRun deduplicates with ShellWork by ShellRun.shellId.
      final customRun = ShellRun(
        meta: liveMeta(rig.parent, 'item_custom'),
        command: 'custom-cmd',
        shellId: 'custom_shell_99',
        shellStatus: const OpenValue.known(ShellStatus.running),
      );
      final customWork = _shellWork(
        rig.parent,
        'custom_shell_99',
        command: 'custom-cmd',
        status: ShellStatus.running,
      );

      rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(
            rig.parent,
            shells: [unknownWork, customWork],
            items: [settledBgTool, streamingTimelineOnly, customRun],
          ),
        ),
      );
      await _settle(tester);
      // The timeline-only shell reports no start: it counts five seconds
      // after it was first seen running (#544).
      now = now.add(shellShownAfter);
      await tester.pump(shellShownAfter);
      await _settle(tester);

      // Badge counts streamingTimelineOnly + customWork = 2 (NOT settledBgTool, NOT unknownWork).
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('subagent-count'))).data,
        '2',
      );

      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await _settle(tester);
      final l10n = V2Localizations.of(
        tester.element(find.byKey(const ValueKey('subagent-popin'))),
      );
      expect(
        find.byKey(const ValueKey('shell-row-sh_mystery')),
        findsOneWidget,
      );
      expect(find.text(l10n.liveSubagentsUnknown), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-stop-sh_mystery')), findsNothing);
      expect(
        find.byKey(const ValueKey('shell-row-custom_shell_99')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shell-stop-custom_shell_99')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shell-row-item_stream_only')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shell-stop-item_stream_only')),
        findsNothing,
      );
      // Settled background shell sh_bg is NOT in Active!
      expect(find.byKey(const ValueKey('shell-row-sh_bg')), findsNothing);

      // Completed tab has sh_bg and NOT custom_shell_99 (deduplicated without sh_ prefix).
      await _openTab(tester, 'shells-completed');
      expect(find.byKey(const ValueKey('shell-row-sh_bg')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shell-row-custom_shell_99')),
        findsNothing,
      );

      // Now verify sessionShellEntries with canObserveShells=false omits running timeline shells.
      final entriesNoObserve = sessionShellEntries(
        rig.live.state,
        canObserveShells: false,
      );
      expect(entriesNoObserve.any((e) => e.key == 'item_stream_only'), isFalse);
      expect(entriesNoObserve.any((e) => e.key == 'sh_bg'), isFalse);
      expect(entriesNoObserve.any((e) => e.key == 'custom_shell_99'), isFalse);
    },
  );

  testWidgets(
    'output dialog handles stop feedback, post-stop/deleted unavailable state, 404 footer, and 64 KiB rune cap',
    (tester) async {
      final port = _FakeShellPort();
      var stopOutcome = SessionShellStopOutcome.rejected;
      var readCount = 0;
      port.onStop = (_) async => stopOutcome;
      port.onReadOutput = (id, cursor, limit, cancel) async {
        readCount++;
        if (readCount == 1) {
          // Short tokens + emoji (< 64 KiB raw) that expand past 64 KiB after
          // credential redaction, verifying strict <= 64 KiB UTF-8 rune cap.
          final expanded = 'token=a 😀\n' * 4500;
          return ShellOutputPage(
            output: expanded,
            cursor: utf8.encode(expanded).length,
            size: 90000,
            truncated: false,
          );
        }
        return null; // 404 on subsequent refresh / Load more
      };

      final rig = await _mount(tester, shellPort: port);
      void emitShells(List<ShellWork> shells) => rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(rig.parent, shells: shells),
        ),
      );
      emitShells([_shellWork(rig.parent, 'sh_dlg', command: 'long-cmd')]);
      await _settle(tester);

      // Open pop-in and trigger rejected stop -> inline feedback in pop-in.
      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('shell-stop-sh_dlg')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('shell-stop-feedback')), findsOneWidget);

      // Open dialog for sh_dlg -> output capped strictly <= 64 KiB valid UTF-8.
      await tester.tap(find.byKey(const ValueKey('shell-row-sh_dlg')));
      await _settle(tester);
      final textWidget = tester.widget<Text>(
        find.byKey(const ValueKey('shell-output-text-sh_dlg')),
      );
      expect(
        utf8.encode(textWidget.data!).length,
        lessThanOrEqualTo(64 * 1024),
      );
      expect(
        find.byKey(const ValueKey('shell-output-truncated')),
        findsOneWidget,
      );

      // Stop rejected/uncertain surfaces inline notice inside dialog.
      stopOutcome = SessionShellStopOutcome.uncertain;
      await tester.tap(find.byKey(const ValueKey('shell-output-stop-sh_dlg')));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('shell-output-stop-notice-sh_dlg')),
        findsOneWidget,
      );

      // Refresh returning 404 (confirmed gone) IMMEDIATELY disables Stop &
      // Refresh and shows unavailable footer while keeping prior output!
      await tester.tap(
        find.byKey(const ValueKey('shell-output-refresh-sh_dlg')),
      );
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('shell-output-text-sh_dlg')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shell-output-unavailable')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shell-output-stop-sh_dlg')),
        findsNothing,
      );
      final refreshBtn = tester.widget<IconButton>(
        find.byKey(const ValueKey('shell-output-refresh-sh_dlg')),
      );
      expect(refreshBtn.onPressed, isNull);

      // Re-open on a fresh shell to verify reconnecting/stale phase disables
      // BOTH Stop and Refresh without prematurely marking unavailable.
      await tester.tap(find.byKey(const ValueKey('shell-output-close')));
      await _settle(tester);
      readCount = 0;
      port.onReadOutput = (id, cursor, limit, cancel) async =>
          ShellOutputPage(output: 'ok\n', cursor: 3, size: 3, truncated: false);
      emitShells([_shellWork(rig.parent, 'sh_stale', command: 'watch')]);
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('shell-row-sh_stale')));
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('shell-output-stop-sh_stale')),
        findsOneWidget,
      );
      rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.reconnecting,
          state: liveState(
            rig.parent,
            shells: [_shellWork(rig.parent, 'sh_stale', command: 'watch')],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shell-output-stop-sh_stale')),
        findsNothing,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('shell-output-refresh-sh_stale')),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'capsule handles unobserved shells without inferring Done, admits unknown ShellRun, suppresses confirmed-removed streaming twins, and labels code-less exit as Unknown',
    (tester) async {
      final port = _FakeShellPort();
      final rig = await _mount(tester, shellPort: port);

      // 1) Initial /api/shell failed (shellsObserved: false): settled
      //    background shell ToolCall stays unconfirmed in Active (NOT Done!).
      final bgTool = _shellTool(
        rig.parent,
        'item_unobs',
        shellId: 'sh_unobs',
        command: 'bg-server',
        shellStatus: ShellStatus.running,
        background: true,
      );
      final unknownRun = ShellRun(
        meta: liveMeta(rig.parent, 'item_unk_run'),
        command: 'mystery-shell',
        shellId: 'sh_unk_run',
        shellStatus: OpenValue<ShellStatus>.unknown('paused'),
      );
      final unobsState = liveState(
        rig.parent,
        shellsObserved: false,
        items: [bgTool, unknownRun],
      );
      final unobsEntries = sessionShellEntries(
        unobsState,
        canObserveShells: true,
      );
      expect(
        unobsEntries.firstWhere((e) => e.key == 'sh_unobs').isUnconfirmed,
        isTrue,
      );
      expect(
        unobsEntries.firstWhere((e) => e.key == 'sh_unk_run').isUnconfirmed,
        isTrue,
      );

      // 2) Streaming twin confirmed removed after being observed leaves Active,
      //    and exited ShellWork with no exitCode/exitToken renders Unknown.
      final streamingTwin = ToolCall(
        meta: ItemMeta(
          id: const ItemId('item_stream_rm'),
          generation: 'g1',
          status: const OpenValue.known(ItemStatus.streaming),
          source: SourceProvenance(
            harness: rig.parent.harnessRef,
            version: '2.0.22',
            nativeType: 'tool',
          ),
        ),
        kind: const OpenValue.known(ToolKind.shell),
        rawName: 'shell',
        input: CanonicalValue(const {'command': 'sleep 99'}),
        runFacts: ToolRunFacts(
          shellId: 'sh_rm',
          shellStatus: const OpenValue.known(ShellStatus.running),
        ),
      );
      final codeLessExit = _shellWork(
        rig.parent,
        'sh_nocode',
        command: 'exit-nocode',
        status: ShellStatus.exited,
        exitCode: null,
      );
      // First observe sh_rm live, then remove sh_rm while streamingTwin is still streaming.
      rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(
            rig.parent,
            shells: [_shellWork(rig.parent, 'sh_rm'), codeLessExit],
            items: [streamingTwin],
          ),
        ),
      );
      await _settle(tester);
      rig.handle.emit(
        SessionLiveView(
          session: rig.parent,
          phase: SessionLivePhase.live,
          state: liveState(
            rig.parent,
            shells: [codeLessExit],
            items: [streamingTwin],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Badge is absent because sh_rm was confirmed removed and sh_nocode exited.
      expect(find.byKey(const ValueKey('subagent-count')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
      await tester.pumpAndSettle();
      final l10n = V2Localizations.of(
        tester.element(find.byKey(const ValueKey('subagent-popin'))),
      );
      // Completed tab opens directly and labels sh_nocode Unknown (never Done!).
      expect(find.byKey(const ValueKey('shell-row-sh_nocode')), findsOneWidget);
      expect(find.byKey(const ValueKey('shell-row-sh_rm')), findsOneWidget);
      expect(find.text(l10n.liveToolDone), findsNothing);
      expect(find.text(l10n.liveSubagentsUnknown), findsWidgets);
    },
  );
  test('an unchanged command is redacted once (#658)', () {
    const ref = SessionRef(HostId('h'), HarnessInstanceId('i'), 'ses_1');
    ShellRun run(String id, String command) => ShellRun(
      meta: liveMeta(ref, id),
      command: command,
      shellId: id,
      shellStatus: const OpenValue.known(ShellStatus.exited),
      exitCode: 0,
    );
    final kept = run('sh_1', 'export API_TOKEN=supersecretvalue');
    List<String> commands(List<TimelineItem> items) => [
      for (final entry in sessionShellEntries(
        liveState(ref, items: items),
        canObserveShells: true,
      ))
        entry.command,
    ];
    final first = commands([kept]);
    final next = commands([kept, run('sh_2', 'ls')]);
    expect(first.single, contains('[redacted]'));
    expect(first.single, isNot(contains('supersecretvalue')));
    expect(next.first, same(first.single));
    // The same shell reported again with another command is another item.
    expect(commands([run('sh_1', 'pwd')]), ['pwd']);
  });

  test('a reported end outranks a live record still running (#557)', () {
    const ref = SessionRef(HostId('h'), HarnessInstanceId('i'), 'ses_1');
    DateTime at(int second) => DateTime.utc(2026, 11, 19, 1, 0, second);
    ShellRun run(String id, int start, int end) => ShellRun(
      meta: liveMeta(ref, 'item_$id'),
      command: id,
      shellId: id,
      shellStatus: const OpenValue.known(ShellStatus.exited),
      exitCode: 0,
      startedAt: at(start),
      completedAt: at(end),
    );
    final state = liveState(
      ref,
      items: [run('sh_quick', 10, 12), run('sh_long', 10, 20)],
      // The live list has not caught up with either end.
      shells: [
        _shellWork(ref, 'sh_quick', startedAt: at(10)),
        _shellWork(ref, 'sh_long', startedAt: at(10)),
      ],
    );
    final entries = sessionShellEntries(state, canObserveShells: true);
    expect(entries.map((e) => (e.key, e.isRunning, e.status)), [
      ('sh_quick', false, ShellStatus.exited),
      ('sh_long', false, ShellStatus.exited),
    ]);
    final sightings = ShellSightings();
    addTearDown(sightings.dispose);
    expect(sightings.shown(entries, at(40)).map((e) => e.key), ['sh_long']);
  });

  test("a run's own times outlast the live record catching up (#557)", () {
    const ref = SessionRef(HostId('h'), HarnessInstanceId('i'), 'ses_1');
    DateTime at(int second) => DateTime.utc(2026, 11, 19, 1, 0, second);
    final state = liveState(
      ref,
      items: [
        ShellRun(
          meta: liveMeta(ref, 'item_quick'),
          command: 'quick',
          shellId: 'sh_quick',
          shellStatus: const OpenValue.known(ShellStatus.exited),
          exitCode: 0,
          startedAt: at(10),
          completedAt: at(12),
        ),
      ],
      shells: [
        // The live end is stamped when its event arrived, past five seconds.
        _shellWork(
          ref,
          'sh_quick',
          status: ShellStatus.exited,
          startedAt: at(10),
          completedAt: at(17),
          exitCode: 0,
        ),
        // A live record with a start but no end tells no length.
        _shellWork(ref, 'sh_listed', status: ShellStatus.exited, exitCode: 0),
      ],
    );
    final entries = sessionShellEntries(state, canObserveShells: true);
    expect(entries.map((e) => (e.key, e.startedAt, e.completedAt)), [
      ('sh_quick', at(10), at(12)),
      ('sh_listed', null, null),
    ]);
    final sightings = ShellSightings();
    addTearDown(sightings.dispose);
    expect(sightings.shown(entries, at(40)).map((e) => e.key), ['sh_listed']);
  });

  test('an ended tool call or shell report outranks a lagging live record', () {
    const ref = SessionRef(HostId('h'), HarnessInstanceId('i'), 'ses_1');
    final state = liveState(
      ref,
      items: [
        _shellTool(
          ref,
          'i_fg',
          shellId: 'sh_fg',
          command: 'make',
          shellStatus: ShellStatus.exited,
          exitCode: 2,
        ),
        _shellTool(
          ref,
          'i_bg',
          shellId: 'sh_bg',
          command: 'serve',
          background: true,
        ),
        Notice(
          meta: liveMeta(ref, 'rep_bg'),
          kind: const OpenValue.known(NoticeKind.continuation),
          text: 'done',
          shellReport: ShellReport(
            command: 'serve',
            outcome: OutcomeKind.succeeded,
            shellId: 'sh_bg',
          ),
        ),
      ],
      // The live list still says both run.
      shells: [_shellWork(ref, 'sh_fg'), _shellWork(ref, 'sh_bg')],
    );
    final entries = sessionShellEntries(state, canObserveShells: true);
    expect(entries.map((e) => (e.key, e.isRunning, e.isUnconfirmed)), [
      ('sh_fg', false, false),
      ('sh_bg', false, false),
    ]);
    expect(entries.first.status, ShellStatus.exited);
    expect(entries.first.exitCode, 2);
  });

  test('an ended shell with only a start keeps the untimed fallback', () {
    const ref = SessionRef(HostId('h'), HarnessInstanceId('i'), 'ses_1');
    DateTime at(int second) => DateTime.utc(2026, 11, 19, 1, 0, second);
    final state = liveState(
      ref,
      items: [
        ShellRun(
          meta: liveMeta(ref, 'item_old'),
          command: 'old',
          shellId: 'sh_old',
          shellStatus: const OpenValue.known(ShellStatus.exited),
          startedAt: at(1),
        ),
      ],
    );
    final entry = sessionShellEntries(state, canObserveShells: true).single;
    // No length is known, so it neither hides nor sorts as ending now.
    expect((entry.startedAt, entry.completedAt), (null, null));
    final sightings = ShellSightings();
    addTearDown(sightings.dispose);
    expect(sightings.shown([entry], at(3)), [entry]);
    expect(sightings.timesOf(entry), (null, null));
  });

  test(
    'sightings: a shell gone from the list ended then; a guess is history',
    () {
      final sightings = ShellSightings();
      addTearDown(sightings.dispose);
      final t0 = DateTime.utc(2026, 11, 19, 1);
      DateTime at(int seconds) => t0.add(Duration(seconds: seconds));
      CapsuleShellEntry entry(
        String key, {
        bool running = false,
        bool unconfirmed = false,
      }) => CapsuleShellEntry(
        key: key,
        command: 'x',
        isRunning: running,
        isUnconfirmed: unconfirmed,
      );
      List<String> keys(List<CapsuleShellEntry> shown) => [
        for (final shell in shown) shell.key,
      ];
      // A quick shell leaves the list at two seconds while another runs on;
      // its untimed end arriving later keeps it out.
      expect(
        sightings.shown([
          entry('quick', running: true),
          entry('long', running: true),
        ], t0),
        isEmpty,
      );
      expect(sightings.shown([entry('long', running: true)], at(2)), isEmpty);
      // A view read again lists nothing: that ends nothing.
      expect(sightings.shown(const [], at(3), settled: false), isEmpty);
      expect(
        keys(
          sightings.shown([
            entry('quick'),
            entry('long', running: true),
          ], at(7)),
        ),
        ['long'],
      );
      // The only shell gone from a settled list ended then too.
      expect(sightings.shown([entry('solo', running: true)], at(10)), isEmpty);
      expect(sightings.shown(const [], at(11)), isEmpty);
      expect(sightings.shown([entry('solo')], at(20)), isEmpty);
      // A shell known by its row, its row and id, then its id alone: its
      // names hold together, so the row missing ends nothing.
      final rig0 = CatalogSource(profile('a')).row('one').info.ref;
      CapsuleShellEntry named(
        String key, {
        String? item,
        bool running = true,
      }) => CapsuleShellEntry(
        key: key,
        command: 'x',
        isRunning: running,
        timelineItem: item == null
            ? null
            : _shellTool(rig0, item, streaming: running),
      );
      expect(sightings.shown([named('r', item: 'r')], at(30)), isEmpty);
      expect(sightings.shown([named('sh', item: 'r')], at(31)), isEmpty);
      expect(sightings.shown([named('sh')], at(32)), isEmpty);
      expect(
        keys(sightings.shown([named('r', item: 'r', running: false)], at(40))),
        ['r'],
      );
      // Only guessed from an unconfirmed listing, then found ended: history.
      expect(
        sightings.shown([entry('old', unconfirmed: true)], at(8)),
        isEmpty,
      );
      expect(keys(sightings.shown([entry('old')], at(9))), ['old']);
    },
  );

  testWidgets('a shell with no start counts from when it is first seen', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
    final port = _FakeShellPort();
    final rig = await _mount(tester, shellPort: port, clock: () => now);
    void emit(List<TimelineItem> items) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent, items: items),
      ),
    );
    // A quick command known only from the timeline: seen running, then done
    // two seconds later. It never shows, and the chip keeps no room.
    emit([_shellTool(rig.parent, 'i_quick', streaming: true)]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsNothing);
    now = now.add(const Duration(seconds: 2));
    emit([
      _shellTool(
        rig.parent,
        'i_quick',
        shellStatus: ShellStatus.exited,
        exitCode: 0,
      ),
    ]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsNothing);
    expect(rig.live.capsuleShown.value, isFalse);
    // One that runs on shows five seconds after it was first seen.
    emit([_shellTool(rig.parent, 'i_long', streaming: true)]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsNothing);
    now = now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsOneWidget);
    expect(rig.live.capsuleShown.value, isTrue);
  });

  testWidgets('a shell id that arrives late keeps the first sighting', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
    final port = _FakeShellPort();
    final rig = await _mount(tester, shellPort: port, clock: () => now);
    final child = SessionRef(rig.parent.host, rig.parent.harness, 'ses_c1');
    final subagent = WorkItem(
      id: const WorkId('w1'),
      owner: SessionOwner(child, origin: rig.parent),
      child: child,
      parent: rig.parent,
      status: const OpenValue.known(WorkStatus.running),
      completionScope: const OpenValue.known(CompletionScope.child),
      title: 'Analyzer',
    );
    void emit(List<TimelineItem> items) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent, items: items, work: [subagent]),
      ),
    );
    // The sub-agent keeps the chip up, and its pop-in open.
    emit([_shellTool(rig.parent, 'i_late', streaming: true)]);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-popin')), findsOneWidget);
    await _openTab(tester, 'shells-active');
    // Three seconds on, its shell id arrives: the wait does not start over.
    now = now.add(const Duration(seconds: 3));
    emit([
      _shellTool(rig.parent, 'i_late', streaming: true, shellId: 'sh_late'),
    ]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('shell-row-sh_late')), findsNothing);
    // Five seconds after it was first seen, the open pop-in lists it with no
    // new event.
    // (The test's clock and its timers move apart: the timers get time
    // enough to reach the five seconds.)
    now = now.add(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 3));
    await _settle(tester);
    expect(find.byKey(const ValueKey('shell-row-sh_late')), findsOneWidget);
  });

  testWidgets('a shell shows in the chip only after five seconds (#544)', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
    final port = _FakeShellPort();
    final rig = await _mount(tester, shellPort: port, clock: () => now);
    void emit(List<ShellWork> shells) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent, shells: shells),
      ),
    );
    // Started two seconds ago: not counted, no chip.
    emit([
      _shellWork(
        rig.parent,
        'sh_quick',
        startedAt: DateTime.utc(2026, 11, 19, 1, 0, 8),
      ),
    ]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsNothing);
    // Still running at five seconds: it shows, with no new event.
    now = DateTime.utc(2026, 11, 19, 1, 0, 13);
    await tester.pump(const Duration(seconds: 3));
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('subagent-count'))).data,
      '1',
    );
    // A command done within the five seconds never shows.
    emit([
      _shellWork(
        rig.parent,
        'sh_done',
        status: ShellStatus.exited,
        exitCode: 0,
        startedAt: DateTime.utc(2026, 11, 19, 1, 0, 11),
        completedAt: DateTime.utc(2026, 11, 19, 1, 0, 12),
      ),
    ]);
    await _settle(tester);
    expect(find.byKey(const ValueKey('subagent-capsule')), findsNothing);
  });

  testWidgets('a quick shell that ends while its tab is hidden never shows '
      '(#557)', (tester) async {
    var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    final port = _FakeShellPort();
    final rig = await _mount(
      tester,
      shellPort: port,
      clock: () => now,
      capsuleVisible: visible,
    );
    final child = SessionRef(rig.parent.host, rig.parent.harness, 'ses_c1');
    final subagent = WorkItem(
      id: const WorkId('w1'),
      owner: SessionOwner(child, origin: rig.parent),
      child: child,
      parent: rig.parent,
      status: const OpenValue.known(WorkStatus.running),
      completionScope: const OpenValue.known(CompletionScope.child),
      title: 'Analyzer',
    );
    void emit(List<TimelineItem> items) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent, items: items, work: [subagent]),
      ),
    );
    // No chip is built: the tab is in the background.
    emit([
      _shellTool(rig.parent, 'i_quick', command: 'git status', streaming: true),
      _shellTool(rig.parent, 'i_long', command: 'npm test', streaming: true),
    ]);
    await _settle(tester);
    now = now.add(const Duration(seconds: 2));
    emit([
      _shellTool(
        rig.parent,
        'i_quick',
        command: 'git status',
        shellStatus: ShellStatus.exited,
        exitCode: 0,
      ),
      _shellTool(rig.parent, 'i_long', command: 'npm test', streaming: true),
    ]);
    await _settle(tester);
    now = now.add(const Duration(seconds: 10));
    emit([
      _shellTool(
        rig.parent,
        'i_quick',
        command: 'git status',
        shellStatus: ShellStatus.exited,
        exitCode: 0,
      ),
      _shellTool(
        rig.parent,
        'i_long',
        command: 'npm test',
        shellStatus: ShellStatus.exited,
        exitCode: 0,
      ),
    ]);
    await _settle(tester);
    // Back long after: the quick one stays out, the long one is history.
    now = now.add(const Duration(seconds: 30));
    visible.value = true;
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    await _openTab(tester, 'shells-completed');
    expect(find.text('npm test'), findsOneWidget);
    expect(find.text('git status'), findsNothing);
  });

  testWidgets('a quick shell whose end arrives late still never shows '
      '(#557)', (tester) async {
    var now = DateTime.utc(2026, 11, 19, 1, 0, 10);
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    final port = _FakeShellPort();
    final rig = await _mount(
      tester,
      shellPort: port,
      clock: () => now,
      capsuleVisible: visible,
    );
    final child = SessionRef(rig.parent.host, rig.parent.harness, 'ses_c1');
    final subagent = WorkItem(
      id: const WorkId('w1'),
      owner: SessionOwner(child, origin: rig.parent),
      child: child,
      parent: rig.parent,
      status: const OpenValue.known(WorkStatus.running),
      completionScope: const OpenValue.known(CompletionScope.child),
      title: 'Analyzer',
    );
    ShellRun run(String id, String command, int startSecond, int? endSecond) =>
        ShellRun(
          meta: liveMeta(rig.parent, 'item_$id'),
          command: command,
          shellId: id,
          shellStatus: OpenValue.known(
            endSecond == null ? ShellStatus.running : ShellStatus.exited,
          ),
          exitCode: endSecond == null ? null : 0,
          startedAt: DateTime.utc(2026, 11, 19, 1, 0, startSecond),
          completedAt: endSecond == null
              ? null
              : DateTime.utc(2026, 11, 19, 1, 0, endSecond),
        );
    void emit(List<TimelineItem> items) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent, items: items, work: [subagent]),
      ),
    );
    emit([
      run('sh_quick', 'git status', 10, null),
      run('sh_long', 'npm test', 10, null),
    ]);
    await _settle(tester);
    // Both ends arrive six seconds later: the reported times still tell a
    // two-second run from a ten-second one.
    now = now.add(const Duration(seconds: 16));
    emit([
      run('sh_quick', 'git status', 10, 12),
      run('sh_long', 'npm test', 10, 20),
    ]);
    await _settle(tester);
    visible.value = true;
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    await _openTab(tester, 'shells-completed');
    expect(find.text('npm test'), findsOneWidget);
    expect(find.text('git status'), findsNothing);
  });

  testWidgets('a shell whose reported end arrived offers no Stop (#557)', (
    tester,
  ) async {
    final port = _FakeShellPort()
      ..onReadOutput = (id, cursor, limit, cancel) async =>
          ShellOutputPage(output: 'ok\n', cursor: 3, size: 3, truncated: false);
    final rig = await _mount(tester, shellPort: port);
    ShellRun run({required bool ended}) => ShellRun(
      meta: liveMeta(rig.parent, 'item_build'),
      command: 'make build',
      shellId: 'sh_build',
      shellStatus: OpenValue.known(
        ended ? ShellStatus.exited : ShellStatus.running,
      ),
      exitCode: ended ? 0 : null,
      startedAt: DateTime.utc(2026, 11, 19, 1, 0, 0),
      completedAt: ended ? DateTime.utc(2026, 11, 19, 1, 0, 30) : null,
    );
    // The live record keeps saying running throughout.
    void emit({required bool ended}) => rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(
          rig.parent,
          items: [run(ended: ended)],
          shells: [_shellWork(rig.parent, 'sh_build', command: 'make build')],
        ),
      ),
    );
    emit(ended: false);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('shell-row-sh_build')));
    await _settle(tester);
    expect(
      find.byKey(const ValueKey('shell-output-stop-sh_build')),
      findsOneWidget,
    );
    emit(ended: true);
    await _settle(tester);
    // The open dialog shows the reported outcome and no Stop.
    expect(
      find.byKey(const ValueKey('shell-output-stop-sh_build')),
      findsNothing,
    );
    final status = tester.widget<Text>(
      find.byKey(const ValueKey('shell-output-status-sh_build')),
    );
    expect(status.data, 'Done');
    Navigator.of(tester.element(find.byType(Dialog).last)).pop();
    await _settle(tester);
    expect(find.byKey(const ValueKey('shell-stop-sh_build')), findsNothing);
  });

  testWidgets('a shell gone from the list while hidden is no longer running '
      '(#557)', (tester) async {
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    final port = _FakeShellPort();
    final rig = await _mount(tester, shellPort: port, capsuleVisible: visible);
    final tool = _shellTool(
      rig.parent,
      'i_dev',
      shellId: 'sh_dev',
      streaming: true,
    );
    rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(
          rig.parent,
          items: [tool],
          shells: [_shellWork(rig.parent, 'sh_dev')],
        ),
      ),
    );
    await _settle(tester);
    expect(rig.live.confirmedRemovedShellIds, isEmpty);
    rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(rig.parent, items: [tool]),
      ),
    );
    await _settle(tester);
    expect(rig.live.confirmedRemovedShellIds, {'sh_dev'});
    final entries = sessionShellEntries(
      rig.live.state,
      canObserveShells: true,
      confirmedRemovedShellIds: rig.live.confirmedRemovedShellIds,
    );
    expect(entries.single.isRunning, isFalse);
  });

  testWidgets("a running shell's dialog shows its whole command (#604)", (
    tester,
  ) async {
    final port = _FakeShellPort();
    final rig = await _mount(tester, shellPort: port);
    final long = [
      'docker run --rm -e TOKEN=abcdef1234567890abcdef1234567890',
      for (var i = 0; i < 12; i++) '--flag-$i value-$i',
      'image:latest END_OF_COMMAND',
    ].join(' ');
    rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(
          rig.parent,
          shells: [_shellWork(rig.parent, 'sh_long', command: long)],
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('shell-row-sh_long')));
    await _settle(tester);
    final command = tester.widget<SelectableText>(
      find.byKey(const ValueKey('shell-output-command-sh_long')),
    );
    expect(command.data, endsWith('END_OF_COMMAND'));
    expect(command.data, contains('--flag-11 value-11'));
    expect(command.data, isNot(contains('abcdef1234567890')));
    expect(command.maxLines, isNull);
  });

  testWidgets("a short command's area is only as tall as its text (#604)", (
    tester,
  ) async {
    final port = _FakeShellPort();
    final rig = await _mount(tester, shellPort: port);
    rig.handle.emit(
      SessionLiveView(
        session: rig.parent,
        phase: SessionLivePhase.live,
        state: liveState(
          rig.parent,
          shells: [_shellWork(rig.parent, 'sh_short', command: 'ls')],
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('subagent-capsule')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('shell-row-sh_short')));
    await _settle(tester);
    final text = find.byKey(const ValueKey('shell-output-command-sh_short'));
    final area = find.ancestor(
      of: text,
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getSize(area).height, tester.getSize(text).height);
  });
}
