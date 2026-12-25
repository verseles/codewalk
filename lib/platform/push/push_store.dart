import 'dart:convert';

import '../storage/storage_support.dart';

/// Where the registrations are kept: the device's secure storage, as they
/// hold keys and the address that reaches the phone.
abstract interface class PushSecrets {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

/// This phone at one server (#688).
final class PushRegistration {
  const PushRegistration({
    required this.profileId,
    required this.origin,
    required this.private,
    required this.public,
    this.secret,
    this.endpoint,
    this.expiresAt,
    this.lastAt,
    this.attentionOnly,
  });

  final String profileId;

  /// The server's address it was made for: another one is another server.
  final String origin;
  final String private;
  final String public;

  /// What opens the boxes, once the server gave its key.
  final String? secret;

  /// Where the server posts to.
  final String? endpoint;
  final DateTime? expiresAt;

  /// When the last message arrived.
  final DateTime? lastAt;

  /// Whether the server was asked only for what needs the user.
  final bool? attentionOnly;

  bool liveAt(DateTime now) =>
      secret != null && endpoint != null && (expiresAt?.isAfter(now) ?? false);

  PushRegistration copyWith({
    String? secret,
    String? endpoint,
    DateTime? expiresAt,
    DateTime? lastAt,
    bool? attentionOnly,
  }) => PushRegistration(
    profileId: profileId,
    origin: origin,
    private: private,
    public: public,
    secret: secret ?? this.secret,
    endpoint: endpoint ?? this.endpoint,
    expiresAt: expiresAt ?? this.expiresAt,
    lastAt: lastAt ?? this.lastAt,
    attentionOnly: attentionOnly ?? this.attentionOnly,
  );

  Map<String, Object?> _toJson() => {
    'v': 1,
    'origin': origin,
    'private': private,
    'public': public,
    'secret': ?secret,
    'endpoint': ?endpoint,
    'expiresAt': ?expiresAt?.millisecondsSinceEpoch,
    'lastAt': ?lastAt?.millisecondsSinceEpoch,
    'attentionOnly': ?attentionOnly,
  };

  static PushRegistration? _fromJson(String profileId, Object? json) {
    DateTime? at(Object? millis) => millis is int
        ? DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true)
        : null;
    String? text(Object? value) => value is String ? value : null;
    return switch (json) {
      {
        'v': 1,
        'origin': final String origin,
        'private': final String private,
        'public': final String public,
      } =>
        PushRegistration(
          profileId: profileId,
          origin: origin,
          private: private,
          public: public,
          secret: text(json['secret']),
          endpoint: text(json['endpoint']),
          expiresAt: at(json['expiresAt']),
          lastAt: at(json['lastAt']),
          attentionOnly: switch (json['attentionOnly']) {
            final bool only => only,
            _ => null,
          },
        ),
      _ => null,
    };
  }

  /// Never tells a key or the address.
  @override
  String toString() => 'PushRegistration($profileId)';
}

/// The registrations of this phone, by saved server.
final class PushStore {
  PushStore(this._secrets);

  static const _index = 'cw2.push.index';
  static const _device = 'cw2.push.device';
  final PushSecrets _secrets;
  final _queue = KeySerialExecutor();

  static String _key(String profileId) =>
      'cw2.push.${base64Url.encode(utf8.encode(profileId)).replaceAll('=', '')}'
      '.registration';

  /// The name of this phone at every server, made once by [create].
  Future<String> device(String Function() create) => _queue.run('', () async {
    final saved = await _secrets.read(_device);
    if (saved != null && saved.isNotEmpty) return saved;
    final made = create();
    await _secrets.write(_device, made);
    return made;
  });

  /// That name, or null before it was made.
  Future<String?> madeDevice() => _queue.run('', () => _secrets.read(_device));

  Future<Set<String>> profiles() => _queue.run('', _profiles);

  Future<Set<String>> _profiles() async {
    final value = await _secrets.read(_index);
    if (value == null) return {};
    try {
      return switch (jsonDecode(value)) {
        final List<Object?> ids => {...ids.whereType<String>()},
        _ => {},
      };
    } on FormatException {
      return {};
    }
  }

  Future<PushRegistration?> read(String profileId) =>
      _queue.run('', () => _read(profileId));

  Future<PushRegistration?> _read(String profileId) async {
    final value = await _secrets.read(_key(profileId));
    if (value == null) return null;
    try {
      return PushRegistration._fromJson(profileId, jsonDecode(value));
    } on FormatException {
      return null;
    }
  }

  Future<void> write(PushRegistration registration) =>
      _queue.run('', () => _write(registration));

  Future<void> _write(PushRegistration registration) async {
    final id = registration.profileId;
    // Named first: a record nobody lists would never be removed.
    final ids = await _profiles();
    if (ids.add(id)) await _secrets.write(_index, jsonEncode([...ids]));
    await _secrets.write(_key(id), jsonEncode(registration._toJson()));
  }

  /// Changes what is saved now of [profileId], if anything still is.
  Future<PushRegistration?> update(
    String profileId,
    PushRegistration Function(PushRegistration saved) change,
  ) => _queue.run('', () async {
    final saved = await _read(profileId);
    if (saved == null) return null;
    final next = change(saved);
    await _write(next);
    return next;
  });

  Future<void> remove(String profileId) => _queue.run('', () async {
    await _secrets.remove(_key(profileId));
    final ids = await _profiles();
    if (ids.remove(profileId)) {
      await _secrets.write(_index, jsonEncode([...ids]));
    }
  });
}
