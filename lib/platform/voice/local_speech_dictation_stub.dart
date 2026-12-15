import '../../shared/voice/speech_dictation.dart';

/// No local model on the Web: the browser's recognizer serves (#625).
SpeechDictation? createLocalSpeechDictation() => null;
