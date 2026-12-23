import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../storage/metadata_store.dart';
import '../storage/storage_support.dart';

/// The conversations whose notifications the user silenced on this device
/// (#701), by their full identity.
final class SessionMuteStore extends ChangeNotifier {
  SessionMuteStore({required V2MetadataStore store}) : _store = store;

  static const key = 'cw2.sessions.muted';
  static const maxMuted = 512;
  final V2MetadataStore _store;
  final _queue = KeySerialExecutor();
  Set<SessionRef> _muted = const {};
  bool _loaded = false;
  bool _unreadable = false;
  bool _disposed = false;

  /// Whether the saved choices were read, or could not be.
  bool get loaded => _loaded;

  bool isMuted(SessionRef ref) => _muted.contains(ref);

  Future<void> initialize() => _queue.run(key, () async {
    if (_loaded) return;
    await _read();
    _notify();
  });

  Future<void> _read() async {
    try {
      final value = await _store.read(key);
      if (value == null) {
        _muted = const {};
      } else {
        final raw = value is String ? jsonDecode(value) : null;
        if (raw is! Map<String, Object?> ||
            raw['version'] != 1 ||
            raw['sessions'] is! List<Object?>) {
          throw const FormatException('muted sessions');
        }
        _muted = {
          for (final entry in raw['sessions']! as List<Object?>)
            SessionRef.fromStorageKey(entry! as String),
        };
      }
      _unreadable = false;
    } on Object {
      // Kept as it is: a record of a later version is not this one's to lose.
      _unreadable = true;
    }
    _loaded = true;
  }

  /// Silences [ref] or lets it notify again; false when that was not saved,
  /// and nothing changed.
  Future<bool> set(SessionRef ref, {required bool muted}) => _change((next) {
    if (!muted) {
      next.remove(ref);
    } else if (!next.contains(ref) && next.length >= maxMuted) {
      return false;
    } else {
      next.add(ref);
    }
    return true;
  });

  /// Forgets [ref], whose deletion the server accepted.
  Future<bool> forget(SessionRef ref) => set(ref, muted: false);

  /// Forgets the conversations of the servers that are not in [hosts].
  Future<void> retain(Set<HostId> hosts) async {
    if (_muted.every((ref) => hosts.contains(ref.host))) return;
    await _change((next) {
      next.removeWhere((ref) => !hosts.contains(ref.host));
      return true;
    });
  }

  Future<bool> _change(bool Function(Set<SessionRef> next) change) =>
      _queue.run(key, () async {
        // Read again first: a write whose answer was lost may have landed.
        await _read();
        if (_unreadable) return false;
        final next = {..._muted};
        if (!change(next)) return false;
        if (setEquals(next, _muted)) return true;
        try {
          await _store.write(
            key,
            jsonEncode({
              'version': 1,
              'sessions': [for (final ref in next) ref.storageKey],
            }),
          );
        } on Object {
          return false;
        }
        _muted = next;
        _notify();
        return true;
      });

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
