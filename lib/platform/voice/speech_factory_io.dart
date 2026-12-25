import '../../shared/voice/api_stt.dart';
import '../../shared/voice/read_aloud.dart';
import 'api_speech_dictation_io.dart';
import 'cloud_speech_io.dart';
import 'edge_speech_io.dart';
import 'native_speech_io.dart';
import 'speech_key_store_io.dart';

final _synthesizers = <SpeechProvider, SpeechSynthesizer>{};

SpeechSynthesizer? createSpeechSynthesizer(SpeechProvider provider) =>
    switch (provider) {
      SpeechProvider.edge => _synthesizers.putIfAbsent(
        provider,
        EdgeSpeech.new,
      ),
      SpeechProvider.openAi ||
      SpeechProvider.elevenLabs ||
      SpeechProvider.nim ||
      SpeechProvider.gemini ||
      SpeechProvider.openRouter => _synthesizers.putIfAbsent(
        provider,
        () => CloudSpeech(provider),
      ),
      // The device's engine speaks itself: see createNativeSpeechEngine.
      SpeechProvider.system => null,
    };

/// Asks a dictation service for its models.
SttModelLister? createSttModelLister() => SttApiClient().models;

SpeechKeyStore createSpeechKeyStore() => SecureSpeechKeys();

NativeSpeechEngine? createNativeSpeechEngine({void Function()? onAvailable}) =>
    MethodChannelNativeSpeech(onAvailable: onAvailable);
