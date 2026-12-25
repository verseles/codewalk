import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// The key pair of one phone at one server (#688), as OpenCode's
/// `push/crypto.ts` expects it: P-256, the public half a base64 uncompressed
/// point. Both halves are kept only in secure storage.
final class OpenCodePushKeys {
  const OpenCodePushKeys({required this.private, required this.public});

  final String private;
  final String public;

  static final _curve = ECCurve_secp256r1();

  factory OpenCodePushKeys.generate([Random? random]) {
    final source = random ?? Random.secure();
    final generator = ECKeyGenerator()
      ..init(
        ParametersWithRandom(
          ECKeyGeneratorParameters(_curve),
          FortunaRandom()..seed(KeyParameter(_bytes(source, 32))),
        ),
      );
    final pair = generator.generateKeyPair();
    return OpenCodePushKeys(
      private: base64.encode(_fixed(pair.privateKey.d!)),
      public: base64.encode(pair.publicKey.Q!.getEncoded(false)),
    );
  }

  /// The secret shared with the server of [serverKey] for the device [id].
  /// Throws a [FormatException] for a key that is no point of the curve.
  String agree(String serverKey, String id) {
    final bytes = base64.decode(serverKey);
    if (bytes.length != 65 || bytes.first != 4) {
      throw const FormatException('Malformed push key.');
    }
    final x = _number(bytes, 1);
    final y = _number(bytes, 33);
    final p = _curve.curve.fieldSize;
    final field = BigInt.parse(
      'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
      radix: 16,
    );
    final a = _curve.curve.a!.toBigInteger()!;
    final b = _curve.curve.b!.toBigInteger()!;
    // Off the curve the private key could be worked out from the answers.
    if (p != 256 ||
        x >= field ||
        y >= field ||
        (y * y - (x * x * x + a * x + b)) % field != BigInt.zero) {
      throw const FormatException('Push key off the curve.');
    }
    final shared =
        (ECDHBasicAgreement()
              ..init(ECPrivateKey(_number(base64.decode(private), 0), _curve)))
            .calculateAgreement(
              ECPublicKey(_curve.curve.createPoint(x, y), _curve),
            );
    final secret = Uint8List(32);
    HKDFKeyDerivator(SHA256Digest())
      ..init(
        HkdfParameters(
          _fixed(shared),
          32,
          utf8.encode(id),
          utf8.encode(OpenCodePushBox.context),
        ),
      )
      ..deriveKey(null, 0, secret, 0);
    return base64.encode(secret);
  }

  static BigInt _number(Uint8List bytes, int from) => [
    for (var i = from; i < from + 32; i++) bytes[i],
  ].fold(BigInt.zero, (sum, byte) => (sum << 8) | BigInt.from(byte));

  /// Always 32 bytes: a number may start with zeros.
  static Uint8List _fixed(BigInt value) {
    final bytes = Uint8List(32);
    for (var i = 31; i >= 0; i--) {
      bytes[i] = (value & BigInt.from(255)).toInt();
      value >>= 8;
    }
    return bytes;
  }

  /// Never tells a key.
  @override
  String toString() => 'OpenCodePushKeys';
}

/// The encrypted box a notification travels in: base64 of nonce, text and
/// tag, AES-256-GCM.
abstract final class OpenCodePushBox {
  static const context = 'OpenCode mobile notifications v2';
  static const _nonce = 12;
  static const _tag = 16;

  /// The message in [box], or null when it was not sealed with [secret] for
  /// the device [id].
  static String? open(String secret, String id, String box) {
    try {
      final bytes = base64.decode(box);
      if (bytes.length < _nonce + _tag) return null;
      return utf8.decode(
        _cipher(
          false,
          secret,
          id,
          bytes.sublist(0, _nonce),
        ).process(bytes.sublist(_nonce)),
      );
    } on FormatException {
      return null;
    } on InvalidCipherTextException {
      return null;
    }
  }

  /// What the server does; here only to test that a relay carries a box.
  static String seal(
    String secret,
    String id,
    String text, {
    Uint8List? nonce,
  }) {
    final start = nonce ?? _bytes(Random.secure(), _nonce);
    return base64.encode([
      ...start,
      ..._cipher(true, secret, id, start).process(utf8.encode(text)),
    ]);
  }

  static GCMBlockCipher _cipher(
    bool sealing,
    String secret,
    String id,
    Uint8List nonce,
  ) => GCMBlockCipher(AESEngine())
    ..init(
      sealing,
      AEADParameters(
        KeyParameter(base64.decode(secret)),
        _tag * 8,
        nonce,
        utf8.encode('$context:$id'),
      ),
    );
}

Uint8List _bytes(Random random, int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) random.nextInt(256)]);
