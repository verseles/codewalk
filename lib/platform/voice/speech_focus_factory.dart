import '../../shared/voice/speech_focus.dart';
import 'speech_focus_stub.dart'
    if (dart.library.io) 'speech_focus_io.dart'
    as impl;

/// The device's sound, or null where the app has no bridge to hold it.
SpeechFocus? createSpeechFocus() => impl.createSpeechFocus();

/// Lasting playback focus for card audio and ordinary read aloud (#756).
SpeechFocus? createPlaybackFocus() => impl.createPlaybackFocus();
