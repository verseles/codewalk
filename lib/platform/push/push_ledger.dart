import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import '../storage/metadata_store.dart';
import '../storage/storage_support.dart';

/// Which pushed notices are on screen and which were taken back (#688). Pushes
/// come late, twice or out of order, also with the app closed, so it is read
/// anew each time: the process that shows them is not always the same.
final class PushLedger {
  PushLedger({required V2MetadataStore store, DateTime Function()? now})
    : _store = store,
      _now = now ?? DateTime.now;

  static const key = 'cw2.push.ledger';
  static const max = 256;

  /// How long an entry is of use: a notice older than this is not shown.
  static const life = Duration(hours: 48);
  final V2MetadataStore _store;
  final DateTime Function() _now;
  final _queue = KeySerialExecutor();

  /// Whether [push] of [host] may show: not when it is old, was seen already,
  /// or was taken back or replaced by a newer one.
  Future<bool> isNew(HostId host, AttentionPushNotice push) =>
      _queue.run(key, () async => _isNew(await _read(), host, push));

  bool _isNew(List<_Entry> entries, HostId host, AttentionPushNotice push) {
    if (_now().toUtc().difference(push.time) > life) return false;
    final last = entries.where((e) => e.isOf(host, push.id)).firstOrNull;
    final cleared = last?.clearedAt;
    return last == null ||
        push.time.isAfter(last.time) &&
            (cleared == null || push.time.isAfter(cleared));
  }

  /// Keeps that [push] of [host] is up as [noticeId]. False when it was not
  /// new.
  Future<bool> show(HostId host, AttentionPushNotice push, String noticeId) =>
      _change((entries) {
        if (!_isNew(entries, host, push)) return false;
        entries
          ..removeWhere((e) => e.isOf(host, push.id))
          ..add(_Entry(host.value, push.id, noticeId, push.time, null));
        return true;
      }, failed: false);

  /// Takes back what [clear] names on [host], and returns the ids of the
  /// notices to remove. A notice that comes only later is not shown then.
  Future<List<String>> clear(HostId host, AttentionPushClear clear) =>
      _change((entries) {
        final gone = <String>[];
        for (final id in clear.ids) {
          final at = entries.indexWhere((e) => e.isOf(host, id));
          final last = at < 0 ? null : entries.removeAt(at);
          if (last != null && last.time.isAfter(clear.time)) {
            entries.add(last);
            continue;
          }
          if (last != null && last.clearedAt == null) gone.add(last.noticeId);
          entries.add(
            _Entry(
              host.value,
              id,
              last?.noticeId ?? '',
              last?.time ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              switch (last?.clearedAt) {
                final before? when before.isAfter(clear.time) => before,
                _ => clear.time,
              },
            ),
          );
        }
        return gone;
      }, failed: const []);

  /// The notices on screen of [host], or of every server.
  Future<Set<String>> shown([HostId? host]) async => {
    for (final entry in await _read())
      if (entry.clearedAt == null && (host == null || entry.host == host.value))
        entry.noticeId,
  };

  /// Marks the notices [ids] as no longer on screen; newer ones still show.
  Future<void> dismiss(Set<String> ids) => _change((entries) {
    for (final (index, entry) in entries.indexed) {
      if (entry.clearedAt == null && ids.contains(entry.noticeId)) {
        entries[index] = entry.cleared(entry.time);
      }
    }
  }, failed: null);

  Future<T> _change<T>(
    T Function(List<_Entry> entries) change, {
    required T failed,
  }) => _queue.run(key, () async {
    try {
      final entries = await _read();
      final result = change(entries);
      final now = _now().toUtc();
      entries.removeWhere(
        // One still up is kept, so that it can be removed.
        (entry) => switch (entry.clearedAt) {
          final at? => now.difference(at) > life,
          null => false,
        },
      );
      final kept = entries.length > max
          ? entries.sublist(entries.length - max)
          : entries;
      await _store.write(
        key,
        jsonEncode({
          'v': 1,
          'entries': [for (final entry in kept) entry.toJson()],
        }),
      );
      return result;
    } on Object {
      return failed;
    }
  });

  Future<List<_Entry>> _read() async {
    final value = await _store.read(key);
    if (value is! String) return [];
    try {
      return switch (jsonDecode(value)) {
        {'v': 1, 'entries': final List<Object?> entries} => [
          for (final entry in entries) ?_Entry.fromJson(entry),
        ],
        _ => [],
      };
    } on FormatException {
      return [];
    }
  }
}

final class _Entry {
  const _Entry(this.host, this.id, this.noticeId, this.time, this.clearedAt);

  final String host;
  final String id;
  final String noticeId;
  final DateTime time;
  final DateTime? clearedAt;

  bool isOf(HostId host, String id) => this.host == host.value && this.id == id;

  _Entry cleared(DateTime at) => _Entry(host, id, noticeId, time, at);

  List<Object?> toJson() => [
    host,
    id,
    noticeId,
    time.millisecondsSinceEpoch,
    clearedAt?.millisecondsSinceEpoch,
  ];

  static DateTime _at(int millis) =>
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

  static _Entry? fromJson(Object? json) => switch (json) {
    [
      final String host,
      final String id,
      final String noticeId,
      final int time,
      final int? clearedAt,
    ] =>
      _Entry(
        host,
        id,
        noticeId,
        _at(time),
        clearedAt == null ? null : _at(clearedAt),
      ),
    _ => null,
  };
}
