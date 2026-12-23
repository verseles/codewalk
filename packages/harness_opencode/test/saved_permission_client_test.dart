import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'support/scripted_transport.dart';

/// Source-shaped (`schema/src/permission-saved.ts`, 2.6.7).
Map<String, Object?> saved(
  String id, {
  String project = 'prj_1',
  String action = 'shell',
  String resource = 'git status*',
}) => {
  'id': id,
  'projectID': project,
  'action': action,
  'resource': resource,
  'time': {'created': 1766448000000, 'updated': 1766448000000},
};

void main() {
  Future<List<Object?>> list(Object? data, {String project = 'prj_1'}) =>
      OpenCodeSavedPermissionClient(
        ScriptedTransport((_) => answer(data)),
      ).list(directory: '/work', projectId: project);

  test('lists the rules of the project only', () async {
    final transport = ScriptedTransport(
      (_) => answer({
        'data': [saved('psv_1'), saved('psv_2', project: 'prj_2')],
      }),
    );
    final rules = await OpenCodeSavedPermissionClient(
      transport,
    ).list(directory: '/work/a b', projectId: 'prj_1');
    expect(transport.asked, [
      'GET api/permission/saved?projectID=prj_1'
          '&location%5Bdirectory%5D=%2Fwork%2Fa+b',
    ]);
    final rule = rules.single;
    expect(
      (rule.id, rule.action, rule.pattern),
      ('psv_1', 'shell', 'git status*'),
    );
    expect(rule.savedAt, DateTime.utc(2025, 12, 23));
    expect(rule.sharedAcrossFolders, isFalse);
  });

  test('a folder without a repository shares its rules', () async {
    final rules = await OpenCodeSavedPermissionClient(
      ScriptedTransport(
        (_) => answer({
          'data': [saved('psv_1', project: 'global')],
        }),
      ),
    ).list(directory: '/tmp/x', projectId: 'global');
    expect(rules.single.sharedAcrossFolders, isTrue);
  });

  test('a credential in a pattern does not leave the adapter', () async {
    const token = 'ghp_a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6';
    final rules = await OpenCodeSavedPermissionClient(
      ScriptedTransport(
        (_) => answer({
          'data': [saved('psv_1', resource: 'curl -H "X: $token" *')],
        }),
      ),
    ).list(directory: '/work', projectId: 'prj_1');
    expect(rules.single.pattern, isNot(contains('a1B2')));
    expect(rules.single.pattern, startsWith('curl -H'));
  });

  test('a rule that cannot be read fails the whole list', () async {
    await expectLater(
      list({
        'data': [
          saved('psv_1'),
          {'id': 'psv_2'},
        ],
      }),
      throwsA(isA<OpenCodeSessionReadException>()),
    );
    await expectLater(
      list({'rows': <Object>[]}),
      throwsA(isA<OpenCodeSessionReadException>()),
    );
  });

  test('removes by id with one request', () async {
    final transport = ScriptedTransport((_) => noContent());
    final result = await OpenCodeSavedPermissionClient(
      transport,
    ).remove('psv_1');
    expect(result.state, OpenCodeWriteState.accepted);
    expect(transport.asked, ['DELETE api/permission/saved/psv_1']);
  });
}
