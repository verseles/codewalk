import 'dart:convert';

import '../storage/metadata_store.dart';
import '../storage/storage_support.dart';

/// The buttons already pressed (#691), kept over a restart: Android may
/// deliver the press that opened the app once more when it opens it again.
final class AttentionAnswerStore {
  AttentionAnswerStore({required V2MetadataStore store}) : _store = store;

  static const key = 'cw2.attention.answered';
  static const max = 512;
  final V2MetadataStore _store;
  final _queue = KeySerialExecutor();

  /// Spends [nonce]. False when it was spent before and null when that cannot
  /// be told or kept: nothing may be sent for either.
  Future<bool?> spend(String nonce) => _queue.run(key, () async {
    try {
      final value = await _store.read(key);
      final spent = switch (value is String ? jsonDecode(value) : null) {
        final List<Object?> list => list.whereType<String>().toList(),
        _ => <String>[],
      };
      if (spent.contains(nonce)) return false;
      final next = [...spent, nonce];
      await _store.write(
        key,
        jsonEncode(
          next.skip(next.length > max ? next.length - max : 0).toList(),
        ),
      );
      return true;
    } on Object {
      return null;
    }
  });
}
