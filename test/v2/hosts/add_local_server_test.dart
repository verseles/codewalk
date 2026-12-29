import 'dart:async';

import 'package:codewalk/features/hosts/add_server_panel.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/pairing/pairing_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../pairing/fakes.dart';
import 'fakes.dart';

const _ok = EndpointAssessment(EndpointStatus.compatible, version: '1.2.3');

/// Tells which prober was asked, and answers as told.
final class _Prober implements EndpointProber {
  final asked = <(Uri, String?)>[];
  Future<EndpointAssessment> answer = Future.value(_ok);

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    asked.add((endpoint, harnessKind));
    return FakeProbeTask(answer);
  }
}

/// Installs as told, once the plan was agreed to.
final class _Installer implements HarnessInstaller {
  HarnessInstallFailure? refusal;
  Future<HarnessInstalled> answer = Future.value(const HarnessInstalled());
  final installed = <HarnessInstallPlan>[];
  bool Function()? cancelled;

  @override
  bool installs(String kind) => kind == 'desk';

  @override
  Future<HarnessInstallPlan> plan(String kind) async {
    if (refusal case final refusal?) throw HarnessInstallException(refusal);
    return HarnessInstallPlan(
      kind: kind,
      computer: 'study',
      source: Uri.parse('https://example.com/desk.tar.gz'),
      version: '3.2.1',
      bytes: 5 * 1024 * 1024,
      sha256: 'digest',
      destination: '/home/me/desk',
    );
  }

  @override
  Future<HarnessInstalled> install(
    HarnessInstallPlan plan, {
    required void Function(double? progress) onProgress,
    required bool Function() isCancelled,
  }) {
    installed.add(plan);
    cancelled = isCancelled;
    return answer;
  }
}

void main() {
  late MemoryProfiles profiles;
  late _Prober passive;
  late _Prober asked;
  late _Prober setup;
  late HostsController hosts;
  late PairingController pairing;
  late int done;

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> open(
    WidgetTester tester, {
    bool local = true,
    Size size = const Size(1000, 900),
    Locale locale = const Locale('en'),
    void Function(PairingController pairing)? prepare,
    Future<Set<String>> Function()? detect,
    HarnessInstaller? installer,
    bool byLink = false,
    List<EndpointProfile> saved = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    done = 0;
    profiles = MemoryProfiles();
    for (final profile in saved) {
      profiles.profiles.add(profile);
      profiles.secrets[profile.id] = 'local';
    }
    passive = _Prober();
    asked = _Prober();
    setup = _Prober();
    hosts = HostsController(
      repository: profiles,
      prober: passive,
      verificationProber: asked,
      setupProber: setup,
      localHarnesses: detect,
      installer: installer,
      harnesses: HarnessOptions([
        HarnessOption(
          kind: 'desk',
          displayName: 'Desk',
          availability: HarnessAvailability.available,
          methods: {
            HarnessConnectMethod.pairingLink,
            HarnessConnectMethod.manualPassword,
            if (local) HarnessConnectMethod.local,
          },
          installCommand: 'install-desk',
        ),
        HarnessOption(
          kind: 'lamp',
          displayName: 'Lamp',
          availability: HarnessAvailability.available,
          methods: {
            HarnessConnectMethod.ssh,
            if (local) HarnessConnectMethod.local,
          },
        ),
      ], defaultKind: 'desk'),
    );
    addTearDown(hosts.dispose);
    await hosts.load();
    pairing = PairingController(
      hosts: hosts,
      pairing: FakePairing(),
      qr: FakeQrInput(),
    );
    addTearDown(pairing.dispose);
    prepare?.call(pairing);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<HostsController>.value(value: hosts),
          ChangeNotifierProvider<PairingController>.value(value: pairing),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AddServerPanel(byLink: byLink, onDone: () => done++),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.tap(key(name));
    // Not until it settles: a saved form keeps its progress until it is closed.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> choose(WidgetTester tester, String harness) async {
    await tap(tester, 'add-harness');
    await tester.tap(find.text(harness).last);
    await tester.pumpAndSettle();
  }

  testWidgets('this computer comes first and chosen, the others beside it', (
    tester,
  ) async {
    await open(tester);
    final at = [
      for (final name in [
        'add-method-local',
        'add-method-link',
        'add-method-manual',
      ])
        tester.getCenter(key(name)).dx,
    ];
    expect(at, orderedEquals([...at]..sort()));
    expect(find.text('Only on this computer.'), findsOneWidget);
    for (final absent in [
      'pairing-link',
      'endpoint-url',
      'endpoint-secret',
      'ssh-address',
    ]) {
      expect(key(absent), findsNothing, reason: absent);
    }
    // Nothing runs before it is asked for.
    expect(passive.asked, isEmpty);
    expect(asked.asked, isEmpty);

    await tap(tester, 'add-method-link');
    expect(key('pairing-link'), findsOneWidget);
    expect(find.text('Also from your phone.'), findsOneWidget);

    await choose(tester, 'Lamp');
    expect(key('add-method-ssh'), findsOneWidget);
    expect(find.text('Only on this computer.'), findsOneWidget);
    await tap(tester, 'add-method-ssh');
    expect(key('ssh-address'), findsOneWidget);
  });

  testWidgets('it is checked and saved without address or sign-in', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, 'Lamp');
    await tap(tester, 'save-endpoint');
    expect(done, 1);
    expect(asked.asked, [(EndpointProfile.localEndpoint, 'lamp')]);
    final saved = profiles.profiles.single;
    expect(
      (saved.isLocal, saved.label, saved.harnessKind),
      (true, 'Lamp', 'lamp'),
    );
    expect(profiles.secrets.values.single, 'local');
  });

  testWidgets('there is one of each harness', (tester) async {
    await open(
      tester,
      saved: [
        EndpointProfile(
          id: 'local_desk',
          label: 'Mine',
          endpoint: EndpointProfile.localEndpoint,
          harnessKind: 'desk',
        ),
      ],
    );
    expect(
      find.text('Desk on this computer is already in your servers.'),
      findsOneWidget,
    );
    final save = tester.widget<FilledButton>(key('save-endpoint'));
    expect(save.onPressed, isNull);
    await choose(tester, 'Lamp');
    expect(key('local-added'), findsNothing);
    await tap(tester, 'save-endpoint');
    expect(profiles.profiles, hasLength(2));
  });

  testWidgets('rechecking a missing agent leaves the form open for Save', (
    tester,
  ) async {
    await open(tester);
    asked.answer = Future.value(
      const EndpointAssessment(EndpointStatus.harnessMissing),
    );
    await tap(tester, 'save-endpoint');
    expect(find.text('Desk was not found on this computer.'), findsOneWidget);
    expect(find.text('install-desk'), findsOneWidget);
    expect(profiles.profiles, isEmpty);

    await tap(tester, 'check-local-setup');
    expect(setup.asked, [(EndpointProfile.localEndpoint, 'desk')]);
    expect(asked.asked, [(EndpointProfile.localEndpoint, 'desk')]);
    expect(passive.asked, isEmpty);
    expect(done, 0);
    expect(profiles.profiles, isEmpty);
    expect(key('check-local-setup'), findsNothing);
    expect(
      find.text('Agent found. Save to check the connection.'),
      findsOneWidget,
    );

    asked.answer = Future.value(_ok);
    await tap(tester, 'save-endpoint');
    expect((done, profiles.profiles.length), (1, 1));
  });

  testWidgets('retrying a local connection failure is labeled Save', (
    tester,
  ) async {
    await open(tester);
    asked.answer = Future.value(
      const EndpointAssessment(EndpointStatus.serviceFailed),
    );
    await tap(tester, 'save-endpoint');
    expect(
      find.descendant(of: key('save-endpoint'), matching: find.text('Save')),
      findsOneWidget,
    );
    expect(find.text('Check again'), findsNothing);
    expect(profiles.profiles, isEmpty);

    asked.answer = Future.value(_ok);
    await tap(tester, 'save-endpoint');
    expect((done, profiles.profiles.length), (1, 1));
    expect(setup.asked, isEmpty);
  });

  Future<void> findMissing(WidgetTester tester) async {
    asked.answer = Future.value(
      const EndpointAssessment(EndpointStatus.harnessMissing),
    );
    await tap(tester, 'save-endpoint');
  }

  testWidgets('installs only what was agreed to, and saves nothing', (
    tester,
  ) async {
    final installer = _Installer()
      ..answer = Future.value(const HarnessInstalled(pathCommand: 'add-path'));
    await open(tester, installer: installer);
    expect(key('install-harness'), findsNothing);
    await findMissing(tester);
    // The vendor's command stays, for who prefers it.
    expect(find.text('install-desk'), findsOneWidget);

    await tap(tester, 'install-harness');
    await tester.pumpAndSettle();
    for (final text in [
      'study',
      '3.2.1',
      'https://example.com/desk.tar.gz',
      '5.0 MB',
      '/home/me/desk',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(installer.installed, isEmpty);

    await tester.tap(key('install-confirm'));
    await tester.pumpAndSettle();
    expect(installer.installed, hasLength(1));
    expect(find.text('Desk 3.2.1 was installed.'), findsOneWidget);
    expect(find.text('add-path'), findsOneWidget);
    expect(setup.asked, isEmpty);

    await tester.tap(key('install-close'));
    await tester.pumpAndSettle();
    expect(setup.asked, [(EndpointProfile.localEndpoint, 'desk')]);
    expect(
      find.text('Agent found. Save to check the connection.'),
      findsOneWidget,
    );
    expect((asked.asked.length, done, profiles.profiles.length), (1, 0, 0));
  });

  testWidgets('closing the installation gives it up', (tester) async {
    final installer = _Installer()
      ..answer = Completer<HarnessInstalled>().future;
    await open(tester, installer: installer);
    await findMissing(tester);
    await tap(tester, 'install-harness');
    await tester.pumpAndSettle();
    await tester.tap(key('install-confirm'));
    await tester.pump();
    expect(installer.cancelled!(), isFalse);
    await tester.tap(key('install-close'));
    await tester.pumpAndSettle();
    expect(installer.cancelled!(), isTrue);
    expect(setup.asked, isEmpty);
    expect(key('install-harness'), findsOneWidget);
  });

  testWidgets('an installation that is refused says why', (tester) async {
    await open(
      tester,
      installer: _Installer()..refusal = HarnessInstallFailure.notFresh,
    );
    await findMissing(tester);
    await tap(tester, 'install-harness');
    await tester.pumpAndSettle();
    expect(key('install-failure'), findsOneWidget);
    expect(key('install-confirm'), findsNothing);
  });

  testWidgets('only what can be installed here is offered', (tester) async {
    await open(tester);
    await findMissing(tester);
    expect(key('install-harness'), findsNothing);
  });

  testWidgets(
    'a check looks for the programs again, and the latest look wins',
    (tester) async {
      final looks = <Completer<Set<String>>>[];
      await open(
        tester,
        detect: () {
          looks.add(Completer());
          return looks.last.future;
        },
      );
      await findMissing(tester);
      await tap(tester, 'check-local-setup');
      expect(looks, hasLength(2));
      looks[1].complete({'desk'});
      await tester.pumpAndSettle();
      expect(find.text('Desk · installed'), findsOneWidget);
      looks[0].complete({});
      await tester.pumpAndSettle();
      expect(find.text('Desk · installed'), findsOneWidget);
    },
  );

  testWidgets('a legacy result has upgrade help without another Save', (
    tester,
  ) async {
    await open(tester);
    asked.answer = Future.value(
      const EndpointAssessment(EndpointStatus.harnessMissing),
    );
    setup.answer = Future.value(
      const EndpointAssessment(EndpointStatus.legacyServer),
    );
    await tap(tester, 'save-endpoint');
    await tap(tester, 'check-local-setup');
    expect(find.text('OpenCode 1'), findsNothing);
    await tap(tester, 'local-legacy-help');
    expect(find.text('OpenCode 1'), findsOneWidget);
    expect(asked.asked, hasLength(1));
    expect((done, profiles.profiles.length), (0, 0));
  });

  testWidgets('a late answer of another way or harness saves nothing', (
    tester,
  ) async {
    for (final leave in [
      (WidgetTester t) => tap(t, 'add-method-link'),
      (WidgetTester t) => choose(t, 'Lamp'),
    ]) {
      await open(tester);
      final late = Completer<EndpointAssessment>();
      asked.answer = late.future;
      await tester.tap(key('save-endpoint'));
      await tester.pump();
      // While it is checked the ways are locked, so only a link gets in.
      expect(
        tester
            .widget<SegmentedButton<HarnessConnectMethod>>(key('add-method'))
            .onSelectionChanged,
        isNull,
      );
      late.complete(const EndpointAssessment(EndpointStatus.unreachable));
      await tester.pumpAndSettle();
      expect(
        find.text('Desk is running on this computer but did not answer.'),
        findsOneWidget,
      );
      await leave(tester);
      expect(find.textContaining('did not answer'), findsNothing);
      expect(profiles.profiles, isEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a pairing link and a repair open their own form', (
    tester,
  ) async {
    await open(tester, prepare: (pairing) => pairing.input('fake-test-link'));
    expect(key('pairing-link'), findsOneWidget);
    expect(find.textContaining('http://127.0.0.1:4096/'), findsOneWidget);
    await tap(tester, 'confirm-pairing');
    expect(key('save-pairing'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    final remote = EndpointProfile(
      id: 'remote_desk',
      label: 'Remote',
      endpoint: Uri.parse('http://127.0.0.1:4096/'),
      harnessKind: 'desk',
    );
    await open(
      tester,
      saved: [remote],
      prepare: (pairing) => pairing.empty(profile: remote),
    );
    expect(key('pairing-link'), findsOneWidget);
    expect(key('add-method'), findsNothing);
  });

  testWidgets('what is installed is marked when it is known', (tester) async {
    final found = Completer<Set<String>>();
    await open(tester, detect: () => found.future);
    expect(find.textContaining('installed'), findsNothing);
    found.complete({'desk'});
    await tester.pumpAndSettle();
    expect(find.text('Desk · installed'), findsOneWidget);
    await tap(tester, 'add-harness');
    expect(find.text('Lamp'), findsWidgets);
    expect(find.text('Lamp · installed'), findsNothing);
  });

  testWidgets('where nothing runs here, nothing of it shows', (tester) async {
    await open(tester, local: false, size: const Size(390, 844));
    expect(key('add-method-local'), findsNothing);
    expect(key('add-method-hint'), findsNothing);
    expect(key('pairing-link'), findsOneWidget);
    await choose(tester, 'Lamp');
    expect(key('add-method'), findsNothing);
    expect(key('ssh-address'), findsOneWidget);
  });

  testWidgets('it fits a narrow window in every language', (tester) async {
    for (final locale in V2Localizations.supportedLocales) {
      await open(tester, size: const Size(420, 900), locale: locale);
      asked.answer = Future.value(
        const EndpointAssessment(EndpointStatus.harnessMissing),
      );
      await tap(tester, 'save-endpoint');
      expect(tester.takeException(), isNull, reason: '$locale');
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('only what the user asks for may start something', () async {
    profiles = MemoryProfiles();
    final here = EndpointProfile(
      id: 'local_desk',
      label: 'Mine',
      endpoint: EndpointProfile.localEndpoint,
      harnessKind: 'desk',
    );
    profiles.profiles.add(here);
    profiles.secrets[here.id] = 'local';
    passive = _Prober();
    asked = _Prober();
    hosts = HostsController(
      repository: profiles,
      prober: passive,
      verificationProber: asked,
    );
    addTearDown(hosts.dispose);
    await hosts.load();
    expect(hosts.askedProber(here), same(asked));
    await hosts.check(here);
    expect((passive.asked.length, asked.asked.length), (0, 1));
  });

  testWidgets('cold pairing link arriving after first frame opens link form', (
    tester,
  ) async {
    await open(tester);
    expect(key('add-method-local'), findsOneWidget);
    expect(key('pairing-link'), findsNothing);
    pairing.input('fake-test-link');
    await tester.pumpAndSettle();
    expect(key('pairing-link'), findsOneWidget);
    expect(find.textContaining('http://127.0.0.1:4096/'), findsOneWidget);
  });

  testWidgets('incoming link switches away from harness without pairing', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, 'Lamp');
    expect(key('add-method-link'), findsNothing);
    final rev = ValueNotifier<int>(1);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<HostsController>.value(value: hosts),
          ChangeNotifierProvider<PairingController>.value(value: pairing),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ValueListenableBuilder<int>(
                valueListenable: rev,
                builder: (_, value, _) =>
                    AddServerPanel(onDone: () => done++, linkRevision: value),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    pairing.input('fake-test-link');
    rev.value = 2;
    await tester.pumpAndSettle();
    expect(key('pairing-link'), findsOneWidget);
    expect(find.textContaining('http://127.0.0.1:4096/'), findsOneWidget);
    expect(find.text('Desk'), findsOneWidget);
    rev.dispose();
  });

  test('prepareOpen runs openLocal only for local profiles', () async {
    final opened = <String>[];
    profiles = MemoryProfiles();
    final here = EndpointProfile(
      id: 'local_desk',
      label: 'Mine',
      endpoint: EndpointProfile.localEndpoint,
      harnessKind: 'desk',
    );
    final remote = EndpointProfile(
      id: 'remote_desk',
      label: 'Remote',
      endpoint: Uri.parse('http://127.0.0.1:4096/'),
      harnessKind: 'desk',
    );
    profiles.profiles.add(here);
    const failed = EndpointAssessment(
      EndpointStatus.serviceFailed,
      message: 'port 1 is taken',
    );
    hosts = HostsController(
      repository: profiles,
      prober: _Prober(),
      openLocal: (profile) async {
        opened.add(profile.id);
        return failed;
      },
    );
    addTearDown(hosts.dispose);
    await hosts.load();
    await hosts.prepareOpen(remote);
    final result = await hosts.prepareOpen(here);
    expect(opened, ['local_desk']);
    expect(result, failed);
    expect(hosts.assessments[here.id], failed);
  });

  testWidgets('asked for a link, it opens there instead of on this computer', (
    tester,
  ) async {
    await open(tester, byLink: true);
    expect(key('pairing-link'), findsOneWidget);
    expect(key('add-method-local'), findsOneWidget);
  });
}
