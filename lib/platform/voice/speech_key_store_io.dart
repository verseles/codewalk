import 'dart:convert';

import '../../shared/voice/read_aloud.dart';
import '../storage/secret_storage.dart';

/// The read-aloud API keys, in the device's secure storage under their own
/// names, apart from the server credentials, one per service and origin
/// (#541).
final class SecureSpeechKeys implements SpeechKeyStore {
  SecureSpeechKeys({SecretStorage? storage})
    : _storage = storage ?? createSecretStorage();

  final SecretStorage _storage;

  static String keyFor(String scope) =>
      'cw2.voice.${base64Url.encode(utf8.encode(scope)).replaceAll('=', '')}'
      '.apiKey';

  @override
  Future<String?> read(String scope) => _storage.read(keyFor(scope));

  @override
  Future<void> write(String scope, String? key) async {
    final value = key?.trim();
    if (value == null || value.isEmpty) {
      await _storage.remove(keyFor(scope));
    } else {
      await _storage.write(keyFor(scope), value);
    }
  }
}
