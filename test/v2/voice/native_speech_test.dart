import 'dart:async';

import 'package:codewalk/features/settings/read_aloud_settings_page.dart';
import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/voice/native_speech_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

final class _Native implements NativeSpeechEngine {
  @override
  bool available = true;
  final calls = <Map<String, Object?>>[];
  SpeechException? failure;
  Completer<void>? gate;

  @override
  Future<List<SpeechVoice>> voices() async => const [
    SpeechVoice(id: 'offline', label: 'Offline', locale: 'en-US'),
  ];

  @override
  Future<bool> openSettings() async => true;

  @override
  Future<void> speak(
    String text, {
    String? voice,
    String? language,
    required double rate,
    required double pitch,
    bool resume = false,
  }) async {
    calls.add({
      'text': text,
      'voice': voice,
      'language': language,
      'rate': rate,
      'pitch': pitch,
      'resume': resume,
    });
    await gate?.future;
    if (failure case final error?) throw error;
  }

  @override
  Future<void> stop() async {
    gate?.complete();
    gate = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MethodChannelNativeSpeech', () {
    const channel = MethodChannel(kSpeechChannelName);
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'init' => true,
              'voices' => [
                {'id': 'offline', 'label': 'Offline', 'locale': 'en-US'},
              ],
              'openSettings' => true,
              'speak' => {
                'ended': calls.where((c) => c.method == 'speak').length > 1,
                'index': 1,
              },
              'stop' => null,
              _ => throw MissingPluginException(),
            };
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('CJK and oversized text split into stable utterances', () {
      expect(splitSentences('第一句。第二句！第三句？'), ['第一句。', '第二句！', '第三句？']);
      final parts = splitSentences('字' * 4001);
      expect(parts.map((part) => part.runes.length), [3500, 501]);
      expect(parts.join(), '字' * 4001);
      final emoji = splitSentences('😀' * 2000);
      expect(emoji.every((part) => part.length <= 3500), isTrue);
      expect(emoji.join(), '😀' * 2000);
    });

    test(
      'lists native voices, resumes by sentence and opens settings',
      () async {
        final engine = MethodChannelNativeSpeech(channel: channel);
        await pumpEventQueue();
        expect(engine.available, isTrue);
        expect((await engine.voices()).single.id, 'offline');
        expect(await engine.openSettings(), isTrue);
        await engine.speak(
          'One. Two.',
          language: 'en-US',
          rate: 0.5,
          pitch: 1.2,
        );
        await engine.speak(
          'One. Two.',
          language: 'en-US',
          rate: 0.5,
          pitch: 1.2,
          resume: true,
        );
        final speaks = calls.where((call) => call.method == 'speak').toList();
        expect(speaks.first.arguments['from'], 0);
        expect(speaks.last.arguments['from'], 1);
        expect(speaks.last.arguments['sentences'], ['One.', 'Two.']);
        expect(engineRate(0), 0.5);
        expect(engineRate(0.5), 1);
        expect(engineRate(1), 2);
      },
    );

    test('an older completion cannot move a newer reading index', () async {
      final pending = <Completer<Map<String, Object?>>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'init') return true;
            if (call.method == 'speak') {
              final completer = Completer<Map<String, Object?>>();
              pending.add(completer);
              return completer.future;
            }
            return null;
          });
      final engine = MethodChannelNativeSpeech(channel: channel);
      await pumpEventQueue();
      final first = engine.speak('First. One.', rate: 0.5, pitch: 1);
      final second = engine.speak('Second. Two.', rate: 0.5, pitch: 1);
      await pumpEventQueue();
      pending[1].complete({'ended': false, 'index': 2});
      await second;
      pending[0].complete({'ended': false, 'index': 1});
      await first;
      final third = engine.speak(
        'Second. Two.',
        rate: 0.5,
        pitch: 1,
        resume: true,
      );
      await pumpEventQueue();
      expect(pending, hasLength(3));
      expect(calls.last.arguments['from'], 2);
      pending[2].complete({'ended': true, 'index': 2});
      await third;
    });

    test('stop preserves the paused sentence for resume', () async {
      final pending = <Completer<Map<String, Object?>>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'init') return true;
            if (call.method == 'speak') {
              final completer = Completer<Map<String, Object?>>();
              pending.add(completer);
              return completer.future;
            }
            return null;
          });
      final engine = MethodChannelNativeSpeech(channel: channel);
      await pumpEventQueue();
      final first = engine.speak('One. Two. Three.', rate: 0.5, pitch: 1);
      await pumpEventQueue();
      final stopped = engine.stop();
      pending.single.complete({'ended': false, 'index': 2});
      await stopped;
      await first;
      final resumed = engine.speak(
        'One. Two. Three.',
        rate: 0.5,
        pitch: 1,
        resume: true,
      );
      await pumpEventQueue();
      expect(calls.last.arguments['from'], 2);
      pending[1].complete({'ended': true, 'index': 2});
      await resumed;
    });

    test('a stop during init prevents the queued utterance', () async {
      final initializing = Completer<bool>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'init') return initializing.future;
            return null;
          });
      final engine = MethodChannelNativeSpeech(channel: channel);
      final speaking = engine.speak('Never heard.', rate: 0.5, pitch: 1);
      await engine.stop();
      initializing.complete(true);
      await speaking;
      expect(calls.where((call) => call.method == 'speak'), isEmpty);
    });
  });

  group('ReadAloudController with a device engine', () {
    late _Native native;
    late FakeSynth synth;
    late FakePlayer player;
    late ReadAloudController controller;

    setUp(() {
      native = _Native();
      synth = FakeSynth();
      player = FakePlayer();
      controller = ReadAloudController(
        metadata: V2MetadataStore(backend: FakeMetadataBackend()),
        keys: MemorySpeechKeys(),
        synthesizer: (_) => synth,
        native: native,
        locale: () => 'en-US',
        player: player,
      );
    });

    tearDown(() => controller.dispose());

    test(
      'Edge stays the default; pause resumes native at its sentence',
      () async {
        expect(controller.settings.provider, SpeechProvider.edge);
        expect(controller.providers, contains(SpeechProvider.system));
        await controller.update(
          controller.settings.copyWith(provider: SpeechProvider.system),
        );
        native.gate = Completer<void>();
        final reading = controller.read('a', 'One. Two.');
        await pumpEventQueue();
        await controller.pause();
        final resumed = controller.resume();
        await pumpEventQueue();
        expect(native.calls.map((call) => call['resume']), [false, true]);
        expect(await reading, isNull);
        expect(await resumed, isNull);
        expect(native.calls.last['language'], 'en-US');
        expect(synth.requests, isEmpty);
      },
    );

    test('resume preserves the exact normalized markup text', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      native.gate = Completer<void>();
      final reading = controller.read('a', 'Use `<Type>` first. Next.');
      await pumpEventQueue();
      await controller.pause();
      final resumed = controller.resume();
      await pumpEventQueue();
      expect(native.calls, hasLength(2));
      expect(native.calls.last['text'], native.calls.first['text']);
      expect(native.calls.last['resume'], isTrue);
      await reading;
      await resumed;
    });

    test('another audio interrupts native read aloud too', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      native.gate = Completer<void>();
      final reading = controller.read('a', 'Native reading.');
      await pumpEventQueue();
      player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.playing,
        ),
      );
      await pumpEventQueue();
      expect(controller.active, isNull);
      expect(await reading, isNull);
    });

    test('a native failure never falls back to a cloud provider', () async {
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      native.failure = const SpeechException(SpeechFailure.notConfigured);
      expect(await controller.read('a', 'Hello'), SpeechFailure.notConfigured);
      expect(synth.requests, isEmpty);
      expect(await controller.openNativeSettings(), isTrue);
    });

    testWidgets('settings show offline privacy, pitch and Android guidance', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.system),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<ReadAloudController?>.value(
          value: controller,
          child: const MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(body: ReadAloudSettingsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('read_aloud_pitch')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('read_aloud_device_settings')),
        findsOneWidget,
      );
      expect(find.textContaining('never leaves'), findsOneWidget);
    });
  });
}
