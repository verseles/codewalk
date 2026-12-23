import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'support/stream_owner_harness.dart' show Harness;

/// The catalog observes the session lifecycle of every session of the
/// endpoint, watched or not, and the signal carries only the kind.
void main() {
  test(
    'a lifecycle frame of an unwatched session reaches the catalog',
    () async {
      final harness = Harness('ses_a');
      final changes = <OpenCodeCatalogChange>[];
      harness.owner.catalogChanges.listen(changes.add);
      await harness.connect(1);
      await harness.send([
        {
          'id': 'evt_1',
          'created': 1,
          'type': 'session.created',
          'data': {'sessionID': 'ses_b', 'projectID': 'global'},
          'durable': {'aggregateID': 'ses_b', 'seq': 1, 'version': 1},
        },
      ]);
      expect(changes, [OpenCodeCatalogChange.created]);
    },
  );

  test('project updates have their own payload-free signal', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    await harness.send([
      {
        'id': 'evt_project',
        'created': 1,
        'type': 'project.updated',
        'data': {'id': 'p', 'canonical': '/app', 'sandboxes': <String>[]},
      },
    ]);
    expect(changes, [OpenCodeCatalogChange.project]);
  });

  test('the state of an MCP server has a signal of its own (#698)', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    await harness.send([
      {
        'id': 'evt_mcp',
        'created': 1,
        'type': 'mcp.status.changed',
        'data': {'server': 'docs'},
        'location': {'directory': '/app'},
      },
    ]);
    expect(changes, [OpenCodeCatalogChange.mcp]);
  });

  test('every lifecycle kind is reported once', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    for (final type in [
      'session.created',
      'session.forked',
      'session.renamed',
      'session.metadata.updated',
      'session.deleted',
      'session.moved',
      'session.viewed',
      'session.execution.succeeded',
    ]) {
      await harness.send([
        {
          'id': 'evt_$type',
          'created': 1,
          'type': type,
          'data': {'sessionID': 'ses_b'},
        },
      ]);
    }
    expect(changes, [
      OpenCodeCatalogChange.created,
      OpenCodeCatalogChange.forked,
      OpenCodeCatalogChange.renamed,
      // The title's mark travels in the metadata (#670).
      OpenCodeCatalogChange.renamed,
      OpenCodeCatalogChange.deleted,
      OpenCodeCatalogChange.moved,
      OpenCodeCatalogChange.viewed,
      OpenCodeCatalogChange.idled,
    ]);
  });

  test('the activity of an unwatched session is reported by kind', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    for (final (type, data) in [
      ('session.execution.started', {'sessionID': 'ses_b'}),
      ('permission.asked', {'id': 'per_1', 'sessionID': 'ses_b'}),
      ('permission.replied', {'sessionID': 'ses_b', 'requestID': 'per_1'}),
      (
        'form.created',
        {
          'form': {'id': 'frm_1', 'sessionID': 'ses_b'},
        },
      ),
      ('form.replied', {'id': 'frm_1', 'sessionID': 'ses_b'}),
      // The endpoint's own form still changes what waits for the user.
      ('form.cancelled', {'id': 'frm_2', 'sessionID': 'global'}),
    ]) {
      await harness.send([
        {'id': 'evt_$type', 'created': 1, 'type': type, 'data': data},
      ]);
    }
    expect(changes, [
      OpenCodeCatalogChange.started,
      for (var i = 0; i < 5; i++) OpenCodeCatalogChange.waiting,
    ]);
  });

  test('a model, agent or provider change names its location', () async {
    final harness = Harness('ses_a');
    final directories = <String>[];
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.locationCatalogChanges.listen(directories.add);
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    for (final (type, location) in [
      ('model.updated', {'directory': '/work/a'}),
      ('agent.updated', {'directory': '/work/b'}),
      ('provider.updated', {'directory': '/work/a'}),
      // Without a location there is nothing to re-read, as in the official
      // client.
      ('model.updated', null),
      ('command.updated', {'directory': '/work/a'}),
    ]) {
      await harness.send([
        {
          'id': 'evt_$type',
          'created': 1,
          'type': type,
          'location': ?location,
          'data': <String, Object?>{},
        },
      ]);
    }
    expect(directories, ['/work/a', '/work/b', '/work/a']);
    // A catalog change is not a session lifecycle change.
    expect(changes, isEmpty);
  });

  test('a moved session reaches the catalog', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    await harness.send([
      {
        'id': 'evt_1',
        'created': 1,
        'type': 'session.moved',
        'data': {'sessionID': 'ses_a'},
      },
    ]);
    expect(changes, [OpenCodeCatalogChange.moved]);
  });

  test('a frame that is not a lifecycle change is not reported', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    await harness.send([
      {
        'id': 'evt_1',
        'created': 1,
        'type': 'session.text.delta',
        'data': {'sessionID': 'ses_a'},
      },
      {
        'id': 'evt_2',
        'created': 1,
        'type': 'session.compaction.started',
        'data': {'sessionID': 'ses_a'},
      },
      {
        'id': 'evt_3',
        'created': 1,
        'type': 'session.usage.updated',
        'data': {'sessionID': 'ses_a'},
      },
    ]);
    expect(changes, isEmpty);
  });

  test('a malformed frame is neither reported nor fatal', () async {
    final harness = Harness('ses_a');
    final changes = <OpenCodeCatalogChange>[];
    harness.owner.catalogChanges.listen(changes.add);
    await harness.connect(1);
    await harness.send([
      'not json at all',
      ['a list'],
      {'type': 42, 'data': <String, Object?>{}},
    ]);
    expect(changes, isEmpty);
  });

  test(
    'archive, worktree, integration, config, and credential events emit catalog/location changes and open tools resync on execution end',
    () async {
      final harness = Harness('ses_a');
      harness.reads.record = {
        'data': {
          'id': 'ses_a',
          'title': 'Demo',
          'projectID': 'prj_1',
          'location': {'directory': '/work/main'},
          'time': {'created': 1000, 'updated': 1000},
        },
      };
      final changes = <OpenCodeCatalogChange>[];
      final directories = <String>[];
      harness.owner.catalogChanges.listen(changes.add);
      harness.owner.locationCatalogChanges.listen(directories.add);
      harness.owner.watch(harness.ref);
      await harness.connect(1);

      await harness.send([
        {
          'id': 'evt_arch',
          'created': 1,
          'type': 'session.archived',
          'data': {'sessionID': 'ses_b'},
        },
        {
          'id': 'evt_unarch',
          'created': 2,
          'type': 'session.unarchived',
          'data': {'sessionID': 'ses_b'},
        },
        {
          'id': 'evt_wt1',
          'created': 3,
          'type': 'worktree.updated',
          'data': <String, Object?>{},
        },
        {
          'id': 'evt_wt2',
          'created': 4,
          'type': 'worktree.resolved',
          'data': <String, Object?>{},
        },
        {
          'id': 'evt_int',
          'created': 5,
          'type': 'integration.updated',
          'location': {'directory': '/work/int'},
          'data': <String, Object?>{},
        },
        {
          'id': 'evt_cfg',
          'created': 6,
          'type': 'config.updated',
          'location': {'directory': '/work/cfg'},
          'data': <String, Object?>{},
        },
        {
          'id': 'evt_cred',
          'created': 7,
          'type': 'credential.updated',
          'data': <String, Object?>{},
        },
      ]);
      expect(changes, [
        OpenCodeCatalogChange.archived,
        OpenCodeCatalogChange.archived,
        OpenCodeCatalogChange.project,
        OpenCodeCatalogChange.project,
      ]);
      expect(directories, ['/work/int', '/work/cfg', '/work/main']);

      // Execution ending while a ToolCall is still streaming triggers a repair hydration.
      final readsBefore = harness.reads.paths.length;
      await harness.send([
        {
          'id': 'evt_t1',
          'created': 10,
          'type': 'session.tool.input.started',
          'data': {
            'sessionID': 'ses_a',
            'assistantMessageID': 'msg_1',
            'id': 'call_1',
            'name': 'read',
          },
          'durable': {'aggregateID': 'ses_a', 'seq': 1, 'version': 1},
        },
        {
          'id': 'evt_e1',
          'created': 11,
          'type': 'session.execution.succeeded',
          'data': {'sessionID': 'ses_a'},
          'durable': {'aggregateID': 'ses_a', 'seq': 2, 'version': 1},
        },
      ]);
      await harness.settle();
      expect(harness.reads.paths.length, greaterThan(readsBefore));
    },
  );
}
