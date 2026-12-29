import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/features/setup/setup_assistant_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

const _key = SetupAssistantController.key;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeMetadataBackend backend;

  setUp(() => backend = FakeMetadataBackend());

  /// One run of the app over what the last one left.
  Future<SetupAssistantController> run({
    bool existing = false,
    bool oldDataWaiting = false,
  }) async {
    final setup = SetupAssistantController(V2MetadataStore(backend: backend));
    addTearDown(setup.dispose);
    await setup.prepare(
      existing: Future.value(existing),
      oldDataWaiting: oldDataWaiting,
    );
    return setup;
  }

  test('a new installation is offered it until it is over', () async {
    final first = await run();
    expect(first.offers, isTrue);
    first.offered();
    expect(first.offers, isFalse, reason: 'once in each run');
    expect(first.pending, isTrue);

    final second = await run();
    expect(second.offers, isTrue, reason: 'closing is not skipping');
    second.skip();
    expect(second.pending, isFalse);
    await pumpEventQueue();

    final third = await run();
    expect(third.offers, isFalse);
    third.done();
    await pumpEventQueue();
    expect(backend.values[_key], 'skipped', reason: 'it was already over');
    expect(backend.values.keys, unorderedEquals(['cw2.schema', _key]));
  });

  test('an app that was used before is never interrupted', () async {
    backend.values['cw2.schema'] = 1;
    expect((await run()).pending, isFalse);
    expect(backend.values, isNot(contains(_key)));
  });

  test('servers or old data found before the first run count as use', () async {
    expect((await run(existing: true)).pending, isFalse);
    backend.values.clear();
    expect((await run(oldDataWaiting: true)).pending, isFalse);
    expect(backend.values, isNot(contains(_key)));
  });

  test('an unreadable or unknown mark offers nothing', () async {
    backend.failReadOf = _key;
    expect((await run()).pending, isFalse);
    backend.failReadOf = null;
    backend.values[_key] = 'something newer';
    final setup = await run();
    setup.skip();
    await pumpEventQueue();
    expect(setup.pending, isFalse);
    expect(backend.values[_key], 'something newer');
  });

  test('a mark that cannot be written still serves this run', () async {
    backend.failWrite = _key;
    expect((await run()).offers, isTrue);
  });

  test('the app itself prepares it, and an update does not', () async {
    Future<bool> start() async {
      final graph = await loadAppDependencies(
        metadataStore: V2MetadataStore(backend: backend),
      );
      addTearDown(graph.dispose);
      return graph.setup!.pending;
    }

    expect(await start(), isTrue);
    expect(await start(), isTrue);
    backend.values.remove(_key);
    expect(await start(), isFalse, reason: 'an earlier version left no mark');
  });

  test('a trace of earlier use that cannot be read counts as use', () async {
    backend.failReadOf = 'cw2.updates.channel';
    final graph = await loadAppDependencies(
      metadataStore: V2MetadataStore(backend: backend),
    );
    addTearDown(graph.dispose);
    expect(graph.setup!.pending, isFalse);
    expect(backend.values, isNot(contains(_key)));
  });
}
