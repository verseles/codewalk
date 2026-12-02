import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final class _FakeShellRunPort implements SessionShellRunPort {
  _FakeShellRunPort();

  @override
  bool canRun = true;

  final commands = <String>[];
  SessionShellRunOutcome nextOutcome = SessionShellRunOutcome.accepted;

  @override
  Future<SessionShellRunOutcome> run(String command) async {
    commands.add(command);
    return nextOutcome;
  }
}

final class _MemMetadataBackend implements MetadataBackend {
  final data = <String, Object>{};
  @override
  Future<Object?> read(String key) async => data[key];
  @override
  Future<void> write(String key, Object value) async => data[key] = value;
  @override
  Future<void> remove(String key) async => data.remove(key);
}

final class _MemPayloads implements PayloadStore {
  final data = <String, String>{};
  @override
  Future<bool> contains(String key) async => data.containsKey(key);
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> remove(String key) async => data.remove(key);
  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    data[key] = value;
    return PayloadWriteResult.written;
  }
}

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(
    body: Align(alignment: Alignment.bottomCenter, child: child),
  ),
);

void main() {
  testWidgets(
    'without terminal.userShell capability, typing ! stays ordinary prompt text',
    (tester) async {
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();

      final directory = LiveDirectory();
      final outbox = FakeOutbox();
      final summary = CatalogSource(profile('a')).row('ses-no-shell');
      final live = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: directory,
      );
      addTearDown(live.dispose);
      final opening = live.start();
      final handle = directory.grant(live.session, outbox: outbox);
      await opening;
      handle.emit(
        SessionLiveView(
          session: live.session,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 12, 2),
          state: liveState(
            live.session,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.idle),
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        _app(
          SessionComposer(
            controller: live.composer,
            text: live.draft,
            maxHeight: 260,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        '!',
      );
      await tester.pump();
      expect(live.draft.text, '!');
      expect(find.byKey(const ValueKey('live-composer-shell')), findsNothing);
    },
  );

  testWidgets(
    'with terminal.userShell: ! enters sticky shell mode, bypasses PromptOutbox, preserves draft flag, handles errors, and exits on Escape/Backspace',
    (tester) async {
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();

      final directory = LiveDirectory();
      final outbox = FakeOutbox();
      final shellRun = _FakeShellRunPort();
      final payloads = _MemPayloads();
      final metadata = V2MetadataStore(backend: _MemMetadataBackend());
      final drafts = SessionDraftStore(payloads: payloads, index: metadata);
      final summary = CatalogSource(profile('a')).row('ses-shell');

      final live = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: directory,
        drafts: drafts,
      );
      addTearDown(live.dispose);
      final opening = live.start();
      final handle = directory.grant(
        live.session,
        outbox: outbox,
        shellRun: shellRun,
        terminalCapabilities: openCodeTerminalCapabilities('2.0.22'),
      );
      await opening;
      handle.emit(
        SessionLiveView(
          session: live.session,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 12, 2),
          state: liveState(
            live.session,
            execution: const ExecutionState(
              kind: OpenValue.known(ExecutionKind.idle),
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        _app(
          SessionComposer(
            controller: live.composer,
            text: live.draft,
            maxHeight: 260,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Typing '!' on empty field enters shell mode and strips '!'.
      await tester.tap(find.byKey(const ValueKey('live-composer-input')));
      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        '!',
      );
      await tester.pumpAndSettle();
      expect(live.draft.text, isEmpty);
      expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
      expect(await drafts.readShellMode(summary.info.ref), isTrue);

      // Stage an attachment: shell mode shows note and never sends/clears it.
      await live.attachments.addLocation(
        GeoPoint(latitude: -23.5, longitude: -46.6),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('live-composer-shell-attachments-note')),
        findsOneWidget,
      );

      // Run a command -> bypasses PromptOutbox, clears text, stays sticky, keeps attachment.
      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        'git status',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('live-composer-send')));
      await tester.pumpAndSettle();

      expect(shellRun.commands, ['git status']);
      expect(outbox.calls, isEmpty);
      expect(live.draft.text, isEmpty);
      expect(live.attachments.items.length, 1);
      expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);

      // Failed shell run (uncertain) keeps command text and shows finite notice.
      shellRun.nextOutcome = SessionShellRunOutcome.uncertain;
      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        'make build',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('live-composer-send')));
      await tester.pumpAndSettle();
      expect(live.draft.text, 'make build');
      expect(
        find.text('Could not confirm whether the shell command started'),
        findsOneWidget,
      );

      // Escape exits shell mode and clears sibling draft flag.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-composer-shell')), findsNothing);
      expect(await drafts.readShellMode(summary.info.ref), isFalse);

      // Re-enter with '!' on empty field, then Backspace on empty exits.
      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        '',
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        '!',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-composer-shell')), findsNothing);
      expect(await drafts.readShellMode(summary.info.ref), isFalse);
    },
  );
}
