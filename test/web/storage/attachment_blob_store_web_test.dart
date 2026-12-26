@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/prompt_payload_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store_web.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

var _databases = 0;

Uint8List _bytes(int length, int value) =>
    Uint8List(length)..fillRange(0, length, value);

void main() {
  late String database;

  /// The store of a page: another one is the same site after a reload, or in
  /// another tab.
  WebAttachmentBlobStore page({
    int maxBytes = 1024 * 1024,
    Duration fresh = Duration.zero,
  }) => WebAttachmentBlobStore(
    databaseName: database,
    maxBytes: maxBytes,
    fresh: fresh,
  );

  setUp(() => database = 'cw2.blobs.test${_databases++}');
  tearDown(() => web.window.indexedDB.deleteDatabase(database));

  test('a staged attachment survives a reload (#559)', () async {
    final stored = await page().putStream(
      Stream.fromIterable([_bytes(5000, 1), const <int>[], _bytes(3, 2)]),
      maxBytes: 10000,
    );
    expect(stored.byteSize, 5003);
    expect(stored.head, hasLength(4096));
    final reloaded = page();
    expect(await reloaded.byteSizeOf(stored.sha256), 5003);
    final bytes = await reloaded.readBytes(stored.sha256);
    expect(bytes!.sublist(4999), [1, 2, 2, 2]);
    expect(
      await reloaded.openRead(stored.sha256)!.expand((c) => c).length,
      5003,
    );
    await expectLater(
      reloaded.readBytes(stored.sha256, maxBytes: 10),
      throwsA(isA<AttachmentStageException>()),
    );
    expect(await reloaded.readBytes('0' * 64), isNull);
  });

  test('a large prompt of unknown outcome survives a reload', () async {
    const id = CommandId('cmd-1');
    final prompt = jsonEncode({'text': 'á' * 400000});
    final ref = await PromptPayloadStore(page()).write(id, prompt);
    final reloaded = PromptPayloadStore(page());
    expect(await reloaded.read(ref!), prompt);
  });

  test('an empty or oversized stream stores nothing', () async {
    final store = page();
    for (final stream in [
      const Stream<List<int>>.empty(),
      Stream.value(_bytes(11, 1)),
    ]) {
      await expectLater(
        store.putStream(stream, maxBytes: 10),
        throwsA(isA<AttachmentStageException>()),
      );
    }
  });

  test('the least recently used leaves first, a pinned one never, also when '
      'another tab pinned it', () async {
    final one = page(maxBytes: 250);
    final other = page(maxBytes: 250);
    Future<String> put(int value) async {
      final stored = await one.putBytes(_bytes(100, value));
      // Their times must differ.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return stored.sha256;
    }

    final pinned = await put(1);
    await other.pin('draft', [pinned]);
    final old = await put(2);
    final used = await put(3);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await one.byteSizeOf(old), isNull);
    expect(await one.byteSizeOf(pinned), 100);
    await one.readBytes(used);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await other.unpin('draft');
    await put(4);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await one.byteSizeOf(pinned), isNull);
    expect(await one.byteSizeOf(used), 100);
  });

  test('files staged together all stay until their draft pins them', () async {
    final store = page(maxBytes: 150, fresh: const Duration(minutes: 1));
    final first = await store.putBytes(_bytes(100, 1));
    final second = await store.putBytes(_bytes(100, 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await store.byteSizeOf(first.sha256), 100);
    expect(await store.byteSizeOf(second.sha256), 100);
  });

  test('a file is held from the moment it is there', () async {
    final store = page(maxBytes: 150);
    final held = [
      for (var i = 1; i < 4; i++)
        (await store.putStream(
          Stream.value(_bytes(100, i)),
          maxBytes: 100,
          holder: 'stage:1:a',
        )).sha256,
    ];
    await store.putBytes(_bytes(100, 9));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final digest in held) {
      expect(await store.byteSizeOf(digest), 100);
    }
    await store.pin('draft', held);
    await store.unpin('stage:1:a');
    expect(await store.byteSizeOf(held.first), 100);
    await expectLater(
      store.pin('draft', [...held, 'a' * 64]),
      throwsA(isA<AttachmentStageException>()),
    );
  });

  test('a forward pin of an earlier day no longer holds its blob', () async {
    final store = page(maxBytes: 50);
    final blob = await store.putBytes(_bytes(100, 1));
    int day(int ago) =>
        DateTime.now().subtract(Duration(days: ago)).microsecondsSinceEpoch;
    final today = 'forward:${day(0)}:a';
    await store.pin(today, [blob.sha256]);
    expect(await store.byteSizeOf(blob.sha256), 100);
    // One this page still holds counts however old; another page's does not.
    final old = 'forward:${day(8)}:b';
    await store.pin(old, [blob.sha256]);
    await store.unpin(today);
    expect(await store.byteSizeOf(blob.sha256), 100);
    final reloaded = page(maxBytes: 50);
    await reloaded.putBytes(_bytes(40, 3));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await reloaded.byteSizeOf(blob.sha256), isNull);
    final fresh = await store.putBytes(_bytes(40, 2));
    expect(await store.readBytes(fresh.sha256), hasLength(40));
  });

  test('without the browser\'s storage a blob still works until the page '
      'closes', () async {
    // A newer database refuses this version, as an unavailable one does.
    final open = web.window.indexedDB.open(database, 9);
    final opened = Completer<void>();
    open.onsuccess = ((web.Event _) => opened.complete()).toJS;
    open.onerror = ((web.Event _) => opened.completeError('not opened')).toJS;
    await opened.future;
    (open.result as web.IDBDatabase).close();
    final store = page();
    final blob = await store.putBytes(_bytes(10, 1));
    await store.pin('draft', [blob.sha256]);
    expect(await store.readBytes(blob.sha256), hasLength(10));
    expect(await store.byteSizeOf(blob.sha256), 10);
    expect(await page().readBytes(blob.sha256), isNull);
  });
}
