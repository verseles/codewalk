import 'dart:convert';

import 'package:codewalk/platform/sessions/session_mute_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

SessionRef _ref(String id, {String host = 'a'}) =>
    SessionRef(HostId(host), HarnessInstanceId(host), id);

void main() {
  late FakeMetadataBackend backend;
  SessionMuteStore open() {
    final store = SessionMuteStore(store: V2MetadataStore(backend: backend));
    addTearDown(store.dispose);
    return store;
  }

  setUp(() => backend = FakeMetadataBackend());

  test('a muted conversation stays muted after a restart', () async {
    final store = open();
    await store.initialize();
    var told = 0;
    store.addListener(() => told++);
    expect(await store.set(_ref('1'), muted: true), isTrue);
    expect(await store.set(_ref('1'), muted: true), isTrue);
    expect(told, 1);
    expect(store.isMuted(_ref('1')), isTrue);
    // The same id on another server is another conversation.
    expect(store.isMuted(_ref('1', host: 'b')), isFalse);

    final again = open();
    await again.initialize();
    expect(again.isMuted(_ref('1')), isTrue);
    expect(await again.set(_ref('1'), muted: false), isTrue);
    expect(again.isMuted(_ref('1')), isFalse);
  });

  test('a deleted conversation and a removed server leave', () async {
    final store = open();
    await store.initialize();
    for (final ref in [_ref('1'), _ref('2'), _ref('3', host: 'b')]) {
      await store.set(ref, muted: true);
    }
    await store.forget(_ref('1'));
    await store.retain({const HostId('a')});
    final again = open();
    await again.initialize();
    expect(
      [
        for (final ref in [_ref('1'), _ref('2'), _ref('3', host: 'b')])
          again.isMuted(ref),
      ],
      [false, true, false],
    );
  });

  test('one over the limit is refused and changes nothing', () async {
    backend.values[SessionMuteStore.key] = jsonEncode({
      'version': 1,
      'sessions': [
        for (var i = 0; i < SessionMuteStore.maxMuted; i++)
          _ref('$i').storageKey,
      ],
    });
    final store = open();
    await store.initialize();
    expect(await store.set(_ref('more'), muted: true), isFalse);
    expect(store.isMuted(_ref('more')), isFalse);
    expect(await store.set(_ref('7'), muted: true), isTrue);
    await store.set(_ref('7'), muted: false);
    expect(await store.set(_ref('more'), muted: true), isTrue);
  });

  test('a failed save says so', () async {
    final store = open();
    await store.initialize();
    backend.failWrite = SessionMuteStore.key;
    expect(await store.set(_ref('1'), muted: true), isFalse);
    expect(store.isMuted(_ref('1')), isFalse);
  });

  test('an unreadable record is kept and mutes nothing', () async {
    for (final record in [
      '{',
      '[]',
      jsonEncode({'version': 2, 'sessions': <String>[]}),
      jsonEncode({
        'version': 1,
        'sessions': ['nonsense'],
      }),
    ]) {
      backend.values[SessionMuteStore.key] = record;
      final store = open();
      await store.initialize();
      expect(await store.set(_ref('1'), muted: true), isFalse);
      expect(store.isMuted(_ref('1')), isFalse);
      expect(backend.values[SessionMuteStore.key], record);
    }
  });
}
