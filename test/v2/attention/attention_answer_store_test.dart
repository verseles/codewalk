import 'dart:convert';

import 'package:codewalk/platform/notifications/attention_answer_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Backend implements MetadataBackend {
  final values = <String, Object>{};
  bool broken = false;

  @override
  Future<Object?> read(String key) async => values[key];
  @override
  Future<void> write(String key, Object value) async {
    if (broken) throw StateError('full');
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async => values.remove(key);
}

void main() {
  test('one of the last presses counts once, also over a restart', () async {
    final backend = _Backend();
    AttentionAnswerStore open() =>
        AttentionAnswerStore(store: V2MetadataStore(backend: backend));
    final store = open();
    expect(await Future.wait([store.spend('a'), store.spend('a')]), [
      true,
      false,
    ]);
    expect(await open().spend('a'), isFalse);
    for (var i = 0; i < 520; i++) {
      await store.spend('n$i');
    }
    final kept = backend.values.values.whereType<String>().firstWhere(
      (value) => value.contains('n519'),
    );
    expect(jsonDecode(kept), hasLength(AttentionAnswerStore.max));
  });

  test('one that cannot be kept is told apart', () async {
    final backend = _Backend();
    final store = AttentionAnswerStore(
      store: V2MetadataStore(backend: backend),
    );
    await store.spend('a');
    backend.broken = true;
    expect(await store.spend('b'), isNull);
  });
}
