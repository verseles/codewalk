import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk/features/voice/read_aloud_actions.dart';
import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

// #541: one reading at a time, cached, with no provider swap on failure.

final class FakeSynth implements SpeechSynthesizer, SpeechModelLister {
  List<({String id, String label})>? listed;
  SpeechModelTraits? takes;

  @override
  Future<SpeechModelTraits?> traits(SpeechRequest request) async => takes;

  @override
  Future<List<({String id, String label})>> models(
    SpeechRequest request,
  ) async {
    await listing?.future;
    return listed ?? (throw const SpeechException(SpeechFailure.offline));
  }

  /// Holds the list of models.
  Completer<void>? listing;

  final requests = <SpeechRequest>[];
  SpeechException? failure;
  Completer<void>? gate;

  @override
  Future<SpeechAudio> synthesize(
    SpeechRequest request,
    SpeechCancel cancel,
  ) async {
    requests.add(request);
    await gate?.future;
    if (failure case final failure?) throw failure;
    return SpeechAudio(Uint8List.fromList([1, 2, 3]), 'audio/mpeg');
  }

  SpeechException? voicesFailure;

  @override
  Future<List<SpeechVoice>> voices(SpeechRequest request) async =>
      voicesFailure == null
      ? const [SpeechVoice(id: 'v1', label: 'Voice one', locale: 'en-US')]
      : throw voicesFailure!;
}

final class FakePlayer implements AudioPlaybackPort {
  final _updates = StreamController<AudioPlaybackState>.broadcast();
  final played = <String>[];
  final focusHeld = <bool>[];
  int stops = 0;

  /// Whether starting an audio fails, as a codec the platform lacks.
  bool fail = false;

  /// Holds the start of an audio, as a real player does.
  Completer<void>? starting;

  @override
  AudioPlaybackState current = const AudioPlaybackState();

  @override
  bool get supported => true;

  @override
  bool get tracksHidden => false;

  @override
  Stream<AudioPlaybackState> get updates => _updates.stream;

  void emit(AudioPlaybackState state) {
    current = state;
    _updates.add(state);
  }

  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    if (current.activeId == id &&
        current.status == AudioPlaybackStatus.playing) {
      emit(current.copyWith(status: AudioPlaybackStatus.paused));
      return;
    }
    if (current.activeId == id &&
        current.status == AudioPlaybackStatus.paused) {
      emit(
        current.copyWith(
          status: fail
              ? AudioPlaybackStatus.error
              : AudioPlaybackStatus.playing,
        ),
      );
      return;
    }
    played.add(id);
    this.focusHeld.add(focusHeld);
    await starting?.future;
    emit(
      AudioPlaybackState(
        activeId: id,
        status: fail ? AudioPlaybackStatus.error : AudioPlaybackStatus.playing,
      ),
    );
  }

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> stop({String? id}) async {
    if (id != null && current.activeId != id) return;
    stops++;
    emit(const AudioPlaybackState());
  }

  @override
  Future<void> dispose() => _updates.close();
}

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
      locale: () => 'pt-BR',
      player: player,
    );
  });

  tearDown(() => controller.dispose());

  test('Edge is the default, and only real providers are offered', () async {
    await controller.load();
    expect(controller.settings.provider, SpeechProvider.edge);
    expect(controller.offered, isTrue);
    expect(controller.providers, isNot(contains(SpeechProvider.system)));
  });

  test('a message is read once, then replayed from memory', () async {
    expect(await controller.read('s|a', '**Hello** there'), isNull);
    await pumpEventQueue();
    expect(synth.requests.single.text, 'Hello there');
    expect(synth.requests.single.locale, 'pt-BR');
    expect(controller.active, 's|a');
    expect(controller.phase, ReadAloudPhase.playing);
    // Pause and resume go through the shared player.
    await controller.pause();
    await pumpEventQueue();
    expect(controller.phase, ReadAloudPhase.paused);
    expect(await controller.resume(), isNull);
    await pumpEventQueue();
    expect(controller.phase, ReadAloudPhase.playing);
    await controller.stop();
    expect(controller.active, isNull);
    expect(player.stops, 1);
    await controller.read('s|a', '**Hello** there');
    expect(synth.requests, hasLength(1));
    expect(player.played, hasLength(2));
  });

  test('another audio taking the player ends the reading', () async {
    await controller.read('s|a', 'Hello');
    await pumpEventQueue();
    player.emit(
      const AudioPlaybackState(
        activeId: 'attachment',
        status: AudioPlaybackStatus.playing,
      ),
    );
    await pumpEventQueue();
    expect(controller.phase, ReadAloudPhase.idle);
  });

  test('a failure is reported, and nothing else reads instead', () async {
    synth.failure = const SpeechException(SpeechFailure.unauthorized);
    expect(await controller.read('s|a', 'Hello'), SpeechFailure.unauthorized);
    expect(controller.phase, ReadAloudPhase.idle);
    expect(player.played, isEmpty);
    expect(
      await controller.read('s|b', '```\ncode\n```'),
      SpeechFailure.noAudio,
    );
  });

  test('a newer reading wins over one still being prepared', () async {
    final gate = synth.gate = Completer<void>();
    final first = controller.read('s|a', 'First');
    await pumpEventQueue();
    expect(controller.phase, ReadAloudPhase.preparing);
    synth.gate = null;
    await controller.read('s|b', 'Second');
    await pumpEventQueue();
    expect(controller.active, 's|b');
    expect(player.played, [startsWith('read-aloud:s|b#')]);
    // The first one's audio, ready late, never plays.
    gate.complete();
    await first;
    expect(player.played, [startsWith('read-aloud:s|b#')]);
    expect(controller.active, 's|b');
  });

  test('a reading sounds only once a video is quiet (#736)', () async {
    var quiet = Completer<void>();
    controller.quieten = () => quiet.future;
    final read = controller.read('s|a', 'Hello');
    await pumpEventQueue();
    expect(player.played, isEmpty);
    quiet.complete();
    await read;
    expect(player.played, hasLength(1));
    // Paused meanwhile, it waits for Resume.
    quiet = Completer<void>();
    final paused = controller.read('s|c', 'Hello');
    await pumpEventQueue();
    await controller.pause();
    quiet.complete();
    await pumpEventQueue();
    expect(player.played, hasLength(1));
    expect(controller.phase, ReadAloudPhase.paused);
    await controller.resume();
    await paused;
    expect(player.played, hasLength(2));
    // Stopped meanwhile, it never sounds.
    quiet = Completer<void>();
    final stopped = controller.read('s|b', 'Hello');
    await pumpEventQueue();
    await controller.stop();
    quiet.complete();
    await stopped;
    expect(player.played, hasLength(2));
  });

  test('a reading that plays to its end is over', () async {
    await controller.read('s|a', 'Hello');
    await pumpEventQueue();
    expect(controller.phase, ReadAloudPhase.playing);
    // The player rests, paused, at the end of what played through, even
    // with no duration known.
    player.emit(
      player.current.copyWith(
        status: AudioPlaybackStatus.paused,
        completed: true,
      ),
    );
    await pumpEventQueue();
    expect(controller.active, isNull);
    expect(controller.phase, ReadAloudPhase.idle);
    // Read again, it starts over under an id of its own, from memory.
    await controller.read('s|a', 'Hello');
    await pumpEventQueue();
    expect(player.played, hasLength(2));
    expect(player.played.first, isNot(player.played.last));
    expect(synth.requests, hasLength(1));
    expect(controller.phase, ReadAloudPhase.playing);
  });

  test(
    'an audio already playing does not end a reading being prepared',
    () async {
      player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.playing,
        ),
      );
      final gate = synth.gate = Completer<void>();
      final reading = controller.read('s|a', 'Hello');
      await pumpEventQueue();
      // The attachment's progress ticks on.
      player.emit(
        player.current.copyWith(position: const Duration(seconds: 1)),
      );
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.preparing);
      gate.complete();
      expect(await reading, isNull);
      expect(player.played, [startsWith('read-aloud:s|a#')]);
    },
  );

  test('audio that cannot play is made again next time', () async {
    player.fail = true;
    expect(await controller.read('s|a', 'Hello'), SpeechFailure.unavailable);
    player.fail = false;
    await controller.read('s|a', 'Hello');
    expect(synth.requests, hasLength(2));
  });

  test('a key is sent only to the address it was saved for', () async {
    await keys.write(speechKeyScope(SpeechProvider.openAi, null), 'sk-public');
    await controller.update(
      controller.settings.copyWith(
        provider: SpeechProvider.openAi,
        baseUrl: 'https://private.example',
      ),
    );
    await controller.read('s|a', 'Hello');
    expect(synth.requests.last.apiKey, isNull);
    expect(
      speechKeyScope(SpeechProvider.openAi, 'https://API.openai.com/v1'),
      speechKeyScope(SpeechProvider.openAi, null),
    );
  });

  test('IPv6 servers each keep their own key', () {
    expect(
      speechKeyScope(SpeechProvider.openAi, 'http://[fd00::1]:8080'),
      isNot(speechKeyScope(SpeechProvider.openAi, 'http://[fd00::1:8080]')),
    );
  });

  test('a service that takes no key never waits on the key storage', () async {
    final keys = _BrokenKeys();
    final broken = ReadAloudController(
      metadata: V2MetadataStore(backend: backend),
      keys: keys,
      synthesizer: (_) => synth,
      locale: () => 'pt-BR',
      player: player,
    );
    addTearDown(broken.dispose);
    expect(broken.settings.provider, SpeechProvider.edge);
    expect(await broken.read('s|a', 'Hello'), isNull);
    expect(await broken.voices(), hasLength(1));
    expect(keys.reads, 0);
  });

  test('a player that cannot play says so', () async {
    player.fail = true;
    expect(await controller.read('s|a', 'Hello'), SpeechFailure.unavailable);
    await pumpEventQueue();
    expect(controller.active, isNull);
  });

  test('a reading that cannot resume says so', () async {
    await controller.read('s|a', 'Hello');
    await controller.pause();
    expect(controller.phase, ReadAloudPhase.paused);
    player.fail = true;
    expect(await controller.resume(), SpeechFailure.unavailable);
    await pumpEventQueue();
    expect(controller.active, isNull);
  });

  test('a reading stopped or replaced reports no failure', () async {
    final gate = synth.gate = Completer<void>();
    synth.failure = const SpeechException(SpeechFailure.offline);
    final first = controller.read('s|a', 'First');
    await pumpEventQueue();
    await controller.stop();
    gate.complete();
    expect(await first, isNull);
  });

  test(
    'an audio started while a reading is prepared keeps the player',
    () async {
      final gate = synth.gate = Completer<void>();
      final first = controller.read('s|a', 'First');
      await pumpEventQueue();
      player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.playing,
        ),
      );
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.idle);
      gate.complete();
      expect(await first, isNull);
      expect(player.played, isEmpty);
    },
  );

  test(
    'an attachment stopped and started again takes the player back',
    () async {
      player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.playing,
        ),
      );
      final gate = synth.gate = Completer<void>();
      final first = controller.read('s|a', 'First');
      await pumpEventQueue();
      // Stopped, the player tells only that nothing plays.
      player.emit(const AudioPlaybackState());
      await pumpEventQueue();
      player.emit(
        const AudioPlaybackState(
          activeId: 'attachment',
          status: AudioPlaybackStatus.playing,
        ),
      );
      await pumpEventQueue();
      expect(controller.phase, ReadAloudPhase.idle);
      gate.complete();
      expect(await first, isNull);
      expect(player.played, isEmpty);
    },
  );

  test('the newest choice is the one stored', () async {
    await controller.read('s|a', 'Hello');
    final first = controller.update(
      controller.settings.copyWith(provider: SpeechProvider.openAi),
    );
    final second = controller.update(
      controller.settings.copyWith(enabled: false),
    );
    await Future.wait([first, second]);
    final stored = ReadAloudSettings.decode(
      backend.values[ReadAloudController.settingsKey]! as String,
    )!;
    expect(stored.enabled, isFalse);
    expect(stored.provider, SpeechProvider.openAi);
  });

  test('a page that goes stops its reading once the tree is free', () async {
    const session = SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_1');
    final key = readAloudKey(session, const ItemId('a'));
    await controller.read(key, 'Hello');
    stopReadingAfter(controller, session);
    // Nothing changes while the page is still being taken down.
    expect(controller.active, key);
    await pumpEventQueue();
    expect(controller.active, isNull);
  });

  test('a session closing stops only its own reading', () async {
    await controller.read('one|a', 'Hello');
    await controller.stopWhere((key) => key.startsWith('two|'));
    expect(controller.active, 'one|a');
    await controller.stopWhere((key) => key.startsWith('one|'));
    expect(controller.active, isNull);
  });

  test('a keyed service fails closed when key storage throws (#249)', () async {
    final brokenKeys = _BrokenKeys();
    final broken = ReadAloudController(
      metadata: V2MetadataStore(backend: backend),
      keys: brokenKeys,
      synthesizer: (_) => synth,
      locale: () => 'pt-BR',
      player: player,
    );
    addTearDown(broken.dispose);
    await broken.update(
      broken.settings.copyWith(
        provider: SpeechProvider.nim,
        baseUrl: 'https://nim.example/v1',
      ),
    );
    expect(await broken.read('s|a', 'Hello'), SpeechFailure.unavailable);
    expect(synth.requests, isEmpty);
    await expectLater(
      broken.voices(),
      throwsA(
        isA<SpeechException>().having(
          (e) => e.failure,
          'failure',
          SpeechFailure.unavailable,
        ),
      ),
    );
    await expectLater(
      broken.models(),
      throwsA(
        isA<SpeechException>().having(
          (e) => e.failure,
          'failure',
          SpeechFailure.unavailable,
        ),
      ),
    );
    expect(brokenKeys.reads, 3);
  });

  test(
    'choices persist without keys; changing voice stops the reading',
    () async {
      await keys.write(
        speechKeyScope(SpeechProvider.openAi, null),
        'sk-secret',
      );
      await controller.read('s|a', 'Hello');
      await controller.update(
        controller.settings.copyWith(provider: SpeechProvider.openAi),
      );
      expect(controller.active, isNull);
      final stored = backend.values[ReadAloudController.settingsKey]! as String;
      expect(stored, contains('openAi'));
      expect(stored, isNot(contains('sk-secret')));
      await controller.read('s|a', 'Hello');
      expect(synth.requests.last.apiKey, 'sk-secret');
      expect(await controller.voices(), hasLength(1));
    },
  );
}

final class _BrokenKeys implements SpeechKeyStore {
  int reads = 0;

  @override
  Future<String?> read(String scope) {
    reads++;
    throw StateError('locked keyring');
  }

  @override
  Future<void> write(String scope, String? key) =>
      throw StateError('locked keyring');
}
