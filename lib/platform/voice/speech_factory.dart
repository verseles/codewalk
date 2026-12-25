import '../../shared/voice/api_stt.dart';
import '../../shared/voice/read_aloud.dart';
import 'speech_factory_stub.dart'
    if (dart.library.io) 'speech_factory_io.dart'
    as impl;

/// The synthesizer of [provider] on this platform; null where it cannot
/// run (the Web; the device's engine is [createNativeSpeechEngine]).
SpeechSynthesizer? createSpeechSynthesizer(SpeechProvider provider) =>
    impl.createSpeechSynthesizer(provider);

/// Asks a dictation service for its models; null where none is used.
SttModelLister? createSttModelLister() => impl.createSttModelLister();

/// Where read-aloud keys are kept on this platform.
SpeechKeyStore createSpeechKeyStore() => impl.createSpeechKeyStore();

/// The device's own speech engine, or null where the app has none; its
/// `available` comes from the native bridge, and [onAvailable] runs once the
/// bridge says it can speak.
NativeSpeechEngine? createNativeSpeechEngine({void Function()? onAvailable}) =>
    impl.createNativeSpeechEngine(onAvailable: onAvailable);
