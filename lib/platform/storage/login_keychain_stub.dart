import 'secret_storage.dart';

SecretStorage createLoginKeychain() =>
    throw UnsupportedError('Only macOS has a login keychain.');
