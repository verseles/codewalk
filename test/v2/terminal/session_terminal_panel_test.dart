import 'dart:async';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/workspace_actions.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/features/terminal/terminal_controller.dart';
import 'package:codewalk/features/terminal/terminal_fullscreen.dart';
import 'package:codewalk/features/terminal/terminal_panel.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:provider/provider.dart';
import 'package:xterm/xterm.dart';

import '../sessions/composer_fakes.dart';
import '../sessions/fakes.dart';
import '../sessions/live_fakes.dart';

final class _FakeTerminalSession implements SessionTerminalSession {
  _FakeTerminalSession({this.id = 'pty-1'});

  @override
  final String id;
  @override
  int cursor = 0;
  @override
  SessionTerminalPhase phase = SessionTerminalPhase.live;
  @override
  int? exitCode;

  final _out = StreamController<SessionTerminalOutput>.broadcast();
  final _phaseCtrl = StreamController<SessionTerminalPhase>.broadcast();
  final sentText = <String>[];
  final resizes = <(int, int)>[];
  int reconnects = 0;
  int detaches = 0;
  int outputReads = 0;
  Completer<void>? holdDetach;

  @override
  Stream<SessionTerminalOutput> get output {
    outputReads++;
    return _out.stream;
  }

  @override
  Stream<SessionTerminalPhase> get phases => _phaseCtrl.stream;

  void emitOutput(String chunk, {bool seen = false}) {
    cursor += chunk.length;
    _out.add(SessionTerminalOutput(chunk, seen: seen));
  }

  void setPhase(SessionTerminalPhase next) {
    phase = next;
    _phaseCtrl.add(next);
  }

  @override
  Future<void> sendText(String text) async => sentText.add(text);

  @override
  Future<void> sendBytes(List<int> bytes) async {}

  @override
  Future<void> resize({required int cols, required int rows}) async {
    resizes.add((cols, rows));
  }

  @override
  Future<void> reconnect() async {
    reconnects++;
    setPhase(SessionTerminalPhase.live);
  }

  @override
  Future<void> detach() async {
    detaches++;
    await holdDetach?.future;
    if (phase != SessionTerminalPhase.exited) {
      setPhase(SessionTerminalPhase.idle);
    }
  }

  Future<void> dispose() async {
    await _out.close();
    await _phaseCtrl.close();
  }
}

final class _FakeTerminalPort implements SessionTerminalPort {
  _FakeTerminalPort({this.persistent = true});

  @override
  bool canOpen = true;
  @override
  bool persistent;
  @override
  final String? directory = '/work/app';

  _FakeTerminalSession? activeSession;
  int opens = 0;
  int closes = 0;
  SessionTerminalFailure? closeFailure;
  Completer<void>? holdOpen;

  @override
  SessionTerminalSession? get current => activeSession;

  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) async {
    opens++;
    await holdOpen?.future;
    activeSession ??= _FakeTerminalSession(id: 'pty-$opens');
    activeSession!.setPhase(SessionTerminalPhase.live);
    return activeSession!;
  }

  @override
  Future<void> closeTerminal() async {
    closes++;
    if (closeFailure case final failure?) {
      throw SessionTerminalException(failure);
    }
    await activeSession?.dispose();
    activeSession = null;
  }
}

Widget _app({
  required Widget home,
  AppPreferencesController? preferences,
  WorkspaceActions? actions,
}) {
  final app = MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    locale: const Locale('en'),
    home: home,
  );
  final providers = [
    if (preferences != null) ChangeNotifierProvider.value(value: preferences),
    if (actions != null) Provider.value(value: actions),
  ];
  return providers.isEmpty
      ? app
      : MultiProvider(providers: providers, child: app);
}

void main() {
  testWidgets(
    'xterm TerminalView renders on Flutter 3.50, streams output, minimizes without DELETE, and Close sends DELETE',
    (tester) async {
      final port = _FakeTerminalPort();
      final controller = SessionTerminalController(portProvider: () => port);
      addTearDown(controller.dispose);
      final preferences = AppPreferencesController();
      addTearDown(preferences.dispose);

      await tester.pumpWidget(
        _app(
          preferences: preferences,
          home: Scaffold(
            body: TerminalFullscreenHost(
              controller: controller,
              hasPendingInteraction: false,
              child: Column(
                children: [
                  const Expanded(child: SizedBox()),
                  ListenableBuilder(
                    listenable: controller,
                    builder: (context, _) => TerminalInlinePanel(
                      controller: controller,
                      maxHeight: 400,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await controller.open();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('terminal-inline-panel')),
        findsOneWidget,
      );
      expect(find.byType(TerminalView), findsOneWidget);
      expect(port.opens, 1);

      port.activeSession!.emitOutput('hello-pty\r\n');
      await tester.pump();
      expect(
        controller.terminal.buffer.lines[0].getText().trim(),
        contains('hello-pty'),
      );

      // Focus TerminalView, then tap Minimize on first tap (#124/#189).
      controller.focusNode.requestFocus();
      await tester.pump();
      expect(controller.focusNode.hasFocus, isTrue);

      await tester.tap(find.byKey(const ValueKey('terminal-minimize')));
      await tester.pump();
      expect(controller.panelOpen, isFalse);
      expect(port.closes, 0);
      expect(port.activeSession!.detaches, 1);

      // Reopen and tap Close -> sends DELETE.
      await controller.open();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('terminal-close')));
      await tester.pumpAndSettle();
      expect(controller.panelOpen, isFalse);
      expect(port.closes, 1);
    },
  );

  testWidgets(
    'maximize lifts same Terminal into root Overlay with pending badge and Escape restores without reconnecting (#63)',
    (tester) async {
      final port = _FakeTerminalPort();
      final controller = SessionTerminalController(portProvider: () => port);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _app(
          home: Scaffold(
            body: TerminalFullscreenHost(
              controller: controller,
              hasPendingInteraction: true,
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) =>
                    TerminalInlinePanel(controller: controller, maxHeight: 320),
              ),
            ),
          ),
        ),
      );

      await controller.open();
      await tester.pumpAndSettle();
      port.activeSession!.emitOutput('keep-buffer\r\n');
      await tester.pump();
      expect(port.opens, 1);

      // Tap Maximize on first tap.
      await tester.tap(find.byKey(const ValueKey('terminal-maximize')));
      await tester.pumpAndSettle();

      expect(controller.maximized, isTrue);
      expect(
        find.byKey(const ValueKey('terminal-fullscreen-overlay')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('terminal-inline-panel')), findsNothing);
      expect(
        find.byKey(const ValueKey('terminal-pending-badge')),
        findsOneWidget,
      );
      expect(port.opens, 1);
      expect(
        controller.terminal.buffer.lines[0].getText().trim(),
        contains('keep-buffer'),
      );

      // Focus TerminalView and press Escape -> restores inline without reconnecting.
      controller.focusNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(controller.maximized, isFalse);
      expect(
        find.byKey(const ValueKey('terminal-fullscreen-overlay')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('terminal-inline-panel')),
        findsOneWidget,
      );
      expect(port.opens, 1);
    },
  );

  testWidgets(
    'resize handle persists terminalPanelHeight on drag end only; keyboard shrink does not overwrite preference',
    (tester) async {
      final port = _FakeTerminalPort();
      final controller = SessionTerminalController(portProvider: () => port);
      addTearDown(controller.dispose);
      final preferences = AppPreferencesController();
      addTearDown(preferences.dispose);
      var maxPanelHeight = 400.0;

      await tester.pumpWidget(
        _app(
          preferences: preferences,
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    key: const ValueKey('shrink-viewport'),
                    onPressed: () => setState(() => maxPanelHeight = 140.0),
                    child: const Text('Shrink'),
                  ),
                  const Expanded(child: SizedBox()),
                  ListenableBuilder(
                    listenable: controller,
                    builder: (context, _) => TerminalInlinePanel(
                      controller: controller,
                      maxHeight: maxPanelHeight,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await controller.open();
      await tester.pumpAndSettle();
      expect(
        preferences.terminalPanelHeight,
        AppPreferencesController.terminalPanelHeightDefault,
      );

      // Drag handle upward by 60px -> height increases from 220 to 280.
      await tester.drag(
        find.byKey(const ValueKey('terminal-resize-handle')),
        const Offset(0, -60),
      );
      await tester.pumpAndSettle();
      expect(preferences.terminalPanelHeight, closeTo(280.0, 2.0));

      // Shrink available viewport (simulating soft keyboard): displayed height
      // clamps to 140 without overwriting persisted 280 — even if user drags while clamped (F8).
      await tester.tap(find.byKey(const ValueKey('shrink-viewport')));
      await tester.pumpAndSettle();
      final box = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('terminal-inline-panel')),
      );
      expect(box.size.height, closeTo(140.0, 1.0));
      await tester.drag(
        find.byKey(const ValueKey('terminal-resize-handle')),
        const Offset(0, 10),
      );
      await tester.pumpAndSettle();
      expect(preferences.terminalPanelHeight, closeTo(280.0, 2.0));
    },
  );

  testWidgets(
    'immediate open after minimize waits for pending detach and reattaches cleanly (F3)',
    (tester) async {
      final port = _FakeTerminalPort();
      final controller = SessionTerminalController(portProvider: () => port);
      addTearDown(controller.dispose);

      await controller.open();
      expect(controller.phase, SessionTerminalPhase.live);
      expect(port.opens, 1);

      final detachGate = Completer<void>();
      port.activeSession!.holdDetach = detachGate;

      controller.minimize();
      // Immediately reopen before detach completes: must NOT hit stale live fast-path!
      final reopening = controller.open();
      expect(controller.panelOpen, isTrue);
      expect(controller.opening, isTrue);

      detachGate.complete();
      await reopening;
      expect(port.opens, 2);
      expect(controller.phase, SessionTerminalPhase.live);
      expect(controller.opening, isFalse);
    },
  );

  for (final (platform, type, deletes) in [
    (TargetPlatform.android, TextInputType.visiblePassword, true),
    (TargetPlatform.iOS, TextInputType.emailAddress, true),
    (TargetPlatform.linux, TextInputType.emailAddress, false),
  ]) {
    testWidgets('the terminal keyboard on ${platform.name} has no suggestions '
        'to fight and deletes reach the shell (#591)', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final port = _FakeTerminalPort();
      final controller = SessionTerminalController(portProvider: () => port);
      addTearDown(controller.dispose);
      final preferences = AppPreferencesController();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        _app(
          preferences: preferences,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) =>
                  TerminalInlinePanel(controller: controller, maxHeight: 400),
            ),
          ),
        ),
      );
      await controller.open();
      await tester.pumpAndSettle();
      final view = tester.widget<TerminalView>(find.byType(TerminalView));
      expect(view.keyboardType, type);
      expect(view.deleteDetection, deletes);
      if (platform == TargetPlatform.android) {
        // A composing word that loses three letters in one edit deletes
        // three, and a cut into the hidden buffer is one Backspace.
        final sent = port.activeSession!.sentText;
        int deletions() => sent.join().split('\x7f').length - 1;
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '  abcd',
            selection: TextSelection.collapsed(offset: 6),
            composing: TextRange(start: 2, end: 6),
          ),
        );
        await tester.pump();
        expect(sent.join(), contains('abcd'));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '  a',
            selection: TextSelection.collapsed(offset: 3),
            composing: TextRange(start: 2, end: 3),
          ),
        );
        await tester.pump();
        expect(deletions(), 3);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '  ',
            selection: TextSelection.collapsed(offset: 2),
          ),
        );
        await tester.pump();
        expect(deletions(), 4);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: ' ',
            selection: TextSelection.collapsed(offset: 1),
          ),
        );
        await tester.pump();
        expect(deletions(), 5);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
    'minimize before the persistent terminal attaches detaches the late socket',
    (tester) async {
      final gate = Completer<void>();
      final port = _FakeTerminalPort()..holdOpen = gate;
      final controller = SessionTerminalController(portProvider: () => port);
      addTearDown(controller.dispose);

      final opening = controller.open();
      controller.minimize();
      gate.complete();
      await opening;

      expect(controller.panelOpen, isFalse);
      expect(port.activeSession!.detaches, 1);
      await controller.open();
      expect(controller.phase, SessionTerminalPhase.live);
    },
  );

  testWidgets('the shortest panel still shows the shell above the extra keys '
      '(#773)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 700);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    final port = _FakeTerminalPort();
    final controller = SessionTerminalController(portProvider: () => port);
    addTearDown(controller.dispose);
    final preferences = AppPreferencesController();
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      _app(
        preferences: preferences,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) =>
                TerminalInlinePanel(controller: controller, maxHeight: 120),
          ),
        ),
      ),
    );
    await controller.open();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(TerminalView)).height, greaterThan(20));
    for (final key in ['esc', 'tab', 'ctrl', 'alt', 'paste', 'up', 'right']) {
      expect(find.byKey(ValueKey('terminal-key-$key')), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a new lease keeps the existing PTY output listener', (
    tester,
  ) async {
    var port = _FakeTerminalPort();
    final controller = SessionTerminalController(portProvider: () => port);
    addTearDown(controller.dispose);
    await controller.open();
    final session = port.activeSession!;
    controller.minimize();

    port = _FakeTerminalPort()..activeSession = session;
    await controller.open();

    expect(session.outputReads, 1);
    expect(controller.phase, SessionTerminalPhase.live);

    final previous = port..canOpen = false;
    port = _FakeTerminalPort()..activeSession = session;
    await controller.closeTerminal();
    expect(previous.closes, 0);
    expect(port.closes, 1);
  });

  testWidgets('failed close reopens the panel with a visible retry action', (
    tester,
  ) async {
    final port = _FakeTerminalPort()
      ..closeFailure = SessionTerminalFailure.unavailable;
    final controller = SessionTerminalController(portProvider: () => port);
    addTearDown(controller.dispose);
    await controller.open();
    await controller.closeTerminal();

    expect(controller.panelOpen, isTrue);
    await tester.pumpWidget(
      _app(
        home: Scaffold(body: TerminalSurface(controller: controller)),
      ),
    );
    expect(find.text('Could not close the terminal.'), findsOneWidget);
    port.closeFailure = null;
    await tester.tap(find.byKey(const ValueKey('terminal-banner-close')));
    await tester.pump();
    expect(port.closes, 2);
    expect(controller.panelOpen, isFalse);
  });

  testWidgets(
    'SessionLivePage hides terminal button without capability, hides compact composer when open while keeping permission card, and confirms leaving non-persistent terminal',
    (tester) async {
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      final outbox = FakeOutbox();
      final summary = CatalogSource(
        profile('a'),
      ).row('ses-term', directory: '/work/app');

      // 1) Without terminal capability, workspace-terminal button is absent.
      final plainDir = LiveDirectory();
      final plainCtrl = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: plainDir,
      );
      addTearDown(plainCtrl.dispose);
      final openingPlain = plainCtrl.start();
      final plainHandle = plainDir.grant(plainCtrl.session, outbox: outbox);
      await openingPlain;
      plainHandle.emit(
        SessionLiveView(
          session: plainCtrl.session,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 12, 2),
          state: liveState(
            plainCtrl.session,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.idle),
            ),
          ),
        ),
      );
      await tester.pumpWidget(
        _app(
          home: SessionLivePage(controller: plainCtrl, ownsController: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-terminal')), findsNothing);

      // 2) With non-persistent terminal capability and a pending permission card.
      final port = _FakeTerminalPort(persistent: false);
      final termDir = LiveDirectory();
      final termCtrl = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: termDir,
      );
      addTearDown(termCtrl.dispose);
      final openingTerm = termCtrl.start();
      final termHandle = termDir.grant(
        termCtrl.session,
        outbox: outbox,
        terminalPort: port,
        terminalCapabilities: openCodeTerminalCapabilities('2.0.22'),
      )..replyAvailable = true;
      await openingTerm;
      termHandle.emit(
        SessionLiveView(
          session: termCtrl.session,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 12, 2),
          state: liveState(
            termCtrl.session,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.waitingForApproval),
            ),
            interactions: [
              InteractionRequest(
                id: const InteractionId('perm-1'),
                owner: SessionOwner(termCtrl.session),
                kind: const OpenValue.known(InteractionKind.permission),
                title: 'Run shell?',
                autoApprovable: false,
                choices: [
                  ApprovalChoice(
                    id: 'once',
                    label: 'Allow',
                    allows: true,
                    scope: const OpenValue.known(ApprovalScope.once),
                    resolutionScope: const OpenValue.known(
                      ResolutionScope.request,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          locale: const Locale('en'),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open-session'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SessionLivePage(
                      controller: termCtrl,
                      ownsController: false,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-session')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace-terminal')), findsOneWidget);
      expect(find.byKey(const ValueKey('live-composer')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspace-terminal')));
      await tester.pumpAndSettle();

      // Compact layout: inline terminal hides ONLY the composer; permission card stays visible!
      expect(
        find.byKey(const ValueKey('terminal-inline-panel')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('live-composer')), findsNothing);
      expect(find.text('Run shell?'), findsOneWidget);

      // System back triggers non-persistent leave confirmation dialog.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('terminal-leave-confirm')),
        findsOneWidget,
      );
    },
  );

  testWidgets('failed close on a stale port can dismiss the panel', (
    tester,
  ) async {
    final port = _FakeTerminalPort()
      ..closeFailure = SessionTerminalFailure.stale;
    final controller = SessionTerminalController(portProvider: () => port);
    addTearDown(controller.dispose);
    await controller.open();
    port.canOpen = false;
    await controller.closeTerminal();

    expect(controller.panelOpen, isTrue);
    expect(controller.dismissFailedClose, isTrue);
    await controller.closeTerminal();
    expect(controller.panelOpen, isFalse);
    expect(port.closes, 1);
  });
}
