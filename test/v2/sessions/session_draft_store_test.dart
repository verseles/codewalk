import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_io.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

SessionRef _ref(String id, {String host = 'a'}) =>
    SessionRef(HostId(host), HarnessInstanceId(host), id);

/// A device: the same backend read by every store built on it, as a relaunch
/// reads what the killed process wrote.
final class _Device {
  final backend = FakeMetadataBackend();
  late final metadata = V2MetadataStore(backend: backend);

  SessionDraftStore store() => SessionDraftStore(
    payloads: PreferencesPayloadStore(metadata),
    index: metadata,
    delay: const Duration(milliseconds: 10),
  );

  Object? raw(SessionRef ref) => backend.values[SessionDraftStore.keyFor(ref)];

  List<String> index() =>
      SessionDraftStore.decodeIndex(
        backend.values[SessionDraftStore.indexKey],
      ) ??
      const [];

  int writesOf(SessionRef ref) => backend.writes
      .where((key) => key == SessionDraftStore.keyFor(ref))
      .length;
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 40));

const SessionDraft _notYours = (text: 'not yours', dictated: false);

void main() {
  test('a draft survives a new store on the same device', () async {
    final device = _Device();
    final ref = _ref('s1');
    final first = device.store();
    expect(await first.read(ref), isNull);
    first.save(ref, 'half a prompt');
    await _settle();

    // The process is gone: a new store reads what was written.
    expect(await device.store().read(ref), 'half a prompt');
    expect(device.index(), [ref.storageKey]);
  });

  test('a draft survives a relaunch on the native file store', () async {
    final directory = await Directory.systemTemp.createTemp('cw2_drafts_');
    addTearDown(() => directory.delete(recursive: true));
    final device = _Device();
    SessionDraftStore store() => SessionDraftStore(
      payloads: FilePayloadStore(
        beforeMutation: () async {},
        backend: NativePayloadFileBackend(directory: () async => directory),
      ),
      index: device.metadata,
      delay: const Duration(milliseconds: 10),
    );
    final ref = _ref('s1');
    final first = store();
    expect(await first.read(ref), isNull);
    // Real file I/O has no bounded duration, so the test waits for the write
    // itself rather than a fixed delay (which could see the temporary file).
    first.save(ref, '旧🙂 half a prompt');
    await first.flush();
    expect(await directory.list().length, 1);

    expect(await store().read(ref), '旧🙂 half a prompt');
    first.save(ref, '');
    for (var i = 0; i < 500 && !await directory.list().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await directory.list().length, 0);
    expect(await store().read(ref), isNull);

    // A file the payload store discards as corrupt is gone: nothing is left
    // to keep, so the session's drafts are saved again.
    final file = File(
      '${directory.path}/'
      '${sha256.convert(utf8.encode(SessionDraftStore.keyFor(ref)))}.json',
    );
    await file.writeAsBytes([0xff, 0xfe, 0xfd]);
    final next = store();
    expect(await next.read(ref), isNull);
    next.save(ref, 'after the corrupt one');
    await next.flush();
    expect(await store().read(ref), 'after the corrupt one');
  });

  test('drafts of two servers with the same session id stay apart', () async {
    final device = _Device();
    final a = _ref('s1');
    final b = _ref('s1', host: 'b');
    final store = device.store();
    await store.read(a);
    await store.read(b);
    store.save(a, 'for a');
    store.save(b, 'for b');
    await _settle();

    final relaunched = device.store();
    expect(await relaunched.read(a), 'for a');
    expect(await relaunched.read(b), 'for b');
  });

  test('typing is written once per delay, not per key', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = device.store();
    await store.read(ref);
    for (final text in ['h', 'he', 'hel', 'hell', 'hello']) {
      store.save(ref, text);
    }
    await _settle();
    expect(device.writesOf(ref), 1);
    expect(await device.store().read(ref), 'hello');
  });

  test('flush writes what is pending at once', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = SessionDraftStore(
      payloads: PreferencesPayloadStore(device.metadata),
      index: device.metadata,
      delay: const Duration(hours: 1),
    );
    await store.read(ref);
    store.save(ref, 'before the app leaves');
    await store.flush();
    expect(await device.store().read(ref), 'before the app leaves');
  });

  test('a flush waits for a write an earlier flush started', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = SessionDraftStore(
      payloads: PreferencesPayloadStore(device.metadata),
      index: device.metadata,
      delay: const Duration(hours: 1),
    );
    await store.read(ref);
    device.backend
      ..blockedKey = SessionDraftStore.keyFor(ref)
      ..entered = Completer<void>()
      ..release = Completer<void>();
    store.save(ref, 'taken back');
    final first = store.flush();
    await device.backend.entered!.future;
    // Nothing pending now, but the write is not done: the second waits.
    var second = false;
    unawaited(store.flush().then((_) => second = true));
    await _settle();
    expect(second, isFalse);
    device.backend.release!.complete();
    await first;
    await _settle();
    expect(second, isTrue);
    expect(await device.store().read(ref), 'taken back');
  });

  test('an empty text removes the draft without waiting', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = device.store();
    await store.read(ref);
    store.save(ref, 'sent soon');
    await _settle();
    store.save(ref, '');
    await store.flush();
    await Future<void>.delayed(Duration.zero);
    expect(device.raw(ref), isNull);
    expect(device.index(), isEmpty);
    expect(await device.store().read(ref), isNull);
  });

  test('forget removes a draft only while it holds the sent text', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = device.store();
    await store.read(ref);
    store.save(ref, 'sent');
    await _settle();
    store.forget(ref, 'something else');
    await _settle();
    expect(await device.store().read(ref), 'sent');

    store.forget(ref, 'sent');
    await _settle();
    expect(await device.store().read(ref), isNull);
  });

  test('a draft that could not be read is never written over', () async {
    final device = _Device();
    final ref = _ref('s1');
    final key = SessionDraftStore.keyFor(ref);
    device.backend.values[key] = '{not json';
    final store = device.store();
    expect(await store.read(ref), isNull);
    store.save(ref, 'new text');
    store.save(ref, '');
    await _settle();
    expect(device.backend.values[key], '{not json');
  });

  test(
    'a read that failed once does not stop saving after one succeeds',
    () async {
      final device = _Device();
      final ref = _ref('s1');
      final store = device.store();
      device.backend.failRead = true;
      expect(await store.read(ref), isNull);
      store.save(ref, 'not yet');
      await _settle();
      expect(device.raw(ref), isNull);

      device.backend.failRead = false;
      expect(await store.read(ref), isNull);
      store.save(ref, 'saved now');
      await _settle();
      expect(await device.store().read(ref), 'saved now');
    },
  );

  test(
    'text typed after a failed read is saved once the read passes',
    () async {
      final device = _Device();
      final ref = _ref('s1');
      final store = SessionDraftStore(
        payloads: PreferencesPayloadStore(device.metadata),
        index: device.metadata,
        delay: const Duration(hours: 1),
      );
      device.backend.failRead = true;
      expect(await store.read(ref), isNull);
      store.save(ref, 'typed meanwhile');
      await store.flush();
      expect(device.raw(ref), isNull);

      // Nothing reads the session again and nothing more is typed: the next
      // flush, as when the app leaves the foreground, reads it and writes.
      device.backend.failRead = false;
      await store.flush();
      await _settle();
      expect(await device.store().read(ref), 'typed meanwhile');
    },
  );

  test('a dictated draft stays one, with its text as typed (#659)', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = device.store();
    store.save(ref, 'spoken', dictated: true);
    await store.flush();
    expect(await device.store().readDraft(ref), (
      text: 'spoken',
      dictated: true,
    ));

    // The same text, no longer a dictated one, is written too.
    store.save(ref, 'spoken');
    await store.flush();
    expect(device.raw(ref), isNot(contains('dictated')));
    expect(await device.store().readDraft(ref), (
      text: 'spoken',
      dictated: false,
    ));

    store.save(ref, 'spoken', dictated: true);
    await store.flush();
    store.forget(ref, 'spoken');
    await _settle();
    expect(device.raw(ref), isNull);
  });

  test('a draft of another session under the key is not shown', () async {
    final device = _Device();
    final ref = _ref('s1');
    device.backend.values[SessionDraftStore.keyFor(ref)] =
        SessionDraftStore.encode(_ref('s2'), const [_notYours]);
    expect(await device.store().read(ref), isNull);
  });

  test('an oversized draft is not written and the last one stays', () async {
    final device = _Device();
    final ref = _ref('s1');
    final store = device.store();
    await store.read(ref);
    store.save(ref, 'short');
    await _settle();
    store.save(ref, 'x' * (SessionDraftStore.maxDraftBytes + 1));
    await _settle();
    expect(await device.store().read(ref), 'short');
  });

  test('the draft written longest ago is evicted past the bound', () async {
    final device = _Device();
    final store = device.store();
    final refs = [
      for (var i = 0; i <= SessionDraftStore.maxDrafts; i++) _ref('s$i'),
    ];
    for (final ref in refs) {
      await store.read(ref);
      store.save(ref, 'draft ${ref.nativeId}');
      await _settle();
    }
    expect(device.index(), [for (final ref in refs.skip(1)) ref.storageKey]);
    expect(device.raw(refs.first), isNull);
    expect(await device.store().read(refs.last), 'draft s32');
  });

  test('a draft written while it is evicted keeps its text', () async {
    final device = _Device();
    final store = device.store();
    final refs = [
      for (var i = 0; i < SessionDraftStore.maxDrafts; i++) _ref('s$i'),
    ];
    for (final ref in refs) {
      await store.read(ref);
      store.save(ref, 'draft ${ref.nativeId}');
      await _settle();
    }
    // The oldest draft is being written when a new session's draft evicts
    // it from the index.
    final oldest = refs.first;
    final newest = _ref('new');
    await store.read(newest);
    device.backend
      ..blockedKey = SessionDraftStore.keyFor(oldest)
      ..entered = Completer<void>()
      ..release = Completer<void>();
    store
      ..save(oldest, 'edited')
      ..save(newest, 'new draft');
    await device.backend.entered!.future;
    await _settle();
    device.backend.release!.complete();
    await _settle();

    final relaunched = device.store();
    expect(await relaunched.read(oldest), 'edited');
    expect(await relaunched.read(newest), 'new draft');
    expect(device.index(), contains(oldest.storageKey));
    expect(device.index(), hasLength(SessionDraftStore.maxDrafts));
    // The next oldest made room instead.
    expect(device.raw(refs[1]), isNull);
  });

  test(
    'forget tells the session\'s owner only when it removed the text',
    () async {
      final device = _Device();
      final ref = _ref('s1');
      final store = device.store();
      final told = <String>[];
      void owner(String text) => told.add(text);
      store.attach(ref, owner);
      await store.read(ref);
      store.save(ref, 'sent');
      await _settle();
      store.forget(ref, 'other');
      await _settle();
      expect(told, isEmpty);
      store.forget(ref, 'sent');
      await _settle();
      expect(told, ['sent']);

      store
        ..detach(ref, owner)
        ..save(ref, 'again');
      await _settle();
      store.forget(ref, 'again');
      await _settle();
      expect(told, ['sent']);
    },
  );

  test('an unreadable index is neither pruned nor rewritten', () async {
    final device = _Device();
    device.backend.values[SessionDraftStore.indexKey] = 'garbage';
    final ref = _ref('s1');
    final store = device.store();
    await store.read(ref);
    store.save(ref, 'still saved');
    await _settle();
    expect(device.backend.values[SessionDraftStore.indexKey], 'garbage');
    expect(await device.store().read(ref), 'still saved');
  });

  group('which sessions have a draft (#684)', () {
    test('is told once, not per key, and once more when it goes', () async {
      final device = _Device();
      final ref = _ref('s1');
      final store = device.store();
      var told = 0;
      store.addListener(() => told++);
      await store.read(ref);
      expect((store.hasDraft(ref), told), (false, 0));
      store.save(ref, 'half');
      expect(told, 0, reason: 'never while the text field reports a change');
      await _settle();
      expect((store.hasDraft(ref), told), (true, 1));
      store.save(ref, 'half a prompt');
      await _settle();
      expect(told, 1);
      store.save(ref, '');
      expect(told, 1);
      await _settle();
      expect((store.hasDraft(ref), told), (false, 2));
    });

    test('is known after a relaunch, by server', () async {
      final device = _Device();
      final store = device.store();
      await store.read(_ref('s1'));
      store.save(_ref('s1'), 'for a');
      await _settle();
      store.dispose();

      final next = device.store();
      expect(next.hasDraft(_ref('s1')), isFalse, reason: 'not read yet');
      await next.initialize();
      expect(next.hasDraft(_ref('s1')), isTrue);
      expect(next.hasDraft(_ref('s1', host: 'b')), isFalse);
      // Sent after its screen closed.
      await next.read(_ref('s1'));
      next.forget(_ref('s1'), 'for a');
      await _settle();
      expect(next.hasDraft(_ref('s1')), isFalse);
    });

    test(
      'an unreadable index names none; what is saved still counts',
      () async {
        final device = _Device();
        device.backend.values[SessionDraftStore.indexKey] = 'garbage';
        final store = device.store();
        await store.initialize();
        final ref = _ref('s1');
        expect(store.hasDraft(ref), isFalse);
        await store.read(ref);
        store.save(ref, 'saved');
        await _settle();
        expect(store.hasDraft(ref), isTrue);
      },
    );

    test('blank text is not a draft and removes the last one', () async {
      final device = _Device();
      final ref = _ref('s1');
      final store = device.store();
      await store.read(ref);
      store.save(ref, ' \n');
      await _settle();
      expect(store.hasDraft(ref), isFalse);
      expect(device.raw(ref), isNull);
      store.save(ref, 'text');
      await _settle();
      store.save(ref, '  ');
      await _settle();
      expect(store.hasDraft(ref), isFalse);
      expect(device.raw(ref), isNull);
    });

    test(
      'a dictated one counts and an oversized text keeps the last',
      () async {
        final device = _Device();
        final ref = _ref('s1');
        final store = device.store();
        await store.read(ref);
        store.save(ref, 'spoken', dictated: true);
        await _settle();
        expect(store.hasDraft(ref), isTrue);
        store.save(ref, 'x' * (SessionDraftStore.maxDraftBytes + 1));
        await _settle();
        expect(store.hasDraft(ref), isTrue);
      },
    );

    test('one evicted no longer counts', () async {
      final device = _Device();
      final store = device.store();
      for (var i = 0; i <= SessionDraftStore.maxDrafts; i++) {
        await store.read(_ref('s$i'));
        store.save(_ref('s$i'), 'draft $i');
        await _settle();
      }
      expect(store.hasDraft(_ref('s0')), isFalse);
      expect(store.hasDraft(_ref('s1')), isTrue);
    });

    test('one the index names but nothing holds is forgotten', () async {
      final device = _Device();
      final (gone, kept) = (_ref('gone'), _ref('kept'));
      final first = device.store();
      await first.read(kept);
      first.save(kept, 'still here');
      await _settle();
      device.backend.values[SessionDraftStore.indexKey] = jsonEncode({
        'version': SessionDraftStore.version,
        'sessions': [gone.storageKey, kept.storageKey],
      });
      final store = device.store();
      await store.initialize();
      expect(store.hasDraft(gone), isFalse);
      expect(store.hasDraft(kept), isTrue);
      expect(device.index(), [kept.storageKey]);
    });

    test('one that exists and cannot be read stays marked', () async {
      final device = _Device();
      final ref = _ref('s1');
      final first = device.store();
      await first.read(ref);
      first.save(ref, 'kept');
      await _settle();
      final store = device.store();
      await store.initialize();
      device.backend.failRead = true;
      expect(await store.read(ref), isNull);
      expect(store.hasDraft(ref), isTrue);
      device.backend.failRead = false;
      expect(await store.read(ref), 'kept');
      expect(store.hasDraft(ref), isTrue);
    });
  });

  test('recovered drafts of the importer are left untouched', () async {
    final device = _Device();
    const recovered = 'cw2.recoveredDrafts.drafts-1';
    final value = jsonEncode({'text': 'imported'});
    device.backend.values[recovered] = value;
    final store = device.store();
    for (var i = 0; i <= SessionDraftStore.maxDrafts; i++) {
      final ref = _ref('s$i');
      await store.read(ref);
      store.save(ref, 'draft $i');
      await _settle();
      store.save(ref, '');
    }
    await _settle();
    expect(device.backend.values[recovered], value);
    expect(device.backend.writes, isNot(contains(recovered)));
    expect(device.backend.removals, isNot(contains(recovered)));
  });
}
