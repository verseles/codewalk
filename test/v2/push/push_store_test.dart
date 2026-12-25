import 'package:codewalk/platform/push/push_ledger.dart';
import 'package:codewalk/platform/push/push_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'push_fakes.dart';

const _a = HostId('a');
const _b = HostId('b');

void main() {
  group('the ledger', () {
    late DateTime now;
    late MemoryBackend backend;
    PushLedger open() => PushLedger(
      store: V2MetadataStore(backend: backend),
      now: () => now,
    );
    AttentionPushNotice notice(int second, {String id = 'per_1'}) =>
        AttentionPushNotice(
          time: DateTime.utc(2026, 1, 10, 0, 0, second),
          id: id,
          kind: AttentionPushKind.approval,
          session: const SessionRef(_a, HarnessInstanceId('a'), 'ses_a'),
          asker: const SessionRef(_a, HarnessInstanceId('a'), 'ses_a'),
        );
    AttentionPushClear clear(int second, [String id = 'per_1']) =>
        AttentionPushClear(
          time: DateTime.utc(2026, 1, 10, 0, 0, second),
          ids: [id],
        );

    setUp(() {
      now = DateTime.utc(2026, 1, 10, 1);
      backend = MemoryBackend();
    });

    test('shows each once, and only newer ones in its place', () async {
      expect(await open().show(_a, notice(5), 'n'), isTrue);
      expect(await open().show(_a, notice(5), 'n'), isFalse);
      expect(await open().show(_a, notice(4), 'n'), isFalse);
      expect(await open().show(_a, notice(6), 'n'), isTrue);
      // The same name on another server is another notice.
      expect(await open().show(_b, notice(5), 'm'), isTrue);
      expect(await open().shown(), {'n', 'm'});
      expect(await open().shown(_b), {'m'});
    });

    test('takes back what is not newer, also before it arrives', () async {
      final ledger = open();
      await ledger.show(_a, notice(5), 'n');
      expect(await ledger.clear(_a, clear(4)), isEmpty);
      expect(await ledger.shown(), {'n'});
      expect(await ledger.clear(_b, clear(9)), isEmpty);
      expect(await ledger.clear(_a, clear(5)), ['n']);
      expect(await ledger.clear(_a, clear(5)), isEmpty);
      expect(await ledger.shown(), isEmpty);
      expect(await ledger.show(_a, notice(5), 'n'), isFalse);
      expect(await ledger.show(_a, notice(6), 'n'), isTrue);
      await ledger.clear(_a, clear(7, 'late'));
      // An older one that comes later takes nothing back.
      await ledger.clear(_a, clear(3, 'late'));
      expect(await ledger.show(_a, notice(7, id: 'late'), 'l'), isFalse);
      await ledger.dismiss({'n'});
      expect(await ledger.shown(), isEmpty);
    });

    test('forgets the old and keeps a bounded number', () async {
      final ledger = open();
      now = DateTime.utc(2026, 1, 12, 1);
      expect(await ledger.show(_a, notice(5), 'n'), isFalse);
      now = DateTime.utc(2026, 1, 10, 1);
      for (var i = 0; i < PushLedger.max + 5; i++) {
        await ledger.show(_a, notice(5, id: 'p$i'), 'n$i');
      }
      final shown = await ledger.shown();
      expect(shown, hasLength(PushLedger.max));
      expect(shown, isNot(contains('n0')));
    });
  });

  test('a registration is kept whole and never told', () async {
    final secrets = FakePushSecrets();
    final store = PushStore(secrets);
    final until = DateTime.utc(2026, 2);
    await store.write(
      const PushRegistration(
        profileId: 'p/1',
        origin: 'https://a',
        private: 'PRIVATE',
        public: 'PUBLIC',
      ),
    );
    await store.update(
      'p/1',
      (saved) => saved.copyWith(
        secret: 'SECRET',
        endpoint: 'https://relay/x',
        expiresAt: until,
      ),
    );
    final read = (await PushStore(secrets).read('p/1'))!;
    expect(read.private, 'PRIVATE');
    expect(read.secret, 'SECRET');
    expect(read.liveAt(DateTime.utc(2026)), isTrue);
    expect(read.liveAt(until), isFalse);
    expect('$read', isNot(anyOf(contains('PRIVATE'), contains('relay'))));
    expect(await store.profiles(), {'p/1'});
    expect(await store.device(() => 'one'), 'one');
    expect(await PushStore(secrets).device(() => 'two'), 'one');
    await store.remove('p/1');
    expect(await store.read('p/1'), isNull);
    expect(await store.profiles(), isEmpty);
    expect(await store.update('p/1', (saved) => saved), isNull);
  });
}
