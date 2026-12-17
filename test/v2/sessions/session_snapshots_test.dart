import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/session_snapshot_store.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'live_fakes.dart';
import 'outbox_fakes.dart';

final class _Remembering extends LiveDirectory
    implements SessionSnapshotSource {
  SessionLiveView? view;
  @override
  Future<SessionLiveView?> kept({
    required EndpointProfile profile,
    required SessionRef session,
  }) async => view;
}

void main() {
  final at = DateTime.utc(2026, 12, 16);

  group('the store', () {
    late OutboxStore payloads;
    SessionSnapshotStore store({
      int entries = 60,
      int entryChars = 1000,
      int total = 10000,
    }) => SessionSnapshotStore(
      payloads,
      now: () => at,
      maxEntries: entries,
      maxEntryChars: entryChars,
      maxTotalChars: total,
    );
    Future<void> save(SessionSnapshotStore s, String id, [Object? answer]) =>
        s.save(
          profile('a'),
          'session',
          id,
          version: '2.5.1',
          answer: answer ?? {'id': id},
        );
    Future<Object?> load(SessionSnapshotStore s, String id) async =>
        (await s.load(profile('a'), 'session', id))?.answer;
    setUp(() => payloads = OutboxStore());

    test('gives back the answer, its version and its time', () async {
      await save(store(), 'one');
      final kept = await store().load(profile('a'), 'session', 'one');
      expect(kept!.answer, {'id': 'one'});
      expect((kept.version, kept.at), ('2.5.1', at));
      expect(await store().load(profile('a'), 'list', 'one'), isNull);
    });

    test('belongs to one server at one address', () async {
      await save(store(), 'one');
      final saved = profile('a');
      final moved = EndpointProfile(
        id: saved.id,
        label: saved.label,
        endpoint: saved.endpoint.resolve('/other/'),
        bindingRevision: saved.bindingRevision + 1,
      );
      expect(await store().load(moved, 'session', 'one'), isNull);
      expect(await store().load(profile('b'), 'session', 'one'), isNull);
    });

    test('the oldest leave first, and no file is left behind', () async {
      final s = store(entries: 2);
      await save(s, 'one');
      await save(s, 'two');
      await save(s, 'one');
      await save(s, 'three');
      expect(await load(s, 'two'), isNull);
      expect(await load(s, 'one'), isNotNull);
      expect(await load(s, 'three'), isNotNull);
      // The two, and the index.
      expect(payloads.values, hasLength(3));
      final small = store(total: 150);
      await save(small, 'four');
      expect(payloads.values.length, lessThanOrEqualTo(3));
      expect(await load(small, 'four'), isNotNull);
    });

    test('an answer too large leaves none, rather than an older one', () async {
      final s = store();
      await save(s, 'one');
      await save(s, 'one', {'text': 'x' * 2000});
      expect(await load(s, 'one'), isNull);
      expect(payloads.values.keys, ['cw2.snapshots.index']);
    });

    test('a removed server or session takes its own with it', () async {
      final s = store();
      await save(s, 'one');
      await save(s, 'two');
      await s.forget(profile('a'), 'session', 'one');
      expect(await load(s, 'one'), isNull);
      await s.retain({profile('a').id});
      expect(await load(s, 'two'), isNotNull);
      await s.retain({'other'});
      expect(await load(s, 'two'), isNull);
      expect(payloads.values.keys, ['cw2.snapshots.index']);
    });

    test('a storage that fails or is garbled counts as empty', () async {
      payloads.values['cw2.snapshots.index'] = '{"not":"a list"}';
      final s = store();
      await save(s, 'one');
      expect(await load(s, 'one'), isNotNull);
      payloads.values.updateAll((key, value) => '[garbled');
      expect(await load(s, 'one'), isNull);
      payloads.failWrite = true;
      await save(s, 'two');
      expect(await load(s, 'two'), isNull);
    });
  });

  group('the conversation', () {
    late CatalogRig rig;
    late _Remembering directory;
    late SessionLiveController controller;
    late SessionRef ref;

    SessionState state(String text) => liveState(
      ref,
      items: [
        AssistantText(meta: liveMeta(ref, text), text: text, complete: true),
      ],
    );
    String? shown() => controller.state?.timeline
        .whereType<AssistantText>()
        .map((item) => item.text)
        .join(',');

    setUp(() async {
      rig = CatalogRig();
      await rig.save('a');
      await rig.sessions.initialize();
      directory = _Remembering();
      final summary = CatalogSource(profile('a')).row('one');
      ref = summary.info.ref;
      directory.view = SessionLiveView(
        session: ref,
        phase: SessionLivePhase.connecting,
        lastSyncedAt: at,
        stale: true,
        state: state('before'),
      );
      controller = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: directory,
      );
    });
    tearDown(() {
      controller.dispose();
      rig.dispose();
    });

    test('shows as it was until it is read, then only as it is', () async {
      final opening = controller.start();
      await pumpEventQueue();
      expect(shown(), 'before');
      expect(controller.view!.stale, isTrue);
      expect(controller.composer.canSend, isFalse);
      final handle = directory.grant(ref);
      await opening;
      // The lease's first, empty view takes nothing away.
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.hydrating,
          state: liveState(ref),
        ),
      );
      await pumpEventQueue();
      expect(shown(), 'before');
      expect(controller.phase, SessionLivePhase.hydrating);
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 12, 17),
          state: state('now'),
        ),
      );
      await pumpEventQueue();
      expect(shown(), 'now');
      expect(controller.view!.stale, isFalse);
    });

    test('stays while the server cannot be reached', () async {
      final opening = controller.start();
      await pumpEventQueue();
      directory.fail(SessionLiveFailure.connection);
      await opening;
      expect(shown(), 'before');
      expect(controller.failure, SessionLiveFailure.connection);
      expect(controller.canRetry, isTrue);
    });

    test('leaves when the server no longer has it', () async {
      final opening = controller.start();
      await pumpEventQueue();
      final handle = directory.grant(ref);
      await opening;
      handle.emit(
        SessionLiveView(session: ref, phase: SessionLivePhase.evicted),
      );
      await pumpEventQueue();
      expect(controller.state, isNull);
    });
  });

  group('the list', () {
    late CatalogRig rig;
    setUp(() async {
      rig = CatalogRig();
      rig.kept = (source) => {
        null: [source.row('kept')],
        '/work/b': [source.row('b', directory: '/work/b')],
      };
      await rig.save('a');
      await rig.sessions.initialize();
    });
    tearDown(() => rig.dispose());
    List<String> ids() => [
      for (final row in rig.sessions.sessions) row.info.ref.nativeId,
    ];

    test('shows the last rows as previous results, then the read', () async {
      final loading = rig.sessions.selectProfile('profile_a');
      await pumpEventQueue();
      expect(ids(), ['ses_kept']);
      expect(rig.sessions.stale, isTrue);
      final source = rig.sources.single;
      source.respond([source.row('fresh')]);
      await loading;
      expect(ids(), ['ses_fresh']);
      expect(rig.sessions.stale, isFalse);
    });

    test('a read that came first, or a refused credential, wins', () async {
      final loading = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single;
      source.respond([source.row('fresh')]);
      await loading;
      await pumpEventQueue();
      expect(ids(), ['ses_fresh']);

      rig.dispose();
      rig = CatalogRig()
        ..kept = (source) => {
          null: [source.row('kept')],
        };
      await rig.save('a');
      await rig.sessions.initialize();
      final refused = rig.sessions.selectProfile('profile_a');
      await pumpEventQueue();
      rig.sources.single.tasks.single.completion.completeError(
        const SessionCatalogException(
          SessionCatalogFailure.authenticationRequired,
        ),
      );
      await refused;
      expect(ids(), isEmpty);
    });

    test('another open project has its rows before its read', () async {
      final loading = rig.sessions.selectProfile('profile_a');
      final source = rig.sources.single..autoContexts = false;
      rig.sessions.setOpenDirectories(['/work/b']);
      await pumpEventQueue();
      expect(
        rig.sessions.contextRows('/work/b')!.single.info.ref.nativeId,
        'ses_b',
      );
      expect(rig.sessions.contextComplete('/work/b'), isFalse);
      // It decides nothing until it is read.
      expect(rig.sessions.contextRead('/work/b'), isFalse);
      source.tasks.first.completion.complete(Page(items: const []));
      await loading;
    });
  });
}
