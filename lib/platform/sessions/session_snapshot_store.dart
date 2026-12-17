import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';

import '../storage/payload_store.dart';
import '../storage/storage_support.dart';

/// What a harness last answered for a conversation or a session list, as it
/// answered it, so both show at once after a restart while they are read
/// again (#452).
///
/// A snapshot belongs to one saved server at one address: another address,
/// or the same one added again, never shows it. The oldest leave first past
/// the limits. It is a convenience: every failure counts as having none.
final class SessionSnapshotStore {
  SessionSnapshotStore(
    this._payloads, {
    DateTime Function()? now,
    this.maxEntries = 60,
    this.maxEntryChars = 512 * 1024,
    this.maxTotalChars = 8 * 1024 * 1024,
  }) : _now = now ?? DateTime.now;

  final PayloadStore _payloads;
  final DateTime Function() _now;
  final int maxEntries;
  final int maxEntryChars;
  final int maxTotalChars;
  final _queue = KeySerialExecutor();

  static const _index = 'cw2.snapshots.index';

  static String _key(EndpointProfile profile, String kind, String id) {
    final name = jsonEncode([
      profile.id,
      '${profile.endpoint}',
      profile.bindingRevision,
      kind,
      id,
    ]);
    return 'cw2.snapshots.${sha256.convert(utf8.encode(name))}';
  }

  Future<void> save(
    EndpointProfile profile,
    String kind,
    String id, {
    required String version,
    required Object? answer,
  }) => _run(() async {
    final key = _key(profile, kind, id);
    final at = _now().toUtc();
    final text = _encode({
      'v': 1,
      'version': version,
      'at': at.millisecondsSinceEpoch,
      'answer': answer,
    });
    final index = await _read();
    // One too large would leave an older answer in its place.
    if (text == null) {
      if (index.remove(key) == null) return;
      await _payloads.remove(key);
      return _write(index);
    }
    index.remove(key);
    index[key] = (profile.id, text.length);
    var total = index.values.fold(0, (sum, entry) => sum + entry.$2);
    for (final old in index.keys.toList()) {
      if (index.length <= maxEntries && total <= maxTotalChars) break;
      if (old == key) break;
      total -= index.remove(old)!.$2;
      await _payloads.remove(old);
    }
    // Listed first: one the index does not know could never be removed.
    await _write(index);
    await _payloads.write(key, text);
  });

  Future<({Object? answer, String version, DateTime at})?> load(
    EndpointProfile profile,
    String kind,
    String id,
  ) async {
    ({Object? answer, String version, DateTime at})? found;
    await _run(() async {
      if (await _payloads.readJson(_key(profile, kind, id)) case {
        'v': 1,
        'version': final String version,
        'at': final int at,
        'answer': final answer?,
      }) {
        found = (
          answer: answer,
          version: version,
          at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
        );
      }
    });
    return found;
  }

  Future<void> forget(EndpointProfile profile, String kind, String id) =>
      _run(() async {
        final key = _key(profile, kind, id);
        final index = await _read();
        if (index.remove(key) == null) return;
        await _payloads.remove(key);
        await _write(index);
      });

  /// Removes what belongs to servers other than [profiles].
  Future<void> retain(Set<String> profiles) => _run(() async {
    final index = await _read();
    final gone = [
      for (final MapEntry(:key, value: (profile, _)) in index.entries)
        if (!profiles.contains(profile)) key,
    ];
    if (gone.isEmpty) return;
    for (final key in gone) {
      await _payloads.remove(key);
      index.remove(key);
    }
    await _write(index);
  });

  Future<void> _run(Future<void> Function() action) async {
    try {
      await _queue.run(_index, action);
    } on Object {
      // None, or one more read of the server.
    }
  }

  /// The kept entries, the least recently written first.
  Future<Map<String, (String, int)>> _read() async {
    final stored = await _payloads.readJson(_index);
    return {
      if (stored is List)
        for (final entry in stored)
          if (entry case [
            final String key,
            final String profile,
            final int size,
          ] when key.startsWith('cw2.snapshots.'))
            key: (profile, size),
    };
  }

  Future<void> _write(Map<String, (String, int)> index) =>
      _payloads.writeJson(_index, [
        for (final MapEntry(:key, value: (profile, size)) in index.entries)
          [key, profile, size],
      ]);

  /// [value] as JSON, or null past [maxEntryChars], found while writing it.
  String? _encode(Object? value) {
    final out = _Capped(maxEntryChars);
    try {
      const JsonEncoder().startChunkedConversion(out)
        ..add(value)
        ..close();
    } on _TooLarge {
      return null;
    }
    return out.text.toString();
  }
}

final class _TooLarge implements Exception {
  const _TooLarge();
}

final class _Capped implements Sink<String> {
  _Capped(this.limit);
  final int limit;
  final text = StringBuffer();

  @override
  void add(String data) {
    text.write(data);
    if (text.length > limit) throw const _TooLarge();
  }

  @override
  void close() {}
}
