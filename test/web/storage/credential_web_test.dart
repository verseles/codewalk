@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:codewalk/platform/storage/endpoint_credentials.dart';
import 'package:codewalk/platform/storage/web_credential_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

var _databases = 0;

String key(int n) => 'cw2.auth.${n.toRadixString(16).padLeft(64, '0')}';

Future<JSAny?> raw(String database, String store, String id) async {
  final opened = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open(database);
  request.onsuccess = ((web.Event _) => opened.complete(
    request.result as web.IDBDatabase,
  )).toJS;
  final db = await opened.future;
  final read = Completer<JSAny?>();
  final get = db
      .transaction(store.toJS, 'readonly')
      .objectStore(store)
      .get(id.toJS);
  get.onsuccess = ((web.Event _) => read.complete(get.result)).toJS;
  final result = await read.future;
  db.close();
  return result;
}

void main() {
  late String database;
  late WebEndpointCredentialBackend backend;

  setUp(() {
    database = 'cw2.credentials.test${_databases++}';
    backend = WebEndpointCredentialBackend(databaseName: database);
  });

  tearDown(() {
    web.window.indexedDB.deleteDatabase(database);
  });

  test('a credential survives a new page and is stored encrypted', () async {
    await backend.writeFor('p1', key(1), 'hunter2-secret');
    final fresh = WebEndpointCredentialBackend(databaseName: database);
    expect(await fresh.read(key(1)), 'hunter2-secret');
    final record = await raw(database, 'secrets', key(1)) as JSObject;
    expect(record.getProperty<JSAny?>('profileId'.toJS).dartify(), 'p1');
    expect(
      (record.getProperty<JSAny?>('iv'.toJS) as JSUint8Array).toDart,
      hasLength(12),
    );
    final stored = (record.getProperty<JSAny?>('ct'.toJS) as JSArrayBuffer)
        .toDart
        .asUint8List();
    expect(String.fromCharCodes(stored), isNot(contains('hunter2')));
  });

  test('each write draws a fresh, nonzero IV', () async {
    await backend.writeFor('p1', key(1), 'one');
    await backend.writeFor('p1', key(2), 'two');
    List<int> iv(JSAny? record) =>
        ((record as JSObject).getProperty<JSAny?>('iv'.toJS) as JSUint8Array)
            .toDart;
    final first = iv(await raw(database, 'secrets', key(1)));
    final second = iv(await raw(database, 'secrets', key(2)));
    expect(first.any((byte) => byte != 0), isTrue);
    expect(second, isNot(equals(first)));
  });

  test('a connection closed by a deleted database is reopened', () async {
    await backend.writeFor('p1', key(1), 'before');
    final deleted = Completer<void>();
    web.window.indexedDB.deleteDatabase(database).onsuccess =
        ((web.Event _) => deleted.complete()).toJS;
    await deleted.future.timeout(const Duration(seconds: 5));
    expect(await backend.read(key(1)), isNull);
    await backend.writeFor('p1', key(1), 'after');
    expect(await backend.read(key(1)), 'after');
  });

  test('the vault key cannot be exported', () async {
    await backend.writeFor('p1', key(1), 'value');
    final cryptoKey = await raw(database, 'keys', 'vault') as web.CryptoKey;
    expect(cryptoKey.extractable, isFalse);
    await expectLater(
      web.window.crypto.subtle.exportKey('raw', cryptoKey).toDart,
      throwsA(anything),
    );
  });

  test('a record moved under another key does not decrypt', () async {
    await backend.writeFor('p1', key(1), 'first');
    await backend.writeFor('p1', key(2), 'second');
    final moved = await raw(database, 'secrets', key(1));
    final opened = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(database);
    request.onsuccess = ((web.Event _) => opened.complete(
      request.result as web.IDBDatabase,
    )).toJS;
    final db = await opened.future;
    final done = Completer<void>();
    final transaction = db.transaction('secrets'.toJS, 'readwrite');
    transaction.oncomplete = ((web.Event _) => done.complete()).toJS;
    transaction.objectStore('secrets').put(moved, key(2).toJS);
    await done.future;
    db.close();
    expect(
      await WebEndpointCredentialBackend(databaseName: database).read(key(2)),
      isNull,
    );
  });

  test(
    'forgetting a profile removes all its credentials and refuses new ones',
    () async {
      await backend.writeFor('p1', key(1), 'old origin');
      await backend.writeFor('p1', key(2), 'new origin');
      await backend.writeFor('p2', key(3), 'other profile');
      await backend.removeProfile('p1');
      expect(await backend.read(key(1)), isNull);
      expect(await backend.read(key(2)), isNull);
      expect(await backend.read(key(3)), 'other profile');
      await expectLater(
        backend.writeFor('p1', key(1), 'stale tab'),
        throwsStateError,
      );
      expect(await backend.read(key(1)), isNull);
    },
  );

  test('remove deletes one credential', () async {
    await backend.writeFor('p1', key(1), 'value');
    await backend.remove(key(1));
    expect(await backend.read(key(1)), isNull);
  });

  test('the vault writes through the profile and forgets it', () async {
    final vault = EndpointCredentialVault(
      backend: backend,
      beforeMutation: () async {},
    );
    final scope = EndpointCredentialScope(
      endpoint: Uri.parse('https://a.example'),
      profileId: 'p9',
    );
    await vault.write(scope, EndpointCredentialKind.endpointPassword, 'pw');
    expect(
      await vault.read(scope, EndpointCredentialKind.endpointPassword),
      'pw',
    );
    await vault.removeProfile('p9');
    expect(
      await vault.read(scope, EndpointCredentialKind.endpointPassword),
      isNull,
    );
  });
}
