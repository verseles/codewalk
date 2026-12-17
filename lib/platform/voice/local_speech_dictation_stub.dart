import '../../shared/voice/speech_dictation.dart';
import '../storage/metadata_store.dart';

/// No local model on the Web: the browser's recognizer serves (#625).
SpeechDictation? createLocalSpeechDictation(V2MetadataStore metadata) => null;
