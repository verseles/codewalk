import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import '../../shared/sessions/permission_mode.dart';
import '../storage/metadata_store.dart';
import '../storage/storage_support.dart';

/// Reads and writes CodeWalk's permission policy for authored v2 (ADR-059):
/// a default-ON global mode plus bounded per-session overrides. A cold or
/// failed read never becomes Allow all, because an unreadable preference must
/// not grant standing approval authority.
final class PermissionModeStore extends ChangeNotifier
    implements EditablePermissionModePolicy, SeparateUnrestrictedPolicy {
  /// [shared] says whether other tabs write the same storage.
  PermissionModeStore({required V2MetadataStore store, bool shared = kIsWeb})
    : _store = store,
      _shared = shared;

  /// Global default: `ask` | `allowAll`. Absent means the new-install default
  /// (Allow all ON). The v1 importer writes the same key with `ask` for a
  /// preserved OFF value (V2-076A).
  static const globalKey = 'cw2.settings.permissionMode';

  /// Per-session overrides, a JSON object of session storage keys to modes.
  static const overridesKey = 'cw2.sessions.permissionModes';

  /// The Ask overrides saved before #745, a JSON list of session storage keys.
  /// Taken once; a conversation leaves it when its two switches are joined.
  static const separateKey = 'cw2.sessions.askBesideUnrestricted';

  /// Those whose choice came after [separateKey] when that could not be
  /// written, a JSON list too: the next start does not take them from there.
  static const chosenAfterKey = 'cw2.sessions.askChosenAfter';

  /// Overrides stay small and are never evicted to make room: a silently
  /// dropped Ask would re-enable approvals.
  static const maxOverrides = 256;

  final V2MetadataStore _store;
  final bool _shared;
  final _executor = KeySerialExecutor();
  final _overrides = <String, PermissionMode>{};
  final _separate = <String>{};
  final _choices = StreamController<SessionRef?>.broadcast(sync: true);

  /// Whether [separateKey] is stored: it is written only once there is an Ask
  /// to tell apart, never by a first start.
  bool _separateStored = false;

  /// Set when [separateKey] could not be read, or not parsed. Then every Ask
  /// means what it says; the first is read again before anything is written,
  /// and the second is never overwritten.
  bool _separateUnread = false;
  bool _separateCorrupt = false;

  /// The ones that left while what is stored under [separateKey] may still name
  /// them.
  final _left = <String>{};
  PermissionMode? _global;
  PermissionModeSource _globalSource = PermissionModeSource.defaultOn;
  String? _reason;
  bool _loaded = false;
  bool _persistenceError = false;

  /// Set when the stored overrides cannot be read or parsed as a map of known
  /// modes.
  /// Their content is unknown, so no session keeps standing approval: the
  /// corrupted blob is never overwritten, because dropping an unreadable Ask
  /// would silently re-enable approvals for that session.
  bool _overridesUnreadable = false;

  @override
  bool get loaded => _loaded;

  @override
  Stream<SessionRef?> get choices => _choices.stream;

  @override
  void dispose() {
    unawaited(_choices.close());
    super.dispose();
  }

  void _chosen(SessionRef? session) {
    _persistenceError = false;
    notifyListeners();
    if (!_choices.isClosed) _choices.add(session);
  }

  /// True when the policy could not be applied: a write failed and was
  /// reverted, or it was refused because persisting would drop unreadable
  /// overrides or exceed the bound.
  @override
  bool get hasPersistenceError => _persistenceError;

  @override
  bool get overridesUnreadable => _overridesUnreadable;

  /// One change or reading of the whole policy at a time, across tabs too, so
  /// nobody sees the default of one moment with the choices of another.
  Future<T> _exclusive<T>(Future<T> Function() operation) =>
      _executor.exclusive(overridesKey, operation);

  Future<void> initialize() async {
    if (_loaded) return;
    await _exclusive(() async {
      if (_loaded) return;
      final (rawGlobal, globalFailed) = await _read(globalKey);
      if (globalFailed) {
        // A failed read is not an absent value: fail closed and stay explicit.
        _global = null;
        _reason = 'unreadable';
      } else {
        _applyGlobal(rawGlobal);
      }
      final (rawOverrides, overridesFailed) = await _read(overridesKey);
      // Without them their content is unknown, so no session keeps standing
      // approval and a later write must not overwrite the unread blob.
      _applyOverrides(overridesFailed ? null : _parseOverrides(rawOverrides));
      if (!_overridesUnreadable) await _readSeparate(_overrides);
      _loaded = true;
      notifyListeners();
    });
  }

  @override
  Future<bool>? refresh() => _shared && _loaded ? _refresh() : null;

  Future<bool> _refresh() => _exclusive(() async {
    final (rawGlobal, globalFailed) = await _read(globalKey);
    final (rawOverrides, overridesFailed) = await _read(overridesKey);
    if (globalFailed || overridesFailed || _choices.isClosed) return false;
    // Neither is ever removed by this store: the site's data was cleared, which
    // is no looser choice of anybody.
    if (rawOverrides == null && _overrides.isNotEmpty ||
        rawGlobal == null && _globalSource == PermissionModeSource.global) {
      return false;
    }
    final before = (_global, _globalSource, _reason, _overridesUnreadable);
    final overrides = {..._overrides};
    _applyGlobal(rawGlobal);
    _applyOverrides(_parseOverrides(rawOverrides));
    if (before != (_global, _globalSource, _reason, _overridesUnreadable) ||
        !mapEquals(overrides, _overrides)) {
      notifyListeners();
    }
    return true;
  });

  /// The overrides stored now, which another tab may have written (#788), for
  /// a change to start from; null when it must be refused, which is told.
  Future<Map<String, PermissionMode>?> _stored() async {
    final (raw, failed) = await _read(overridesKey);
    final stored = failed ? null : _parseOverrides(raw);
    if (stored == null) {
      // Rewriting would drop overrides that cannot be read, so the corrupted
      // blob stays intact until an explicit repair exists.
      if (!failed) _applyOverrides(null);
      _persistenceError = true;
      notifyListeners();
      return null;
    }
    // Cleared with the site's data, see [_refresh]: the ones known here are
    // stored again with the change.
    if (raw == null) stored.addAll(_overrides);
    await _readSeparate(raw == null ? const {} : stored);
    return Map.unmodifiable(stored);
  }

  Future<void> _readSeparate(Map<String, PermissionMode> overrides) async {
    final (raw, failed) = await _read(separateKey);
    final (rawLeft, leftFailed) = await _read(chosenAfterKey);
    // Without the second nobody can say which Ask is the later one, so each
    // means what it says.
    _separateUnread = failed || leftFailed;
    _separateCorrupt = false;
    final separate = <String>{};
    if (!_separateUnread) {
      _separateStored = raw != null;
      try {
        if (rawLeft is String) {
          _left.addAll((jsonDecode(rawLeft) as List).whereType<String>());
        }
        separate.addAll(
          raw == null
              ? [
                  for (final MapEntry(:key, :value) in overrides.entries)
                    if (value == PermissionMode.ask) key,
                ]
              : (jsonDecode(raw as String) as List).whereType<String>(),
        );
      } on Object {
        _separateCorrupt = true;
      }
    }
    _separate
      ..clear()
      ..addAll(separate.difference(_left));
    if (!_separateStored && _separate.isNotEmpty) await _writeSeparate();
  }

  Future<bool> _writeSeparate() async {
    if (_separateUnread) return false;
    if (_separateCorrupt) return true;
    final written = await _write(separateKey, jsonEncode([..._separate]));
    if (written) _separateStored = true;
    return written;
  }

  /// [key] is chosen anew, so it is no Ask from before any more: from now on
  /// here, and for the next start once this is true. A choice counts only
  /// then, or the next start could take an Ask for an earlier one.
  Future<bool> _leaveSeparate(String key) async {
    if (_separateUnread) return false;
    if (_separate.remove(key)) _left.add(key);
    if (_left.isEmpty) return true;
    if (await _writeSeparate()) {
      // What was kept beside it names nothing in it any more.
      _left.clear();
      return true;
    }
    return _write(chosenAfterKey, jsonEncode([..._left]));
  }

  @override
  bool askedBesideUnrestricted(SessionRef session) =>
      _separate.contains(session.storageKey);

  @override
  Future<void> joinUnrestricted(SessionRef session, {required bool wasOn}) =>
      _exclusive(() async {
        final key = session.storageKey;
        if (!_separate.contains(key)) return;
        final stored = await _stored();
        // Chosen anew in another tab, it is no Ask from before.
        if (stored == null) return;
        if (!_separate.contains(key)) return _show(stored);
        // Without an override of its own, it follows the default by now.
        final next = {
          ...stored,
          if (wasOn && stored.containsKey(key)) key: PermissionMode.allowAll,
        };
        if (wasOn &&
            stored.containsKey(key) &&
            !await _write(overridesKey, _encode(next))) {
          return _show(stored);
        }
        _applyOverrides(next);
        await _leaveSeparate(key);
        notifyListeners();
      });

  Future<(Object?, bool)> _read(String key) async {
    try {
      requireV2Key(key);
      return (await _store.read(key), false);
    } on Object {
      return (null, true);
    }
  }

  void _applyGlobal(Object? raw) {
    if (raw == null) {
      _global = PermissionMode.allowAll;
      _globalSource = PermissionModeSource.defaultOn;
      _reason = null;
      return;
    }
    final mode = _parse(raw);
    if (mode == null) {
      _global = null;
      _reason = 'unsupportedMode';
      return;
    }
    _global = mode;
    _globalSource = PermissionModeSource.global;
    _reason = null;
  }

  /// Null for overrides nobody can read.
  void _applyOverrides(Map<String, PermissionMode>? overrides) {
    _overridesUnreadable = overrides == null;
    _overrides
      ..clear()
      ..addAll({...?overrides});
  }

  /// Null when [raw] is not a map of known modes.
  static Map<String, PermissionMode>? _parseOverrides(Object? raw) {
    if (raw == null) return {};
    if (raw is! String || raw.length > V2MetadataStore.maxPreferenceChars) {
      return null;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final parsed = <String, PermissionMode>{};
    for (final entry in decoded.entries) {
      final key = entry.key;
      final mode = entry.value is String ? _parse(entry.value) : null;
      if (key is! String || key.isEmpty || mode == null) return null;
      parsed[key] = mode;
    }
    return parsed;
  }

  static PermissionMode? _parse(Object? raw) => switch (raw) {
    'ask' => PermissionMode.ask,
    'allowAll' => PermissionMode.allowAll,
    _ => null,
  };

  static String _name(PermissionMode mode) => switch (mode) {
    PermissionMode.ask => 'ask',
    PermissionMode.allowAll => 'allowAll',
  };

  @override
  SessionPermissionModeState effectiveFor(SessionRef session) {
    if (!_loaded) {
      return const SessionPermissionModeState.unavailable('loading');
    }
    if (_overridesUnreadable) {
      return const SessionPermissionModeState.unavailable(
        'unreadableOverrides',
      );
    }
    final override = _overrides[session.storageKey];
    if (override != null) {
      return SessionPermissionModeState(
        mode: override,
        source: PermissionModeSource.session,
      );
    }
    final global = _global;
    if (global == null) {
      return SessionPermissionModeState.unavailable(_reason ?? 'unreadable');
    }
    return SessionPermissionModeState(mode: global, source: _globalSource);
  }

  PermissionMode? get defaultMode => _global;

  Future<bool> setDefaultMode(PermissionMode mode) => _exclusive(() async {
    // The requested value only takes effect once it is persisted, so the
    // automatic responder never answers under a mode the app then reverts.
    // An already stored equal value counts as success, and an explicit
    // choice records the global source instead of the install default.
    final written = await _write(globalKey, _name(mode));
    if (!written) {
      _persistenceError = true;
      notifyListeners();
      return false;
    }
    _global = mode;
    _globalSource = PermissionModeSource.global;
    _reason = null;
    _chosen(null);
    return true;
  });

  @override
  Future<bool> setSessionMode(SessionRef session, PermissionMode mode) =>
      _exclusive(() async {
        final key = session.storageKey;
        // Before the first read nothing says what may be written back.
        if (!_loaded) return false;
        final stored = await _stored();
        if (stored == null) return false;
        if (!await _leaveSeparate(key)) return _refused(stored);
        final next = {...stored, key: mode};
        final previous = stored[key];
        if (previous != mode) {
          if (previous == null && stored.length >= maxOverrides) {
            return _refused(stored);
          }
          // First, or this Ask would pass for an earlier one at the next start.
          final written =
              (_separateStored || await _writeSeparate()) &&
              await _write(overridesKey, _encode(next));
          if (!written) return _refused(stored);
        }
        _applyOverrides(next);
        _chosen(session);
        return true;
      });

  /// The change was not made; what was [stored] shows.
  bool _refused(Map<String, PermissionMode> stored) {
    _persistenceError = true;
    _show(stored);
    return false;
  }

  void _show(Map<String, PermissionMode> stored) {
    _applyOverrides(stored);
    notifyListeners();
  }

  @override
  Future<bool> clearSessionMode(SessionRef session) => _exclusive(() async {
    final key = session.storageKey;
    if (!_loaded) return false;
    final stored = await _stored();
    if (stored == null) return false;
    if (!stored.containsKey(key)) {
      _persistenceError = false;
      _show(stored);
      return true;
    }
    final next = {...stored}..remove(key);
    final written =
        await _leaveSeparate(key) && await _write(overridesKey, _encode(next));
    if (!written) return _refused(stored);
    _applyOverrides(next);
    _chosen(session);
    return true;
  });

  /// Dismisses the "could not be applied" indicator; nothing is retried, so
  /// the settings surface asks the user again instead.
  @override
  Future<void> clearPersistenceError() async {
    _persistenceError = false;
    notifyListeners();
  }

  String _encode(Map<String, PermissionMode> modes) => jsonEncode({
    for (final entry in modes.entries) entry.key: _name(entry.value),
  });

  Future<bool> _write(String key, String value) async {
    try {
      requireV2Key(key);
      if (await _store.write(key, value)) return true;
      // A no-op write reports false; it only counts as success when the
      // stored value already matches.
      return await _store.read(key) == value;
    } on Object {
      return false;
    }
  }
}
