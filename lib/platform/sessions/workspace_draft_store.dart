import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/composer_mentions.dart';
import '../storage/leaving_lock.dart';
import '../storage/metadata_store.dart';
import '../storage/origin_lock.dart';
import '../storage/payload_store.dart';
import '../storage/storage_support.dart';

/// The identity of a workspace draft before a session exists: the server, the
/// harness instance, and the canonical project directory.
@immutable
final class WorkspaceDraftKey {
  const WorkspaceDraftKey({
    required this.profileId,
    required this.harnessId,
    required this.canonicalDirectory,
  }) : assert(profileId != ''),
       assert(harnessId != ''),
       assert(canonicalDirectory != '');

  factory WorkspaceDraftKey.fromStorageKey(String value) {
    final list = jsonDecode(value);
    if (list is! List ||
        list.length != 5 ||
        list[0] != 'ws_draft' ||
        list[1] != 1 ||
        list.skip(2).any((part) => part is! String || part.isEmpty)) {
      throw FormatException('Invalid workspace draft storage key: $value');
    }
    return WorkspaceDraftKey(
      profileId: list[2] as String,
      harnessId: list[3] as String,
      canonicalDirectory: list[4] as String,
    );
  }

  final String profileId;
  final String harnessId;
  final String canonicalDirectory;

  String get storageKey =>
      jsonEncode(['ws_draft', 1, profileId, harnessId, canonicalDirectory]);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceDraftKey &&
          other.profileId == profileId &&
          other.harnessId == harnessId &&
          other.canonicalDirectory == canonicalDirectory;

  @override
  int get hashCode => Object.hash(profileId, harnessId, canonicalDirectory);

  @override
  String toString() =>
      'WorkspaceDraftKey($profileId, $harnessId, $canonicalDirectory)';
}

/// The state of a workspace draft through creation and first-send bootstrapping.
enum WorkspaceDraftStatus {
  /// The user is editing the unsent draft.
  ready,

  /// An attempt fence is persisted and lazy creation is in flight.
  creating,

  /// The create was admitted or returned identity; the session is being
  /// read and bound.
  confirming,

  /// The create was refused; the draft text is kept for retry or edit.
  failed,

  /// The create outcome was uncertain (lost answer, timeout); no replay.
  uncertain,

  /// The created session was bound and the prompt handed off.
  bound,
}

/// The new worktree a draft starts its conversation in (#699).
@immutable
final class DraftWorktree {
  const DraftWorktree({this.branch, this.name, this.directory});

  /// Where it starts; null is the current commit.
  final String? branch;

  /// The name asked of the server, saved before the request. With no
  /// [directory] it may or may not exist, and is never asked for again.
  final String? name;

  /// The folder made, once known.
  final String? directory;

  bool get unsettled => name != null && directory == null;

  @override
  bool operator ==(Object other) =>
      other is DraftWorktree &&
      other.branch == branch &&
      other.name == name &&
      other.directory == directory;

  @override
  int get hashCode => Object.hash(branch, name, directory);

  Map<String, Object?> toJson() => {
    'branch': ?branch,
    'name': ?name,
    'directory': ?directory,
  };

  static DraftWorktree? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    String? text(String key) => switch (json[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    return DraftWorktree(
      branch: text('branch'),
      name: text('name'),
      directory: text('directory'),
    );
  }
}

/// One persisted workspace draft record.
@immutable
final class WorkspaceDraftEntry {
  const WorkspaceDraftEntry({
    required this.key,
    required this.text,
    this.mentions = const [],
    this.dictated = false,
    this.status = WorkspaceDraftStatus.ready,
    this.fenceCommandId,
    this.sentText,
    this.createdSession,
    this.worktree,
  });

  final WorkspaceDraftKey key;
  final String text;
  final List<MentionRef> mentions;

  /// Whether the mic wrote part of [text] (#659).
  final bool dictated;
  final WorkspaceDraftStatus status;
  final String? fenceCommandId;

  /// What the attempt sent, whatever [text] became since.
  final String? sentText;
  final SessionRef? createdSession;

  /// Null when the conversation starts in the project's own folder.
  final DraftWorktree? worktree;

  WorkspaceDraftEntry withWorktree(
    DraftWorktree? worktree, {
    WorkspaceDraftStatus? status,
  }) {
    final next = copyWith(status: status);
    return WorkspaceDraftEntry(
      key: key,
      text: next.text,
      mentions: next.mentions,
      dictated: next.dictated,
      status: next.status,
      fenceCommandId: next.fenceCommandId,
      sentText: next.sentText,
      createdSession: next.createdSession,
      worktree: worktree,
    );
  }

  WorkspaceDraftEntry copyWith({
    String? text,
    List<MentionRef>? mentions,
    bool? dictated,
    WorkspaceDraftStatus? status,
    String? fenceCommandId,
    SessionRef? createdSession,
  }) => WorkspaceDraftEntry(
    key: key,
    text: text ?? this.text,
    mentions: mentions ?? this.mentions,
    dictated: dictated ?? this.dictated,
    status: status ?? this.status,
    fenceCommandId: status == WorkspaceDraftStatus.ready
        ? null
        : fenceCommandId ?? this.fenceCommandId,
    sentText: status == WorkspaceDraftStatus.ready ? null : sentText,
    createdSession: status == WorkspaceDraftStatus.ready
        ? null
        : createdSession ?? this.createdSession,
    worktree: worktree,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceDraftEntry &&
          other.key == key &&
          other.text == text &&
          listEquals(other.mentions, mentions) &&
          other.dictated == dictated &&
          other.status == status &&
          other.fenceCommandId == fenceCommandId &&
          other.sentText == sentText &&
          other.createdSession == createdSession &&
          other.worktree == worktree;

  @override
  int get hashCode => Object.hash(
    key,
    text,
    Object.hashAll(mentions),
    dictated,
    status,
    fenceCommandId,
    sentText,
    createdSession,
    worktree,
  );
}

/// Persists New Chat draft state per project context, including an attempt
/// fence before sending create on first send.
///
/// Browser tabs share the record of a context (#788). Each change reads it
/// again and touches only the draft this tab last showed or wrote; a draft of
/// another tab stays beside it, the latest written first.
final class WorkspaceDraftStore {
  WorkspaceDraftStore({
    required PayloadStore payloads,
    required V2MetadataStore index,
    this.delay = const Duration(milliseconds: 500),
    OriginLock lock = runExclusive,
  }) : _payloads = payloads,
       _index = index,
       _lock = LeavingLock(lock);

  static const indexKey = 'cw2.workspace.drafts';
  static const version = 1;
  static const maxDrafts = 32;
  static const maxDraftBytes = 128 * 1024;
  static String keyFor(WorkspaceDraftKey key) =>
      'cw2.ws_drafts.v1.${sha256.convert(utf8.encode(key.storageKey))}';

  final PayloadStore _payloads;
  final V2MetadataStore _index;
  final Duration delay;
  final LeavingLock _lock;
  // One lane includes the index and payloads, so eviction cannot race a fence.
  final _executor = KeySerialExecutor();

  /// The draft this tab last showed or wrote, as its text and attempt: how it
  /// tells its own from another tab's.
  final _mine = <WorkspaceDraftKey, ({String text, String? fence})>{};
  final _ownAttempts = <WorkspaceDraftKey, String>{};
  final _blocked = <WorkspaceDraftKey>{};
  final _pending = <WorkspaceDraftKey, String>{};
  final _pendingMentions = <WorkspaceDraftKey, List<MentionRef>>{};
  final _pendingDictated = <WorkspaceDraftKey, bool>{};
  final _owners = <WorkspaceDraftKey, void Function(String text)>{};
  Timer? _timer;

  bool isUnreadable(WorkspaceDraftKey key) => _blocked.contains(key);

  /// One change at a time, across every tab too.
  Future<T> _exclusive<T>(Future<T> Function() change) =>
      _executor.run(indexKey, () => _lock.run(indexKey, change));

  /// The draft of [key]. This tab's own comes before one another tab wrote
  /// later, which is given only to be [shown]: from then on it is this tab's.
  Future<WorkspaceDraftEntry?> read(
    WorkspaceDraftKey key, {
    bool shown = true,
  }) => _executor.run(indexKey, () async {
    final drafts = await _load(key, show: shown);
    final own = drafts == null ? -1 : _own(key, drafts, attempt: true);
    final stored = own < 0 ? null : _settled(key, drafts![own]);
    final pending = _pending[key];
    final pendingMentions = _pendingMentions[key];
    // Reopening a context must include edits still waiting for debounce
    // or retry, while its persisted attempt fence remains authoritative.
    return pending == null
        ? stored
        : (stored ?? WorkspaceDraftEntry(key: key, text: pending)).copyWith(
            text: pending,
            mentions: pendingMentions,
            dictated: _pendingDictated[key],
          );
  });

  /// The stored drafts of [key], or null when they cannot be read. To [show]
  /// one makes it this tab's: its own, or else the latest. What was typed
  /// meanwhile shows instead, and is a draft of its own.
  Future<List<WorkspaceDraftEntry>?> _load(
    WorkspaceDraftKey key, {
    bool show = false,
  }) async {
    final drafts = await _stored(key);
    if (drafts == null || !show || _pending.containsKey(key)) return drafts;
    final own = _own(key, drafts, attempt: true);
    final draft = own < 0 ? drafts.firstOrNull : drafts[own];
    if (draft == null) {
      _mine.remove(key);
    } else {
      _mine[key] = (text: draft.text, fence: draft.fenceCommandId);
    }
    return drafts;
  }

  /// The place of this tab's draft among the stored [drafts], or -1. One that
  /// another tab began to send is no longer this tab's to edit. With [attempt]
  /// this tab's own send finds its draft also when its text was changed.
  int _own(
    WorkspaceDraftKey key,
    List<WorkspaceDraftEntry> drafts, {
    bool attempt = false,
  }) {
    final mine = _mine[key];
    if (mine == null) return -1;
    if (mine.fence != null) {
      final place = drafts.indexWhere(
        (draft) => draft.fenceCommandId == mine.fence,
      );
      if (place >= 0) {
        return attempt || drafts[place].text == mine.text ? place : -1;
      }
    }
    return drafts.indexWhere(
      (draft) => draft.fenceCommandId == null && draft.text == mine.text,
    );
  }

  Future<List<WorkspaceDraftEntry>?> _stored(WorkspaceDraftKey key) async {
    final payloadKey = keyFor(key);
    try {
      if (await _payloads.contains(payloadKey)) {
        final raw = await _payloads.read(payloadKey);
        final drafts = decode(raw, key);
        if (drafts == null &&
            (raw != null || await _payloads.contains(payloadKey))) {
          _blocked.add(key);
          return null;
        }
        _blocked.remove(key);
        return drafts ?? const [];
      }
      _blocked.remove(key);
      return const [];
    } on Object {
      _blocked.add(key);
      return null;
    }
  }

  /// [entry] as this tab sees it: an attempt that is not its own is in doubt.
  WorkspaceDraftEntry _settled(
    WorkspaceDraftKey key,
    WorkspaceDraftEntry entry,
  ) {
    final unsettled = const {
      WorkspaceDraftStatus.creating,
      WorkspaceDraftStatus.confirming,
      WorkspaceDraftStatus.bound,
    }.contains(entry.status);
    return unsettled && _ownAttempts[key] != entry.fenceCommandId
        // Until its worktree is known no session was asked for.
        ? entry.copyWith(
            status: entry.worktree?.unsettled ?? false
                ? WorkspaceDraftStatus.ready
                : WorkspaceDraftStatus.uncertain,
          )
        : entry;
  }

  void attach(WorkspaceDraftKey key, void Function(String text) forgotten) =>
      _owners[key] = forgotten;
  void detach(WorkspaceDraftKey key, void Function(String text) forgotten) {
    if (_owners[key] == forgotten) _owners.remove(key);
  }

  void save(
    WorkspaceDraftKey key,
    String text, {
    List<MentionRef> mentions = const [],
    bool dictated = false,
  }) {
    _pending[key] = text;
    _pendingMentions[key] = List<MentionRef>.unmodifiable(mentions);
    _pendingDictated[key] = dictated;
    _timer ??= Timer(delay, () {
      _timer = null;
      unawaited(flush());
    });
  }

  void forget(WorkspaceDraftKey key, String text) {
    if (_pending[key] == text) {
      _pending.remove(key);
      _pendingMentions.remove(key);
      _pendingDictated.remove(key);
    }
    unawaited(
      _exclusive(() async {
        final drafts = await _load(key);
        final place = drafts?.indexWhere((draft) => draft.text == text) ?? -1;
        if (place < 0) return;
        await _remove(key, drafts!, place);
        _owners[key]?.call(text);
      }),
    );
  }

  Future<void> flush({bool leaving = false}) =>
      leaving ? _lock.leaving(_flush) : _flush();

  Future<void> _flush() async {
    _timer?.cancel();
    _timer = null;
    final batch = Map.of(_pending);
    final mentionBatch = Map.of(_pendingMentions);
    final dictatedBatch = Map.of(_pendingDictated);
    await Future.wait([
      // A sent prompt still being forgotten counts too (#743).
      _executor.run(indexKey, () async {}),
      for (final MapEntry(:key, :value) in batch.entries)
        _exclusive(() async {
          final mentions = mentionBatch[key] ?? const <MentionRef>[];
          final dictated = dictatedBatch[key] ?? false;
          // Reads ahead of this write must still see the pending edit. A
          // newer edit made while the batch waited belongs to the next write.
          if (_pending[key] == value) {
            _pending.remove(key);
            _pendingMentions.remove(key);
            _pendingDictated.remove(key);
          }
          final drafts = await _load(key);
          if (drafts == null) {
            _pending.putIfAbsent(key, () => value);
            _pendingMentions.putIfAbsent(key, () => mentions);
            _pendingDictated.putIfAbsent(key, () => dictated);
            return;
          }
          final own = _own(key, drafts);
          final current = own < 0 ? null : _settled(key, drafts[own]);
          if (value.isEmpty &&
              current?.worktree == null &&
              (current == null ||
                  current.status == WorkspaceDraftStatus.ready)) {
            await _remove(key, drafts, own);
            return;
          }
          final entry = (current ?? WorkspaceDraftEntry(key: key, text: value))
              .copyWith(text: value, mentions: mentions, dictated: dictated);
          if (!await _reserve(key) || !await _persist(entry, drafts, own)) {
            _pending.putIfAbsent(key, () => value);
            _pendingMentions.putIfAbsent(key, () => mentions);
            _pendingDictated.putIfAbsent(key, () => dictated);
          }
        }),
    ]);
    await _executor.drain();
  }

  Future<bool> setAttemptFence(
    WorkspaceDraftKey key, {
    required String commandId,
    required String text,
    List<MentionRef> mentions = const [],
    bool dictated = false,
    void Function()? sentElsewhere,
  }) async {
    await flush();
    return _exclusive(() async {
      final drafts = await _load(key);
      if (drafts == null || commandId.isEmpty) return false;
      final own = _own(key, drafts, attempt: true);
      // Another tab may be sending this very text, or have sent it in doubt;
      // a refused one made no session.
      bool same(WorkspaceDraftEntry draft) =>
          draft.status != WorkspaceDraftStatus.failed &&
          (draft.text == text || draft.sentText == text);
      bool open(WorkspaceDraftEntry draft) =>
          _settled(key, draft).status != WorkspaceDraftStatus.ready;
      if (own >= 0 && open(drafts[own])) return false;
      if (drafts.any((draft) => same(draft) && open(draft))) {
        sentElsewhere?.call();
        return false;
      }
      if (!await _reserve(key)) return false;
      final written = await _persist(
        WorkspaceDraftEntry(
          key: key,
          text: text,
          mentions: List<MentionRef>.unmodifiable(mentions),
          dictated: dictated,
          status: WorkspaceDraftStatus.creating,
          fenceCommandId: commandId,
          sentText: text,
          worktree: own < 0 ? null : drafts[own].worktree,
        ),
        drafts,
        own,
      );
      if (written) _ownAttempts[key] = commandId;
      return written;
    });
  }

  Future<bool> updateStatus(
    WorkspaceDraftKey key,
    WorkspaceDraftStatus status, {
    SessionRef? createdSession,
  }) => _exclusive(() async {
    final drafts = await _load(key);
    final own = drafts == null ? -1 : _own(key, drafts, attempt: true);
    if (own < 0) return false;
    final current = _settled(key, drafts![own]);
    // Another tab discarded the attempt.
    if (current.fenceCommandId == null &&
        status != WorkspaceDraftStatus.ready) {
      return false;
    }
    return _persist(
      current.copyWith(status: status, createdSession: createdSession),
      drafts,
      own,
      text: _mine[key]?.text,
    );
  });

  /// Saves the worktree the draft starts in, or that it starts in none. With
  /// [replacing], only while the draft still has the one of that name.
  Future<bool> setWorktree(
    WorkspaceDraftKey key,
    DraftWorktree? worktree, {
    WorkspaceDraftStatus? status,
    String? replacing,
  }) => _exclusive(() async {
    final drafts = await _load(key);
    if (drafts == null) return false;
    final own = _own(key, drafts, attempt: true);
    if (worktree == null && own < 0) return true;
    final current = own < 0
        ? WorkspaceDraftEntry(
            key: key,
            text: _pending[key] ?? _mine[key]?.text ?? '',
          )
        : _settled(key, drafts[own]);
    if (replacing != null && current.worktree?.name != replacing) return true;
    if (worktree == null &&
        (_pending[key] ?? current.text).isEmpty &&
        (status ?? current.status) == WorkspaceDraftStatus.ready) {
      await _remove(key, drafts, own);
      return true;
    }
    if (!await _reserve(key)) return false;
    return _persist(
      current.withWorktree(worktree, status: status),
      drafts,
      own,
      text: own < 0 ? null : _mine[key]?.text,
    );
  });

  /// Only the original attempt may consume its draft after the outbox recorded
  /// the prompt. Edits made while that send settled remain a fresh draft.
  Future<void> finishAttempt(
    WorkspaceDraftKey key,
    String commandId,
    String text,
  ) => _exclusive(() async {
    final drafts = await _load(key);
    if (drafts == null) return;
    final mine = _mine[key];
    var place = drafts.indexWhere((draft) => draft.fenceCommandId == commandId);
    if (place < 0) {
      if (mine?.fence != commandId) return;
      // Another tab discarded the attempt, and perhaps the draft.
      place = _own(key, drafts);
    }
    final current = place < 0 ? null : drafts[place];
    // What another tab wrote over the sent text stays as its draft.
    final others = current != null && current.text != mine?.text;
    final edited = others
        ? current.text
        : _pending[key] ?? current?.text ?? text;
    if (edited == text) {
      _pending.remove(key);
      _pendingMentions.remove(key);
      _pendingDictated.remove(key);
      await _remove(key, drafts, place);
      _owners[key]?.call(text);
    } else if (current != null) {
      await _persist(
        current
            .copyWith(
              text: edited,
              dictated: others ? null : _pendingDictated[key],
              status: WorkspaceDraftStatus.ready,
            )
            .withWorktree(null),
        drafts,
        place,
      );
      if (others) {
        _mine.remove(key);
        _owners[key]?.call(text);
      }
    }
  });
  Future<void> clear(WorkspaceDraftKey key) {
    _pending.remove(key);
    _pendingMentions.remove(key);
    _pendingDictated.remove(key);
    return _exclusive(() async {
      final drafts = await _load(key);
      if (drafts == null) return;
      await _remove(key, drafts, _own(key, drafts, attempt: true));
    });
  }

  static List<WorkspaceDraftEntry> _without(
    List<WorkspaceDraftEntry> drafts,
    int place,
  ) => [
    for (final (i, draft) in drafts.indexed)
      if (i != place) draft,
  ];

  /// Writes [entry] in the place of this tab's draft among [drafts], or beside
  /// them when it has none. [text] is what this tab knows of it, when not all.
  Future<bool> _persist(
    WorkspaceDraftEntry entry,
    List<WorkspaceDraftEntry> drafts,
    int place, {
    String? text,
  }) async {
    final key = entry.key;
    if (utf8.encode(entry.text).length > maxDraftBytes) return false;
    try {
      if (await _payloads.write(
            keyFor(key),
            encode([entry, ..._without(drafts, place)]),
          ) ==
          PayloadWriteResult.refusedOversized) {
        return false;
      }
      _mine[key] = (text: text ?? entry.text, fence: entry.fenceCommandId);
      if (entry.status == WorkspaceDraftStatus.ready &&
          place >= 0 &&
          drafts[place].fenceCommandId == _ownAttempts[key]) {
        _ownAttempts.remove(key);
      }
      return true;
    } on Object {
      return false;
    }
  }

  /// Removes the draft at [place]; below 0 this tab's is gone already.
  Future<void> _remove(
    WorkspaceDraftKey key,
    List<WorkspaceDraftEntry> drafts,
    int place,
  ) async {
    try {
      final gone = place < 0 ? null : drafts[place];
      if (gone == null) {
        _mine.remove(key);
        return;
      }
      final left = _without(drafts, place);
      if (left.isNotEmpty) {
        await _payloads.write(keyFor(key), encode(left));
      } else {
        await _payloads.remove(keyFor(key));
      }
      if (gone.text == _mine[key]?.text) _mine.remove(key);
      if (gone.fenceCommandId == _ownAttempts[key]) _ownAttempts.remove(key);
      if (left.isNotEmpty) return;
      final keys = await _readIndex();
      if (keys != null && keys.contains(key.storageKey)) {
        await _writeIndex([...keys.where((id) => id != key.storageKey)]);
      }
    } on Object {
      /* Preserve an unreadable record or failed deletion. */
    }
  }

  Future<bool> _reserve(WorkspaceDraftKey key) async {
    final keys = await _readIndex();
    if (keys == null) return false;
    if (keys.contains(key.storageKey)) return true;
    final next = [...keys];
    WorkspaceDraftKey? evicted;
    if (next.length >= maxDrafts) {
      for (final id in keys) {
        final other = WorkspaceDraftKey.fromStorageKey(id);
        final drafts = await _stored(other);
        if (drafts != null &&
            drafts.every(
              (draft) =>
                  _settled(other, draft).status == WorkspaceDraftStatus.ready &&
                  draft.worktree?.name == null,
            )) {
          evicted = other;
          next.remove(id);
          break;
        }
      }
      // Losing an unresolved fence could permit a duplicate create.
      if (evicted == null) return false;
    }
    next.add(key.storageKey);
    if (!await _writeIndex(next)) return false;
    if (evicted != null) {
      try {
        await _payloads.remove(keyFor(evicted));
        _mine.remove(evicted);
      } on Object {
        /* A failed cleanup does not weaken any attempt fence. */
      }
    }
    return true;
  }

  Future<List<String>?> _readIndex() async {
    try {
      return decodeIndex(await _index.read(indexKey));
    } on Object {
      return null;
    }
  }

  Future<bool> _writeIndex(List<String> keys) async {
    try {
      await _index.write(
        indexKey,
        jsonEncode({'version': version, 'keys': keys}),
      );
      return true;
    } on Object {
      return false;
    }
  }

  /// The record of [drafts], the latest written first. Only the first is
  /// where older builds look.
  @visibleForTesting
  static String encode(List<WorkspaceDraftEntry> drafts) => jsonEncode({
    ..._json(drafts.first),
    if (drafts.length > 1)
      'others': [for (final draft in drafts.skip(1)) _json(draft)],
  });

  static Map<String, Object?> _json(WorkspaceDraftEntry entry) => {
    'version': version,
    'profileId': entry.key.profileId,
    'harnessId': entry.key.harnessId,
    'canonicalDirectory': entry.key.canonicalDirectory,
    'text': entry.text,
    if (entry.mentions.isNotEmpty)
      'mentions': encodeMentionRefs(entry.mentions),
    if (entry.dictated) 'dictated': true,
    'status': entry.status.name,
    if (entry.fenceCommandId != null) 'fenceCommandId': entry.fenceCommandId,
    // Left out while it is the text, and ignored by older builds.
    if (entry.sentText != entry.text) 'sentText': ?entry.sentText,
    if (entry.createdSession != null)
      'createdSession': entry.createdSession!.storageKey,
    if (entry.worktree != null) 'worktree': entry.worktree!.toJson(),
  };

  @visibleForTesting
  static List<WorkspaceDraftEntry>? decode(String? raw, WorkspaceDraftKey key) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      final drafts = [
        _entry(json, key),
        for (final other in (json as Map)['others'] as List? ?? const [])
          _entry(other, key),
      ];
      // One this version cannot read keeps the whole record as it is.
      return drafts.contains(null) ? null : [...drafts.nonNulls];
    } on Object {
      return null;
    }
  }

  static WorkspaceDraftEntry? _entry(Object? json, WorkspaceDraftKey key) {
    try {
      if (json is! Map<String, dynamic> ||
          json['version'] != version ||
          json['profileId'] != key.profileId ||
          json['harnessId'] != key.harnessId ||
          json['canonicalDirectory'] != key.canonicalDirectory ||
          json['text'] is! String) {
        return null;
      }
      final status = WorkspaceDraftStatus.values.byName(
        json['status'] as String,
      );
      final fence = json['fenceCommandId'] as String?;
      final ref = json['createdSession'] == null
          ? null
          : SessionRef.fromStorageKey(json['createdSession'] as String);
      if (status != WorkspaceDraftStatus.ready &&
          (fence == null || fence.isEmpty)) {
        return null;
      }
      if (ref != null &&
          (ref.host.value != key.profileId ||
              ref.harness.value != key.harnessId)) {
        return null;
      }
      if (const {
            WorkspaceDraftStatus.confirming,
            WorkspaceDraftStatus.bound,
          }.contains(status) &&
          ref == null) {
        return null;
      }
      return WorkspaceDraftEntry(
        key: key,
        text: json['text'] as String,
        mentions: decodeMentionRefs(json['mentions']),
        dictated: json['dictated'] == true,
        status: status,
        fenceCommandId: fence,
        sentText: fence == null
            ? null
            : json['sentText'] as String? ?? json['text'] as String,
        createdSession: ref,
        worktree: DraftWorktree.fromJson(json['worktree']),
      );
    } on Object {
      return null;
    }
  }

  @visibleForTesting
  static List<String>? decodeIndex(Object? raw) {
    if (raw == null) return [];
    if (raw is! String) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> ||
          json['version'] != version ||
          json['keys'] is! List) {
        return null;
      }
      final keys = json['keys'] as List;
      if (keys.length > maxDrafts) return null;
      final result = <String>[];
      for (final id in keys) {
        if (id is! String || result.contains(id)) return null;
        WorkspaceDraftKey.fromStorageKey(id);
        result.add(id);
      }
      return result;
    } on Object {
      return null;
    }
  }
}
