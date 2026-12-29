import 'dart:async';
import 'dart:io';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/setup/agent_search.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_codex/harness_codex.dart';

import '../hosts/fakes.dart';

const _ok = EndpointAssessment(EndpointStatus.compatible);
const _missing = EndpointAssessment(EndpointStatus.harnessMissing);

/// Holds every answer until the test gives it.
final class _Held implements EndpointProber {
  final asked = <String>[];
  final answers = <String, Completer<EndpointAssessment>>{};
  final tasks = <String, FakeProbeTask>{};

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    asked.add(harnessKind!);
    final answer = answers[harnessKind] = Completer();
    return tasks[harnessKind] = FakeProbeTask(answer.future);
  }
}

HarnessOption _option(String kind) => HarnessOption(
  kind: kind,
  displayName: kind,
  availability: HarnessAvailability.available,
  methods: const {HarnessConnectMethod.local, HarnessConnectMethod.ssh},
);

void main() {
  final options = [_option('one'), _option('two'), _option('three')];
  final ssh = Uri.parse('ssh://desk.local:22/');
  late _Held setup;
  late FakeProber other;
  late MemoryProfiles profiles;
  late AgentSearch search;

  setUp(() {
    setup = _Held();
    other = FakeProber();
    profiles = MemoryProfiles();
    final hosts = HostsController(
      repository: profiles,
      prober: other,
      verificationProber: other,
      setupProber: setup,
    );
    addTearDown(hosts.dispose);
    search = AgentSearch(hosts, timeout: const Duration(milliseconds: 200));
    addTearDown(search.dispose);
  });

  void answer(String kind, EndpointAssessment assessment) =>
      setup.answers[kind]!.complete(assessment);

  test('on this computer each answer shows as it comes, ready first at the '
      'end, and nothing starts or is saved', () async {
    final looking = search.start(
      EndpointProfile.localEndpoint,
      'local',
      options,
    );
    expect(setup.asked, ['one', 'two', 'three']);
    answer('two', _ok);
    await pumpEventQueue();
    expect(search.found('two'), _ok);
    expect(search.found('one'), isNull);
    expect(search.searching, isTrue);
    expect(search.options.map((o) => o.kind), ['one', 'two', 'three']);
    answer('one', _missing);
    answer('three', _missing);
    await looking;
    expect(search.searching, isFalse);
    expect(search.readyCount, 1);
    expect(search.options.map((o) => o.kind), ['two', 'one', 'three']);
    expect(other.tasks, isEmpty);
    expect(profiles.profiles, isEmpty);
  });

  test(
    'over SSH one sign-in is tried first and its refusal is told once',
    () async {
      const refused = EndpointAssessment(EndpointStatus.authenticationRequired);
      var told = 0;
      search.addListener(() {
        if (search.found('one') != null && search.refusal == null) told++;
      });
      final looking = search.start(ssh, 'secret', options);
      answer('one', refused);
      await looking;
      expect(setup.asked, ['one']);
      expect(search.refusal, refused);
      expect(told, 0, reason: 'it never looks as if the server let us in');

      final again = search.start(ssh, 'secret', options);
      answer('one', _missing);
      await pumpEventQueue();
      expect(setup.asked, ['one', 'one', 'two', 'three']);
      answer('two', _ok);
      answer('three', _ok);
      await again;
      expect(search.refusal, isNull);
      expect(search.readyCount, 2);
    },
  );

  test('cancelling keeps what was found and drops late answers', () async {
    final looking = search.start(
      EndpointProfile.localEndpoint,
      'local',
      options,
    );
    answer('one', _ok);
    await pumpEventQueue();
    search.cancel();
    expect(setup.tasks['two']!.cancelled, isTrue);
    answer('two', _ok);
    await looking;
    expect(search.searching, isFalse);
    expect(search.found('one'), _ok);
    expect(search.found('two')!.status, EndpointStatus.cancelled);
    final again = search.again('two');
    expect(search.found('two'), isNull);
    answer('two', _ok);
    await again;
    expect(search.found('two'), _ok);
  });

  test('one that never answers does not hold the others', () async {
    final looking = search.start(
      EndpointProfile.localEndpoint,
      'local',
      options,
    );
    answer('one', _ok);
    answer('three', _ok);
    await looking;
    expect(search.found('two')!.status, EndpointStatus.unreachable);
    expect(setup.tasks['two']!.cancelled, isTrue);
  });

  test(
    'a new search and leaving forget the sign-in and the old answers',
    () async {
      final old = search.start(EndpointProfile.localEndpoint, 'local', options);
      final before = setup.answers['one']!;
      search.clear();
      before.complete(_ok);
      await old;
      expect(search.secret, isNull);
      expect(search.endpoint, isNull);
      expect(search.options, isEmpty);
      expect(search.readyCount, 0);
    },
  );

  test('the look at Codex asks its version and never its daemon', () async {
    expect(CodexSsh.cliVersion, isNot(contains('daemon')));
    final home = await Directory.systemTemp.createTemp('cw-codex-');
    addTearDown(() => home.delete(recursive: true));
    Future<ProcessResult> look() => Process.run(
      '/bin/sh',
      ['-c', CodexSsh.cliVersion],
      environment: {
        'HOME': home.path,
        'SHELL': '/bin/sh',
        'PATH': '/usr/bin:/bin',
      },
      includeParentEnvironment: false,
    );
    final bin = Directory('${home.path}/.local/bin')
      ..createSync(recursive: true);
    final program = File('${bin.path}/codex')
      ..writeAsStringSync('#!/bin/sh\necho "codex-cli 0.173.0 \$*"\n');
    await Process.run('chmod', ['+x', program.path]);
    expect((await look()).stdout, contains('codex-cli 0.173.0 --version'));
    program.writeAsStringSync('#!/bin/sh\necho "codex-cli 0.173.0"\n');
    expect(codexCliVersion('${(await look()).stdout}'), '0.173.0');
  }, skip: Platform.isWindows);
}
