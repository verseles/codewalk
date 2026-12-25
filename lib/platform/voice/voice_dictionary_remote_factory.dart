import '../../shared/voice/voice_dictionary_sync.dart';
import 'voice_dictionary_remote_stub.dart'
    if (dart.library.io) 'voice_dictionary_remote_io.dart'
    as impl;

/// The service the dictionary is kept in step through (#703), or null where
/// the app has no dictionary, as on the Web.
VoiceDictionaryRemote? createVoiceDictionaryRemote() =>
    impl.createVoiceDictionaryRemote();
