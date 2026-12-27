import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:web/web.dart' as web;

import '../../shared/sessions/session_attachments.dart';
import 'attachment_blob_store.dart';

AttachmentBlobRepository createAttachmentBlobStore() =>
    WebAttachmentBlobStore();

/// The blob repository of the Web: content-addressed bytes, their sizes and
/// the pins that protect them in this site's IndexedDB, so a staged
/// attachment and a large prompt whose outcome is unknown outlive the page
/// (#559). Every change is one transaction, shared safely between tabs.
///
/// Where the browser offers no storage (a private window) or has no room
/// left, a blob lives in memory like before: it works until the page closes.
final class WebAttachmentBlobStore implements AttachmentBlobRepository {
  WebAttachmentBlobStore({
    this.databaseName = 'cw2.blobs',
    this.maxBytes = 256 * 1024 * 1024,
    Duration fresh = const Duration(minutes: 15),
  }) : _fresh = fresh,
       _memory = MemoryAttachmentBlobStore(maxBytes: maxBytes);

  final String databaseName;
  final int maxBytes;
  final MemoryAttachmentBlobStore _memory;
  Future<web.IDBDatabase>? _database;

  /// The owners this page still holds.
  final _forwards = <String>{};

  Future<web.IDBDatabase> _open() {
    late final Future<web.IDBDatabase> pending;
    // One closed by another tab or the browser is opened again when needed,
    // and so is one that failed to open.
    void closed() {
      if (identical(_database, pending)) _database = null;
    }

    pending = _database ??= _openDatabase(databaseName, onClosed: closed);
    return pending.catchError((Object error) {
      if (identical(_database, pending)) _database = null;
      throw error;
    });
  }

  @override
  Future<({String sha256, int byteSize, Uint8List head})> putStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    String? holder,
  }) async {
    final bytes = await collectBlob(stream, maxBytes: maxBytes);
    final stored = await putBytes(bytes, holder: holder);
    return (
      sha256: stored.sha256,
      byteSize: stored.byteSize,
      head: Uint8List.fromList(
        Uint8List.sublistView(bytes, 0, bytes.length.clamp(0, 4096)),
      ),
    );
  }

  @override
  Future<({String sha256, int byteSize})> putBytes(
    Uint8List bytes, {
    String? holder,
  }) async {
    final digest = sha256.convert(bytes).toString();
    if (holder != null) _forwards.add(holder);
    try {
      await _put(digest, bytes, holder);
    } on Object {
      try {
        // Perhaps no room: what nothing needs goes first, but not what was
        // used lately, whose draft or prompt may be about to pin it.
        await _evict(limit: 0, spare: _fresh);
        await _put(digest, bytes, holder);
      } on Object {
        return _memory.putBytes(bytes, holder: holder);
      }
    }
    return (sha256: digest, byteSize: bytes.length);
  }

  Future<void> _put(String digest, Uint8List bytes, String? holder) async {
    final db = await _open();
    final transaction = db.transaction(
      [_blobs.toJS, _sizes.toJS, _pins.toJS].toJS,
      'readwrite',
    );
    final done = _completion(transaction);
    // A copy of its own: a view would store the buffer behind it whole.
    transaction
        .objectStore(_blobs)
        .put(Uint8List.fromList(bytes).toJS, digest.toJS);
    transaction
        .objectStore(_sizes)
        .put(_entry(bytes.length, _now()), digest.toJS);
    if (holder != null) {
      final pins = transaction.objectStore(_pins);
      final held = pins.get(holder.toJS);
      held.onsuccess = ((web.Event _) {
        final digests = {..._digestsOf(held.result), digest};
        pins.put([for (final one in digests) one.toJS].toJS, holder.toJS);
      }).toJS;
    }
    await done;
    unawaited(_evict(keep: digest, spare: _fresh).catchError((Object _) {}));
  }

  @override
  Future<Uint8List?> readBytes(String digest, {int? maxBytes}) async {
    requireBlobDigest(digest);
    Uint8List? bytes;
    try {
      final db = await _open();
      final transaction = db.transaction(
        [_blobs.toJS, _sizes.toJS].toJS,
        'readwrite',
      );
      final found = _result(transaction.objectStore(_blobs).get(digest.toJS));
      final sizes = transaction.objectStore(_sizes);
      final size = sizes.get(digest.toJS);
      // Used now: the last to be evicted.
      size.onsuccess = ((web.Event _) {
        if (_sizeOf(size.result) case final length?) {
          sizes.put(_entry(length, _now()), digest.toJS);
        }
      }).toJS;
      final value = await found;
      if (value != null && value.isA<JSUint8Array>()) {
        bytes = Uint8List.fromList((value as JSUint8Array).toDart);
      }
    } on Object {
      // Perhaps in memory.
    }
    if (bytes == null) return _memory.readBytes(digest, maxBytes: maxBytes);
    if (maxBytes != null && bytes.length > maxBytes) {
      throw const AttachmentStageException(AttachmentStageFailure.tooLarge);
    }
    return bytes;
  }

  @override
  Stream<List<int>>? openRead(String digest) {
    requireBlobDigest(digest);
    return Stream.fromFuture(readBytes(digest)).asyncExpand(
      (bytes) => bytes == null ? const Stream.empty() : Stream.value(bytes),
    );
  }

  @override
  Future<int?> byteSizeOf(String digest) async {
    requireBlobDigest(digest);
    try {
      final db = await _open();
      final size = _sizeOf(
        await _result(
          db
              .transaction(_sizes.toJS, 'readonly')
              .objectStore(_sizes)
              .get(digest.toJS),
        ),
      );
      if (size != null) return size;
    } on Object {
      // Perhaps in memory.
    }
    return _memory.byteSizeOf(digest);
  }

  @override
  Future<void> pin(String ownerId, Iterable<String> digests) async {
    final valid = {for (final digest in digests) requireBlobDigest(digest)};
    valid.isEmpty ? _forwards.remove(ownerId) : _forwards.add(ownerId);
    AttachmentStageException? missing;
    try {
      final db = await _open();
      final transaction = db.transaction(
        [_sizes.toJS, _pins.toJS].toJS,
        'readwrite',
      );
      final done = _completion(transaction);
      final pins = transaction.objectStore(_pins);
      if (valid.isEmpty) {
        pins.delete(ownerId.toJS);
      } else {
        final held = pins.get(ownerId.toJS);
        final stored = transaction.objectStore(_sizes).getAllKeys();
        // The last request: the one before it has answered by then.
        stored.onsuccess = ((web.Event _) {
          final here = _digestsOf(stored.result);
          try {
            requirePinnable(
              valid,
              _digestsOf(held.result),
              (digest) => here.contains(digest) || _memory.holds(digest),
            );
          } on AttachmentStageException catch (error) {
            missing = error;
            return;
          }
          pins.put(
            [for (final digest in valid) digest.toJS].toJS,
            ownerId.toJS,
          );
        }).toJS;
      }
      await done;
    } on Object {
      // Memory holds the pin for as long as it holds the blob.
      requirePinnable(valid, null, _memory.holds);
    }
    if (missing case final error?) throw error;
    await _memory.pin(ownerId, valid.where(_memory.holds));
    await _evict().catchError((Object _) {});
  }

  @override
  Future<void> unpin(String ownerId) => pin(ownerId, const []);

  /// Deletes the least recently used blobs nothing pins, none used in the
  /// last [spare], until [limit] bytes are left, in one transaction, so a pin
  /// of another tab is always seen.
  Future<void> _evict({
    String? keep,
    int? limit,
    Duration spare = Duration.zero,
  }) async {
    final cap = limit ?? maxBytes;
    final since = _now() - spare.inMilliseconds;
    final db = await _open();
    final transaction = db.transaction(
      [_blobs.toJS, _sizes.toJS, _pins.toJS].toJS,
      'readwrite',
    );
    final done = _completion(transaction);
    final blobs = transaction.objectStore(_blobs);
    final sizes = transaction.objectStore(_sizes);
    final pins = transaction.objectStore(_pins);
    final owners = pins.getAllKeys();
    final pinned = pins.getAll();
    final digests = sizes.getAllKeys();
    final entries = sizes.getAll();
    // The last request: the ones before it have answered by then.
    entries.onsuccess = ((web.Event _) {
      final kept = <String>{?keep};
      final lists = (pinned.result as JSArray<JSAny?>).toDart;
      for (final (i, owner)
          in (owners.result as JSArray<JSAny?>).toDart.indexed) {
        final name = '${owner.dartify()}';
        // A forward dialog does not outlive its page; another tab may hold
        // one open for long.
        if (!_forwards.contains(name) &&
            stalePassingOwner(name, age: const Duration(days: 7))) {
          pins.delete(owner);
        } else if (lists[i].dartify() case final List<Object?> list) {
          kept.addAll(list.whereType<String>());
        }
      }
      var total = 0;
      final all = <(String, int, int)>[];
      final found = (entries.result as JSArray<JSAny?>).toDart;
      for (final (i, digest)
          in (digests.result as JSArray<JSAny?>).toDart.indexed) {
        final size = _sizeOf(found[i]) ?? 0;
        total += size;
        all.add(('${digest.dartify()}', size, _usedOf(found[i])));
      }
      all.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (digest, size, used) in all) {
        if (total <= cap) break;
        if (kept.contains(digest) || used > since) continue;
        blobs.delete(digest.toJS);
        sizes.delete(digest.toJS);
        total -= size;
      }
    }).toJS;
    await done;
  }

  /// How long a blob nothing pins yet is left alone: its draft or prompt may
  /// be about to pin it.
  final Duration _fresh;

  static int _now() => DateTime.now().millisecondsSinceEpoch;
}

/// The digests in what the browser keeps as a list of them.
Set<String> _digestsOf(JSAny? list) => switch (list.dartify()) {
  final List<Object?> digests => digests.whereType<String>().toSet(),
  _ => const {},
};

const _blobs = 'blobs';
const _sizes = 'sizes';
const _pins = 'pins';

JSObject _entry(int size, int used) => JSObject()
  ..setProperty('size'.toJS, size.toJS)
  ..setProperty('used'.toJS, used.toJS);

int? _sizeOf(JSAny? entry) => _number(entry, 'size');
int _usedOf(JSAny? entry) => _number(entry, 'used') ?? 0;

int? _number(JSAny? entry, String name) =>
    entry == null || !entry.isA<JSObject>()
    ? null
    : switch ((entry as JSObject).getProperty<JSAny?>(name.toJS).dartify()) {
        final num value => value.toInt(),
        _ => null,
      };

/// A browser storage step that failed; a browser error can name the origin.
final class _StorageFailure implements Exception {
  const _StorageFailure();
}

Future<web.IDBDatabase> _openDatabase(
  String name, {
  required void Function() onClosed,
}) {
  final request = web.window.indexedDB.open(name, 1);
  final opened = Completer<web.IDBDatabase>();
  void fail() {
    if (!opened.isCompleted) opened.completeError(const _StorageFailure());
  }

  request.onupgradeneeded = ((web.Event _) {
    final db = request.result as web.IDBDatabase;
    db.createObjectStore(_blobs);
    db.createObjectStore(_sizes);
    db.createObjectStore(_pins);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final db = request.result as web.IDBDatabase;
    // It already failed or timed out; this late connection is unused.
    if (opened.isCompleted) return db.close();
    db.onversionchange = ((web.Event _) {
      db.close();
      onClosed();
    }).toJS;
    db.onclose = ((web.Event _) => onClosed()).toJS;
    opened.complete(db);
  }).toJS;
  request.onerror = ((web.Event _) => fail()).toJS;
  request.onblocked = ((web.Event _) => fail()).toJS;
  final timer = Timer(const Duration(seconds: 10), fail);
  return opened.future.whenComplete(timer.cancel);
}

Future<JSAny?> _result(web.IDBRequest request) {
  final result = Completer<JSAny?>();
  request.onsuccess = ((web.Event _) => result.complete(request.result)).toJS;
  request.onerror = ((web.Event _) {
    if (!result.isCompleted) result.completeError(const _StorageFailure());
  }).toJS;
  return result.future;
}

Future<void> _completion(web.IDBTransaction transaction) {
  final done = Completer<void>();
  transaction.oncomplete = ((web.Event _) {
    if (!done.isCompleted) done.complete();
  }).toJS;
  void fail(web.Event _) {
    if (!done.isCompleted) done.completeError(const _StorageFailure());
  }

  transaction.onerror = fail.toJS;
  transaction.onabort = fail.toJS;
  return done.future;
}
