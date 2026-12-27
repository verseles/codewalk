import 'package:codewalk/platform/agent/agent_rules_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

// #744: what the app remembers of the rules, by server.
void main() {
  late FakeMetadataBackend backend;
  late AgentRulesStore store;
  EndpointProfile server(String id, {int binding = 0}) => EndpointProfile(
    id: 'profile_$id',
    label: id,
    endpoint: Uri.parse('http://127.0.0.1:4096/'),
    bindingRevision: binding,
  );

  setUp(() {
    backend = FakeMetadataBackend();
    store = AgentRulesStore(V2MetadataStore(backend: backend));
  });

  test('keeps every field, and forgets removed servers', () async {
    await store.change(server('b'), (e) => e.copyWith(asked: 1));
    await store.change(
      server('a'),
      (e) => e.copyWith(
        asked: 3,
        confirmed: 2,
        closedInstall: true,
        closedUpdate: 4,
        always: true,
        attempt: const AgentRulesAttempt(3, session: 'ses_1'),
      ),
    );
    final read = (await AgentRulesStore(
      V2MetadataStore(backend: backend),
    ).read(server('a')))!;
    expect(
      (read.asked, read.confirmed, read.closedInstall, read.closedUpdate),
      (3, 2, true, 4),
    );
    expect(read.always, isTrue);
    expect(read.known, 3);
    expect(
      (read.attempt!.revision, read.attempt!.session, read.attempt!.open),
      (3, 'ses_1', true),
    );
    expect((await store.read(server('b')))!.asked, 1);
    await store.change(
      server('a'),
      (e) => e.copyWith(asked: 4),
      servers: {'profile_a'},
    );
    expect((await store.read(server('b')))!.asked, 0);
  });

  test('a changed address starts over', () async {
    await store.change(
      server('a'),
      (e) => e.copyWith(confirmed: 1, always: true),
    );
    final moved = (await store.read(server('a', binding: 1)))!;
    expect(moved.confirmed, 0);
    expect(moved.always, isFalse);
  });

  test('a record that cannot be read is not written over', () async {
    for (final raw in <Object>['nonsense', '{"version":2,"servers":{}}', 7]) {
      backend.values[AgentRulesStore.key] = raw;
      expect(await store.read(server('a')), isNull);
      expect(
        await store.change(server('a'), (e) => e.copyWith(asked: 1)),
        isNull,
      );
      expect(backend.values[AgentRulesStore.key], raw);
    }
  });

  test('of two claims at once, one wins; a failed write wins none', () async {
    AgentRulesEntry? claim(AgentRulesEntry entry) => entry.attempt != null
        ? null
        : entry.copyWith(attempt: const AgentRulesAttempt(1));
    final won = await Future.wait([
      store.change(server('a'), claim),
      store.change(server('a'), claim),
    ]);
    expect(won.nonNulls, hasLength(1));
    backend.failWrite = AgentRulesStore.key;
    expect(await store.change(server('b'), claim), isNull);
  });
}
