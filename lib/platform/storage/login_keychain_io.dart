import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'secret_storage.dart';
import 'storage_support.dart';

SecretStorage createLoginKeychain() => LoginKeychain();

/// Runs `/usr/bin/security` with [arguments], [input] on its standard input.
typedef SecurityTool =
    Future<({int exitCode, String output})> Function(
      List<String> arguments, {
      String? input,
    });

const _securityTimeout = Duration(seconds: 20);

Future<({int exitCode, String output})> _security(
  List<String> arguments, {
  String? input,
}) async {
  final process = await Process.start('/usr/bin/security', arguments);
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.drain<void>();
  try {
    if (input != null) process.stdin.write(input);
    await process.stdin.close();
  } on Exception {
    // It ended without reading: its exit code tells.
  }
  final code = await process.exitCode.timeout(
    _securityTimeout,
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      throw const LoginKeychainException(-1);
    },
  );
  final text = await output;
  await errors;
  return (exitCode: code, output: text);
}

final class LoginKeychainException implements Exception {
  const LoginKeychainException(this.exitCode);
  final int exitCode;

  @override
  String toString() => 'LoginKeychainException: security ended with $exitCode';
}

/// CodeWalk's secrets in the user's login keychain, through macOS's own
/// `security` (#249).
///
/// CodeWalk is signed ad hoc. macOS refuses it the keychain the plugin uses
/// (-34018), and ties an item it makes in this one to that very build: after
/// each update, reading any of them would ask for the keychain's password. The
/// items belong to `security` instead, which stays the same, so that any
/// program of this user can read them while the keychain is unlocked.
final class LoginKeychain implements SecretStorage {
  LoginKeychain({
    this.service = 'com.verseles.codewalk',
    SecurityTool tool = _security,
  }) : _tool = tool;

  final String service;
  final SecurityTool _tool;
  String? _keychainPath;

  /// Serializes complete read, write and remove sequences per service/account
  /// across every [LoginKeychain] instance in this process.
  static final _queue = KeySerialExecutor();

  static const _notFound = 44;

  /// `security -i` reads lines of at most 4096 bytes, and a value given as an
  /// argument would show in the list of processes.
  static const _partLength = 3000;

  static final _name = RegExp(r'^[A-Za-z0-9._-]+$');
  static final _parts = RegExp(r'^parts:([0-9a-f]{16}):([0-9]{1,4})$');
  static const _whole = 'whole:';

  String _pendingKey(String key) => '$key.pending';

  Future<String> _loginKeychain() async {
    if (_keychainPath case final cached?) return cached;
    final result = await _tool(['login-keychain']);
    if (result.exitCode != 0) throw LoginKeychainException(result.exitCode);
    var path = result.output.trim();
    if (path.length >= 2 && path.startsWith('"') && path.endsWith('"')) {
      path = path.substring(1, path.length - 1);
    }
    if (path.isEmpty || path.runes.any((c) => c < 32 || c == 127)) {
      throw const LoginKeychainException(-1);
    }
    return _keychainPath = path;
  }

  static String _quoteForSecurity(String path) =>
      '"${path.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  Future<String?> _get(String account) async {
    final keychain = await _loginKeychain();
    final result = await _tool([
      'find-generic-password',
      ..._item(account),
      '-w',
      keychain,
    ]);
    if (result.exitCode == _notFound) return null;
    if (result.exitCode != 0) throw LoginKeychainException(result.exitCode);
    return result.output.trim();
  }

  Future<void> _put(String account, String value) async {
    final keychain = await _loginKeychain();
    final item = _item(account).join(' ');
    final line =
        'add-generic-password -U $item -l CodeWalk -w $value '
        '${_quoteForSecurity(keychain)}\n';
    if (line.length >= 4096) {
      throw ArgumentError('Keychain command exceeds security -i line limit');
    }
    final result = await _tool(['-i'], input: line);
    // It may end well after a command that failed.
    if (result.exitCode != 0 || await _get(account) != value) {
      throw LoginKeychainException(result.exitCode);
    }
  }

  Future<void> _drop(String account) async {
    final keychain = await _loginKeychain();
    final result = await _tool([
      'delete-generic-password',
      ..._item(account),
      keychain,
    ]);
    if (result.exitCode != 0 && result.exitCode != _notFound) {
      throw LoginKeychainException(result.exitCode);
    }
  }

  List<String> _item(String account) {
    if (!_name.hasMatch(account) || !_name.hasMatch(service)) {
      throw ArgumentError('Expected a plain secret name');
    }
    return ['-s', service, '-a', account];
  }

  /// The items a value too long for one was split into.
  Iterable<String> _partsOf(String key, String? head) {
    final match = head == null ? null : _parts.firstMatch(head);
    if (match == null) return const [];
    return Iterable.generate(
      int.parse(match[2]!),
      (index) => '$key.${match[1]}.$index',
    );
  }

  /// Non-secret generation entries recorded in `$key.pending` (`new|old`).
  List<String> _pendingEntries(String? pending) => [
    if (pending != null)
      for (final entry in pending.split('|'))
        if (_parts.hasMatch(entry)) entry,
  ];

  Future<bool> _cleanPending(String key, {String? keepHead}) async {
    final pendingKey = _pendingKey(key);
    final pending = await _get(pendingKey);
    if (pending == null) return true;
    final stale = [
      for (final entry in _pendingEntries(pending))
        if (entry != keepHead) ..._partsOf(key, entry),
    ];
    // Keep the pointer until every stale part is deleted or confirmed absent.
    if (!await _dropAll(stale)) return false;
    try {
      await _drop(pendingKey);
    } on LoginKeychainException {
      // Best-effort cleanup of a non-secret pointer.
      return false;
    }
    return true;
  }

  @override
  Future<String?> read(String key) => _queue.run('$service:$key', () async {
    final head = await _get(key);
    if (head == null) {
      if (!await _cleanPending(key)) {
        throw const LoginKeychainException(-1);
      }
      return null;
    }
    final text = StringBuffer();
    if (head.startsWith(_whole)) {
      text.write(head.substring(_whole.length));
    } else if (_parts.hasMatch(head)) {
      for (final account in _partsOf(key, head)) {
        final part = await _get(account);
        if (part == null) {
          // A removal that was cut short: finish reclaiming the leftovers so
          // higher layers skipping remove() on null leave nothing behind.
          if (!await _dropAll(_partsOf(key, head))) {
            throw const LoginKeychainException(-1);
          }
          await _drop(key);
          return null;
        }
        text.write(part);
      }
    } else {
      throw const FormatException('Unreadable secret; preserved.');
    }
    return utf8.decode(base64.decode(text.toString()));
  });

  @override
  Future<void> write(String key, String value) => _queue.run(
    '$service:$key',
    () async {
      final encoded = base64.encode(utf8.encode(value));
      final old = await _get(key);
      final oldIsParts = old != null && _parts.hasMatch(old);
      if (!await _cleanPending(key, keepHead: old)) {
        throw const LoginKeychainException(-1);
      }
      final pendingKey = _pendingKey(key);
      if (encoded.length <= _partLength) {
        if (oldIsParts) await _put(pendingKey, old);
        await _put(key, '$_whole$encoded');
        if (oldIsParts && await _dropAll(_partsOf(key, old))) {
          try {
            await _drop(pendingKey);
          } on LoginKeychainException {
            // Retried on the next write or removal.
          }
        }
        return;
      }
      // Under names of their own, so the old value stands until the head
      // names the new one. A non-secret pending marker records both
      // generations (`new|old`) so a crash or deletion refusal never loses
      // track of orphaned parts.
      final random = Random.secure();
      final id = [
        for (var i = 0; i < 8; i++)
          random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      final head = 'parts:$id:${(encoded.length / _partLength).ceil()}';
      final accounts = _partsOf(key, head).toList();
      await _put(pendingKey, oldIsParts ? '$head|$old' : head);
      var headAttempted = false;
      try {
        for (final (index, account) in accounts.indexed) {
          final start = index * _partLength;
          await _put(
            account,
            encoded.substring(start, min(start + _partLength, encoded.length)),
          );
        }
        headAttempted = true;
        await _put(key, head);
      } on Object {
        try {
          if (!headAttempted || await _get(key) != head) {
            if (await _dropAll(accounts)) await _drop(pendingKey);
          }
        } on LoginKeychainException {
          // Keep the original write error instead of masking it.
        }
        rethrow;
      }
      if (await _dropAll(_partsOf(key, old))) {
        try {
          await _drop(pendingKey);
        } on LoginKeychainException {
          // Retried on the next write or removal.
        }
      }
    },
  );

  /// Deletes leftover parts and returns true only when every deletion succeeded
  /// or confirmed the item was already absent. Stops immediately on timeout
  /// (`-1`) so a hung keychain does not multiply the deadline across parts.
  Future<bool> _dropAll(Iterable<String> accounts) async {
    var allCleared = true;
    for (final account in accounts) {
      try {
        await _drop(account);
      } on LoginKeychainException catch (error) {
        allCleared = false;
        if (error.exitCode == -1) return false;
      }
    }
    return allCleared;
  }

  @override
  Future<void> remove(String key) => _queue.run('$service:$key', () async {
    final head = await _get(key);
    if (!await _cleanPending(key, keepHead: head)) {
      throw const LoginKeychainException(-1);
    }
    for (final account in _partsOf(key, head)) {
      await _drop(account);
    }
    await _drop(key);
  });
}
