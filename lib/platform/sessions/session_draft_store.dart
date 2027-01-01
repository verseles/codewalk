import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../storage/leaving_lock.dart';
import '../storage/metadata_store.dart';
import '../storage/origin_lock.dart';
import '../storage/payload_store.dart';
import '../storage/storage_support.dart';

/// An unsent prompt, and whether the mic wrote part of it (#659).
typedef SessionDraft = ({String text, bool dictated});

/// The unsent prompt of each session, kept on this device so it survives
/// leaving the session and the app being killed.
///
/// While the user types, the text is written at most once per [delay]; an
/// empty text removes the draft at once, and [flush] writes what is pending
/// when the app leaves the foreground. A draft that could not be read is
/// never written over or removed. The drafts of at most [maxDrafts] sessions
/// are kept: a new one evicts the draft written longest ago.
///
/// Browser tabs share the record of a session (#788). Each change reads it
/// again and touches only the text this tab last showed or wrote; a text of
/// another tab stays beside it, the latest written first.
///
/// It notifies when a session starts or stops having a stored draft (#684),
/// never as its text changes.
final class SessionDraftStore extends ChangeNotifier {
  SessionDraftStore({
    required PayloadStore payloads,
    required V2MetadataStore index,
    this.delay = const Duration(milliseconds: 500),
    OriginLock lock = runExclusive,
  }) : _payloads = payloads,
       _index = index,
       _lock = LeavingLock(lock);

  /// The record of the sessions that have a stored draft, oldest first.
  static const indexKey = 'cw2.sessions.drafts';
  static const version = 1;
  static const maxDrafts = 32;

  /// The largest draft written, in UTF-8 bytes. A longer text stays in the
  /// field but is not saved, and the last saved draft is kept.
  static const maxDraftBytes = 128 * 1024;

  /// The draft of [session]; hashed like the outbox, so any session id gives
  /// a bounded key.
  static String keyFor(SessionRef session) =>
      'cw2.drafts.v1.${sha256.convert(utf8.encode(session.storageKey))}';

  /// Sibling flag for composer `!` shell mode (#291). Kept outside the draft
  /// text JSON so old builds stay compatible and sticky shell mode survives
  /// clearing the input after a sent command.
  static String shellModeKeyFor(SessionRef session) =>
      '${keyFor(session)}.shell';

  final PayloadStore _payloads;
  final V2MetadataStore _index;
  final Duration delay;
  final LeavingLock _lock;
  final _executor = KeySerialExecutor();

  /// The text of each session's draft that this tab last showed or wrote: how
  /// it tells its own draft from another tab's.
  final _mine = <SessionRef, String>{};

  /// Sessions whose stored draft could not be read: never written over
  /// until a later read finds it readable or gone.
  final _blocked = <SessionRef>{};
  final _pending = <SessionRef, SessionDraft>{};

  /// Sessions written whose place in the index is still being recorded: an
  /// eviction chosen from the index before that leaves their draft alone.
  final _tracking = <SessionRef, int>{};

  /// Who shows each session's draft, told when a sent prompt is forgotten.
  final _owners = <SessionRef, void Function(String text)>{};
  Timer? _timer;

  /// Writes and removals started and not finished yet: a flush waits for them
  /// too.
  final _writing = <Future<void>>{};

  /// The sessions with a stored unsent text: those the index names, then what
  /// this run reads, writes and removes.
  final _drafted = <SessionRef>{};
  bool _disposed = false;

  /// Whether this device keeps an unsent text of [session] (#684).
  bool hasDraft(SessionRef session) => _drafted.contains(session);

  /// Reads which sessions have a stored draft, and drops from the index those
  /// it names whose draft is gone. An index that cannot be read names none.
  Future<void> initialize() => _exclusive(indexKey, () async {
    final sessions = await _readIndex();
    if (sessions == null || sessions.isEmpty) return;
    final kept = [
      for (final id in sessions)
        if (await _mayHold(SessionRef.fromStorageKey(id))) id,
    ];
    if (kept.length < sessions.length) await _writeIndex(kept);
    _drafted.addAll(kept.map(SessionRef.fromStorageKey));
    if (!_disposed) notifyListeners();
  });

  Future<bool> _mayHold(SessionRef session) async {
    try {
      return await _payloads.contains(keyFor(session));
    } on Object {
      return true;
    }
  }

  void _mark(SessionRef session, {required bool drafted}) {
    final changed = drafted ? _drafted.add(session) : _drafted.remove(session);
    if (changed && !_disposed) notifyListeners();
  }

  /// Pending texts are still written; nobody is told any more.
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// One change of the record [key] at a time, across every tab too.
  Future<T> _exclusive<T>(String key, Future<T> Function() change) =>
      _executor.run(key, () => _lock.run(key, change));

  /// The text of [session]'s stored draft, see [readDraft].
  Future<String?> read(SessionRef session) async =>
      (await readDraft(session))?.text;

  /// The stored draft of [session], or null when it has none or it could not
  /// be read; in that case it is kept and never written over. This tab's own
  /// comes before one another tab wrote later, which is given only to be
  /// [shown]: from then on it is this tab's too.
  Future<SessionDraft?> readDraft(SessionRef session, {bool shown = true}) {
    final key = keyFor(session);
    return _executor.run(key, () async {
      final drafts = await _stored(session, key);
      // It exists and could not be read, so whether it was marked still holds.
      if (drafts == null) return null;
      // The index still names a draft that is gone, or it would come back at
      // every launch.
      if (!_drafts(drafts) && hasDraft(session)) {
        unawaited(_untrack(session));
      }
      _mark(session, drafted: _drafts(drafts));
      final own = _own(session, drafts);
      if (own >= 0) return drafts[own];
      // What was typed meanwhile shows instead, and is a draft of its own.
      if (!shown || _pending.containsKey(session)) return null;
      final draft = drafts.firstOrNull;
      if (draft == null) {
        _mine.remove(session);
      } else {
        _mine[session] = draft.text;
      }
      return draft;
    });
  }

  static bool _drafts(List<SessionDraft> drafts) =>
      drafts.any((draft) => draft.text.trim().isNotEmpty);

  /// The place of this tab's draft among the stored [drafts], or -1.
  int _own(SessionRef session, List<SessionDraft> drafts) =>
      drafts.indexWhere((draft) => draft.text == _mine[session]);

  /// Reads [session]'s stored drafts within its turn. Null, which blocks the
  /// session, while a stored record cannot be read.
  Future<List<SessionDraft>?> _stored(SessionRef session, String key) async {
    try {
      if (await _payloads.contains(key)) {
        final raw = await _payloads.read(key);
        final drafts = decode(raw, session);
        // A record the payload store discarded as corrupt is gone, so
        // nothing is left to keep; any other one is kept.
        if (drafts == null && (raw != null || await _payloads.contains(key))) {
          _blocked.add(session);
          return null;
        }
        _blocked.remove(session);
        return drafts ?? const [];
      }
      _blocked.remove(session);
      return const [];
    } on Object {
      _blocked.add(session);
      return null;
    }
  }

  /// [forgotten] is told when a prompt sent after its screen closed was
  /// removed as [session]'s draft, so a field that shows it again drops it.
  void attach(SessionRef session, void Function(String text) forgotten) =>
      _owners[session] = forgotten;

  void detach(SessionRef session, void Function(String text) forgotten) {
    if (_owners[session] == forgotten) _owners.remove(session);
  }

  /// Records [session]'s draft. A blank text, which cannot be sent, removes
  /// the stored draft at once; any other text is written within [delay].
  void save(SessionRef session, String text, {bool dictated = false}) {
    if (text.trim().isEmpty) {
      _pending.remove(session);
      _start(_remove(session));
      return;
    }
    _pending[session] = (text: text, dictated: dictated);
    // The wait is not restarted by every key, so a long burst of typing is
    // still saved every [delay].
    _timer ??= Timer(delay, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Removes [session]'s draft while it still holds [text]: a prompt that
  /// was sent after the session's screen closed.
  void forget(SessionRef session, String text) {
    if (_pending[session]?.text == text) _pending.remove(session);
    _start(_remove(session, only: text));
  }

  /// Reads whether composer `!` shell mode was active for [session] (#291).
  Future<bool> readShellMode(SessionRef session) {
    final key = shellModeKeyFor(session);
    return _executor.run(key, () async {
      try {
        return await _payloads.read(key) == '1';
      } on Object {
        return false;
      }
    });
  }

  /// Persists or clears composer `!` shell mode for [session] (#291). Never
  /// touches the primary draft record, preserving the unreadable-draft guard.
  Future<void> saveShellMode(SessionRef session, bool enabled) {
    final key = shellModeKeyFor(session);
    return _executor.run(key, () async {
      if (_blocked.contains(session)) return;
      try {
        if (enabled) {
          await _payloads.write(key, '1');
        } else {
          await _payloads.remove(key);
        }
      } on Object {
        // Non-fatal: in-memory shell mode stays intact for this screen.
      }
    });
  }

  /// Writes every pending draft now.
  Future<void> flush({bool leaving = false}) =>
      leaving ? _lock.leaving(_flush) : _flush();

  Future<void> _flush() async {
    _timer?.cancel();
    _timer = null;
    for (final MapEntry(:key, :value) in _pending.entries) {
      _start(_write(key, value));
    }
    // A write an earlier flush started counts too, so whoever waits here
    // finds every text handed over so far written (#486), and none that was
    // cleared (#743).
    if (_writing.isNotEmpty) await Future.wait([..._writing]);
  }

  void _start(Future<void> change) {
    _writing.add(change);
    change.whenComplete(() => _writing.remove(change)).ignore();
  }

  Future<void> _write(SessionRef session, SessionDraft draft) async {
    final key = keyFor(session);
    final written = await _exclusive(key, () async {
      // Pending until its turn, so a read ahead of it knows of it.
      if (_pending[session] == draft) _pending.remove(session);
      final drafts = await _stored(session, key);
      if (drafts == null) {
        // Kept for the next flush, which reads the record again; a newer
        // text queued meanwhile wins.
        _pending.putIfAbsent(session, () => draft);
        return false;
      }
      final own = _own(session, drafts);
      if (own == 0 && drafts.first == draft) return false;
      if (utf8.encode(draft.text).length > maxDraftBytes) return false;
      try {
        final result = await _payloads.write(
          key,
          encode(session, [draft, ..._without(drafts, own)]),
        );
        if (result == PayloadWriteResult.refusedOversized) return false;
      } on Object {
        return false;
      }
      _mine[session] = draft.text;
      _mark(session, drafted: true);
      _tracking[session] = (_tracking[session] ?? 0) + 1;
      return true;
    });
    if (!written) return;
    // The index is updated after the draft's own turn, so a draft never
    // waits for the index while the index waits for a draft it evicts.
    try {
      await _track(session);
    } finally {
      final left = _tracking[session]! - 1;
      if (left == 0) {
        _tracking.remove(session);
      } else {
        _tracking[session] = left;
      }
    }
  }

  static List<SessionDraft> _without(List<SessionDraft> drafts, int place) => [
    for (final (i, draft) in drafts.indexed)
      if (i != place) draft,
  ];

  /// Removes this tab's draft, or the one that holds [only]. Another tab's
  /// stays.
  Future<void> _remove(SessionRef session, {String? only}) async {
    final key = keyFor(session);
    var left = const <SessionDraft>[];
    final removed = await _executor.run(key, () async {
      final text = only ?? _mine[session];
      // Nothing of this tab: no lock or read for a field that stays empty.
      if (text == null) return false;
      return _lock.run(key, () async {
        final drafts = await _stored(session, key);
        if (drafts == null) return false;
        final place = drafts.indexWhere((draft) => draft.text == text);
        left = _without(drafts, place);
        if (place >= 0) {
          try {
            if (left.isEmpty) {
              await _payloads.remove(key);
            } else {
              await _payloads.write(key, encode(session, left));
            }
          } on Object {
            return false;
          }
        }
        if (_mine[session] == text) _mine.remove(session);
        _mark(session, drafted: _drafts(left));
        return place >= 0;
      });
    });
    if (!removed) return;
    if (only != null) _owners[session]?.call(only);
    if (left.isEmpty) await _untrack(session);
  }

  /// Moves [session] to the newest end of the index and evicts the drafts
  /// beyond [maxDrafts]. An index that could not be read is left as it is.
  Future<void> _track(SessionRef session) async {
    final evicted = await _exclusive(indexKey, () async {
      final sessions = await _readIndex();
      final id = session.storageKey;
      if (sessions == null || (sessions.isNotEmpty && sessions.last == id)) {
        return const <String>[];
      }
      final next = [...sessions.where((other) => other != id), id];
      final cut = next.length > maxDrafts ? next.length - maxDrafts : 0;
      if (!await _writeIndex(next.sublist(cut))) return const <String>[];
      return next.sublist(0, cut);
    });
    for (final id in evicted) {
      await _evict(SessionRef.fromStorageKey(id));
    }
  }

  Future<void> _untrack(SessionRef session) => _exclusive(indexKey, () async {
    final sessions = await _readIndex();
    final id = session.storageKey;
    if (sessions == null || !sessions.contains(id)) return;
    await _writeIndex([...sessions.where((other) => other != id)]);
  });

  Future<void> _evict(SessionRef session) {
    final key = keyFor(session);
    return _exclusive(key, () async {
      if (_tracking.containsKey(session)) return;
      if (await _stored(session, key) == null) return;
      try {
        await _payloads.remove(key);
        await _payloads.remove(shellModeKeyFor(session));
        _mine.remove(session);
        _mark(session, drafted: false);
      } on Object {
        // The draft stays; the next eviction tries again.
      }
    });
  }

  Future<List<String>?> _readIndex() async {
    try {
      requireV2Key(indexKey);
      return decodeIndex(await _index.read(indexKey));
    } on Object {
      return null;
    }
  }

  Future<bool> _writeIndex(List<String> sessions) async {
    try {
      await _index.write(
        indexKey,
        jsonEncode({'version': version, 'sessions': sessions}),
      );
      return true;
    } on Object {
      return false;
    }
  }

  /// The record of [drafts], the latest written first. Only the first is
  /// where older builds look.
  @visibleForTesting
  static String encode(SessionRef session, List<SessionDraft> drafts) =>
      jsonEncode({
        'version': version,
        'session': session.storageKey,
        ..._json(drafts.first),
        if (drafts.length > 1)
          'others': [for (final draft in drafts.skip(1)) _json(draft)],
      });

  static Map<String, Object?> _json(SessionDraft draft) => {
    'text': draft.text,
    // Left out when false and ignored by older builds.
    if (draft.dictated) 'dictated': true,
  };

  /// The stored drafts of [session], or null when the record is not one this
  /// version reads or it belongs to another session.
  @visibleForTesting
  static List<SessionDraft>? decode(String? raw, SessionRef session) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, Object?> ||
          json['version'] != version ||
          json['session'] != session.storageKey) {
        return null;
      }
      final others = json['others'] ?? const <Object?>[];
      if (others is! List<Object?>) return null;
      final drafts = <SessionDraft>[];
      for (final item in [json, ...others]) {
        if (item is! Map<String, Object?>) return null;
        final text = item['text'];
        if (text is! String || text.isEmpty) return null;
        drafts.add((text: text, dictated: item['dictated'] == true));
      }
      return drafts;
    } on FormatException {
      return null;
    }
  }

  /// The sessions of a stored index, or null when it is not one this version
  /// reads. A missing index is no drafts.
  @visibleForTesting
  static List<String>? decodeIndex(Object? raw) {
    if (raw == null) return const [];
    if (raw is! String) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, Object?> || json['version'] != version) {
        return null;
      }
      final sessions = json['sessions'];
      if (sessions is! List || sessions.length > maxDrafts) return null;
      final ids = <String>[];
      for (final id in sessions) {
        if (id is! String || ids.contains(id)) return null;
        SessionRef.fromStorageKey(id);
        ids.add(id);
      }
      return ids;
    } on Object {
      return null;
    }
  }
}
