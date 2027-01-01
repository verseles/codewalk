import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../shared/media/attachment_sniff.dart';
import '../../shared/sessions/session_attachments.dart';
import '../storage/origin_lock.dart';
import '../storage/payload_store.dart';
import '../storage/storage_support.dart';

/// Persists per-draft staged attachments (<=8 items, <=32 KiB JSON) in
/// [PayloadStore] and synchronizes blob pins with [AttachmentBlobRepository].
/// Draft JSON stores only metadata + SHA-256 digests, never raw base64.
/// Browser tabs share the list of a draft: each adds and removes only its own
/// (#788).
final class AttachmentStagingStore {
  AttachmentStagingStore({required this.payloads, required this.blobs});

  static const maxManifestChars = 32 * 1024;

  final PayloadStore payloads;
  final AttachmentBlobRepository blobs;
  final _executor = KeySerialExecutor();

  static String keyFor(String scopeKey) =>
      'cw2.attachments.v1.${sha256.convert(utf8.encode(scopeKey))}';

  static String _pinOwner(String scopeKey) => 'draft-attach:$scopeKey';

  /// One change at a time, across every tab too.
  Future<T> _exclusive<T>(String scopeKey, Future<T> Function() change) {
    final key = keyFor(scopeKey);
    return _executor.run(key, () => runExclusive(key, change));
  }

  Future<List<StagedAttachment>> load(String scopeKey) =>
      _exclusive(scopeKey, () async {
        try {
          final loaded = await _stored(scopeKey);
          if (loaded == null) return const [];
          await _syncPins(scopeKey, loaded);
          return List<StagedAttachment>.unmodifiable(
            loaded.take(maxComposerAttachments),
          );
        } on Object {
          return const [];
        }
      });

  /// Null for a list that is there and that this version does not read: it is
  /// left alone, with its pins.
  Future<List<StagedAttachment>?> _stored(String scopeKey) async {
    final key = keyFor(scopeKey);
    final raw = await payloads.readJson(key);
    if (raw == null && !await payloads.contains(key)) return const [];
    if (raw is! Map<String, Object?> || raw['schema'] != 1) return null;
    final items = raw['items'];
    if (items is! List<Object?>) return null;
    final stored = <StagedAttachment>[];
    for (final entry in items) {
      final staged = StagedAttachment.fromJson(entry);
      if (staged == null) continue;
      // Drop orphaned binary items whose local blob no longer exists.
      if (staged.sha256 case final digest?) {
        if (await blobs.byteSizeOf(digest) == null) continue;
      }
      stored.add(staged);
    }
    return stored;
  }

  /// Saves [items] as what is left of those this tab had, [known] by id. What
  /// else is stored is of another tab, and stays.
  Future<bool> save(
    String scopeKey,
    List<StagedAttachment> items, {
    required Set<String> known,
  }) => _exclusive(scopeKey, () async {
    try {
      final stored = await _stored(scopeKey);
      if (stored == null) return false;
      final own = {...known, for (final item in items) item.id};
      final next = [
        ...items,
        for (final item in stored)
          if (!own.contains(item.id)) item,
      ];
      if (next.isEmpty) {
        await payloads.remove(keyFor(scopeKey));
        await _syncPins(scopeKey, next);
        return true;
      }
      final encoded = jsonEncode({
        'schema': 1,
        'items': [for (final item in next) item.toJson()],
      });
      if (encoded.length > maxManifestChars) return false;
      await _syncPins(scopeKey, next);
      final result = await payloads.write(keyFor(scopeKey), encoded);
      return result != PayloadWriteResult.refusedOversized;
    } on Object {
      return false;
    }
  });

  Future<void> _syncPins(String scopeKey, List<StagedAttachment> items) async {
    final digests = [for (final item in items) ?item.sha256];
    if (digests.isEmpty) {
      await blobs.unpin(_pinOwner(scopeKey));
    } else {
      await blobs.pin(_pinOwner(scopeKey), digests);
    }
  }
}
