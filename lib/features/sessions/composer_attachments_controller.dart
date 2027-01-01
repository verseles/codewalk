import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/sessions/attachment_staging_store.dart';
import '../../shared/media/attachment_picker.dart';
import '../../shared/media/attachment_sniff.dart';
import '../../shared/sessions/session_attachments.dart';

/// What became of one batch of files: how many were [added], what kept others
/// out, and whether it was [cut] short because the composer left the
/// conversation the files were given to.
typedef AttachmentStageOutcome = ({
  int added,
  Set<AttachmentStageFailure> failures,
  bool cut,
});

/// Manages staged attachments for one composer (a live session or workspace
/// draft). Raw file bytes live in [AttachmentBlobRepository]; this controller
/// keeps only lightweight metadata + SHA-256 digests and persists manifests
/// through [AttachmentStagingStore].
class ComposerAttachmentsController extends ChangeNotifier {
  ComposerAttachmentsController({AttachmentStagingStore? store})
    : _store = store;

  final AttachmentStagingStore? _store;
  final _rng = Random.secure();
  List<StagedAttachment> _items = const [];
  String? _scopeKey;

  /// Every attachment this composer had in this scope, by id: what is stored
  /// besides them is of another tab (#788).
  final _known = <String>{};

  /// The saved attachments of this scope, while they are read.
  Future<void>? _loading;

  /// The batches of this scope that wait or are being read, in turn.
  Future<void>? _queue;
  int _queued = 0;

  /// Those of them that may still turn out to hold no files.
  int _undecided = 0;
  bool _edited = false;
  bool _disposed = false;
  int _loadGeneration = 0;

  List<StagedAttachment> get items => _items;

  /// The conversation these attachments are of.
  String? get scopeKey => _scopeKey;

  /// Another one each time a conversation is bound, also the same again.
  int get binding => _loadGeneration;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  /// Whether files are still being prepared; a send waits for them.
  bool get picking => _queued > 0;

  /// Whether files are known to be coming: a paste may still be one of text.
  bool get preparing => _queued > _undecided;

  String _mintId() =>
      'att_${List.generate(8, (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Loads persisted staged attachments for [scopeKey], replacing the current
  /// list only when switching scopes or if the user has not edited yet.
  Future<void> bindScope(
    String? scopeKey, {
    AttachmentStagingStore? storeOverride,
  }) async {
    final effectiveStore = storeOverride ?? _store;
    // Files on their way to this same scope count as an edit of it.
    if (_scopeKey == scopeKey && (_edited || picking)) return;
    _scopeKey = scopeKey;
    _known.clear();
    final generation = ++_loadGeneration;
    _edited = false;
    // What the previous scope still reads never holds this one up.
    _queued = 0;
    _undecided = 0;
    _queue = null;
    _loading = null;
    if (scopeKey == null || effectiveStore == null) {
      if (_items.isNotEmpty) {
        _items = const [];
      }
      _notify();
      return;
    }
    // Clear previous scope's items immediately so they cannot flash or leak
    // while the new scope's persisted manifest loads.
    if (_items.isNotEmpty) {
      _items = const [];
      _notify();
    }
    final loading = effectiveStore.load(scopeKey);
    _loading = loading;
    final loaded = await loading;
    if (_disposed || generation != _loadGeneration) return;
    _loading = null;
    if (_edited) return;
    _items = loaded;
    _known.addAll(loaded.map((item) => item.id));
    _notify();
  }

  /// Stages [files] into [blobs], sniffing magic bytes and image dimensions
  /// without buffering oversized payloads in RAM. Batches go one at a time, in
  /// the order they came, each to the scope that was bound at the call; files
  /// that are not there yet may come as a future, which keeps their turn. A
  /// picture without a name is called [unnamed], with its own extension. Until
  /// [decided] the batch may turn out empty, which is then no failure.
  Future<AttachmentStageOutcome> stagePickedFiles(
    FutureOr<List<PickedAttachmentFile>> files,
    AttachmentBlobRepository blobs, {
    AttachmentStagingStore? storeOverride,
    String? unnamed,
    Future<void>? decided,
  }) async {
    if (_disposed) {
      return (added: 0, failures: const <AttachmentStageFailure>{}, cut: true);
    }
    final generation = _loadGeneration;
    // The store keeps only what someone holds. This holds each file from its
    // reading until the draft, saved after the last one, holds them all.
    final holder =
        'stage:${DateTime.now().microsecondsSinceEpoch}:${_mintId()}';
    _queued++;
    if (decided != null) {
      _undecided++;
      unawaited(
        decided.whenComplete(() {
          if (generation != _loadGeneration) return;
          _undecided--;
          _notify();
        }),
      );
    }
    _notify();
    Future<AttachmentStageOutcome> stage() =>
        _stage(files, blobs, holder, generation, storeOverride, unnamed);
    final turn = _queue?.then((_) => stage()) ?? stage();
    _queue = turn.then((_) {}, onError: (_) {});
    try {
      return await turn;
    } finally {
      if (generation == _loadGeneration) {
        if (--_queued == 0) _queue = null;
        _notify();
      }
      await blobs.unpin(holder).catchError((_) {});
    }
  }

  Future<AttachmentStageOutcome> _stage(
    FutureOr<List<PickedAttachmentFile>> coming,
    AttachmentBlobRepository blobs,
    String holder,
    int generation,
    AttachmentStagingStore? storeOverride,
    String? unnamed,
  ) async {
    bool left() => _disposed || generation != _loadGeneration;
    final failures = <AttachmentStageFailure>{};
    final added = <StagedAttachment>[];
    final files = await coming;
    if (files.isEmpty) return (added: 0, failures: failures, cut: false);
    // What the draft has already takes its places, and is saved with these.
    await _loading;
    for (final file in files) {
      if (left()) break;
      if (_items.length + added.length >= maxComposerAttachments) {
        failures.add(AttachmentStageFailure.tooMany);
        break;
      }
      final declared = file.byteSize;
      if (declared != null && declared > maxAttachmentFileBytes) {
        failures.add(AttachmentStageFailure.tooLarge);
        continue;
      }
      if (declared != null && declared == 0) {
        failures.add(AttachmentStageFailure.emptyFile);
        continue;
      }
      try {
        final stored = await blobs.putStream(
          // A scope left behind stops the reading, not only its result.
          _steady(file.openRead()).map(
            (chunk) => left()
                ? throw const AttachmentStageException(
                    AttachmentStageFailure.readFailed,
                  )
                : chunk,
          ),
          maxBytes: maxAttachmentFileBytes,
          holder: holder,
        );
        var safeName = sanitizeAttachmentFilename(file.name);
        final mime = sniffAttachmentMime(
          stored.head,
          byteSize: stored.byteSize,
          filename: safeName,
          hintMime: file.mimeHint,
        );
        final kind = attachmentKindForMime(mime);
        if (unnamed != null &&
            file.name.isEmpty &&
            kind == AttachmentKind.image) {
          safeName = pastedImageName(unnamed, mime);
        }
        final dims = kind == AttachmentKind.image
            ? probeImageDimensions(stored.head, mime)
            : null;
        added.add(
          StagedAttachment(
            id: _mintId(),
            kind: kind,
            name: safeName,
            mimeType: mime,
            byteSize: stored.byteSize,
            sha256: stored.sha256,
            width: dims?.width,
            height: dims?.height,
          ),
        );
      } on AttachmentStageException catch (e) {
        failures.add(e.failure);
      } on Object {
        failures.add(AttachmentStageFailure.readFailed);
      }
    }
    if (left()) {
      return (added: 0, failures: const <AttachmentStageFailure>{}, cut: true);
    }
    // A place may have been added meanwhile.
    final room = max(0, maxComposerAttachments - _items.length);
    final accepted = added.take(room).toList(growable: false);
    if (accepted.length < added.length) {
      failures.add(AttachmentStageFailure.tooMany);
    }
    if (accepted.isNotEmpty) {
      if (!await _add(accepted, generation, storeOverride)) {
        failures.add(AttachmentStageFailure.storageFailed);
        return (added: 0, failures: failures, cut: false);
      }
    }
    return (added: accepted.length, failures: failures, cut: false);
  }

  /// Adds [added] to the draft, or nothing when it cannot be saved: they would
  /// be gone at the next start.
  Future<bool> _add(
    List<StagedAttachment> added,
    int generation,
    AttachmentStagingStore? storeOverride,
  ) async {
    Future<bool> save() =>
        _persist(storeOverride: storeOverride, expectedGeneration: generation);
    _edited = true;
    _items = List<StagedAttachment>.unmodifiable([..._items, ...added]);
    if (await save()) return true;
    if (_disposed || generation != _loadGeneration) return false;
    final ids = {for (final item in added) item.id};
    _items = List<StagedAttachment>.unmodifiable(
      _items.where((item) => !ids.contains(item.id)),
    );
    // The draft may hold them already.
    await save();
    return false;
  }

  /// How long a file may give nothing before it counts as unreadable.
  static const _pieceWithin = Duration(minutes: 1);

  /// [source], which fails when it stalls, as a file on a network drive that
  /// is gone. Its end is not waited for: that may never come either.
  static Stream<List<int>> _steady(Stream<List<int>> source) async* {
    final pieces = StreamIterator(source);
    try {
      while (await pieces.moveNext().timeout(_pieceWithin)) {
        yield pieces.current;
      }
    } finally {
      unawaited(pieces.cancel().then<void>((_) {}, onError: (_) {}));
    }
  }

  /// Stages a validated geographic pin.
  Future<AttachmentStageFailure?> addLocation(
    GeoPoint point, {
    AttachmentStagingStore? storeOverride,
  }) async {
    final generation = _loadGeneration;
    await _loading;
    if (_disposed || generation != _loadGeneration) return null;
    if (_items.length >= maxComposerAttachments) {
      return AttachmentStageFailure.tooMany;
    }
    final saved = await _add(
      [StagedAttachment.location(id: _mintId(), location: point)],
      generation,
      storeOverride,
    );
    _notify();
    return saved ? null : AttachmentStageFailure.storageFailed;
  }

  /// Removes a single staged attachment by [id].
  Future<void> remove(
    String id, {
    AttachmentStagingStore? storeOverride,
  }) async {
    if (_disposed) return;
    final next = _items.where((item) => item.id != id).toList(growable: false);
    if (next.length == _items.length) return;
    _edited = true;
    _items = List<StagedAttachment>.unmodifiable(next);
    await _persist(storeOverride: storeOverride);
    _notify();
  }

  /// Restores attachments taken back from a cancelled pending prompt (#486),
  /// merging them before any newer items without exceeding the cap. Returns
  /// `true` once the restored manifest (and its blob pins) are durably saved,
  /// or `false` if persistence failed so the outbox pin can be kept.
  Future<bool> restoreFromRefs(
    List<AttachmentRef> refs, {
    AttachmentStagingStore? storeOverride,
  }) async {
    if (_disposed || refs.isEmpty) return true;
    final restored = <StagedAttachment>[];
    final existingIds = {for (final item in _items) item.id};
    for (final ref in refs) {
      final staged = StagedAttachment.fromAttachmentRef(ref);
      if (staged == null || existingIds.contains(staged.id)) continue;
      restored.add(staged);
      existingIds.add(staged.id);
    }
    if (restored.isEmpty) return true;
    _edited = true;
    _items = List<StagedAttachment>.unmodifiable(
      [...restored, ..._items].take(maxComposerAttachments),
    );
    _notify();
    try {
      return await _persist(storeOverride: storeOverride);
    } on Object {
      return false;
    }
  }

  /// Canonical [AttachmentRef] snapshot for [PromptDraft.attachments].
  List<AttachmentRef> toAttachmentRefs() => List<AttachmentRef>.unmodifiable([
    for (final item in _items) item.toAttachmentRef(),
  ]);

  /// Removes only the items included in [sent], keeping anything staged while
  /// the send was in flight.
  Future<void> clearSent(
    List<StagedAttachment> sent, {
    AttachmentStagingStore? storeOverride,
  }) async {
    if (_disposed || sent.isEmpty) return;
    final sentIds = {for (final item in sent) item.id};
    final remaining = _items
        .where((item) => !sentIds.contains(item.id))
        .toList(growable: false);
    if (remaining.length == _items.length) return;
    _edited = true;
    _items = List<StagedAttachment>.unmodifiable(remaining);
    await _persist(storeOverride: storeOverride);
    _notify();
  }

  Future<void> clear({AttachmentStagingStore? storeOverride}) async {
    if (_disposed) return;
    if (_items.isEmpty && !_edited) return;
    _edited = true;
    _items = const [];
    await _persist(storeOverride: storeOverride);
    _notify();
  }

  /// Removes the [sent] attachments of [scopeKey], also when the controller
  /// has already been rebound to another scope.
  Future<void> clearScope(String scopeKey, List<AttachmentRef> sent) async {
    final ids = {for (final ref in sent) ref.id};
    await _store?.save(scopeKey, const [], known: ids);
    if (_scopeKey != scopeKey) return;
    await clearSent([
      for (final item in _items)
        if (ids.contains(item.id)) item,
    ]);
  }

  /// Whether the list is saved; true where none is kept.
  Future<bool> _persist({
    AttachmentStagingStore? storeOverride,
    int? expectedGeneration,
  }) async {
    if (_disposed ||
        (expectedGeneration != null && expectedGeneration != _loadGeneration)) {
      return false;
    }
    final key = _scopeKey;
    final store = storeOverride ?? _store;
    if (key == null || store == null) return true;
    final snapshot = _items;
    _known.addAll(snapshot.map((item) => item.id));
    return store.save(key, snapshot, known: {..._known});
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
