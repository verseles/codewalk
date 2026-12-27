import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:web/web.dart' as web;

import '../../shared/sessions/session_attachments.dart';
import 'attachment_blob_store.dart';
import 'origin_lock.dart';

AttachmentBlobRepository createAttachmentBlobStore() =>
    WebAttachmentBlobStore();

/// The blob repository of the Web: content-addressed bytes, their sizes and
/// the pins that protect them in this site's IndexedDB, so a staged
/// attachment and a large prompt whose outcome is unknown outlive the page
/// (#559). Every change is one transaction, shared safely between tabs.
///
/// A stream over [blobPieceBytes] is stored piece by piece as it is read, so
/// the page never holds it whole (#740). `blobs` has three kinds of record:
/// a blob whole under its digest (a small one, or one from before #740), a
/// piece under `[upload, index]`, and under `[digest, upload]` the mark that
/// the pieces of that upload are that blob. Without the mark they are an
/// unfinished write, which a later start deletes. The database keeps its
/// version, so a page from before #740 still open works beside this one.
///
/// Where the browser offers no storage (a private window) or has no room
/// left, a blob lives in memory, once: it works until the page closes.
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
    return pending.then(
      (db) {
        if (!_swept) {
          _swept = true;
          unawaited(
            _sweep()
                .catchError((Object _) {})
                // Another page may have left it over the limit.
                .then((_) => _evict(spare: _fresh))
                .catchError((Object _) {}),
          );
        }
        return db;
      },
      onError: (Object error) {
        if (identical(_database, pending)) _database = null;
        throw error;
      },
    );
  }

  bool _swept = false;

  @override
  Future<({String sha256, int byteSize, Uint8List head})> putStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    String? holder,
  }) async {
    final pieces = StreamIterator(blobPieces(stream, maxBytes: maxBytes));
    try {
      // There is a first one, or it throws.
      await pieces.moveNext();
      final first = pieces.current;
      final ({String sha256, int byteSize}) stored;
      if (await pieces.moveNext()) {
        if (holder != null) _forwards.add(holder);
        stored = await _putPieces(first, pieces, holder);
      } else {
        stored = await putBytes(first, holder: holder);
      }
      return (
        sha256: stored.sha256,
        byteSize: stored.byteSize,
        head: blobHead(first),
      );
    } finally {
      await pieces.cancel();
    }
  }

  /// Stores [first] and what [rest] is at and still has, under a lock that
  /// tells other tabs this write is going on.
  Future<({String sha256, int byteSize})> _putPieces(
    Uint8List first,
    StreamIterator<Uint8List> rest,
    String? holder,
  ) async {
    final upload = '${_now()}-${_token()}';
    var began = false;
    Future<({String sha256, int byteSize})> write() {
      began = true;
      return _writePieces(upload, first, rest, holder);
    }

    try {
      return await runExclusive(_lockOf(upload), write);
    } on Object {
      if (began) rethrow;
      // A browser that refuses storage refuses its locks too.
      return write();
    }
  }

  Future<({String sha256, int byteSize})> _writePieces(
    String upload,
    Uint8List first,
    StreamIterator<Uint8List> rest,
    String? holder,
  ) async {
    final hash = BlobHash();
    var count = 0;
    var size = 0;
    // All of them, once the browser takes no more.
    List<Uint8List>? held;
    var published = false;
    try {
      var piece = first;
      while (true) {
        hash.add(piece);
        size += piece.length;
        if (held == null) {
          try {
            await _withRoom(() => _putPiece(upload, count, piece));
          } on Object {
            held = await _takeBack(upload, count);
          }
        }
        held?.add(piece);
        // [rest] is at the second already.
        if (++count > 1 && !await rest.moveNext()) break;
        piece = rest.current;
      }
      final digest = hash.close();
      if (held == null) {
        try {
          await _withRoom(() => _publish(digest, upload, count, size, holder));
          published = true;
          _evictSoon(digest);
          return (sha256: digest, byteSize: size);
        } on Object {
          held = await _takeBack(upload, count);
        }
      }
      return _memory.putPieces(digest, held, holder: holder);
    } finally {
      if (!published) await _discard(upload).catchError((Object _) {});
    }
  }

  Future<void> _putPiece(String upload, int index, Uint8List piece) async {
    final db = await _open();
    final transaction = db.transaction(_blobs.toJS, 'readwrite');
    final done = _completion(transaction);
    transaction
        .objectStore(_blobs)
        .put(piece.toJS, [upload.toJS, index.toJS].toJS);
    await done;
  }

  /// Makes the pieces of [upload] the blob [digest], held by [holder], in one
  /// step; one that is here already stays, and they go.
  Future<void> _publish(
    String digest,
    String upload,
    int count,
    int size,
    String? holder,
  ) async {
    final db = await _open();
    final transaction = db.transaction(
      [_blobs.toJS, _sizes.toJS, _pins.toJS].toJS,
      'readwrite',
    );
    final done = _completion(transaction);
    final blobs = transaction.objectStore(_blobs);
    final sizes = transaction.objectStore(_sizes);
    final whole = blobs.count(digest.toJS);
    final marks = blobs.getAllKeys(_under(digest));
    final pieces = blobs.count(_under(upload));
    final known = sizes.count(digest.toJS);
    int of(web.IDBRequest request) => (request.result as JSNumber).toDartInt;
    // The last request: the ones before it have answered by then.
    known.onsuccess = ((web.Event _) {
      final before = _keysOf(marks.result).marks;
      if (of(known) > 0 && (of(whole) > 0 || before.isNotEmpty)) {
        blobs.delete(_under(upload));
      } else if (of(pieces) == count) {
        // Left by a page from before #740, which evicted the blob by its size.
        _drop(blobs, digest, before);
        blobs.put(true.toJS, [digest.toJS, upload.toJS].toJS);
      } else {
        // The browser or another tab deleted some.
        return transaction.abort();
      }
      sizes.put(_entry(size, _now()), digest.toJS);
    }).toJS;
    if (holder != null) _hold(transaction, holder, digest);
    await done;
  }

  /// The first [count] pieces of [upload], for memory to hold from now on.
  Future<List<Uint8List>> _takeBack(String upload, int count) async {
    try {
      return [for (var i = 0; i < count; i++) await _piece(upload, i)];
    } on Object {
      throw const AttachmentStageException(
        AttachmentStageFailure.storageFailed,
      );
    }
  }

  Future<Uint8List> _piece(String upload, int index) async {
    final db = await _open();
    final piece = await _result(
      db
          .transaction(_blobs.toJS, 'readonly')
          .objectStore(_blobs)
          .get([upload.toJS, index.toJS].toJS),
    );
    return _bytesIn(piece) ?? (throw const _StorageFailure());
  }

  Stream<Uint8List> _piecesOf(_Found found) async* {
    if (found.held case final held?) yield* Stream.fromIterable(held);
    final upload = found.upload;
    if (upload == null) return;
    for (var at = 0, i = 0; at < found.size; i++) {
      final piece = await _piece(upload, i);
      at += piece.length;
      yield piece;
    }
  }

  Future<void> _discard(String upload) async {
    final db = await _open();
    final transaction = db.transaction(_blobs.toJS, 'readwrite');
    final done = _completion(transaction);
    transaction.objectStore(_blobs).delete(_under(upload));
    await done;
  }

  static String _token() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 3; i++) random.nextInt(1 << 30).toRadixString(16),
    ].join('-');
  }

  String _lockOf(String upload) => '$databaseName:$upload';

  /// Deletes the pieces that are no blob's, unless a page still writes them.
  Future<void> _sweep() async {
    for (final upload in await _loose()) {
      if ((web.window.navigator as JSObject).has('locks')) {
        JSPromise<JSAny?> ended(web.Lock? lock) => () async {
          if (lock != null) await _loose(delete: upload);
        }().toJS;
        await web.window.navigator.locks
            .request(
              _lockOf(upload),
              web.LockOptions(ifAvailable: true),
              ended.toJS,
            )
            .toDart;
      } else {
        // As on disk: a page that still writes ends within minutes, and one
        // that does not finds its pieces gone and says so.
        final started = int.tryParse(upload.split('-').first) ?? 0;
        if (_now() - started > const Duration(hours: 1).inMilliseconds) {
          await _loose(delete: upload);
        }
      }
    }
  }

  /// The uploads whose pieces are no blob's, or of one that is here whole too,
  /// stored by a page from before #740. The one to [delete] goes, if it is
  /// still among them.
  Future<Set<String>> _loose({String? delete}) async {
    final db = await _open();
    final transaction = db.transaction(
      [_blobs.toJS, _sizes.toJS, _pins.toJS].toJS,
      delete == null ? 'readonly' : 'readwrite',
    );
    final done = _completion(transaction);
    final blobs = transaction.objectStore(_blobs);
    final keys = blobs.getAllKeys();
    final pins = transaction.objectStore(_pins);
    final owners = pins.getAllKeys();
    final pinned = pins.getAll();
    final known = transaction.objectStore(_sizes).getAllKeys();
    final loose = <String>{};
    known.onsuccess = ((web.Event _) {
      final digests = _digestsOf(known.result);
      final (:marks, :uploads) = _keysOf(keys.result);
      loose.addAll(uploads);
      final whole = _digestsOf(keys.result);
      final reading = {
        for (final (_, name, held) in _pinsOf(owners.result, pinned.result))
          if (name.contains(':$_reads') && !_gone(name)) ...held,
      };
      for (final (digest, upload) in marks) {
        if (digests.contains(digest) &&
            (!whole.contains(digest) || reading.contains(digest))) {
          loose.remove(upload);
        } else if (upload == delete) {
          // Else a page from before #740 evicted the blob, but not its pieces.
          blobs.delete([digest.toJS, upload.toJS].toJS);
        }
      }
      if (delete != null && loose.contains(delete)) {
        blobs.delete(_under(delete));
      }
    }).toJS;
    await done;
    return loose;
  }

  @override
  Future<({String sha256, int byteSize})> putBytes(
    Uint8List bytes, {
    String? holder,
  }) async {
    final digest = sha256.convert(bytes).toString();
    if (holder != null) _forwards.add(holder);
    try {
      await _withRoom(() => _put(digest, bytes, holder));
    } on Object {
      return _memory.putBytes(bytes, holder: holder);
    }
    return (sha256: digest, byteSize: bytes.length);
  }

  /// Runs [write], again if it fails: perhaps no room, so what nothing needs
  /// goes first, but not what was used lately, whose draft or prompt may be
  /// about to pin it, nor [keep].
  Future<T> _withRoom<T>(Future<T> Function() write, {String? keep}) async {
    try {
      return await write();
    } on Object {
      await _evict(keep: keep, limit: 0, spare: _fresh);
      return write();
    }
  }

  /// Adds [digest] to what [holder] holds.
  void _hold(web.IDBTransaction transaction, String holder, String digest) {
    final pins = transaction.objectStore(_pins);
    final held = pins.get(holder.toJS);
    held.onsuccess = ((web.Event _) {
      final digests = {..._digestsOf(held.result), digest};
      pins.put([for (final one in digests) one.toJS].toJS, holder.toJS);
    }).toJS;
  }

  void _evictSoon(String keep) =>
      unawaited(_evict(keep: keep, spare: _fresh).catchError((Object _) {}));

  Future<void> _put(String digest, Uint8List bytes, String? holder) async {
    final db = await _open();
    final transaction = db.transaction(
      [_blobs.toJS, _sizes.toJS, _pins.toJS].toJS,
      'readwrite',
    );
    final done = _completion(transaction);
    final blobs = transaction.objectStore(_blobs);
    final sizes = transaction.objectStore(_sizes);
    final marks = blobs.getAllKeys(_under(digest));
    final known = sizes.count(digest.toJS);
    // The last request: the one before it has answered by then.
    known.onsuccess = ((web.Event _) {
      final before = _keysOf(marks.result).marks;
      // Here in pieces already: one copy is enough.
      if ((known.result as JSNumber).toDartInt == 0 || before.isEmpty) {
        _drop(blobs, digest, before);
        // A copy of its own: a view would store the buffer behind it whole.
        blobs.put(Uint8List.fromList(bytes).toJS, digest.toJS);
      }
      sizes.put(_entry(bytes.length, _now()), digest.toJS);
    }).toJS;
    if (holder != null) _hold(transaction, holder, digest);
    await done;
    _evictSoon(digest);
  }

  /// [digest] in the browser's storage, ready to be read whatever is evicted
  /// meanwhile: held already, or in pieces that a `reader` holds, who must be
  /// released. Without room for that pin the pieces are read at once, unless
  /// they are over [maxBytes].
  Future<_Found?> _find(String digest, {int? maxBytes}) async {
    try {
      await _open();
    } on Object {
      // Perhaps in memory.
      return null;
    }
    try {
      return await _withRoom(() async {
        final reader =
            'stage:${DateTime.now().microsecondsSinceEpoch}:$_reads${_token()}';
        _forwards.add(reader);
        _Found? found;
        try {
          return found = await _look(digest, reader: reader);
        } finally {
          if (found?.reader == null) _forwards.remove(reader);
        }
      }, keep: digest);
    } on Object {
      try {
        return await _look(digest, maxBytes: maxBytes);
      } on Object {
        return null;
      }
    }
  }

  /// Finds [digest] in one transaction. With a [reader] it is used now, the
  /// last to be evicted, and one in pieces is pinned for it by the time this
  /// ends; without one nothing is written, and the pieces are read here.
  Future<_Found?> _look(String digest, {String? reader, int? maxBytes}) async {
    final db = await _open();
    final transaction = db.transaction(
      [_blobs.toJS, _sizes.toJS, _pins.toJS].toJS,
      reader == null ? 'readonly' : 'readwrite',
    );
    final done = _completion(transaction);
    final blobs = transaction.objectStore(_blobs);
    final value = blobs.get(digest.toJS);
    final marks = blobs.getAllKeys(_under(digest));
    final sizes = transaction.objectStore(_sizes);
    final entry = sizes.get(digest.toJS);
    final read = Completer<_Found?>();
    // The last request: the ones before it have answered by then.
    entry.onsuccess = ((web.Event _) {
      final whole = _bytesIn(value.result);
      final size = _sizeOf(entry.result);
      final upload = _keysOf(marks.result).marks.firstOrNull?.$2;
      final inPieces = whole == null && upload != null && size != null;
      if (whole != null) {
        read.complete((
          held: [Uint8List.fromList(whole)],
          upload: null,
          reader: null,
          size: whole.length,
        ));
      } else if (!inPieces) {
        read.complete(null);
      } else if (reader != null || maxBytes != null && size > maxBytes) {
        read.complete((held: null, upload: upload, reader: reader, size: size));
      } else {
        final all = blobs.getAll(_under(upload));
        all.onsuccess = ((web.Event _) {
          final held = [
            for (final piece in (all.result as JSArray<JSAny?>).toDart)
              ?_bytesIn(piece),
          ];
          if (held.fold(0, (sum, piece) => sum + piece.length) != size) {
            return read.completeError(const _StorageFailure());
          }
          read.complete((held: held, upload: null, reader: null, size: size));
        }).toJS;
      }
      if (reader == null || size == null) return;
      sizes.put(_entry(size, _now()), digest.toJS);
      if (inPieces) {
        transaction.objectStore(_pins).put([digest.toJS].toJS, reader.toJS);
      }
    }).toJS;
    // What was read is here even if the transaction then fails; a pin is not.
    final found = await Future.any([read.future, done.then((_) => null)]);
    if (found?.reader != null) await done;
    return found;
  }

  /// Lets go of what [reader] held. If the browser refuses twice, the pin goes
  /// as one of a page that ended.
  Future<void> _release(String reader) async {
    Future<void> delete() async {
      final db = await _open();
      final transaction = db.transaction(_pins.toJS, 'readwrite');
      final done = _completion(transaction);
      transaction.objectStore(_pins).delete(reader.toJS);
      await done;
    }

    try {
      await delete().catchError((Object _) => delete());
    } on Object {
      // Left to [_gone].
    }
    _forwards.remove(reader);
    // Another tab may be about to pin what it has just stored.
    await _evict(spare: _fresh).catchError((Object _) {});
  }

  @override
  Future<Uint8List?> readBytes(String digest, {int? maxBytes}) async {
    requireBlobDigest(digest);
    final found = await _find(digest, maxBytes: maxBytes);
    if (found == null) return _memory.readBytes(digest, maxBytes: maxBytes);
    try {
      if (maxBytes != null && found.size > maxBytes) {
        throw const AttachmentStageException(AttachmentStageFailure.tooLarge);
      }
      if (found.held case [final whole]) return whole;
      final bytes = Uint8List(found.size);
      var at = 0;
      await for (final piece in _piecesOf(found)) {
        bytes.setAll(at, piece);
        at += piece.length;
      }
      return bytes;
    } on AttachmentStageException {
      rethrow;
    } on Object {
      return null;
    } finally {
      if (found.reader case final reader?) unawaited(_release(reader));
    }
  }

  @override
  Stream<List<int>>? openRead(String digest) =>
      _read(requireBlobDigest(digest));

  Stream<List<int>> _read(String digest) async* {
    final found = await _find(digest);
    try {
      if (found != null) {
        yield* _piecesOf(found);
      } else if (_memory.openRead(digest) case final held?) {
        yield* held;
      }
    } finally {
      // Also when its listener leaves.
      if (found?.reader case final reader?) unawaited(_release(reader));
    }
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
    final keys = blobs.getAllKeys(_lists);
    final digests = sizes.getAllKeys();
    final entries = sizes.getAll();
    // The last request: the ones before it have answered by then.
    entries.onsuccess = ((web.Event _) {
      final kept = <String>{?keep};
      for (final (owner, name, held) in _pinsOf(owners.result, pinned.result)) {
        _gone(name) ? pins.delete(owner) : kept.addAll(held);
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
      final marks = _keysOf(keys.result).marks;
      all.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (digest, size, used) in all) {
        if (total <= cap) break;
        if (kept.contains(digest) || used > since) continue;
        _drop(blobs, digest, marks.where((mark) => mark.$1 == digest));
        sizes.delete(digest.toJS);
        total -= size;
      }
    }).toJS;
    await done;
  }

  /// Whether [owner] ended without letting go. A forward dialog does not
  /// outlive its page; another tab may hold one open for long.
  bool _gone(String owner) =>
      !_forwards.contains(owner) &&
      stalePassingOwner(owner, age: const Duration(days: 7));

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

/// The owners of pins, as stored and by name, and what each holds.
Iterable<(JSAny?, String, Set<String>)> _pinsOf(
  JSAny? owners,
  JSAny? pinned,
) sync* {
  final lists = (pinned as JSArray<JSAny?>).toDart;
  for (final (i, owner) in (owners as JSArray<JSAny?>).toDart.indexed) {
    yield (owner, '${owner.dartify()}', _digestsOf(lists[i]));
  }
}

/// The keys of `blobs` that are lists: each mark's digest and upload, and the
/// uploads that have pieces.
({List<(String, String)> marks, Set<String> uploads}) _keysOf(JSAny? keys) {
  final marks = <(String, String)>[];
  final uploads = <String>{};
  for (final key in (keys as JSArray<JSAny?>).toDart) {
    switch (key.dartify()) {
      case [final String digest, final String upload]:
        marks.add((digest, upload));
      case [final String upload, num _]:
        uploads.add(upload);
    }
  }
  return (marks: marks, uploads: uploads);
}

/// Deletes [digest] whole, and in the pieces its [marks] name.
void _drop(
  web.IDBObjectStore blobs,
  String digest,
  Iterable<(String, String)> marks,
) {
  blobs.delete(digest.toJS);
  for (final (_, upload) in marks) {
    blobs
      ..delete([digest.toJS, upload.toJS].toJS)
      ..delete(_under(upload));
  }
}

/// The keys that are lists of [first] and something else.
web.IDBKeyRange _under(String first) =>
    web.IDBKeyRange.bound([first.toJS].toJS, [first.toJS, <JSAny>[].toJS].toJS);

/// The keys that are lists: IndexedDB orders them after every other key.
web.IDBKeyRange get _lists => web.IDBKeyRange.lowerBound(<JSAny>[].toJS);

const _blobs = 'blobs';
const _sizes = 'sizes';
const _pins = 'pins';

/// What marks the `stage:` owner of a read, which older pages reap too.
const _reads = 'read-';

/// A blob in the browser's storage: its bytes, or else the upload whose pieces
/// they are and the owner that holds them for this read.
typedef _Found = ({
  List<Uint8List>? held,
  String? upload,
  String? reader,
  int size,
});

Uint8List? _bytesIn(JSAny? value) => value != null && value.isA<JSUint8Array>()
    ? (value as JSUint8Array).toDart
    : null;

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
