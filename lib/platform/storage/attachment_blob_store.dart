import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../shared/sessions/session_attachments.dart';

final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Validates a 64-character lowercase hexadecimal SHA-256 digest before it can
/// be used as a content-addressed key or filename.
String requireBlobDigest(String sha256Hex) {
  if (!_sha256Pattern.hasMatch(sha256Hex)) {
    throw ArgumentError.value(sha256Hex, 'sha256', 'Invalid SHA-256 digest.');
  }
  return sha256Hex;
}

/// Refuses to pin [digests] for an owner of [held] when one that is new to it
/// is not [here]: it would seem kept, and be gone.
void requirePinnable(
  Set<String> digests,
  Set<String>? held,
  bool Function(String digest) here,
) {
  for (final digest in digests) {
    if (held != null && held.contains(digest) || here(digest)) continue;
    throw const AttachmentStageException(AttachmentStageFailure.storageFailed);
  }
}

/// Whether [owner] pins only while something runs: `forward:` a dialog,
/// `stage:` files on their way into a composer. It does not outlive the app.
bool passingOwner(String owner) =>
    owner.startsWith('forward:') || owner.startsWith('stage:');

/// Whether [owner] is the dated pin of a [passingOwner] from more than [age]
/// ago, which nothing live can still need; opaque owners are preserved.
bool stalePassingOwner(
  String owner, {
  Duration age = const Duration(hours: 24),
}) {
  if (!passingOwner(owner)) return false;
  final parts = owner.split(':');
  final created = parts.length > 2 ? int.tryParse(parts[1]) : null;
  return created != null &&
      DateTime.now().difference(DateTime.fromMicrosecondsSinceEpoch(created)) >
          age;
}

/// The size of every piece of [blobPieces] but the last.
const blobPieceBytes = 1024 * 1024;

/// [stream] in pieces of [blobPieceBytes], each a buffer of its own and asked
/// for only once the one before was taken, refusing a stream that is empty or
/// over [maxBytes].
Stream<Uint8List> blobPieces(
  Stream<List<int>> stream, {
  required int maxBytes,
}) async* {
  Uint8List? piece;
  var filled = 0;
  var total = 0;
  await for (final chunk in stream) {
    total += chunk.length;
    if (total > maxBytes) {
      throw const AttachmentStageException(AttachmentStageFailure.tooLarge);
    }
    for (var at = 0; at < chunk.length;) {
      final into = piece ??= Uint8List(blobPieceBytes);
      final take = min(chunk.length - at, blobPieceBytes - filled);
      into.setRange(filled, filled + take, chunk, at);
      at += take;
      filled += take;
      if (filled < blobPieceBytes) continue;
      yield into;
      piece = null;
      filled = 0;
    }
  }
  if (total == 0) {
    throw const AttachmentStageException(AttachmentStageFailure.emptyFile);
  }
  if (piece != null) yield piece.sublist(0, filled);
}

/// What the type of a file is told from, given its first [piece].
Uint8List blobHead(Uint8List piece) =>
    piece.sublist(0, min(piece.length, 4096));

/// The SHA-256 of a blob that comes in pieces.
final class BlobHash {
  late Digest _digest;
  late final _sink = sha256.startChunkedConversion(
    ChunkedConversionSink.withCallback((all) => _digest = all.single),
  );

  void add(Uint8List piece) => _sink.add(piece);

  String close() {
    _sink.close();
    return _digest.toString();
  }
}

/// Pure in-memory content-addressed blob repository with LRU eviction and pin
/// protection. Used in tests, and on the Web where the browser stores
/// nothing.
final class MemoryAttachmentBlobStore implements AttachmentBlobRepository {
  MemoryAttachmentBlobStore({this.maxBytes = 256 * 1024 * 1024});

  final int maxBytes;

  /// Each blob in the pieces it came in, so that it is held once.
  final _entries = <String, List<Uint8List>>{};
  final _pins = <String, Set<String>>{};
  int _totalBytes = 0;

  bool holds(String digest) => _entries.containsKey(digest);

  Set<String> get _allPinned => {for (final set in _pins.values) ...set};

  @override
  Future<({String sha256, int byteSize, Uint8List head})> putStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    String? holder,
  }) async {
    final hash = BlobHash();
    final pieces = <Uint8List>[];
    await for (final piece in blobPieces(stream, maxBytes: maxBytes)) {
      hash.add(piece);
      pieces.add(piece);
    }
    final stored = putPieces(hash.close(), pieces, holder: holder);
    return (
      sha256: stored.sha256,
      byteSize: stored.byteSize,
      head: blobHead(pieces.first),
    );
  }

  @override
  Future<({String sha256, int byteSize})> putBytes(
    Uint8List bytes, {
    String? holder,
  }) async => putPieces(sha256.convert(bytes).toString(), [
    Uint8List.fromList(bytes),
  ], holder: holder);

  /// Keeps [pieces] themselves, not a copy, as the blob [digest].
  ({String sha256, int byteSize}) putPieces(
    String digest,
    List<Uint8List> pieces, {
    String? holder,
  }) {
    if (holder != null) (_pins[holder] ??= {}).add(digest);
    final existing = _entries.remove(digest);
    _entries[digest] = existing ?? pieces;
    final size = _sizeOf(pieces);
    if (existing == null) {
      _totalBytes += size;
      _evictIfNeeded(keepDigest: digest);
    }
    return (sha256: digest, byteSize: size);
  }

  static int _sizeOf(List<Uint8List> pieces) =>
      pieces.fold(0, (total, piece) => total + piece.length);

  @override
  Future<Uint8List?> readBytes(String digest, {int? maxBytes}) async {
    requireBlobDigest(digest);
    final existing = _entries.remove(digest);
    if (existing == null) return null;
    _entries[digest] = existing;
    if (maxBytes != null && _sizeOf(existing) > maxBytes) {
      throw const AttachmentStageException(AttachmentStageFailure.tooLarge);
    }
    final bytes = Uint8List(_sizeOf(existing));
    var at = 0;
    for (final piece in existing) {
      bytes.setAll(at, piece);
      at += piece.length;
    }
    return bytes;
  }

  @override
  Stream<List<int>>? openRead(String digest) {
    requireBlobDigest(digest);
    final existing = _entries[digest];
    if (existing == null) return null;
    return Stream.fromIterable(existing.map(Uint8List.fromList));
  }

  @override
  Future<int?> byteSizeOf(String digest) async {
    requireBlobDigest(digest);
    final existing = _entries[digest];
    return existing == null ? null : _sizeOf(existing);
  }

  @override
  Future<void> pin(String ownerId, Iterable<String> digests) async {
    final valid = {for (final d in digests) requireBlobDigest(d)};
    final existing = _pins[ownerId];
    if (valid.isEmpty) {
      if (existing == null) return;
      _pins.remove(ownerId);
    } else {
      if (existing != null &&
          existing.length == valid.length &&
          existing.containsAll(valid)) {
        return;
      }
      requirePinnable(valid, existing, holds);
      _pins[ownerId] = valid;
    }
    _evictIfNeeded();
  }

  @override
  Future<void> unpin(String ownerId) async {
    _pins.remove(ownerId);
    _evictIfNeeded();
  }

  void _evictIfNeeded({String? keepDigest}) {
    if (_totalBytes <= maxBytes) return;
    final pinned = _allPinned;
    for (final key in _entries.keys.toList()) {
      if (_totalBytes <= maxBytes) break;
      if (key == keepDigest || pinned.contains(key)) continue;
      final removed = _entries.remove(key);
      if (removed != null) _totalBytes -= _sizeOf(removed);
    }
  }
}
