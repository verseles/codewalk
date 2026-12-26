import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/sessions/message_action_bar.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/features/settings/read_aloud_settings_page.dart';
import 'package:codewalk/features/voice/read_aloud_actions.dart';
import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/nvidia_tts_models.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:codewalk/shared/widgets/app_indeterminate_progress.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

// #541: Read aloud in the message bar, its controls and its settings.

const _session = SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_1');

AssistantText _agent(String text) => AssistantText(
  meta: ItemMeta(
    id: const ItemId('test/a'),
    generation: 'test',
    status: const OpenValue.known(ItemStatus.completed),
    source: SourceProvenance(
      harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
      version: '2.0.22',
      nativeType: 'test',
    ),
  ),
  text: text,
  complete: true,
);

void main() {
  late FakeSynth synth;
  late FakePlayer player;
  late MemorySpeechKeys keys;
  late FakeMetadataBackend backend;
  late ReadAloudController controller;

  setUp(() {
    synth = FakeSynth();
    player = FakePlayer();
    keys = MemorySpeechKeys();
    backend = FakeMetadataBackend();
    controller = ReadAloudController(
      metadata: V2MetadataStore(backend: backend),
      keys: keys,
      synthesizer: (provider) =>
          provider == SpeechProvider.system ? null : synth,
      locale: () => 'en-US',
      player: player,
    );
  });

  tearDown(() => controller.dispose());

  Widget app(Widget child) =>
      ChangeNotifierProvider<ReadAloudController?>.value(
        value: controller,
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      );

  testWidgets('the pill pauses while the audio is prepared (#667)', (
    tester,
  ) async {
    final gate = synth.gate = Completer<void>();
    for (final large in [false, true]) {
      await tester.pumpWidget(
        app(ReadAloudPill(session: _session, large: large)),
      );
    }
    unawaited(
      controller.read(readAloudKey(_session, const ItemId('a')), 'Hello'),
    );
    await tester.pump();
    final pause = find.byKey(const ValueKey('read-aloud-pause'));
    expect(find.byType(AppIndeterminateRing), findsOneWidget);
    expect(tester.getSize(pause), const Size.square(72));
    expect(
      tester.getSize(find.byKey(const ValueKey('read-aloud-stop'))),
      const Size.square(72),
    );
    await tester.tap(pause);
    await tester.pump();
    gate.complete();
    await tester.pump();
    expect(player.played, isEmpty);
    await tester.tap(find.byKey(const ValueKey('read-aloud-resume')));
    await tester.pumpAndSettle();
    expect(player.played, hasLength(1));
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('the bar reads a message, and the pill pauses and stops it', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Column(
          children: [
            Builder(
              builder: (context) => SessionTimelineTile(
                item: _agent('Hello there'),
                actions: [
                  ?readAloudAction(context, _session, _agent('Hello there')),
                ],
              ),
            ),
            const Spacer(),
            const ReadAloudPill(session: _session),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('read-aloud-pill')), findsNothing);
    await tester.tap(find.text('Hello there'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.tap(find.byKey(const ValueKey('message-action-readAloud')));
    await tester.pumpAndSettle();
    expect(synth.requests.single.text, 'Hello there');
    expect(find.byKey(const ValueKey('read-aloud-pill')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('read-aloud-pause')));
    await tester.pumpAndSettle();
    expect(controller.phase, ReadAloudPhase.paused);
    expect(find.byKey(const ValueKey('read-aloud-resume')), findsOneWidget);
    // The message's bar now offers Stop reading.
    await tester.tap(find.text('Hello there'));
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout);
    await tester.longPress(
      find.byKey(const ValueKey('message-action-readAloud')),
    );
    await tester.pump();
    expect(find.text('Stop reading'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.tapAt(const Offset(5, 590));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('read-aloud-stop')));
    await tester.pumpAndSettle();
    expect(controller.active, isNull);
    expect(find.byKey(const ValueKey('read-aloud-pill')), findsNothing);
  });

  testWidgets('a dictated message is read without its mark (#659)', (
    tester,
  ) async {
    MessageAction? read;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            read = readAloudAction(
              context,
              _session,
              UserInput(
                meta: _agent('').meta,
                text: '🎙️ Hello there',
                delivery: const OpenValue.known(DeliveryState.delivered),
                confirmed: true,
              ),
            );
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    read!.onSelected(tester.element(find.byType(SizedBox).first));
    await tester.pumpAndSettle();
    expect(synth.requests.single.text, 'Hello there');
    await controller.stop();
  });

  testWidgets('switched off, messages offer no Read aloud', (tester) async {
    await controller.update(controller.settings.copyWith(enabled: false));
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => SessionTimelineTile(
            item: _agent('Hello there'),
            actions: [
              ?readAloudAction(context, _session, _agent('Hello there')),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Hello there'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('message-action-readAloud')),
      findsNothing,
    );
  });

  testWidgets('settings choose the service and keep its key secure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('read_aloud_provider_system')),
      findsNothing,
    );
    expect(find.textContaining('Microsoft'), findsWidgets);
    expect(find.byKey(const ValueKey('read_aloud_api_key')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('read_aloud_provider_openAi')));
    await tester.pumpAndSettle();
    expect(controller.settings.provider, SpeechProvider.openAi);
    await tester.enterText(
      find.byKey(const ValueKey('read_aloud_api_key')),
      'sk-test',
    );
    await tester.tap(find.byKey(const ValueKey('read_aloud_api_key_save')));
    await tester.pumpAndSettle();
    expect(
      await keys.read(speechKeyScope(SpeechProvider.openAi, null)),
      'sk-test',
    );
    expect(
      backend.values.values.whereType<String>().any((v) => v.contains('sk-')),
      isFalse,
    );
    expect(find.text('A key is saved on this device'), findsOneWidget);
    // The test reads the phrase with the chosen service.
    await tester.tap(find.byKey(const ValueKey('read_aloud_test')));
    await tester.pumpAndSettle();
    expect(synth.requests.last.text, 'Hello! This is how messages will sound.');
    expect(synth.requests.last.apiKey, 'sk-test');
  });
  testWidgets('an address typed but not confirmed still counts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await keys.write(
      speechKeyScope(SpeechProvider.openAi, 'https://tts.example'),
      'sk-test',
    );
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('read_aloud_provider_openAi')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('read_aloud_base_url')),
      'https://tts.example',
    );
    // Test voice right away, with no Enter.
    await tester.tap(find.byKey(const ValueKey('read_aloud_test')));
    await tester.pumpAndSettle();
    expect(controller.settings.baseUrl, 'https://tts.example');
    expect(synth.requests.last.settings.baseUrl, 'https://tts.example');
    // While it reads, the button stops it.
    await tester.tap(find.byKey(const ValueKey('read_aloud_test_stop')));
    await tester.pumpAndSettle();
    expect(controller.active, isNull);
    // An address in the clear beyond the network is flagged once left.
    await tester.enterText(
      find.byKey(const ValueKey('read_aloud_base_url')),
      'http://tts.example',
    );
    await tester.tap(find.byKey(const ValueKey('read_aloud_model')));
    await tester.pumpAndSettle();
    expect(
      find.text('Use https for addresses outside this device or network'),
      findsOneWidget,
    );
  });

  testWidgets('another NVIDIA server starts with no voice or model (#706)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await keys.write(SpeechProvider.nim.name, 'saved-with-no-address');
    await controller.update(
      controller.settings.copyWith(
        provider: SpeechProvider.nim,
        baseUrl: 'http://10.0.0.2:9000',
        voice: 'English-US.Female-1',
        model: 'mine',
      ),
    );
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    final address = find.byKey(const ValueKey('read_aloud_base_url'));
    final phrase = find.byKey(const ValueKey('read_aloud_test'));
    // Another path of the same server keeps them.
    await tester.enterText(address, 'http://10.0.0.2:9000/tts');
    await tester.tap(phrase);
    await tester.pumpAndSettle();
    expect(controller.settings.voice, 'English-US.Female-1');
    expect(controller.settings.model, 'mine');
    await controller.stop();
    await tester.pumpAndSettle();
    await tester.enterText(address, '');
    await tester.tap(phrase);
    await tester.pumpAndSettle();
    await controller.stop();
    await tester.pumpAndSettle();
    final settings = controller.settings;
    expect(
      (settings.baseUrl, settings.voice, settings.model),
      (null, null, null),
    );
    expect(find.text('mine'), findsNothing);
    // A key saved with no address is not taken for NVIDIA's own.
    expect(find.text('A key is saved on this device'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('read_aloud_api_key')),
      'nvapi-test',
    );
    await tester.tap(find.byKey(const ValueKey('read_aloud_api_key_save')));
    await tester.pumpAndSettle();
    expect(
      await keys.read(speechKeyScope(SpeechProvider.nim, null)),
      'nvapi-test',
    );
    expect(await keys.read(SpeechProvider.nim.name), isNull);
  });

  testWidgets('NVIDIA offers its models and always its voices (#733)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Finder by(String key) => find.byKey(ValueKey(key));
    synth.listed = [
      for (final m in nvidiaTtsModels) (id: m.id, label: m.label),
    ];
    // Saved before there was a choice of models.
    await controller.update(
      controller.settings.copyWith(
        provider: SpeechProvider.nim,
        voice: 'English-US.Female-1',
        model: 'typed-by-hand',
      ),
    );
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Magpie TTS Multilingual'), findsOneWidget);
    expect(by('read_aloud_model'), findsNothing);
    expect(by('read_aloud_base_url'), findsOneWidget);
    Future<void> pick(String model) async {
      await tester.tap(by('read_aloud_models'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(model).last);
      await tester.pumpAndSettle();
    }

    // The same model keeps its voice, whatever its name; another one has its own.
    await pick('Magpie TTS Multilingual');
    expect(controller.settings.model, nvidiaMagpie.id);
    expect(controller.settings.voice, 'English-US.Female-1');
    await pick('Chatterbox Multilingual (Resemble AI)');
    expect(controller.settings.model, nvidiaChatterbox.id);
    expect(controller.settings.voice, isNull);

    // The list cannot be read: the documented voices, and why.
    synth.voicesFailure = const SpeechException(SpeechFailure.noAccess);
    await tester.tap(by('read_aloud_voice'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load the voices'), findsOneWidget);
    expect(find.textContaining('may not have this voice'), findsOneWidget);
    expect(find.textContaining('voices the service documents'), findsOneWidget);
    await tester.enterText(by('searchable_picker_search'), 'pt-BR');
    await tester.pumpAndSettle();
    synth.failure = const SpeechException(SpeechFailure.noAccess);
    await tester.tap(find.text('Chatterbox-Multilingual.pt-BR.Male · pt-BR'));
    await tester.pumpAndSettle();
    expect(controller.settings.voice, 'Chatterbox-Multilingual.pt-BR.Male');
    // The test that follows says its cause too.
    expect(find.textContaining('may not have this voice'), findsOneWidget);
    synth.voicesFailure = null;
    await tester.tap(by('read_aloud_voice'));
    await tester.pumpAndSettle();
    expect(find.text('Voice one · en-US'), findsOneWidget);
    expect(find.textContaining('Could not load the voices'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // One's own server: its free model field, and none of NVIDIA's voices.
    await tester.enterText(by('read_aloud_base_url'), 'http://10.0.0.2:9000');
    await tester.tap(by('read_aloud_models'));
    await tester.pumpAndSettle();
    expect(by('searchable_picker_search'), findsNothing);
    expect(by('read_aloud_models'), findsNothing);
    expect(by('read_aloud_model'), findsOneWidget);
    expect(controller.settings.model, isNull);
    synth.voicesFailure = const SpeechException(SpeechFailure.unauthorized);
    await tester.tap(by('read_aloud_voice'));
    await tester.pumpAndSettle();
    expect(find.textContaining('refused the key'), findsOneWidget);
    expect(find.textContaining('voices the service documents'), findsNothing);
    expect(find.textContaining('Magpie'), findsNothing);
  });

  testWidgets('models of another address are never applied (#733)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Finder by(String key) => find.byKey(ValueKey(key));
    synth.listed = [
      for (final m in nvidiaTtsModels) (id: m.id, label: m.label),
    ];
    await controller.update(
      controller.settings.copyWith(provider: SpeechProvider.nim),
    );
    final hosted = controller.settings;
    final own = hosted.copyWith(baseUrl: 'http://10.0.0.2:9000');
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    // Left while the list loads: it does not open.
    synth.listing = Completer();
    await tester.tap(by('read_aloud_models'));
    await tester.pump();
    await tester.enterText(by('read_aloud_base_url'), own.baseUrl!);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(controller.settings, own);
    synth.listing!.complete();
    synth.listing = null;
    await tester.pumpAndSettle();
    expect(by('searchable_picker_search'), findsNothing);
    // Left while it is open: a choice is dropped.
    await tester.enterText(by('read_aloud_base_url'), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(by('read_aloud_models'));
    await tester.pumpAndSettle();
    await controller.update(own);
    await tester.tap(find.text(nvidiaChatterbox.label));
    await tester.pumpAndSettle();
    expect(controller.settings, own);
  });

  testWidgets('Gemini asks for the key alone and lists its models (#707)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    Finder by(String key) => find.byKey(ValueKey(key));
    await tester.tap(by('read_aloud_provider_gemini'));
    await tester.pumpAndSettle();
    expect(
      find.text('The message text goes to Google Gemini.'),
      findsOneWidget,
    );
    expect(by('read_aloud_base_url'), findsNothing);
    expect(by('read_aloud_model'), findsNothing);
    expect(by('read_aloud_speed'), findsNothing);
    expect(tester.widget<ListTile>(by('read_aloud_models')).onTap, isNull);
    expect(find.text('gemini-3.8-flash-lite-tts'), findsOneWidget);
    await tester.enterText(by('read_aloud_api_key'), 'a-key');
    await tester.tap(by('read_aloud_api_key_save'));
    await tester.pumpAndSettle();
    // A list that cannot be read is said, and nothing changes.
    await tester.tap(by('read_aloud_models'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not load the models\nCould not reach the voice service'),
      findsOneWidget,
    );
    synth.listed = [(id: 'gemini-x-tts', label: 'Gemini X TTS')];
    await tester.tap(by('read_aloud_models'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini X TTS'));
    await tester.pumpAndSettle();
    expect(controller.settings.model, 'gemini-x-tts');
    // Another choice of the page keeps it.
    await tester.tap(by('read_aloud_test'));
    await tester.pumpAndSettle();
    expect(synth.requests.last.settings.model, 'gemini-x-tts');
    expect(synth.requests.last.apiKey, 'a-key');
    await controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('OpenRouter shows what the model takes (#708)', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    synth
      ..takes = (voices: false, instructions: true, speed: null)
      ..listed = [(id: 'a/b', label: 'A B')];
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    Finder by(String key) => find.byKey(ValueKey(key));
    await tester.tap(by('read_aloud_provider_openRouter'));
    await tester.pumpAndSettle();
    expect(by('read_aloud_voice'), findsNothing);
    expect(by('read_aloud_speed'), findsNothing);
    expect(find.textContaining('settings/privacy'), findsOneWidget);
    // One of the suggestions, then the user's own words.
    await tester.tap(by('read_aloud_style_pick'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deep natural male'));
    await tester.pumpAndSettle();
    expect(controller.settings.instructions, 'Deep natural male');
    await tester.enterText(by('read_aloud_style'), 'whispering');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(controller.settings.instructions, 'whispering');
    expect(
      ReadAloudSettings.decode(jsonEncode(controller.settings.toJson())),
      controller.settings,
    );
    // The list needs no key; another model has other voices.
    await controller.update(controller.settings.copyWith(voice: 'old'));
    synth.takes = (
      voices: true,
      instructions: false,
      speed: (min: 0.7, max: 1.2),
    );
    await tester.tap(by('read_aloud_models'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A B'));
    await tester.pumpAndSettle();
    expect(controller.settings.model, 'a/b');
    expect(controller.settings.voice, isNull);
    expect(by('read_aloud_voice'), findsOneWidget);
    expect(by('read_aloud_speed'), findsOneWidget);
    expect(by('read_aloud_style'), findsNothing);
    final slider = tester.widget<Slider>(by('read_aloud_speed'));
    expect(slider.semanticFormatterCallback!(1), '1.2×');
    // A catalog that cannot be read hides them and says so, until it can.
    synth.takes = null;
    await controller.update(controller.settings.copyWith(model: 'c/d'));
    await tester.pumpAndSettle();
    expect(by('read_aloud_voice'), findsNothing);
    expect(find.textContaining('Could not load the models'), findsOneWidget);
    synth.takes = (voices: true, instructions: false, speed: null);
    await tester.tap(by('read_aloud_models'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(by('read_aloud_voice'), findsOneWidget);
    expect(find.textContaining('Could not load the models'), findsNothing);
  });

  testWidgets('leaving settings ends the voice test', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const ReadAloudSettingsPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('read_aloud_test')));
    await tester.pumpAndSettle();
    expect(controller.active, ReadAloudController.testKey);
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpAndSettle();
    expect(controller.active, isNull);
  });
}
