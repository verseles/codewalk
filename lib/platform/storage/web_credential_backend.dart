import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'endpoint_credentials.dart';

/// Endpoint credentials kept in this browser, encrypted.
///
/// One AES-GCM key, created by WebCrypto as non-extractable, lives in this
/// origin's IndexedDB: the page can use it but no script can read it out.
/// Each credential is encrypted with a fresh IV and bound to its vault key as
/// additional data, so records cannot be swapped. Records also carry their
/// profile, so forgetting a profile removes every credential it ever saved,
/// whatever endpoint it was under, and marks it retired so a stale tab cannot
/// write one back.
///
/// It fails closed: when IndexedDB or WebCrypto is unavailable a write throws
/// and the save fails, and a read finds nothing, which leads to the existing
/// repair flow. There is no memory or plaintext fallback. A script running in
/// this origin can still use the key; the protection is against copying the
/// key or the data out, not against such a script.
final class WebEndpointCredentialBackend
    implements EndpointCredentialBackend, ProfileCredentialBackend {
  WebEndpointCredentialBackend({this.databaseName = 'cw2.credentials'});

  final String databaseName;
  Future<_Vault>? _vault;

  Future<_Vault> _open() {
    late final Future<_Vault> pending;
    // A connection another tab or the user closed is dropped, so the next
    // call opens a fresh one instead of failing until the page reloads.
    void closed() {
      if (identical(_vault, pending)) _vault = null;
    }

    pending = _vault ??= _openVault(databaseName, onClosed: closed);
    // A failed open is retried by the next call, not cached forever.
    return pending.catchError((Object error) {
      if (identical(_vault, pending)) _vault = null;
      throw error;
    });
  }

  @override
  Future<String?> read(String key) async {
    requireEndpointCredentialKey(key);
    try {
      final vault = await _open();
      final record = await _get(vault.db, _secrets, key.toJS);
      if (record == null || record.isUndefinedOrNull) return null;
      return await _decrypt(vault.key, key, record as JSObject);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) =>
      throw StateError('Browser credentials need their profile.');

  @override
  Future<void> writeFor(String profileId, String key, String value) async {
    requireEndpointCredentialKey(key);
    final vault = await _open();
    // Filled on the JS side and used as is: a Wasm build copies a Dart list
    // on conversion, so filling a converted copy would leave the IV zero.
    final iv = Uint8List(12).toJS;
    web.window.crypto.getRandomValues(iv);
    final sealed = await web.window.crypto.subtle
        .encrypt(
          _aesGcm(iv, key),
          vault.key,
          Uint8List.fromList(utf8.encode(value)).toJS,
        )
        .toDart;
    final record = JSObject()
      ..setProperty('v'.toJS, 1.toJS)
      ..setProperty('profileId'.toJS, profileId.toJS)
      ..setProperty('iv'.toJS, iv)
      ..setProperty('ct'.toJS, sealed);
    final transaction = vault.db.transaction(
      [_secrets.toJS, _retired.toJS].toJS,
      'readwrite',
    );
    final done = _completion(transaction);
    var refused = false;
    final retired = transaction.objectStore(_retired).get(profileId.toJS);
    // Chained in the request callback so the transaction stays active.
    retired.onsuccess = ((web.Event _) {
      if (!retired.result.isUndefinedOrNull) {
        refused = true;
        transaction.abort();
        return;
      }
      transaction.objectStore(_secrets).put(record, key.toJS);
    }).toJS;
    try {
      await done;
    } on Object {
      if (refused) throw StateError('This server was forgotten.');
      rethrow;
    }
  }

  @override
  Future<void> remove(String key) async {
    requireEndpointCredentialKey(key);
    final vault = await _open();
    final transaction = vault.db.transaction(_secrets.toJS, 'readwrite');
    final done = _completion(transaction);
    transaction.objectStore(_secrets).delete(key.toJS);
    await done;
  }

  @override
  Future<void> removeProfile(String profileId) async {
    final vault = await _open();
    final transaction = vault.db.transaction(
      [_secrets.toJS, _retired.toJS].toJS,
      'readwrite',
    );
    final done = _completion(transaction);
    transaction.objectStore(_retired).put(true.toJS, profileId.toJS);
    final secrets = transaction.objectStore(_secrets);
    final keys = secrets.index(_byProfile).getAllKeys(profileId.toJS);
    keys.onsuccess = ((web.Event _) {
      for (final key in (keys.result as JSArray<JSAny?>).toDart) {
        secrets.delete(key);
      }
    }).toJS;
    await done;
  }
}

const _secrets = 'secrets';
const _keys = 'keys';
const _retired = 'retired';
const _byProfile = 'profileId';
const _vaultKey = 'vault';

final class _Vault {
  _Vault(this.db, this.key);
  final web.IDBDatabase db;
  final web.CryptoKey key;
}

/// A browser storage step that failed; its detail is never kept, since a
/// browser error can name the database or the origin.
final class _StorageFailure implements Exception {
  const _StorageFailure();
}

Future<_Vault> _openVault(
  String name, {
  required void Function() onClosed,
}) async {
  final request = web.window.indexedDB.open(name, 1);
  final opened = Completer<web.IDBDatabase>();
  request.onupgradeneeded = ((web.Event _) {
    final db = request.result as web.IDBDatabase;
    db.createObjectStore(_keys);
    db.createObjectStore(_secrets).createIndex(_byProfile, _byProfile.toJS);
    db.createObjectStore(_retired);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final db = request.result as web.IDBDatabase;
    if (opened.isCompleted) {
      // The open already failed or timed out; this late connection is unused.
      db.close();
      return;
    }
    // Another tab upgrading or deleting the database closes this one; the
    // browser may also close it. Either way the next call reopens.
    db.onversionchange = ((web.Event _) {
      db.close();
      onClosed();
    }).toJS;
    db.onclose = ((web.Event _) => onClosed()).toJS;
    opened.complete(db);
  }).toJS;
  request.onerror = ((web.Event _) {
    if (!opened.isCompleted) opened.completeError(const _StorageFailure());
  }).toJS;
  request.onblocked = ((web.Event _) {
    if (!opened.isCompleted) opened.completeError(const _StorageFailure());
  }).toJS;
  final db = await opened.future.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      // A connection that still arrives is closed by onsuccess.
      if (!opened.isCompleted) opened.completeError(const _StorageFailure());
      throw const _StorageFailure();
    },
  );
  try {
    return _Vault(db, await _vaultCryptoKey(db));
  } on Object {
    // No key, no vault: the connection is not kept open for nothing.
    db.close();
    rethrow;
  }
}

/// The one vault key, created once per origin. Two tabs racing to create it
/// both use whichever was added first.
Future<web.CryptoKey> _vaultCryptoKey(web.IDBDatabase db) async {
  final existing = await _get(db, _keys, _vaultKey.toJS);
  if (existing != null && !existing.isUndefinedOrNull) {
    return existing as web.CryptoKey;
  }
  final created =
      await web.window.crypto.subtle
              .generateKey(
                (JSObject()
                  ..setProperty('name'.toJS, 'AES-GCM'.toJS)
                  ..setProperty('length'.toJS, 256.toJS)),
                false,
                ['encrypt'.toJS, 'decrypt'.toJS].toJS,
              )
              .toDart
          as web.CryptoKey;
  final transaction = db.transaction(_keys.toJS, 'readwrite');
  final done = _completion(transaction);
  final add = transaction.objectStore(_keys).add(created, _vaultKey.toJS);
  // A ConstraintError means another tab won; keep its key.
  add.onerror = ((web.Event event) {
    event.preventDefault();
  }).toJS;
  try {
    await done;
  } on Object {
    // Fall through to read whichever key is stored.
  }
  final stored = await _get(db, _keys, _vaultKey.toJS);
  if (stored == null || stored.isUndefinedOrNull) {
    throw const _StorageFailure();
  }
  return stored as web.CryptoKey;
}

JSObject _aesGcm(JSUint8Array iv, String key) => JSObject()
  ..setProperty('name'.toJS, 'AES-GCM'.toJS)
  ..setProperty('iv'.toJS, iv)
  ..setProperty('tagLength'.toJS, 128.toJS)
  ..setProperty(
    'additionalData'.toJS,
    Uint8List.fromList(utf8.encode('cw2.cred.v1|$key')).toJS,
  );

Future<String?> _decrypt(
  web.CryptoKey key,
  String name,
  JSObject record,
) async {
  if (record.getProperty<JSAny?>('v'.toJS).dartify() != 1) return null;
  final iv = record.getProperty<JSAny?>('iv'.toJS);
  final ciphertext = record.getProperty<JSAny?>('ct'.toJS);
  if (iv == null || ciphertext == null) return null;
  final plain = await web.window.crypto.subtle
      .decrypt(_aesGcm(iv as JSUint8Array, name), key, ciphertext as JSObject)
      .toDart;
  return utf8.decode((plain as JSArrayBuffer).toDart.asUint8List());
}

Future<JSAny?> _get(web.IDBDatabase db, String store, JSAny key) async {
  final transaction = db.transaction(store.toJS, 'readonly');
  final request = transaction.objectStore(store).get(key);
  final result = Completer<JSAny?>();
  request.onsuccess = ((web.Event _) => result.complete(request.result)).toJS;
  request.onerror = ((web.Event _) {
    if (!result.isCompleted) result.completeError(const _StorageFailure());
  }).toJS;
  return result.future;
}

Future<void> _completion(web.IDBTransaction transaction) {
  final done = Completer<void>();
  transaction.oncomplete = ((web.Event _) => done.complete()).toJS;
  void fail(web.Event _) {
    if (!done.isCompleted) done.completeError(const _StorageFailure());
  }

  transaction.onerror = fail.toJS;
  transaction.onabort = fail.toJS;
  return done.future;
}
