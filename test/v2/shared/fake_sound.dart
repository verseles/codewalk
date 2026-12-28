import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk/shared/media/audio_playback.dart';

class FakeSound implements AudioPlaybackPort {
  @override
  bool supported = true;
  @override
  bool tracksHidden = false;
  final _updates = StreamController<AudioPlaybackState>.broadcast();
  final played = <String>[];
  @override
  AudioPlaybackState current = const AudioPlaybackState();
  @override
  Stream<AudioPlaybackState> get updates => _updates.stream;

  /// A stop waits for it.
  Completer<void>? stopping;

  void emit(AudioPlaybackState state) => _updates.add(current = state);

  @override
  Future<void> togglePlay({
    required String id,
    required Uint8List bytes,
    required String mimeType,
    bool focusHeld = false,
  }) async {
    played.add(id);
    emit(AudioPlaybackState(activeId: id, status: AudioPlaybackStatus.playing));
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop({String? id}) async {
    if (current.activeId == null) return;
    await stopping?.future;
    if (id == null || current.isActive(id)) emit(const AudioPlaybackState());
  }

  @override
  Future<void> dispose() async {}
}
