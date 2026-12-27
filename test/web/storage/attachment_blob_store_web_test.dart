@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/prompt_payload_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store_web.dart';
import 'package:codewalk/platform/storage/origin_lock.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

var _databases = 0;

Uint8List _bytes(int length, int value) =>
    Uint8List(length)..fillRange(0, length, value);

const _mib = 1024 * 1024;

/// [length] bytes that differ from piece to piece.
Uint8List _mixed(int length) {
  final random = Random(740);
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i += 97) {
    bytes[i] = random.nextInt(256);
  }
  return bytes;
}

/// [bytes] in the odd sizes a source may give.
Stream<List<int>> _source(Uint8List bytes, [int chunk = 300007]) async* {
  for (var at = 0; at < bytes.length; at += chunk) {
    yield Uint8List.sublistView(bytes, at, min(at + chunk, bytes.length));
  }
}

JSAny? _js(String code) =>
    globalContext.callMethod<JSAny?>('eval'.toJS, code.toJS);

/// Calls [onPut] with the bytes of each buffer handed to the browser's
/// storage; where it answers false the browser is out of room.
void _watchPuts(bool Function(int bytes) onPut) {
  globalContext['cwOnPut'] = ((JSNumber bytes) => onPut(
    bytes.toDartInt,
  ).toJS).toJS;
  _js('''(() => {
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, ...key) {
      if (value instanceof Uint8Array && !cwOnPut(value.buffer.byteLength)) {
        throw new DOMException('', 'QuotaExceededError');
      }
      return put.call(this, value, ...key);
    };
    globalThis.cwEndPut = () => { IDBObjectStore.prototype.put = put; };
  })()''');
  addTearDown(() => _js('cwEndPut()'));
}

/// The browser ends the transactions that [method] a pin, as when it has no
/// room: the first [times] of them.
void _refusePins(String method, [int times = 1 << 30]) {
  _js('''(() => {
    const real = IDBObjectStore.prototype.$method;
    let left = $times;
    IDBObjectStore.prototype.$method = function (...args) {
      const request = real.apply(this, args);
      if (this.name === 'pins' && left-- > 0) this.transaction.abort();
      return request;
    };
    globalThis.cwEndPins = () => { IDBObjectStore.prototype.$method = real; };
  })()''');
  addTearDown(() => _js('cwEndPins()'));
}

void main() {
  late String database;

  Future<web.IDBDatabase> raw() async {
    final open = web.window.indexedDB.open(database, 1);
    final opened = Completer<web.IDBDatabase>();
    open.onupgradeneeded = ((web.Event _) {
      final db = open.result! as web.IDBDatabase;
      for (final name in ['blobs', 'sizes', 'pins']) {
        db.createObjectStore(name);
      }
    }).toJS;
    open.onsuccess = ((web.Event _) => opened.complete(
      open.result! as web.IDBDatabase,
    )).toJS;
    open.onerror = ((web.Event _) => opened.completeError('not opened')).toJS;
    return opened.future;
  }

  /// Changes `blobs` and `sizes` as no store of this version would.
  Future<void> alter(
    void Function(web.IDBObjectStore blobs, web.IDBObjectStore sizes) change,
  ) async {
    final db = await raw();
    final transaction = db.transaction(
      ['blobs'.toJS, 'sizes'.toJS].toJS,
      'readwrite',
    );
    final done = Completer<void>();
    transaction.oncomplete = ((web.Event _) => done.complete()).toJS;
    change(transaction.objectStore('blobs'), transaction.objectStore('sizes'));
    await done.future;
    db.close();
  }

  /// The keys of `blobs`.
  Future<List<Object?>> keys() async {
    late web.IDBRequest request;
    await alter((blobs, _) => request = blobs.getAllKeys());
    return [
      for (final key in (request.result! as JSArray<JSAny?>).toDart)
        key.dartify(),
    ];
  }

  /// The owners of pins.
  Future<List<Object?>> pins() async {
    final db = await raw();
    final request = db
        .transaction('pins'.toJS, 'readonly')
        .objectStore('pins')
        .getAllKeys();
    final done = Completer<void>();
    request.onsuccess = ((web.Event _) => done.complete()).toJS;
    await done.future;
    db.close();
    return [
      for (final key in (request.result! as JSArray<JSAny?>).toDart)
        key.dartify(),
    ];
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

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

  test('a large file is stored without ever being whole in memory '
      '(#740)', () async {
    // Every buffer the page makes or looks into, and what was read of the
    // file but is not in the storage yet.
    _js('''(() => {
      const Bytes = globalThis.Uint8Array;
      globalThis.cwLargest = 0;
      globalThis.Uint8Array = new Proxy(Bytes, {
        construct(target, args, self) {
          const made = Reflect.construct(
            target, args, self === globalThis.Uint8Array ? target : self);
          cwLargest = Math.max(cwLargest, made.buffer.byteLength);
          return made;
        },
      });
      globalThis.cwEndBytes = () => { globalThis.Uint8Array = Bytes; };
    })()''');
    addTearDown(() => _js('cwEndBytes()'));
    int largest() => (globalContext['cwLargest']! as JSNumber).toDartInt;
    expect(Uint8List(3 * _mib), hasLength(3 * _mib));
    expect(largest(), 3 * _mib, reason: 'the measure sees what Dart makes');
    globalContext['cwLargest'] = 0.toJS;

    const size = 12 * _mib;
    var read = 0;
    var stored = 0;
    var waiting = 0;
    var largestPut = 0;
    _watchPuts((bytes) {
      stored += bytes;
      largestPut = max(largestPut, bytes);
      return true;
    });
    Stream<List<int>> file() async* {
      while (read < size) {
        final piece = _bytes(min(1000 * 1000, size - read), read % 251);
        read += piece.length;
        waiting = max(waiting, read - stored);
        yield piece;
      }
    }

    final store = page(maxBytes: 256 * _mib);
    final kept = await store.putStream(file(), maxBytes: size);
    // ignore: avoid_print
    print('largest buffer ${largest()}, put $largestPut, waiting $waiting');
    expect(kept.byteSize, size);
    expect(
      kept.sha256,
      // Of the same bytes, by another program.
      'c56d12ad8963bbcf3af1a07e8f47b5784b7b86cd20ccc7f753d19d9c0b60ee56',
    );
    expect(stored, size);
    expect(largestPut, blobPieceBytes);
    expect(largest(), lessThanOrEqualTo(2 * _mib));
    expect(waiting, lessThanOrEqualTo(4 * _mib));
    // It is read in pieces too.
    globalContext['cwLargest'] = 0.toJS;
    var back = 0;
    await for (final piece in page(
      maxBytes: 64 * _mib,
    ).openRead(kept.sha256)!) {
      back += piece.length;
    }
    expect(back, size);
    expect(largest(), lessThanOrEqualTo(2 * _mib));
  });

  test('a file in pieces has the digest, bytes and head of the whole one, '
      'after a reload too', () async {
    for (final size in [_mib - 1, _mib, _mib + 1, 2 * _mib, 3 * _mib + 12345]) {
      final bytes = _mixed(size);
      final stored = await page(
        maxBytes: 64 * _mib,
      ).putStream(_source(bytes), maxBytes: size);
      expect(stored.sha256, sha256.convert(bytes).toString());
      expect(stored.byteSize, size);
      expect(stored.head, bytes.sublist(0, 4096));
      final reloaded = page(maxBytes: 64 * _mib);
      expect(await reloaded.byteSizeOf(stored.sha256), size);
      final back = await reloaded.readBytes(stored.sha256, maxBytes: size);
      expect(sha256.convert(back!).toString(), stored.sha256);
      final streamed = await sha256
          .bind(reloaded.openRead(stored.sha256)!)
          .first;
      expect('$streamed', stored.sha256);
      await expectLater(
        reloaded.readBytes(stored.sha256, maxBytes: size - 1),
        throwsA(isA<AttachmentStageException>()),
      );
    }
  });

  test('what was stored whole, before pieces, still opens and stays the only '
      'copy', () async {
    final bytes = _mixed(2 * _mib + 5);
    final digest = sha256.convert(bytes).toString();
    await alter((blobs, sizes) {
      blobs.put(bytes.toJS, digest.toJS);
      sizes.put({'size': bytes.length, 'used': 1}.jsify(), digest.toJS);
    });
    final store = page(maxBytes: 64 * _mib);
    expect(await store.byteSizeOf(digest), bytes.length);
    await store.pin('draft', [digest]);
    expect(await store.readBytes(digest), bytes);
    expect('${await sha256.bind(store.openRead(digest)!).first}', digest);
    final again = await store.putStream(_source(bytes), maxBytes: 4 * _mib);
    expect(again.sha256, digest);
    expect(await keys(), [digest]);
    expect(await store.readBytes(digest), bytes);
  });

  test('what is stored in pieces is not stored again whole', () async {
    final bytes = _mixed(2 * _mib + 5);
    final store = page(maxBytes: 64 * _mib);
    final digest = (await store.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
    )).sha256;
    final before = await keys();
    await store.putBytes(bytes, holder: 'draft');
    expect(await keys(), before);
    expect(before, isNot(contains(digest)));
    // Held by the second write.
    await page().putBytes(_bytes(10, 1));
    await settle();
    expect(await store.readBytes(digest), bytes);
  });

  test('a blob a page from before pieces evicted by its size is stored anew '
      'in one copy', () async {
    final bytes = _mixed(2 * _mib + 5);
    final digest = sha256.convert(bytes).toString();
    final store = page(maxBytes: 64 * _mib);
    Future<void> stage() => store.putStream(_source(bytes), maxBytes: 9 * _mib);
    Future<void> forget() => alter((blobs, sizes) {
      blobs.delete(digest.toJS);
      sizes.delete(digest.toJS);
    });
    await stage();
    final old = await keys();
    await forget();
    await stage();
    final anew = await keys();
    // Three pieces and their mark, none of them the old ones.
    expect(anew, hasLength(4));
    expect(
      anew
          .map((key) => '$key')
          .toSet()
          .intersection(old.map((key) => '$key').toSet()),
      isEmpty,
    );
    expect(await store.readBytes(digest), bytes);
    await forget();
    await store.putBytes(bytes);
    expect(await keys(), [digest]);
    expect(await store.readBytes(digest), bytes);
  });

  test('a read under way survives the eviction of another tab', () async {
    const fresh = Duration(minutes: 1);
    final bytes = _mixed(3 * _mib);
    final one = page(maxBytes: _mib, fresh: fresh);
    final other = page(maxBytes: _mib, fresh: fresh);
    final digest = (await one.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
    )).sha256;
    await settle();
    Future<void> age() => alter(
      (_, sizes) =>
          sizes.put({'size': bytes.length, 'used': 1}.jsify(), digest.toJS),
    );
    await age();
    final reading = StreamIterator(one.openRead(digest)!);
    expect(await reading.moveNext(), isTrue);
    final back = BytesBuilder()..add(reading.current);
    // Each of these evicts: over the limit, and nothing holds the file.
    final small = await other.putBytes(_bytes(10, 1));
    await other.pin('draft', [small.sha256]);
    await other.unpin('draft');
    await settle();
    // However long the read takes.
    await age();
    await other.unpin('draft');
    while (await reading.moveNext()) {
      back.add(reading.current);
    }
    expect(back.takeBytes(), bytes);
    // Read, and not used lately, it goes: the limit holds again.
    await settle();
    expect(await pins(), isEmpty);
    expect(await one.byteSizeOf(digest), isNull);
  });

  test('a read left early, refused or without room for its pin lets go of the '
      'file', () async {
    final bytes = _mixed(3 * _mib);
    final store = page(maxBytes: 64 * _mib);
    final digest = (await store.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
    )).sha256;
    final reading = StreamIterator(store.openRead(digest)!);
    expect(await reading.moveNext(), isTrue);
    expect(await pins(), hasLength(1));
    await reading.cancel();
    await settle();
    expect(await pins(), isEmpty);
    await expectLater(
      store.readBytes(digest, maxBytes: 10),
      throwsA(isA<AttachmentStageException>()),
    );
    await settle();
    expect(await pins(), isEmpty);
    _refusePins('put');
    expect(await store.readBytes(digest), bytes);
    final streamed = await sha256.bind(store.openRead(digest)!).first;
    expect('$streamed', digest);
  });

  test('a read that cannot be held is whole before it gives anything, and '
      'making room never takes its file', () async {
    final bytes = _mixed(3 * _mib);
    final one = page(maxBytes: _mib, fresh: const Duration(minutes: 1));
    final other = page(maxBytes: _mib);
    final digest = (await one.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
    )).sha256;
    await settle();
    await alter(
      (_, sizes) =>
          sizes.put({'size': bytes.length, 'used': 1}.jsify(), digest.toJS),
    );
    _refusePins('put');
    final reading = StreamIterator(one.openRead(digest)!);
    expect(await reading.moveNext(), isTrue);
    final back = BytesBuilder()..add(reading.current);
    expect(await pins(), isEmpty);
    await other.unpin('draft');
    expect(await one.byteSizeOf(digest), isNull);
    while (await reading.moveNext()) {
      back.add(reading.current);
    }
    expect(back.takeBytes(), bytes);
  });

  test('a read is held at the second try, and let go at the second', () async {
    final bytes = _mixed(2 * _mib + 5);
    final store = page(maxBytes: 64 * _mib);
    final digest = (await store.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
    )).sha256;
    await settle();
    _refusePins('put', 1);
    final reading = StreamIterator(store.openRead(digest)!);
    expect(await reading.moveNext(), isTrue);
    expect(await pins(), hasLength(1));
    _js('cwEndPins()');
    _refusePins('delete', 1);
    await reading.cancel();
    await settle();
    expect(await pins(), isEmpty);
    expect(await store.readBytes(digest), bytes);
  });

  test('the end of a read leaves what another tab has just stored', () async {
    const fresh = Duration(minutes: 1);
    final one = page(maxBytes: _mib, fresh: fresh);
    final other = page(maxBytes: _mib, fresh: fresh);
    final read = (await one.putStream(
      _source(_mixed(3 * _mib)),
      maxBytes: 9 * _mib,
    )).sha256;
    final reading = StreamIterator(one.openRead(read)!);
    expect(await reading.moveNext(), isTrue);
    final stored = (await other.putStream(
      _source(_mixed(2 * _mib + 5)),
      maxBytes: 9 * _mib,
    )).sha256;
    await reading.cancel();
    await settle();
    expect(await pins(), isEmpty);
    await other.pin('draft', [stored]);
    expect(await other.byteSizeOf(stored), 2 * _mib + 5);
  });

  test('of a file an older tab stored whole beside its pieces, a start keeps '
      'the whole one, once no read needs the pieces', () async {
    final bytes = _mixed(2 * _mib + 5);
    final store = page(maxBytes: 64 * _mib);
    final digest = (await store.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
      holder: 'draft',
    )).sha256;
    final reading = StreamIterator(store.openRead(digest)!);
    expect(await reading.moveNext(), isTrue);
    final back = BytesBuilder()..add(reading.current);
    await alter((blobs, sizes) {
      blobs.put(bytes.toJS, digest.toJS);
      sizes.put({'size': bytes.length, 'used': 1}.jsify(), digest.toJS);
    });
    await page(maxBytes: 64 * _mib).byteSizeOf(digest);
    await settle();
    while (await reading.moveNext()) {
      back.add(reading.current);
    }
    expect(back.takeBytes(), bytes);
    await settle();
    expect(await keys(), hasLength(5));
    final reloaded = page(maxBytes: 64 * _mib);
    await reloaded.byteSizeOf(digest);
    await settle();
    expect(await keys(), [digest]);
    expect(await pins(), ['draft']);
    expect(await reloaded.readBytes(digest), bytes);
  });

  test('a start trims the store to its limit', () async {
    final before = page();
    final old = await before.putBytes(_bytes(100, 1));
    final held = await before.putBytes(_bytes(100, 2));
    await before.pin('draft', [held.sha256]);
    await settle();
    final after = page(maxBytes: 150);
    await after.byteSizeOf(old.sha256);
    await settle();
    expect(await after.byteSizeOf(old.sha256), isNull);
    expect(await after.byteSizeOf(held.sha256), 100);
  });

  test('a file that fails or grows too large midway leaves nothing', () async {
    final store = page(maxBytes: 64 * _mib);
    final bytes = _mixed(5 * _mib);
    Stream<List<int>> failing() async* {
      yield* _source(bytes);
      throw const FormatException('gone');
    }

    await expectLater(
      store.putStream(failing(), maxBytes: 9 * _mib, holder: 'stage:1:a'),
      throwsFormatException,
    );
    await expectLater(
      store.putStream(_source(bytes), maxBytes: 4 * _mib),
      throwsA(
        isA<AttachmentStageException>().having(
          (error) => error.failure,
          'failure',
          AttachmentStageFailure.tooLarge,
        ),
      ),
    );
    expect(await keys(), isEmpty);
  });

  test('when the room ends midway the file lives in memory, whole and held, '
      'and leaves no piece behind', () async {
    var puts = 0;
    _watchPuts((_) => ++puts <= 3);
    final store = page(maxBytes: 64 * _mib);
    final bytes = _mixed(5 * _mib + 7);
    final stored = await store.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
      holder: 'stage:1:a',
    );
    expect(stored.sha256, sha256.convert(bytes).toString());
    expect(await store.readBytes(stored.sha256), bytes);
    expect(
      '${await sha256.bind(store.openRead(stored.sha256)!).first}',
      stored.sha256,
    );
    await store.pin('draft', [stored.sha256]);
    expect(await keys(), isEmpty);
    expect(await page().readBytes(stored.sha256), isNull);
  });

  test(
    'pieces lost during the write fail it instead of publishing it',
    () async {
      final store = page(maxBytes: 64 * _mib);
      final bytes = _mixed(4 * _mib);
      Stream<List<int>> robbed() async* {
        yield* _source(bytes);
        await alter((blobs, _) => blobs.clear());
      }

      await expectLater(
        store.putStream(robbed(), maxBytes: 9 * _mib),
        throwsA(
          isA<AttachmentStageException>().having(
            (error) => error.failure,
            'failure',
            AttachmentStageFailure.storageFailed,
          ),
        ),
      );
      expect(await keys(), isEmpty);
      expect(await store.byteSizeOf(sha256.convert(bytes).toString()), isNull);
    },
  );

  test('two tabs with the same file keep one copy, held by both', () async {
    final bytes = _mixed(3 * _mib);
    final one = page(maxBytes: 64 * _mib);
    final other = page(maxBytes: 64 * _mib);
    final stored = await Future.wait([
      one.putStream(_source(bytes), maxBytes: 9 * _mib, holder: 'stage:1:a'),
      other.putStream(_source(bytes), maxBytes: 9 * _mib, holder: 'stage:1:b'),
    ]);
    expect(stored.first.sha256, stored.last.sha256);
    // Three pieces and the mark that they are the blob.
    expect(await keys(), hasLength(4));
    await one.unpin('stage:1:a');
    await one.putBytes(_bytes(10, 1));
    expect(await other.readBytes(stored.last.sha256), bytes);
  });

  test('a start deletes what an ended page was writing, never what another '
      'tab still writes', () async {
    final bytes = _mixed(4 * _mib);
    final half = Completer<void>();
    final go = Completer<void>();
    Stream<List<int>> slow() async* {
      yield* _source(Uint8List.sublistView(bytes, 0, 3 * _mib));
      half.complete();
      await go.future;
      yield Uint8List.sublistView(bytes, 3 * _mib);
    }

    final writing = page(maxBytes: 64 * _mib);
    final stored = writing.putStream(slow(), maxBytes: 9 * _mib);
    await half.future;
    await settle();
    // One as old, whose page is gone, and one whose page holds its lock.
    await alter((blobs, _) {
      for (final upload in ['1-dead', '1-live']) {
        blobs.put(_bytes(9, 1).toJS, [upload.toJS, 0.toJS].toJS);
      }
    });
    final leave = Completer<void>();
    final live = runExclusive('$database:1-live', () => leave.future);
    await page(maxBytes: 64 * _mib).byteSizeOf('0' * 64);
    await settle();
    final uploads = {
      for (final key in await keys())
        if (key case [final String upload, num _]) upload,
    };
    expect(uploads, hasLength(2));
    expect(uploads, contains('1-live'));
    go.complete();
    final digest = (await stored).sha256;
    expect(await page(maxBytes: 64 * _mib).readBytes(digest), bytes);
    leave.complete();
    await live;
    await page(maxBytes: 64 * _mib).byteSizeOf('0' * 64);
    await settle();
    expect(await keys(), hasLength(5));
    expect(await page(maxBytes: 64 * _mib).readBytes(digest), bytes);
  });

  test('a file in pieces is evicted with all of them, and one evicted by a '
      'page from before pieces is swept', () async {
    final store = page(maxBytes: 3 * _mib);
    final first = await store.putStream(
      _source(_mixed(2 * _mib + 1)),
      maxBytes: 9 * _mib,
    );
    await settle();
    final next = await store.putBytes(_bytes(_mib, 3));
    await settle();
    expect(await store.byteSizeOf(first.sha256), isNull);
    expect(await keys(), [next.sha256]);

    final other = await store.putStream(
      _source(_mixed(2 * _mib + 2)),
      maxBytes: 9 * _mib,
    );
    await settle();
    // Such a page knows the digest alone.
    await alter((blobs, sizes) {
      blobs.delete(other.sha256.toJS);
      sizes.delete(other.sha256.toJS);
    });
    expect(await store.readBytes(other.sha256), isNull);
    await page(maxBytes: 3 * _mib).byteSizeOf(next.sha256);
    await settle();
    expect(
      (await keys()).whereType<List<Object?>>().where((key) => key[1] is num),
      isEmpty,
    );
  });

  test('without the browser\'s storage a large file is held once, in its '
      'pieces', () async {
    final open = web.window.indexedDB.open(database, 9);
    final opened = Completer<void>();
    open.onsuccess = ((web.Event _) => opened.complete()).toJS;
    open.onerror = ((web.Event _) => opened.completeError('not opened')).toJS;
    await opened.future;
    (open.result! as web.IDBDatabase).close();
    final store = page();
    final bytes = _mixed(3 * _mib + 9);
    final stored = await store.putStream(
      _source(bytes),
      maxBytes: 9 * _mib,
      holder: 'stage:1:a',
    );
    expect(stored.sha256, sha256.convert(bytes).toString());
    final pieces = await store.openRead(stored.sha256)!.toList();
    expect(pieces.map((piece) => piece.length), [_mib, _mib, _mib, 9]);
    expect(await store.readBytes(stored.sha256), bytes);
    await store.pin('draft', [stored.sha256]);
  });
}
