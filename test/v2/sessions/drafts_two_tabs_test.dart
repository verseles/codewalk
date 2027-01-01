import 'dart:async';

import 'package:codewalk/features/sessions/composer_attachments_controller.dart';
import 'package:codewalk/features/sessions/workspace_draft_controller.dart';
import 'package:codewalk/platform/sessions/attachment_staging_store.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/leaving_lock.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/origin_lock.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';

final class _Pins extends Fake implements AttachmentBlobRepository {
  Set<String> held = {};

  @override
  Future<int?> byteSizeOf(String sha256) async => 1;

  @override
  Future<void> pin(String ownerId, Iterable<String> digests) async =>
      held = {...digests};

  @override
  Future<void> unpin(String ownerId) async => held = {};
}

/// Each store or controller built here is one browser tab: they share only
/// what is stored (#788).
void main() {
  const directory = '/work/project-a';
  const session = SessionRef(HostId('a'), HarnessInstanceId('a'), 's1');
  const key = WorkspaceDraftKey(
    profileId: 'a',
    harnessId: 'a',
    canonicalDirectory: directory,
  );
  late FakeMetadataBackend backend;
  setUp(() => backend = FakeMetadataBackend());

  WorkspaceDraftStore newChat([OriginLock lock = runExclusive]) {
    final metadata = V2MetadataStore(backend: backend);
    return WorkspaceDraftStore(
      payloads: PreferencesPayloadStore(metadata),
      index: metadata,
      delay: const Duration(days: 1),
      lock: lock,
    );
  }

  SessionDraftStore conversation([OriginLock lock = runExclusive]) {
    final metadata = V2MetadataStore(backend: backend);
    return SessionDraftStore(
      payloads: PreferencesPayloadStore(metadata),
      index: metadata,
      delay: const Duration(days: 1),
      lock: lock,
    );
  }

  Future<String?> reloaded() async => (await newChat().read(key))?.text;

  group('a New conversation on screen in two tabs', () {
    Future<WorkspaceDraftController> tab() async {
      final rig = CatalogRig(
        actions: FakeActionSource(
          endpointSupport: const SessionActionSupport(SessionActionReason.none),
        ),
        withFeed: false,
      );
      await rig.save('srv1');
      await rig.sessions.initialize();
      final select = rig.sessions.selectProfile('profile_srv1');
      final source = rig.sources.single;
      source.respond([source.row('s1', directory: directory)]);
      await select;
      final controller = WorkspaceDraftController(
        catalog: rig.sessions,
        store: newChat(),
      );
      addTearDown(() {
        controller.dispose();
        rig.dispose();
      });
      await controller.openDraft(directory: directory);
      return controller;
    }

    for (final cleared in [false, true]) {
      test('keeps what the other wrote, cleared: $cleared', () async {
        final (a, b) = (await tab(), await tab());
        a.draft.text = 'a long prompt';
        await a.flush();
        b.draft.text = 'b';
        await b.flush();
        // Left and opened again, the first tab still has its own text.
        a.exitDraft();
        await a.openDraft(directory: directory);
        expect(a.draft.text, 'a long prompt');
        if (!cleared) {
          expect((await tab()).draft.text, 'b');
          return;
        }
        b.draft.text = '';
        await b.flush();
        expect((await tab()).draft.text, 'a long prompt');
      });
    }

    test('says that the other sent the same text in doubt', () async {
      final b = await tab();
      b.draft.text = 'P';
      await b.flush();
      final (a, shared) = (newChat(), b.currentKey!);
      await a.read(shared);
      await a.setAttemptFence(shared, commandId: 'c', text: 'P');
      await a.updateStatus(shared, WorkspaceDraftStatus.uncertain);
      expect(await b.sendFirstPrompt(onBound: (_, _, _) {}), isFalse);
      expect(b.notice, WorkspaceDraftNotice.uncertain);
      expect(b.draft.text, 'P');
    });
  });

  test('a New conversation sent in one tab keeps the other text', () async {
    final (a, b) = (newChat(), newChat());
    await a.read(key);
    await b.read(key);
    a.save(key, 'a long prompt');
    await a.flush();
    b.save(key, 'b');
    expect(await b.setAttemptFence(key, commandId: 'c', text: 'b'), isTrue);
    await b.finishAttempt(key, 'c', 'b');
    expect(await reloaded(), 'a long prompt');
  });

  test('after a send the next text goes beside the other tab\'s', () async {
    final (a, b) = (newChat(), newChat());
    await a.read(key);
    await b.read(key);
    a.save(key, 'a long prompt');
    await a.flush();
    await b.setAttemptFence(key, commandId: 'c', text: 'b');
    await b.finishAttempt(key, 'c', 'b');
    // Read again without being shown: still not this tab's.
    expect(await b.read(key, shown: false), isNull);
    b.save(key, 'next');
    await b.flush();
    expect(await reloaded(), 'next');
    await b.clear(key);
    expect(await reloaded(), 'a long prompt');
    // Sent where it was written, it is gone for good.
    await a.setAttemptFence(key, commandId: 'd', text: 'a long prompt');
    await a.finishAttempt(key, 'd', 'a long prompt');
    expect(await reloaded(), isNull);
    expect(backend.values[WorkspaceDraftStore.keyFor(key)], isNull);
  });

  test(
    'a text being sent in one tab is not sent or edited by another',
    () async {
      final (a, b) = (newChat(), newChat());
      a.save(key, 'same');
      await a.flush();
      expect((await b.read(key))?.text, 'same');
      expect(
        await a.setAttemptFence(key, commandId: 'c', text: 'same'),
        isTrue,
      );
      expect(
        await b.setAttemptFence(key, commandId: 'd', text: 'same'),
        isFalse,
      );
      b.save(key, 'same, and more');
      await b.flush();
      expect((await a.read(key))?.status, WorkspaceDraftStatus.creating);
      await a.finishAttempt(key, 'c', 'same');
      final left = await newChat().read(key);
      expect(left?.text, 'same, and more');
      expect(left?.status, WorkspaceDraftStatus.ready);
    },
  );

  test(
    'a send whose attempt another tab discarded still takes its text',
    () async {
      final (a, b) = (newChat(), newChat());
      await a.setAttemptFence(key, commandId: 'c', text: 'sent');
      expect((await b.read(key))?.status, WorkspaceDraftStatus.uncertain);
      expect(await b.updateStatus(key, WorkspaceDraftStatus.ready), isTrue);
      expect(
        await a.updateStatus(key, WorkspaceDraftStatus.uncertain),
        isFalse,
      );
      await a.finishAttempt(key, 'c', 'sent');
      expect(await reloaded(), isNull);
    },
  );

  /// Tab a sends P in doubt while tab b, which had the same text, keeps its
  /// own ready one ahead of it.
  Future<(WorkspaceDraftStore, WorkspaceDraftStore)> sameText() async {
    final (a, b) = (newChat(), newChat());
    await a.read(key);
    await b.read(key);
    await a.setAttemptFence(key, commandId: 'c', text: 'P');
    b.save(key, 'P');
    await b.flush();
    return (a, b);
  }

  Future<List<WorkspaceDraftEntry>> stored() async =>
      WorkspaceDraftStore.decode(
        backend.values[WorkspaceDraftStore.keyFor(key)] as String?,
        key,
      ) ??
      const [];

  test('a send finds its own draft among equal texts', () async {
    final (a, _) = await sameText();
    const made = SessionRef(HostId('a'), HarnessInstanceId('a'), 'new');
    expect(
      await a.updateStatus(
        key,
        WorkspaceDraftStatus.confirming,
        createdSession: made,
      ),
      isTrue,
    );
    expect((await a.read(key))?.status, WorkspaceDraftStatus.confirming);
    await a.finishAttempt(key, 'c', 'P');
    expect((await stored()).single.status, WorkspaceDraftStatus.ready);
  });

  test('Reset reaches the draft in doubt among equal texts', () async {
    final (a, _) = await sameText();
    await a.updateStatus(key, WorkspaceDraftStatus.uncertain);
    // The other tab writes last, so its own comes first.
    final drafts = await stored();
    backend.values[WorkspaceDraftStore.keyFor(key)] =
        WorkspaceDraftStore.encode([...drafts.reversed]);
    expect(await a.updateStatus(key, WorkspaceDraftStatus.ready), isTrue);
    expect(
      [for (final draft in await stored()) draft.status],
      [WorkspaceDraftStatus.ready, WorkspaceDraftStatus.ready],
    );
  });

  test('a text sent in doubt and edited since is not sent again', () async {
    final (a, b) = (newChat(), newChat());
    a.save(key, 'P');
    await a.flush();
    await b.read(key);
    await a.setAttemptFence(key, commandId: 'c', text: 'P');
    await a.updateStatus(key, WorkspaceDraftStatus.uncertain);
    a.save(key, 'P2');
    await a.flush();
    for (final text in ['P', 'P2']) {
      expect(await b.setAttemptFence(key, commandId: 'd', text: text), isFalse);
    }
    await a.updateStatus(key, WorkspaceDraftStatus.ready);
    expect((await stored()).map((draft) => draft.sentText), [null]);
    expect(await b.setAttemptFence(key, commandId: 'd', text: 'P'), isTrue);
  });

  test('a refused send does not hold the same text of another tab', () async {
    final (a, b) = (newChat(), newChat());
    a.save(key, 'P');
    await a.flush();
    await b.read(key);
    await a.setAttemptFence(key, commandId: 'c', text: 'P');
    await a.updateStatus(key, WorkspaceDraftStatus.failed);
    expect(await a.setAttemptFence(key, commandId: 'e', text: 'P'), isFalse);
    expect(await b.setAttemptFence(key, commandId: 'd', text: 'P'), isTrue);
  });

  test('leaving writes without the lock, in microtasks', () async {
    // As in a page that closes: the lock is never granted.
    Future<T> never<T>(String _, Future<T> Function() _) =>
        Completer<T>().future;
    final (a, b) = (newChat(never), conversation(never));
    for (final text in ['waits for the lock', 'typed last']) {
      a.save(key, text);
      b.save(session, text);
      final leaving = text == 'typed last';
      unawaited(a.flush(leaving: leaving));
      unawaited(b.flush(leaving: leaving));
      // Every microtask runs before the next event.
      await Future<void>.delayed(Duration.zero);
      expect(await reloaded(), leaving ? text : null);
      expect(await conversation().read(session), leaving ? text : null);
    }
    expect(backend.values, contains(WorkspaceDraftStore.indexKey));
    expect(backend.values, contains(SessionDraftStore.indexKey));
  });

  test('leaving frees only what still waits for the lock', () async {
    Future<T> refused<T>(String _, Future<T> Function() _) async =>
        throw StateError('no lock');
    var runs = 0;
    Future<void> change() async => runs++;
    await expectLater(LeavingLock(refused).run('a', change), throwsStateError);
    final granted = Completer<void>();
    Future<T> late<T>(String _, Future<T> Function() operation) async {
      await granted.future;
      return operation();
    }

    final lock = LeavingLock(late);
    final waiting = lock.run('a', change);
    await lock.leaving(() async {});
    await waiting;
    expect(runs, 1);
    granted.complete();
    await pumpEventQueue();
    expect(runs, 1);
  });

  test('a tab writes beside a draft it never showed', () async {
    final a = newChat();
    a.save(key, 'a long prompt');
    await a.flush();
    final b = newChat();
    b.save(key, 'b');
    // Typed before it could show: still not this tab's.
    expect((await b.read(key))?.text, 'b');
    await b.flush();
    expect((await stored()).map((draft) => draft.text), ['b', 'a long prompt']);
    final c = newChat();
    expect(await c.setWorktree(key, const DraftWorktree(branch: 'x')), isTrue);
    expect(await c.updateStatus(key, WorkspaceDraftStatus.ready), isTrue);
    expect(await stored(), hasLength(3));

    final (d, e) = (conversation(), conversation());
    d.save(session, 'a long prompt');
    await d.flush();
    final reading = e.read(session);
    e.save(session, 'b');
    await Future.wait([e.flush(), reading]);
    e.save(session, '');
    await e.flush();
    expect(await conversation().read(session), 'a long prompt');
  });

  test('an evicted draft that cannot be read stays', () async {
    final store = conversation();
    SessionRef at(int i) =>
        SessionRef(const HostId('a'), const HarnessInstanceId('a'), 'e$i');
    for (var i = 0; i < SessionDraftStore.maxDrafts; i++) {
      store.save(at(i), 'draft');
      await store.flush();
    }
    final first = SessionDraftStore.keyFor(at(0));
    backend.values[first] = 'of a newer version';
    store.save(at(SessionDraftStore.maxDrafts), 'draft');
    await store.flush();
    expect(backend.values[first], 'of a newer version');
  });

  test('a conversation open in two tabs keeps both texts', () async {
    final (a, b) = (conversation(), conversation());
    await a.read(session);
    await b.read(session);
    a.save(session, 'a long prompt');
    await a.flush();
    b.save(session, 'b');
    await b.flush();
    expect(await a.read(session), 'a long prompt');
    expect(await conversation().read(session), 'b');
    b.save(session, '');
    await b.flush();
    expect(await conversation().read(session), 'a long prompt');
  });

  test(
    'a shared text cleared in one tab is gone, not its later edit',
    () async {
      final (a, b) = (conversation(), conversation());
      a.save(session, 'shared');
      await a.flush();
      await b.read(session);
      a.save(session, '');
      await a.flush();
      expect(await conversation().read(session), isNull);
      b.save(session, 'shared, and more');
      await b.flush();
      a.save(session, '');
      a.forget(session, 'shared');
      await a.flush();
      expect(await conversation().read(session), 'shared, and more');
    },
  );

  test('attachments of one tab outlive those sent in the other', () async {
    final blobs = MemoryAttachmentBlobStore();
    final staging = [
      for (var i = 0; i < 3; i++)
        AttachmentStagingStore(
          payloads: PreferencesPayloadStore(V2MetadataStore(backend: backend)),
          blobs: blobs,
        ),
    ];
    final tabs = [
      for (final store in staging) ComposerAttachmentsController(store: store),
    ];
    for (final tab in tabs) {
      addTearDown(tab.dispose);
    }
    final [a, b, later] = tabs;
    await a.bindScope('ws:x');
    await b.bindScope('ws:x');
    await a.addLocation(GeoPoint(latitude: 1, longitude: 2, label: 'A'));
    await b.addLocation(GeoPoint(latitude: 3, longitude: 4, label: 'B'));
    await b.clearSent(b.items);
    await later.bindScope('ws:x');
    expect([for (final item in later.items) item.name], ['A']);
  });

  test('the bytes a draft of another tab uses stay held', () async {
    final blobs = _Pins();
    AttachmentStagingStore tab() => AttachmentStagingStore(
      payloads: PreferencesPayloadStore(V2MetadataStore(backend: backend)),
      blobs: blobs,
    );
    StagedAttachment file(String id, String digit) => StagedAttachment(
      id: id,
      kind: AttachmentKind.file,
      mimeType: 'text/plain',
      byteSize: 1,
      sha256: digit * 64,
    );
    final (a, b) = (tab(), tab());
    await a.save('x', [file('1', 'a')], known: {});
    await b.save('x', [file('2', 'b')], known: {});
    expect(blobs.held, {'a' * 64, 'b' * 64});
    await b.save('x', const [], known: {'2'});
    expect(blobs.held, {'a' * 64});
    final list = AttachmentStagingStore.keyFor('x');
    for (final unread in ['{"schema":2}', 'not json']) {
      backend.values[list] = unread;
      expect(await b.load('x'), isEmpty);
      expect(await b.save('x', [file('3', 'c')], known: {}), isFalse);
      expect(await b.save('x', const [], known: {}), isFalse);
      expect(backend.values[list], unread);
      expect(blobs.held, {'a' * 64});
    }
    backend.values.remove(list);
    expect(await a.load('x'), isEmpty);
    expect(blobs.held, isEmpty);
  });
}
