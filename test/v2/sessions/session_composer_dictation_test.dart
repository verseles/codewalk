import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_composer_controller.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final _mic = find.byKey(const ValueKey('composer-voice-button'));
final _field = find.byKey(const ValueKey('live-composer-input'));
final _sendButton = find.byKey(const ValueKey('live-composer-send'));

final class _Shell implements SessionShellRunPort {
  final commands = <String>[];
  @override
  bool get canRun => true;
  @override
  Future<SessionShellRunOutcome> run(String command) async {
    commands.add(command);
    return SessionShellRunOutcome.accepted;
  }
}

/// A dictated message in the live composer: the mark it is sent with (#659).
void main() {
  late SessionLiveController live;
  late LiveHandle handle;
  late FakeOutbox outbox;
  late FakeDictation dictation;
  late SessionDraftStore drafts;

  Future<void> open(
    WidgetTester tester, {
    List<OutboxEntry> Function()? entries,
    List<String> prompts = const [],
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SessionComposerController.clearHandOffs();
    final rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.save('a');
    await rig.sessions.initialize();
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    drafts = SessionDraftStore(
      payloads: PreferencesPayloadStore(metadata),
      index: metadata,
    );
    final directory = LiveDirectory();
    outbox = FakeOutbox();
    dictation = FakeDictation();
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: CatalogSource(profile('a')).row('one'),
      directory: directory,
      drafts: drafts,
    );
    addTearDown(live.dispose);
    outbox.list.addAll(entries?.call() ?? const []);
    final opening = live.start();
    handle = directory.grant(live.session, outbox: outbox);
    await opening;
    handle.emit(
      SessionLiveView(
        session: live.session,
        phase: SessionLivePhase.live,
        lastSyncedAt: DateTime.utc(2026, 12, 23),
        state: liveState(
          live.session,
          execution: const ExecutionState(
            kind: OpenValue.known(ExecutionKind.idle),
          ),
          items: [
            for (final (i, text) in prompts.indexed)
              UserInput(
                meta: liveMeta(live.session, 'u$i'),
                text: text,
                delivery: const OpenValue.known(DeliveryState.delivered),
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      Provider<SpeechDictation?>.value(
        value: dictation,
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SessionComposer(
                controller: live.composer,
                text: live.draft,
                maxHeight: 600,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  }

  /// Taps the mic, hears [words] and stops.
  Future<void> dictate(WidgetTester tester, String words) async {
    await tester.tap(_mic);
    await tester.pump();
    dictation.words!(words, true);
    dictation.end!(SpeechDictationEnd.finished);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> send(WidgetTester tester) async {
    await tester.tap(_sendButton);
    await tester.pumpAndSettle();
  }

  group('the dictation mark (#659)', () {
    testWidgets('goes with the send, never into the field or its draft', (
      tester,
    ) async {
      await open(tester);
      await dictate(tester, 'fix it');
      expect(live.draft.text, 'fix it');
      await tester.enterText(_field, 'fix it now');
      await tester.pump(const Duration(milliseconds: 600));
      expect(await drafts.readDraft(live.session), (
        text: 'fix it now',
        dictated: true,
      ));
      await send(tester);
      expect(outbox.drafts.single.text, '🎙️ fix it now');
      expect(live.draft.text, isEmpty);
      expect(await drafts.read(live.session), isNull);

      // The next one is typed.
      await tester.enterText(_field, 'thanks');
      await tester.pump();
      await send(tester);
      expect(outbox.drafts.last.text, 'thanks');
    });

    testWidgets('a draft emptied by hand is no longer dictated', (
      tester,
    ) async {
      await open(tester);
      await dictate(tester, 'wrong');
      await tester.enterText(_field, '');
      await tester.enterText(_field, 'typed');
      await tester.pump();
      await send(tester);
      expect(outbox.drafts.single.text, 'typed');
    });

    testWidgets('words taken back leave the draft as it was', (tester) async {
      await open(tester);
      for (final before in [false, true]) {
        live.draft
          ..dictated = before
          ..text = 'typed';
        await tester.tap(_mic);
        await tester.pump();
        dictation.words!('noise', false);
        expect(live.draft.dictated, isTrue);
        dictation.words!('', true);
        dictation.end!(SpeechDictationEnd.finished);
        await tester.pump(const Duration(milliseconds: 300));
        expect(live.draft.text, 'typed');
        expect(live.draft.dictated, before);
      }
    });

    testWidgets('a refused send keeps the clean text and its record', (
      tester,
    ) async {
      await open(tester);
      outbox.submitRefusal = 'notPersisted';
      await dictate(tester, 'fix it');
      await send(tester);
      expect(live.draft.text, 'fix it');
      outbox.submitRefusal = null;
      await send(tester);
      expect(outbox.drafts.map((draft) => draft.text), [
        '🎙️ fix it',
        '🎙️ fix it',
      ]);
    });

    testWidgets('mentions move with their words', (tester) async {
      await open(tester);
      final mention = MentionRef(
        id: 'm',
        kind: const OpenValue.known(MentionKind.file),
        label: 'a.dart',
        target: 'a.dart',
        start: 3,
        end: 10,
      );
      await live.composer.send(
        '😀 @a.dart',
        mentions: [mention],
        dictated: true,
      );
      final sent = outbox.drafts.single;
      final moved = sent.mentions.single;
      expect(sent.text, '🎙️ 😀 @a.dart');
      expect(sent.text.substring(moved.start!, moved.end!), '@a.dart');
    });

    testWidgets('a command, the shell and Continue take none', (tester) async {
      // A desktop window: a phone puts the mic where the idle Send would be.
      await open(tester, size: const Size(1280, 800));
      final shell = _Shell();
      live.draft.dictated = true;
      await tester.pump();
      await tester.tap(_sendButton);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(_sendButton);
      await tester.pumpAndSettle();
      expect(outbox.drafts.last.text, 'continue');

      await live.composer.send('/unknown', dictated: true);
      expect(outbox.drafts.last.text, '/unknown');

      handle.shellRun = shell;
      await tester.tap(_field);
      await tester.enterText(_field, '!');
      await tester.pumpAndSettle();
      await dictate(tester, 'ls');
      await send(tester);
      expect(shell.commands, ['ls']);
      expect(outbox.drafts, hasLength(2));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a message taken back joins the draft clean', (tester) async {
      await open(
        tester,
        entries: () => [
          entryOf(
            live.session,
            'a',
            'msg_0001',
            '🎙️ spoken',
            Delivery.queue,
            SubmissionKind.admitted,
          ),
        ],
      );
      await tester.enterText(_field, 'typed');
      outbox.onCancel = (entry) => withTakenBack(
        entryOf(
          live.session,
          'a',
          'msg_0001',
          entry.text,
          Delivery.queue,
          SubmissionKind.cancelled,
        ),
      );
      await live.composer.takeBack(const CommandId('a'));
      await tester.pumpAndSettle();
      expect(live.draft.text, 'typed\nspoken');
      expect(live.draft.dictated, isTrue);
      await send(tester);
      expect(outbox.drafts.single.text, '🎙️ typed\nspoken');
    });

    testWidgets('Send again keeps one mark, and gives the text back clean', (
      tester,
    ) async {
      await open(
        tester,
        entries: () => [
          entryOf(
            live.session,
            'old',
            'msg_0009',
            '🎙️ spoken',
            Delivery.steer,
            SubmissionKind.uncertain,
          ),
        ],
      );
      // The row shows the app's icon too.
      final row = find.byKey(const ValueKey('live-row-old'));
      expect(
        find.descendant(of: row, matching: find.byIcon(Symbols.mic)),
        findsOneWidget,
      );
      expect(find.textContaining('🎙️'), findsNothing);
      outbox.submitState = SubmissionKind.rejected;
      await tester.tap(find.byKey(const ValueKey('live-row-again-old')));
      await tester.pumpAndSettle();
      expect(outbox.drafts.single.text, '🎙️ spoken');
      expect(live.draft.text, 'spoken');
      outbox.submitState = SubmissionKind.admitted;
      await send(tester);
      expect(outbox.drafts.last.text, '🎙️ spoken');
    });

    testWidgets('a prompt recalled with Up is sent marked once', (
      tester,
    ) async {
      await open(tester, prompts: ['🎙️\n\n> quote']);
      await tester.tap(_field);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(live.draft.text, '> quote');
      await send(tester);
      expect(outbox.drafts.single.text, '🎙️\n\n> quote');
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a stored dictated draft is restored as one', (tester) async {
      await open(tester);
      drafts.save(live.session, 'from before', dictated: true);
      await drafts.flush();
      final again = SessionLiveController(
        hosts: live.hosts,
        profile: live.profile,
        summary: live.summary,
        directory: LiveDirectory(),
        drafts: drafts,
      );
      addTearDown(again.dispose);
      await tester.pump(const Duration(milliseconds: 100));
      expect(again.draft.text, 'from before');
      expect(again.draft.dictated, isTrue);
    });
  });
}
