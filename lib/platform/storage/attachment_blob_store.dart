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

/// [stream] whole, refusing one that is empty or over [maxBytes].
Future<Uint8List> collectBlob(
  Stream<List<int>> stream, {
  required int maxBytes,
}) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    builder.add(chunk);
    if (builder.length > maxBytes) {
      throw const AttachmentStageException(AttachmentStageFailure.tooLarge);
    }
  }
  if (builder.isEmpty) {
    throw const AttachmentStageException(AttachmentStageFailure.emptyFile);
  }
  return builder.takeBytes();
}

/// Pure in-memory content-addressed blob repository with LRU eviction and pin
/// protection. Used in tests, and on the Web where the browser stores
/// nothing.
final class MemoryAttachmentBlobStore implements AttachmentBlobRepository {
  MemoryAttachmentBlobStore({this.maxBytes = 256 * 1024 * 1024});

  final int maxBytes;
  final _entries = <String, Uint8List>{};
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
    if (holder != null) (_pins[holder] ??= {}).add(digest);
    final existing = _entries.remove(digest);
    if (existing != null) {
      _entries[digest] = existing;
      return (sha256: digest, byteSize: existing.length);
    }
    final copy = Uint8List.fromList(bytes);
    _entries[digest] = copy;
    _totalBytes += copy.length;
    _evictIfNeeded(keepDigest: digest);
    return (sha256: digest, byteSize: copy.length);
  }

  @override
  Future<Uint8List?> readBytes(String digest, {int? maxBytes}) async {
    requireBlobDigest(digest);
    final existing = _entries.remove(digest);
    if (existing == null) return null;
    _entries[digest] = existing;
    if (maxBytes != null && existing.length > maxBytes) {
      throw const AttachmentStageException(AttachmentStageFailure.tooLarge);
    }
    return Uint8List.fromList(existing);
  }

  @override
  Stream<List<int>>? openRead(String digest) {
    requireBlobDigest(digest);
    final existing = _entries[digest];
    if (existing == null) return null;
    return Stream.value(Uint8List.fromList(existing));
  }

  @override
  Future<int?> byteSizeOf(String digest) async {
    requireBlobDigest(digest);
    return _entries[digest]?.length;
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
      if (removed != null) _totalBytes -= removed.length;
    }
  }
}
