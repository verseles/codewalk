import '../../shared/voice/api_stt.dart';
import '../../shared/voice/memory_speech_keys.dart';
import '../../shared/voice/read_aloud.dart';

SpeechSynthesizer? createSpeechSynthesizer(SpeechProvider provider) => null;

SttModelLister? createSttModelLister() => null;

SpeechKeyStore createSpeechKeyStore() => MemorySpeechKeys();

NativeSpeechEngine? createNativeSpeechEngine({void Function()? onAvailable}) =>
    null;
