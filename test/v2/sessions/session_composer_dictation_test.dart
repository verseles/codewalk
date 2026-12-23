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
import 'package:codewalk/shared/voice/voice_send_words.dart';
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

/// A dictated message in the live composer: the mark it is sent with (#659)
/// and the words that send it (#669).
void main() {
  late SessionLiveController live;
  late LiveHandle handle;
  late FakeOutbox outbox;
  late FakeDictation dictation;
  late SessionDraftStore drafts;
  late VoiceSendWords sendWords;
  late ValueNotifier<bool> shown;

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
    sendWords = VoiceSendWords();
    shown = ValueNotifier(true);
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
      MultiProvider(
        providers: [
          Provider<SpeechDictation?>.value(value: dictation),
          ListenableProvider<VoiceSendWords?>.value(value: sendWords),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              // As the live page hides it while messages are selected.
              child: ValueListenableBuilder(
                valueListenable: shown,
                builder: (context, visible, child) => Visibility(
                  visible: visible,
                  maintainState: true,
                  child: child!,
                ),
                child: SessionComposer(
                  controller: live.composer,
                  text: live.draft,
                  maxHeight: 600,
                ),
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

  group('a send word (#669)', () {
    final bar = find.byKey(const ValueKey('composer-send-countdown'));

    Future<void> ready(WidgetTester tester, {bool word = true}) async {
      await open(tester);
      if (word) expect(await sendWords.add('câmbio'), isTrue);
    }

    var listening = false;
    setUp(() => listening = false);

    /// Hears [words], not final yet, starting to listen if it does not.
    Future<void> say(WidgetTester tester, String words) async {
      if (!listening) {
        await tester.tap(_mic);
        await tester.pump();
      }
      listening = true;
      dictation.words!(words, false);
      await tester.pump();
    }

    /// Ends the dictation, with its final [words] if any.
    Future<void> finish(
      WidgetTester tester, [
      String? words,
      SpeechDictationEnd end = SpeechDictationEnd.finished,
    ]) async {
      if (words != null) dictation.words!(words, true);
      dictation.end!(end);
      listening = false;
      await tester.pump();
    }

    Future<void> seconds(WidgetTester tester, int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
    }

    testWidgets('stops the mic after a pause, counts down and sends', (
      tester,
    ) async {
      await ready(tester);
      await say(tester, 'fix it câmbio');
      await tester.pump(const Duration(milliseconds: 900));
      // The same words, punctuated again, are nothing new.
      await say(tester, 'Fix it, câmbio...');
      expect(dictation.stops, 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(dictation.stops, 1);
      expect(bar, findsNothing);
      await finish(tester, 'Fix it, câmbio.');
      expect(live.draft.text, 'Fix it');
      expect(bar, findsOneWidget);
      expect(find.text('Sending in 3 s'), findsOneWidget);
      await seconds(tester, 1);
      expect(find.text('Sending in 2 s'), findsOneWidget);
      expect(outbox.drafts, isEmpty);
      await seconds(tester, 2);
      await tester.pumpAndSettle();
      expect(outbox.drafts.single.text, '🎙️ Fix it');
      expect(live.draft.text, isEmpty);
      expect(bar, findsNothing);
      // The mic does not listen again by itself.
      expect(dictation.starts, 1);
    });

    testWidgets('followed by more words is one of them', (tester) async {
      await ready(tester);
      await say(tester, 'o câmbio');
      await tester.pump(const Duration(milliseconds: 600));
      await say(tester, 'o câmbio subiu');
      await seconds(tester, 3);
      expect(dictation.stops, 0);
      await finish(tester, 'o câmbio subiu');
      expect(live.draft.text, 'o câmbio subiu');
      expect(bar, findsNothing);
    });

    testWidgets('that the final words correct sends nothing', (tester) async {
      await ready(tester);
      await say(tester, 'fix the câmbio');
      await seconds(tester, 1);
      expect(dictation.stops, 1);
      await finish(tester, 'fix the cambium');
      expect(live.draft.text, 'fix the cambium');
      await seconds(tester, 4);
      expect(outbox.drafts, isEmpty);
    });

    testWidgets('counts from the last words shown without final ones', (
      tester,
    ) async {
      await ready(tester);
      await say(tester, 'fix it câmbio');
      await finish(tester);
      expect(live.draft.text, 'fix it');
      expect(bar, findsOneWidget);
      await tester.tap(bar);
      // The mic slides back beside Send.
      await tester.pumpAndSettle();

      // The next dictation starts from nothing said before.
      await say(tester, 'now');
      await finish(tester);
      expect(live.draft.text, 'fix it now');
      expect(bar, findsNothing);
    });

    testWidgets('sends text typed before it, marked as spoken', (tester) async {
      await ready(tester);
      await tester.enterText(_field, 'typed');
      await tester.pump();
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'Câmbio.');
      expect(live.draft.text, 'typed');
      expect(live.draft.dictated, isFalse);
      await seconds(tester, 3);
      await tester.pumpAndSettle();
      expect(outbox.drafts.single.text, '🎙️ typed');
    });

    testWidgets('leaves a canceled draft as it was', (tester) async {
      await ready(tester);
      await tester.enterText(_field, 'typed');
      await tester.pump();
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'câmbio');
      await tester.tap(
        find.byKey(const ValueKey('composer-send-countdown-cancel')),
      );
      await seconds(tester, 4);
      expect(outbox.drafts, isEmpty);
      expect(live.draft.text, 'typed');
      await send(tester);
      expect(outbox.drafts.single.text, 'typed');
    });

    testWidgets('sends once when Send is pressed meanwhile', (tester) async {
      await ready(tester);
      await tester.enterText(_field, 'typed');
      await tester.pump();
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'câmbio');
      await tester.tap(_sendButton);
      await seconds(tester, 4);
      await tester.pumpAndSettle();
      expect(outbox.drafts.single.text, '🎙️ typed');
    });

    testWidgets('waits for no one who types, speaks, hides or leaves', (
      tester,
    ) async {
      await ready(tester);
      final ways = <String, Future<void> Function()>{
        'typing': () => tester.enterText(_field, 'fix it now'),
        'the mic': () async {
          await tester.tap(_mic);
          await tester.pump();
          await finish(tester);
        },
        'Escape, with the focus elsewhere': () async {
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        },
        'the + panel': () async {
          await tester.tap(find.byKey(const ValueKey('composer-attach')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('composer-attach')));
          await tester.pumpAndSettle();
        },
        'the background': () async {
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
        },
        'selecting messages': () async {
          shown.value = false;
          await tester.pump();
          await tester.pump();
          shown.value = true;
        },
      };
      for (final MapEntry(key: way, value: act) in ways.entries) {
        live.draft.clear();
        await tester.pump();
        await tester.tap(_mic);
        await tester.pump();
        await finish(tester, 'fix it câmbio');
        expect(bar, findsOneWidget, reason: way);
        await act();
        await tester.pump();
        expect(bar, findsNothing, reason: way);
        await seconds(tester, 4);
        expect(outbox.drafts, isEmpty, reason: way);
        expect(live.draft.text, startsWith('fix it'), reason: way);
      }
    });

    testWidgets('does not count while the app is hidden', (tester) async {
      await ready(tester);
      await tester.tap(_mic);
      await tester.pump();
      const states = [AppLifecycleState.inactive, AppLifecycleState.hidden];
      states.forEach(tester.binding.handleAppLifecycleStateChanged);
      dictation.words!('fix it câmbio', true);
      dictation.end!(SpeechDictationEnd.finished);
      states.reversed.skip(1).forEach(
        tester.binding.handleAppLifecycleStateChanged,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(bar, findsNothing);
      await seconds(tester, 4);
      expect(outbox.drafts, isEmpty);
      expect(live.draft.text, 'fix it');
    });

    testWidgets('canceled with a tap leaves the field its focus', (
      tester,
    ) async {
      await ready(tester);
      await tester.showKeyboard(_field);
      await tester.pumpAndSettle();
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'fix it câmbio');
      final focus = tester.widget<TextField>(_field).focusNode!;
      expect(focus.hasFocus, isTrue);
      await tester.tap(bar);
      await tester.pump();
      expect(bar, findsNothing);
      expect(focus.hasFocus, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('sends nothing under a page or where it cannot send', (
      tester,
    ) async {
      await ready(tester);
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'fix it câmbio');
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold()),
      );
      await seconds(tester, 4);
      expect(outbox.drafts, isEmpty);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(live.draft.text, 'fix it');
      expect(bar, findsNothing);
    });

    testWidgets('after a recording that broke sends nothing', (tester) async {
      await ready(tester);
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'fix it, câmbio.', SpeechDictationEnd.failed);
      expect(bar, findsNothing);
      await seconds(tester, 4);
      expect(outbox.drafts, isEmpty);
      // The word was only cut to send: it comes back as heard.
      expect(live.draft.text, 'fix it, câmbio.');
    });

    testWidgets('is an ordinary word in a command, in the shell, alone, and '
        'before any is chosen', (tester) async {
      await ready(tester, word: false);
      await say(tester, 'fix it câmbio');
      await seconds(tester, 2);
      expect(dictation.stops, 0);
      await finish(tester, 'fix it câmbio');
      expect(live.draft.text, 'fix it câmbio');
      expect(bar, findsNothing);

      expect(await sendWords.add('câmbio'), isTrue);
      for (final before in ['', '/compact']) {
        live.draft.text = before;
        await tester.pump();
        await tester.tap(_mic);
        await tester.pump();
        dictation.words!('câmbio', false);
        await seconds(tester, 2);
        expect(dictation.stops, 0, reason: before);
        await finish(tester, 'câmbio');
        expect(live.draft.text, '$before câmbio'.trim());
        expect(bar, findsNothing, reason: before);
      }

      live.draft.clear();
      final shell = _Shell();
      handle.shellRun = shell;
      await tester.tap(_field);
      await tester.enterText(_field, '!');
      await tester.pumpAndSettle();
      await tester.tap(_mic);
      await tester.pump();
      dictation.words!('ls câmbio', false);
      await seconds(tester, 2);
      expect(dictation.stops, 0);
      await finish(tester, 'ls câmbio');
      await seconds(tester, 4);
      expect(live.draft.text, 'ls câmbio');
      expect(shell.commands, isEmpty);
    });

    testWidgets('waits for a held mic to be let go', (tester) async {
      await ready(tester);
      final press = await tester.startGesture(tester.getCenter(_mic));
      await tester.pump(const Duration(milliseconds: 300));
      expect(dictation.starts, 1);
      dictation.words!('fix it câmbio', false);
      await seconds(tester, 2);
      expect(dictation.stops, 0);
      await press.up();
      await tester.pump();
      expect(dictation.stops, 1);
      await finish(tester, 'fix it câmbio');
      expect(bar, findsOneWidget);
      await tester.tap(bar);
      await tester.pump();
    });

    testWidgets('its countdown fits a small phone and large text', (
      tester,
    ) async {
      await ready(tester);
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      final semantics = tester.ensureSemantics();
      await tester.tap(_mic);
      await tester.pump();
      await finish(tester, 'fix it câmbio');
      expect(tester.takeException(), isNull);
      expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(find.text('Sending in 3 s')),
        isSemantics(isLiveRegion: true, label: 'Sending in 3 s'),
      );
      semantics.dispose();
      await tester.tap(bar);
      await tester.pump();
    });
  });
}
