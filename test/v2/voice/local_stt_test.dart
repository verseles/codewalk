import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:codewalk/features/settings/voice_input_settings_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/voice/local_speech_dictation_io.dart';
import 'package:codewalk/platform/voice/local_stt_engine_io.dart';
import 'package:codewalk/platform/voice/stt_model_installer_io.dart';
import 'package:codewalk/platform/voice/stt_model_store_io.dart';
import 'package:codewalk/platform/voice/stt_worker_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/local_stt.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk/shared/voice/stt_model_catalog.dart';
import 'package:codewalk/shared/voice/tinyasr_catalog.dart';
import 'package:codewalk/shared/voice/voice_dictionary.dart';
import 'package:codewalk/shared/voice/voice_send_words.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:record_platform_interface/record_platform_interface.dart';

import '../storage/storage_fakes.dart';

SttModel _model(Uint8List archive) => SttModel(
  id: 'tiny',
  name: 'Tiny',
  engine: SttEngineKind.sherpa,
  parts: [
    SttModelPart(
      url: Uri.parse('https://github.com/example/tiny.tar.bz2'),
      sha256: sha256.convert(archive).toString(),
      bytes: archive.length,
      packing: SttPacking.tarBz2,
      files: const [
        'encoder.onnx',
        'decoder.onnx',
        'joiner.onnx',
        'tokens.txt',
      ],
    ),
  ],
  license: 'test',
  credit: 'test',
);

Uint8List _tarBz2(Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.add(ArchiveFile.string(key, value));
  }
  return Uint8List.fromList(
    BZip2Encoder().encodeBytes(TarEncoder().encode(archive)),
  );
}

final class _Store implements SttModelStore {
  _Store({bool has = false}) {
    if (has) installedIds.add(parakeetTdtV3.id);
  }

  final installedIds = <String>{};
  bool fail = false;
  bool tinyasr = true;
  Completer<void>? installing;
  int installs = 0;

  @override
  bool supports(SttModel model) =>
      model.engine != SttEngineKind.tinyasr || tinyasr;

  @override
  Future<bool> installed(SttModel model) async =>
      installedIds.contains(model.id);

  @override
  Future<void> install(
    SttModel model, {
    void Function(int received, int total)? onProgress,
  }) async {
    installs++;
    onProgress?.call(model.bytes ~/ 2, model.bytes);
    await installing?.future;
    if (fail) throw const SttInstallException(SttInstallFailure.network);
    onProgress?.call(model.bytes, model.bytes);
    installedIds.add(model.id);
  }

  @override
  void cancel() {}

  @override
  Future<void> remove(SttModel model) async => installedIds.remove(model.id);

  @override
  String directory(SttModel model) => '/models/${model.id}';

  @override
  Future<String?> recorder() async => 'pw-record';

  bool memory = true;
  @override
  Future<bool> fits(SttModel model) async => memory || model.minMemoryKb == 0;
}

/// A controller on a device in [locales], none tinyasr knows by default.
LocalSttController _stt(
  SttModelStore store, {
  V2MetadataStore? metadata,
  List<Locale> locales = const [],
}) =>
    LocalSttController(store, metadata: metadata, deviceLocales: () => locales);

final class _Recorder implements SttRecorder {
  Completer<SttCapture>? opening;
  Object? refuse;
  // Closed by the test, or left to the dictation's cancel.
  // ignore: close_sinks
  StreamController<Uint8List>? audio;
  int closes = 0;

  SttCapture capture(Stream<Uint8List> stream) =>
      SttCapture(stream, () async => closes++);

  @override
  Future<SttCapture> open({required bool Function() abandoned}) async {
    if (refuse case final error?) throw error;
    final pending = opening;
    if (pending != null) return pending.future;
    // ignore: close_sinks
    final controller = audio = StreamController<Uint8List>();
    return capture(controller.stream);
  }
}

/// A `record` plugin whose microphone the test drives.
final class _Plugin extends RecordPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');

  bool allowed = true;
  int? adjustedRate;
  final calls = <String>[];
  RecordConfig? config;
  // Left to the capture's close.
  // ignore: close_sinks
  final audio = StreamController<Uint8List>();
  void Function(RecordConfig config)? _adjusted;
  // ignore: close_sinks
  final states = StreamController<RecordState>.broadcast();
  int adjustedChannels = 1;
  bool silent = false;

  @override
  Stream<RecordState> onStateChanged(String recorderId) => states.stream;

  @override
  Future<void> create(String recorderId) async => calls.add('create');
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      allowed;
  @override
  void setOnConfigChanged(
    String recorderId,
    void Function(RecordConfig config)? handler,
  ) => _adjusted = handler;
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    calls.add('start');
    this.config = config;
    if (adjustedRate case final rate?) {
      _adjusted?.call(
        config.copyWith(sampleRate: rate, numChannels: adjustedChannels),
      );
    }
    // Its close completes only once somebody listens.
    silent ? unawaited(audio.close()) : audio.add(Uint8List(4));
    return audio.stream;
  }

  @override
  Future<void> dispose(String recorderId) async => calls.add('dispose');
}

final class _Dictation implements SpeechDictation {
  int starts = 0, stops = 0, cancels = 0;
  Completer<void>? cancelling;
  void Function(SpeechDictationEnd end)? end;
  @override
  bool get supported => true;
  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) async {
    starts++;
    end = onEnd;
    return true;
  }

  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> cancel() async {
    cancels++;
    await cancelling?.future;
  }
}

/// An engine the test speaks for.
final class _Engine implements LocalSttEngine, SttTake {
  _Engine(this.model, this.after);

  @override
  final SttModel model;
  final Future<bool>? after;
  late void Function(String words) onWords;
  late void Function() onError;
  bool broken = false;
  String? last;
  String? language;
  int bytes = 0;

  @override
  Future<void> warmUp() async {}
  @override
  SttTake take({
    String? language,
    required void Function(String words) onWords,
    required void Function() onError,
  }) {
    this.language = language;
    this.onWords = onWords;
    this.onError = onError;
    bytes = 0;
    return this;
  }

  @override
  Future<bool> dispose() async => true;
  bool odd = false;
  @override
  void add(Uint8List pcm, {required int sampleRate, required int channels}) {
    bytes += pcm.length;
    odd |= pcm.length.isOdd;
  }

  @override
  Future<String> finish() async =>
      broken ? throw StateError('broken') : last ?? 'final $bytes';
  @override
  void cancel() {}
}

/// A worker without a model, slow enough for calls to pile up.
void _worker(SttWorkerSetup setup) => serveStt(setup.$1, (request) {
  final (samples, _) = request as (Float32List, int);
  sleep(const Duration(milliseconds: 100));
  return 'heard ${samples.length}';
}, () {});

({List<SpeechDictationEnd> ends, List<String> words}) _heard() =>
    (ends: <SpeechDictationEnd>[], words: <String>[]);

Future<bool> _start(
  LocalSpeechDictation dictation,
  ({List<SpeechDictationEnd> ends, List<String> words}) heard,
) => dictation.start(
  onWords: (words, _) => heard.words.add(words),
  onLevel: (_) {},
  onEnd: heard.ends.add,
);

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('stt-test'));
  tearDown(() => root.deleteSync(recursive: true));

  test(
    'installs only the model files, flat, from a verified archive',
    () async {
      final bytes = _tarBz2({
        'model/encoder.onnx': 'e',
        'model/decoder.onnx': 'd',
        'model/joiner.onnx': 'j',
        'model/tokens.txt': 't',
        'model/test_wavs/en.wav': 'w',
        '../escape.txt': 'x',
      });
      final model = _model(bytes);
      // Already downloaded: the installer verifies and unpacks it.
      File('${root.path}/tiny.download').writeAsBytesSync(bytes);
      final installer = SttModelInstaller(root);
      final progress = <int>[];
      await installer.install(model, onProgress: (got, _) => progress.add(got));
      expect(await installer.installed(model), isTrue);
      expect(progress, [bytes.length]);
      final names = installer
          .directory(model)
          .listSync()
          .map((e) => e.uri.pathSegments.last)
          .toSet();
      expect(names, {
        'encoder.onnx',
        'decoder.onnx',
        'joiner.onnx',
        'tokens.txt',
      });
      expect(File('${root.parent.path}/escape.txt').existsSync(), isFalse);
      // Nothing else is left behind.
      expect(
        root.listSync().map(
          (e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last,
        ),
        ['tiny'],
      );
      await installer.remove(model);
      expect(await installer.installed(model), isFalse);
      installer.close();
    },
  );

  test('refuses an archive whose digest differs, and drops it', () async {
    final bytes = _tarBz2({'model/encoder.onnx': 'e'});
    final model = _model(bytes);
    final tampered = Uint8List.fromList([...bytes])..[bytes.length - 1] ^= 1;
    File('${root.path}/tiny.download').writeAsBytesSync(tampered);
    final installer = SttModelInstaller(root);
    await expectLater(
      installer.install(model),
      throwsA(
        isA<SttInstallException>().having(
          (e) => e.failure,
          'failure',
          SttInstallFailure.digest,
        ),
      ),
    );
    expect(File('${root.path}/tiny.download').existsSync(), isFalse);
    installer.close();
  });

  test('an archive missing a model file installs nothing', () async {
    final bytes = _tarBz2({'model/encoder.onnx': 'e', 'model/tokens.txt': 't'});
    final model = _model(bytes);
    File('${root.path}/tiny.download').writeAsBytesSync(bytes);
    final installer = SttModelInstaller(root);
    await expectLater(
      installer.install(model),
      throwsA(isA<SttInstallException>()),
    );
    expect(await installer.installed(model), isFalse);
    expect(Directory('${root.path}/tiny.partial').existsSync(), isFalse);
    installer.close();
  });

  test('a download only goes to the release hosts over https', () async {
    final model = SttModel(
      id: 'elsewhere',
      name: 'x',
      engine: SttEngineKind.sherpa,
      parts: [
        SttModelPart(
          url: Uri.parse('https://example.com/model.tar.bz2'),
          sha256: '0' * 64,
          bytes: 10,
          packing: SttPacking.tarBz2,
          files: const ['e'],
        ),
      ],
      license: 'x',
      credit: 'x',
    );
    final installer = SttModelInstaller(root);
    await expectLater(
      installer.install(model),
      throwsA(
        isA<SttInstallException>().having(
          (e) => e.failure,
          'failure',
          SttInstallFailure.host,
        ),
      ),
    );
    installer.close();
  });

  test('raw s16le becomes samples from -1 to 1', () {
    final bytes = Uint8List(6);
    ByteData.sublistView(bytes)
      ..setInt16(0, 0, Endian.little)
      ..setInt16(2, -32768, Endian.little)
      ..setInt16(4, 16384, Endian.little);
    expect(pcm16ToFloat(bytes), [0.0, -1.0, 0.5]);
  });

  test('the controller downloads, fails and removes', () async {
    final store = _Store();
    final c = _stt(store);
    await c.refresh();
    expect(c.stateOf(parakeetTdtV3), LocalSttState.missing);
    expect(c.recorder, 'pw-record');
    store.fail = true;
    await c.download(SttChoice.parakeet);
    expect(c.stateOf(parakeetTdtV3), LocalSttState.failed);
    expect(c.choice, SttChoice.system);
    store.fail = false;
    await c.download(SttChoice.parakeet);
    expect(c.stateOf(parakeetTdtV3), LocalSttState.installed);
    expect(c.choice, SttChoice.parakeet);
    expect(c.progress, 1);
    await c.remove(SttChoice.parakeet);
    expect(c.stateOf(parakeetTdtV3), LocalSttState.missing);
  });

  testWidgets('Settings > Voice input downloads the model on request', (
    tester,
  ) async {
    final store = _Store();
    final c = _stt(store);
    await tester.runAsync(c.refresh);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(body: VoiceInputSettingsPage(controller: c)),
      ),
    );
    await tester.pump();
    expect(find.text(parakeetTdtV3.name), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    // The app's own language is offered first.
    expect(find.text('English'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('voice-input-download-tinyasr')),
    );
    await tester.runAsync(() async {});
    await tester.pump();
    expect(store.installs, 1);
    expect(store.installedIds, {tinyasrModelFor('en')!.id});
    expect(
      find.byKey(const ValueKey('voice-input-remove-tinyasr')),
      findsOneWidget,
    );
    expect(c.choice, SttChoice.tinyasr);

    // Another language needs its own download before the mic can use it.
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Español').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(c.language, 'es');
    expect(find.text('Download it to use it with the mic.'), findsOneWidget);
    // English still takes space.
    expect(
      find.byKey(const ValueKey('voice-input-remove-tinyasr')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('voice-input-choice-system')));
    await tester.runAsync(() async {});
    await tester.pump();
    expect(c.choice, SttChoice.system);
  });

  testWidgets('the dictionary has its own tab, and keeps what is typed', (
    tester,
  ) async {
    late final VoiceDictionary dictionary;
    final c = _stt(_Store());
    await tester.runAsync(() async {
      dictionary = VoiceDictionary();
      for (var i = 0; i < 30; i++) {
        await dictionary.add('palavra $i', 'w$i');
      }
      await c.refresh();
    });
    await tester.pumpWidget(
      ListenableProvider<VoiceDictionary?>.value(
        value: dictionary,
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(body: VoiceInputSettingsPage(controller: c)),
        ),
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('voice-input-credits')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('CC-BY-4.0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('voice-input-tab-dictionary')));
    await tester.pumpAndSettle();
    final heard = find.byKey(const ValueKey('voice-dictionary-heard'));
    await tester.enterText(heard, 'half');
    await tester.tap(find.byKey(const ValueKey('voice-input-tab-recognition')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('voice-input-tab-dictionary')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(heard).controller!.text, 'half');

    // An entry far down comes back to the fields at the top.
    final entry = find.byKey(
      const ValueKey('voice-dictionary-entry-palavra 29'),
    );
    await tester.dragUntilVisible(
      entry,
      find.byKey(const ValueKey('voice-dictionary')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(heard.hitTestable(), findsNothing);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(heard.hitTestable(), findsOneWidget);
    final field = tester.widget<TextField>(heard);
    expect(field.controller!.text, 'palavra 29');
    expect(field.focusNode!.hasFocus, isTrue);
  });

  Future<VoiceSendWords> sendWordsPage(
    WidgetTester tester,
    LocalSttController? c,
  ) async {
    final words = VoiceSendWords();
    if (c != null) await tester.runAsync(c.refresh);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ListenableProvider<VoiceDictionary?>.value(value: VoiceDictionary()),
          ListenableProvider<VoiceSendWords?>.value(value: words),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(body: VoiceInputSettingsPage(controller: c)),
        ),
      ),
    );
    await tester.pump();
    return words;
  }

  testWidgets('send words are picked or written in their own tab (#669)', (
    tester,
  ) async {
    final c = _stt(_Store());
    final words = await sendWordsPage(tester, c);
    await tester.tap(find.byKey(const ValueKey('voice-input-tab-send-words')));
    await tester.pumpAndSettle();
    Finder pick(String word) =>
        find.byKey(ValueKey('voice-send-words-suggestion-$word'));
    for (final word in ['over and out', 'over']) {
      await tester.tap(pick(word));
      await tester.pumpAndSettle();
    }
    expect(words.entries, ['over and out', 'over']);
    await tester.tap(pick('over'));
    await tester.pumpAndSettle();
    expect(words.entries, ['over and out']);

    final field = find.byKey(const ValueKey('voice-send-words-field'));
    final add = find.byKey(const ValueKey('voice-send-words-add'));
    Future<void> write(String word) async {
      await tester.enterText(field, word);
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
    }

    await write('OK');
    expect(find.textContaining('at least 4 letters'), findsOneWidget);
    expect(words.entries, hasLength(1));
    await write('Over and out!');
    expect(words.entries, hasLength(1), reason: 'the same word');
    expect(find.textContaining('at least 4 letters'), findsNothing);
    expect(find.textContaining('ordinary sentence'), findsNothing);
    await write('Thank you');
    // It stays said while the word is there, and names a rarer one.
    expect(find.textContaining('“over and out”'), findsOneWidget);
    await write('Zanzibar');
    expect(words.entries, ['over and out', 'Thank you', 'Zanzibar']);
    expect(find.textContaining('ordinary sentence'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('voice-send-words-own-Thank you')),
        matching: find.byTooltip('Remove'),
      ),
    );
    await tester.pumpAndSettle();
    expect(words.entries, ['over and out', 'Zanzibar']);
    expect(find.textContaining('ordinary sentence'), findsNothing);

    for (var i = 0; !words.full; i++) {
      await words.add('another $i');
    }
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    expect(tester.widget<FilterChip>(pick('over')).onSelected, isNull);
    expect(
      tester.widget<FilterChip>(pick('over and out')).onSelected,
      isNotNull,
    );
  });

  testWidgets('send words say what the chosen recognizer allows (#669)', (
    tester,
  ) async {
    final c = _stt(_Store());
    await sendWordsPage(tester, c);
    await tester.tap(find.byKey(const ValueKey('voice-input-tab-send-words')));
    await tester.pumpAndSettle();
    final afterStop = find.byKey(
      const ValueKey('voice-send-words-after-stop'),
      skipOffstage: false,
    );
    final tryLive = find.byKey(
      const ValueKey('voice-send-words-try-live'),
      skipOffstage: false,
    );
    for (final (choice, stops, live) in [
      (SttChoice.system, false, true),
      (SttChoice.parakeet, true, true),
      (SttChoice.api, true, true),
      (SttChoice.tinyasr, false, false),
    ]) {
      await tester.runAsync(() => c.choose(choice));
      await tester.pumpAndSettle();
      expect(afterStop, stops ? findsOneWidget : findsNothing, reason: '$choice');
      expect(tryLive, live ? findsOneWidget : findsNothing, reason: '$choice');
    }
  });

  testWidgets('without a local model the page is the send words (#669)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await sendWordsPage(tester, null);
    debugDefaultTargetPlatformOverride = null;
    expect(find.byType(TabBar), findsNothing);
    expect(find.byKey(const ValueKey('voice-send-words')), findsOneWidget);
    expect(find.byKey(const ValueKey('voice-dictionary')), findsNothing);
    expect(
      find.byKey(const ValueKey('voice-send-words-try-live')),
      findsNothing,
    );
  });

  group('local dictation (#625)', () {
    test('without the model it asks for setup', () async {
      final recorder = _Recorder();
      final dictation = LocalSpeechDictation(
        _stt(_Store()),
        recorder: recorder,
      );
      final heard = _heard();
      expect(await _start(dictation, heard), isFalse);
      expect(heard.ends, [SpeechDictationEnd.needsSetup]);
    });

    test('a refused microphone says why', () async {
      final recorder = _Recorder()
        ..refuse = const SttCaptureException(SpeechDictationEnd.denied);
      final dictation = LocalSpeechDictation(
        _stt(_Store(has: true)),
        recorder: recorder,
      );
      final heard = _heard();
      expect(await _start(dictation, heard), isFalse);
      expect(heard.ends, [SpeechDictationEnd.denied]);
    });

    test(
      'a stop while it starts ends it, and the late recorder closes',
      () async {
        final opening = Completer<SttCapture>();
        final recorder = _Recorder()..opening = opening;
        final dictation = LocalSpeechDictation(
          _stt(_Store(has: true)),
          recorder: recorder,
        );
        final heard = _heard();
        final started = _start(dictation, heard);
        await Future<void>.delayed(Duration.zero);
        await dictation.stop();
        expect(heard.ends, [SpeechDictationEnd.finished]);
        opening.complete(recorder.capture(const Stream<Uint8List>.empty()));
        expect(await started, isFalse);
        expect(recorder.closes, 1);
        expect(heard.ends, [SpeechDictationEnd.finished]);
      },
    );

    test('a tap writes nothing; audio that dies by itself fails', () async {
      final recorder = _Recorder();
      final dictation = LocalSpeechDictation(
        _stt(_Store(has: true)),
        recorder: recorder,
      );
      var heard = _heard();
      expect(await _start(dictation, heard), isTrue);
      recorder.audio!.add(Uint8List(200));
      await dictation.stop();
      expect(heard.ends, [SpeechDictationEnd.finished]);
      expect(heard.words, isEmpty);

      heard = _heard();
      expect(await _start(dictation, heard), isTrue);
      recorder.audio!.add(Uint8List(200));
      await recorder.audio!.close();
      await Future<void>.delayed(Duration.zero);
      expect(heard.ends, [SpeechDictationEnd.failed]);
    });

    test('words show while the user speaks; a broken engine ends it', () async {
      final recorder = _Recorder();
      final store = _Store(has: true);
      final controller = _stt(store);
      final engines = <_Engine>[];
      final dictation = LocalSpeechDictation(
        controller,
        recorder: recorder,
        engine: (directory, model, {after}) {
          engines.add(_Engine(model, after));
          return engines.last;
        },
      );
      final heard = <(String, bool)>[];
      final ends = <SpeechDictationEnd>[];
      Future<bool> start() => dictation.start(
        onWords: (words, done) => heard.add((words, done)),
        onLevel: (_) {},
        onEnd: ends.add,
      );
      expect(await start(), isTrue);
      recorder.audio!.add(Uint8List(16000));
      await Future<void>.delayed(Duration.zero);
      engines.single.onWords('live');
      await dictation.stop();
      expect(heard, [('live', false), ('final 16000', true)]);
      expect(ends, [SpeechDictationEnd.finished]);

      // The engine breaks while it listens: the mic does not stay deaf.
      expect(await start(), isTrue);
      expect(engines, hasLength(1));
      recorder.audio!.add(Uint8List(16000));
      await Future<void>.delayed(Duration.zero);
      engines.single
        ..broken = true
        ..onError();
      await Future<void>.delayed(Duration.zero);
      expect(ends.last, SpeechDictationEnd.failed);
      expect(recorder.closes, 2);

      // Also before a quarter second of audio, whatever it wrote by then.
      expect(await start(), isTrue);
      recorder.audio!.add(Uint8List(3200));
      await Future<void>.delayed(Duration.zero);
      engines.single
        ..onWords('early')
        ..onError();
      await Future<void>.delayed(Duration.zero);
      expect(ends, hasLength(3));
      expect(ends.last, SpeechDictationEnd.failed);
      expect(heard, hasLength(2));

      // A frame split between chunks is put together again.
      engines.single.broken = false;
      expect(await start(), isTrue);
      recorder.audio!
        ..add(Uint8List(3999))
        ..add(Uint8List(4001));
      await Future<void>.delayed(Duration.zero);
      await dictation.stop();
      expect(engines.single.odd, isFalse);
      expect(heard.last, ('final 8000', true));
      // Another model waits for this one to leave memory.
      await controller.chooseLanguage('pt');
      await controller.download(SttChoice.tinyasr);
      expect(await start(), isTrue);
      expect(engines, hasLength(2));
      expect(engines.last.after, isNotNull);
      expect(engines.last.language, 'pt');
      // Words that showed and were nothing in the end are taken back.
      recorder.audio!.add(Uint8List(16000));
      await Future<void>.delayed(Duration.zero);
      engines.last
        ..onWords('hum')
        ..last = '';
      await dictation.stop();
      expect(heard.skip(3), [('hum', false), ('', true)]);
    });

    test(
      'removing the model lets go of it first; a cancel is no failure',
      () async {
        final store = _Store(has: true);
        final c = _stt(store);
        final order = <String>[];
        c.addReleaser(() async {
          order.add('released');
          return true;
        });
        await c.refresh();
        await c.remove(SttChoice.parakeet);
        expect(order, ['released']);
        expect(c.stateOf(parakeetTdtV3), LocalSttState.missing);

        store.fail = true;
        final download = c.download(SttChoice.parakeet);
        c.cancel();
        await download;
        expect(c.stateOf(parakeetTdtV3), LocalSttState.missing);
      },
    );
  });

  group('capture (#625)', () {
    test('audio that never comes fails, and the source stops', () async {
      var cancelled = false;
      final source = StreamController<Uint8List>(
        onCancel: () => cancelled = true,
      );
      await expectLater(
        flowingCapture(source.stream, wait: const Duration(milliseconds: 20)),
        throwsA(
          isA<SttCaptureException>().having(
            (e) => e.end,
            'end',
            SpeechDictationEnd.failed,
          ),
        ),
      );
      expect(cancelled, isTrue);
      await source.close();
    });

    test('a capture closes its source even when nobody listened', () async {
      var cancelled = false;
      var closed = false;
      final source = StreamController<Uint8List>(
        onCancel: () => cancelled = true,
      );
      source.add(Uint8List(4));
      final capture = await flowingCapture(
        source.stream,
        onClose: () async => closed = true,
      );
      await capture.close();
      expect(cancelled, isTrue);
      expect(closed, isTrue);
      await source.close();
    });

    testWidgets('Windows asks first and reports a blocked microphone', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('codewalk/windows_microphone'),
        (call) async => call.method == 'probe' ? 'denied' : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('codewalk/windows_microphone'),
          null,
        ),
      );
      await expectLater(
        SttRecorder.windows().open(abandoned: () => false),
        throwsA(
          isA<SttCaptureException>().having(
            (e) => e.end,
            'end',
            SpeechDictationEnd.denied,
          ),
        ),
      );
    });
  });

  group('Android and macOS (#637)', () {
    test('the plugin records 16 kHz mono and disposes on close', () async {
      final plugin = _Plugin()
        ..adjustedRate = 48000
        ..adjustedChannels = 2;
      final capture = await SttRecorder.plugin(
        platform: plugin,
      ).open(abandoned: () => false);
      expect(plugin.config!.encoder, AudioEncoder.pcm16bits);
      expect(plugin.config!.sampleRate, 16000);
      expect(plugin.config!.numChannels, 1);
      expect(plugin.config!.androidConfig.manageBluetooth, isFalse);
      // A device that records at another rate says so.
      expect((capture.sampleRate, capture.channels), (48000, 2));
      expect(
        plugin.config!.audioInterruption,
        AudioInterruptionMode.pauseResume,
      );
      expect(plugin.config!.audioRouteChange, AudioRouteChangeMode.follow);
      await capture.close();
      expect(plugin.calls, ['create', 'start', 'dispose']);
    });

    test('a refusal, or a stop meanwhile, records nothing', () async {
      for (final (allowed, abandoned, end) in [
        (false, false, SpeechDictationEnd.denied),
        (true, true, SpeechDictationEnd.finished),
      ]) {
        final plugin = _Plugin()..allowed = allowed;
        await expectLater(
          SttRecorder.plugin(platform: plugin).open(abandoned: () => abandoned),
          throwsA(isA<SttCaptureException>().having((e) => e.end, 'end', end)),
        );
        expect(plugin.calls, ['create', 'dispose']);
      }
    });

    test(
      'a stream that ends before its first chunk is disposed once',
      () async {
        final plugin = _Plugin()..silent = true;
        await expectLater(
          SttRecorder.plugin(platform: plugin).open(abandoned: () => false),
          throwsA(isA<SttCaptureException>()),
        );
        expect(plugin.calls, ['create', 'start', 'dispose']);
      },
    );

    testWidgets('a pause that lasts, or a stop of its own, ends the audio', (
      tester,
    ) async {
      for (final state in [RecordState.pause, RecordState.stop]) {
        final plugin = _Plugin();
        late SttCapture capture;
        unawaited(
          SttRecorder.plugin(
            platform: plugin,
          ).open(abandoned: () => false).then((opened) => capture = opened),
        );
        await tester.pump();
        await tester.pump();
        var ended = false;
        capture.audio.listen((_) {}, onDone: () => ended = true);
        if (state == RecordState.pause) {
          // A short one goes on.
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(seconds: 2));
            plugin.audio.add(Uint8List(4));
            await tester.pump();
          }
          expect(ended, isFalse);
        }
        // macOS says nothing when the microphone goes: no audio is the sign.
        if (state == RecordState.stop) plugin.states.add(state);
        await tester.pump(const Duration(seconds: 4));
        expect(ended, isTrue, reason: '$state');
        await tester.runAsync(capture.close);
        expect(plugin.calls.last, 'dispose');
      }
    });

    test('a stop while the recognizers switch starts nothing', () async {
      final store = _Store();
      final c = _stt(store);
      final local = _Dictation();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, local, native, _Dictation());
      final ends = <SpeechDictationEnd>[];
      Future<bool> start() =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: ends.add);
      await start();
      await c.download(SttChoice.parakeet);
      final switching = native.cancelling = Completer<void>();
      final started = start();
      await dictation.stop();
      switching.complete();
      expect(await started, isFalse);
      expect(local.starts, 0);
      expect(ends, [SpeechDictationEnd.finished]);
    });

    test('a start waits for a handoff an earlier start began', () async {
      final c = _stt(_Store());
      final local = _Dictation();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, local, native, _Dictation());
      Future<bool> start() =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: (_) {});
      await start();
      await c.download(SttChoice.parakeet);
      final switching = native.cancelling = Completer<void>();
      final first = start();
      await Future<void>.delayed(Duration.zero);
      native.cancelling = null;
      final second = start();
      await Future<void>.delayed(Duration.zero);
      expect(local.starts, 0);
      switching.complete();
      expect(await first, isFalse);
      expect(await second, isTrue);
      expect(local.starts, 1);
    });

    test('releases, loads and decodes never overlap', () async {
      final engine = SherpaSttEngine(parakeetTdtV3, const [], worker: _worker);
      final words = engine.transcribe(Float32List(1));
      // Asked while it decodes: it waits for the words.
      final released = engine.dispose();
      // The next dictation, and its own idle release.
      final loaded = engine.warmUp();
      final again = engine.dispose();
      final later = engine.transcribe(Float32List(2));
      expect(await words, 'heard 1');
      expect(await released, isTrue);
      await loaded;
      expect(await again, isTrue);
      expect(await later, 'heard 2');
      expect(await engine.dispose(), isTrue);
    });

    test('a device without a recognizer offers the model', () async {
      final store = _Store();
      final c = _stt(store);
      await c.refresh();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(
        c,
        _Dictation(),
        native,
        _Dictation(),
      );
      final ends = <SpeechDictationEnd>[];
      Future<bool> start() =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: ends.add);
      await start();
      native.end!(SpeechDictationEnd.unavailable);
      store
        ..memory = false
        ..tinyasr = false;
      await c.refresh();
      await start();
      native.end!(SpeechDictationEnd.unavailable);
      expect(ends, [
        SpeechDictationEnd.needsSetup,
        SpeechDictationEnd.unavailable,
      ]);
    });

    test('stereo becomes one channel; a long take gets longer to decode', () {
      final bytes = Uint8List(4);
      ByteData.sublistView(bytes)
        ..setInt16(0, 16384, Endian.little)
        ..setInt16(2, 0, Endian.little);
      expect(pcm16ToFloat(bytes, channels: 2), [0.25]);
      expect(SherpaSttEngine.limitFor(16000, 16000), SttWorker.limit);
      expect(
        SherpaSttEngine.limitFor(180 * 16000, 16000),
        const Duration(minutes: 6),
      );
    });

    test('the model serves once downloaded, the system until then', () async {
      final store = _Store();
      final c = _stt(store);
      final local = _Dictation();
      final native = _Dictation();
      final dictation = ChoosingSpeechDictation(c, local, native, _Dictation());
      Future<void> start() async =>
          dictation.start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: (_) {});
      await start();
      expect((local.starts, native.starts), (0, 1));
      await c.download(SttChoice.parakeet);
      await start();
      // The other recognizer lets go of the microphone first.
      expect((local.starts, native.starts, native.cancels), (1, 1, 1));
      await dictation.stop();
      expect((local.stops, native.stops), (1, 0));
      // Chosen and gone: the local one asks for its model, and the audio
      // never goes to a recognizer the user did not choose (#640).
      await c.remove(SttChoice.parakeet);
      await start();
      expect((native.starts, local.starts), (1, 2));
      await c.choose(SttChoice.system);
      await start();
      expect((native.starts, local.cancels), (2, 1));
    });

    test('what the mic uses is kept; an old Parakeet stays in use', () async {
      final metadata = V2MetadataStore(backend: FakeMetadataBackend());
      final store = _Store(has: true);
      var c = _stt(
        store,
        metadata: metadata,
        locales: const [Locale('pt', 'BR')],
      );
      await c.ready;
      expect(c.choice, SttChoice.parakeet);
      await c.download(SttChoice.tinyasr);
      expect(store.installedIds, contains(tinyasrModelFor('pt')!.id));

      c = _stt(store, metadata: metadata);
      await c.ready;
      expect((c.choice, c.language), (SttChoice.tinyasr, 'pt'));
      // Its removal takes every language's model, and keeps the choice.
      await c.chooseLanguage('ja');
      await c.download(SttChoice.tinyasr);
      await c.remove(SttChoice.tinyasr);
      expect(store.installedIds, {parakeetTdtV3.id});
      expect(c.choice, SttChoice.tinyasr);

      // A language alone is no choice of recognizer.
      final other = V2MetadataStore(backend: FakeMetadataBackend());
      final first = _stt(_Store(), metadata: other);
      await first.chooseLanguage('ja');
      final later = _stt(_Store(has: true), metadata: other);
      await later.ready;
      expect((later.choice, later.language), (SttChoice.parakeet, 'ja'));
    });

    test(
      'a choice that cannot run or be read never becomes the system',
      () async {
        final metadata = V2MetadataStore(backend: FakeMetadataBackend());
        final store = _Store();
        final made = _stt(store, metadata: metadata);
        await made.download(SttChoice.tinyasr);

        Future<(int, int, SpeechDictationEnd?)> tap(
          LocalSttController c,
        ) async {
          final native = _Dictation();
          final ends = <SpeechDictationEnd>[];
          final recorder = _Recorder();
          final local = LocalSpeechDictation(c, recorder: recorder);
          await ChoosingSpeechDictation(
            c,
            local,
            native,
            _Dictation(),
          ).start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: ends.add);
          return (native.starts, recorder.closes, ends.firstOrNull);
        }

        // The files are here, the library is not.
        store.tinyasr = false;
        final c = _stt(store, metadata: metadata);
        expect(await tap(c), (0, 0, SpeechDictationEnd.needsSetup));
        expect(c.choices, isNot(contains(SttChoice.tinyasr)));

        await metadata.write(LocalSttController.settingsKey, '{oops');
        final broken = _stt(_Store(), metadata: metadata);
        expect(await tap(broken), (0, 0, SpeechDictationEnd.needsSetup));
        // Nor does an installed model stand in, and a language alone does not
        // take the record's place; a choice does.
        for (final record in ['{oops', '{"engine":"later"}']) {
          await metadata.write(LocalSttController.settingsKey, record);
          final installed = _Store(has: true);
          final c = _stt(installed, metadata: metadata);
          expect(await tap(c), (0, 0, SpeechDictationEnd.needsSetup));
          expect(c.selected, isNull);
          await c.chooseLanguage('ja');
          expect(await metadata.read(LocalSttController.settingsKey), record);
          expect(await tap(c), (0, 0, SpeechDictationEnd.needsSetup));
          await c.choose(SttChoice.parakeet);
          expect((c.selected, c.usable), (SttChoice.parakeet, true));
          final again = _stt(installed, metadata: metadata);
          await again.ready;
          expect((again.choice, again.language), (SttChoice.parakeet, 'ja'));
        }
        await metadata.write(LocalSttController.settingsKey, '{oops');
        // Read again once it can be.
        await metadata.write(
          LocalSttController.settingsKey,
          '{"engine":"system"}',
        );
        expect((await tap(broken)).$1, 0);
        expect(broken.choice, SttChoice.system);
        expect((await tap(broken)).$1, 1);
      },
    );

    test('tinyasr is the default in a language it knows, and a tap on the mic '
        'downloads it', () async {
      final store = _Store()..installing = Completer<void>();
      final c = _stt(
        store,
        locales: const [Locale('eo'), Locale('pt', 'BR'), Locale('en')],
      );
      await c.ready;
      expect((c.choice, c.language), (SttChoice.tinyasr, 'pt'));
      // Nothing is downloaded until the mic is used.
      expect(store.installs, 0);
      final native = _Dictation();
      Future<SpeechDictationEnd> tap() async {
        final ends = <SpeechDictationEnd>[];
        await ChoosingSpeechDictation(
          c,
          LocalSpeechDictation(c, recorder: _Recorder()),
          native,
          _Dictation(),
        ).start(onWords: (_, _) {}, onLevel: (_) {}, onEnd: ends.add);
        return ends.single;
      }

      expect(await tap(), SpeechDictationEnd.downloading);
      expect(c.downloading, isTrue);
      // A tap meanwhile opens the page, which can cancel it.
      expect(await tap(), SpeechDictationEnd.needsSetup);
      store.installing!.complete();
      while (c.downloading) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(store.installs, 1);
      expect(store.installedIds, {tinyasrModelFor('pt')!.id});
      expect(c.usable, isTrue);
      expect(native.starts, 0);

      // One that failed is asked for again by the next tap.
      final failing = _Store()..fail = true;
      final f = _stt(failing, locales: const [Locale('pt')]);
      await f.ready;
      expect(f.prepare(), isTrue);
      while (f.downloading) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(f.stateOf(f.model!), LocalSttState.failed);
      expect(f.prepare(), isTrue);

      // A choice made while it downloads stays, and is the one kept.
      final metadata = V2MetadataStore(backend: FakeMetadataBackend());
      final slow = _Store()..installing = Completer<void>();
      final m = _stt(slow, metadata: metadata, locales: const [Locale('pt')]);
      await m.ready;
      expect(m.prepare(), isTrue);
      await m.choose(SttChoice.system);
      slow.installing!.complete();
      while (m.downloading) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(slow.installedIds, hasLength(1));
      expect(m.choice, SttChoice.system);
      final reopened = _stt(slow, metadata: metadata);
      await reopened.ready;
      expect(reopened.choice, SttChoice.system);

      // Without a language it knows, the page asks for one.
      final unknown = _stt(_Store(), locales: const [Locale('eu')]);
      await unknown.choose(SttChoice.tinyasr);
      await unknown.ready;
      expect(unknown.prepare(), isFalse);
      await unknown.chooseLanguage('es');
      expect(unknown.prepare(), isTrue);

      // A large model is never downloaded by itself.
      final big = _stt(_Store(), locales: const [Locale('pt')]);
      await big.choose(SttChoice.parakeet);
      await big.ready;
      expect(big.prepare(), isFalse);
    });

    test('a dictation that starts as a model goes finds it gone', () async {
      final store = _Store(has: true);
      final c = _stt(store);
      await c.ready;
      final removed = c.remove(SttChoice.parakeet);
      final heard = _heard();
      final started = _start(
        LocalSpeechDictation(c, recorder: _Recorder()),
        heard,
      );
      expect(await started, isFalse);
      expect(heard.ends, [SpeechDictationEnd.needsSetup]);
      await removed;
      expect(c.removing, isFalse);
    });

    test('a choice made while a model downloads is replaced by it once in; '
        'one download runs at a time', () async {
      final store = _Store()..installing = Completer<void>();
      final c = _stt(store);
      await c.ready;
      final download = c.download(SttChoice.tinyasr);
      await Future<void>.delayed(Duration.zero);
      final model = tinyasrModelFor(c.language)!;
      expect(c.stateOf(model), LocalSttState.downloading);
      await c.download(SttChoice.parakeet);
      await c.remove(SttChoice.tinyasr);
      expect(store.installs, 1);
      // A look meanwhile does not undo it.
      final look = c.refresh();
      store.installing!.complete();
      await download;
      await look;
      expect(c.stateOf(model), LocalSttState.installed);
      expect(c.choice, SttChoice.tinyasr);
    });

    test('a phone under 6 GB does not fit the model', () {
      final needed = parakeetTdtV3.minMemoryKb;
      expect(
        memoryFits('MemTotal:        5597132 kB\nMemFree: 1 kB', needed),
        isTrue,
      );
      expect(memoryFits('MemTotal:        3870000 kB\n', needed), isFalse);
      expect(memoryFits('nothing', needed), isTrue);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
      testWidgets('Settings says what the mic does meanwhile ($platform)', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        final c = _stt(_Store()..memory = false);
        await tester.runAsync(c.refresh);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(body: VoiceInputSettingsPage(controller: c)),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('voice-input-choice-system')),
          platform == TargetPlatform.android ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('voice-input-low-memory')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voice-input-download-parakeet')),
          findsNothing,
        );
        // The small model has no such need.
        expect(
          find.byKey(const ValueKey('voice-input-download-tinyasr')),
          findsOneWidget,
        );
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
