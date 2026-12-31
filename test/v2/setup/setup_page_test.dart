import 'dart:async';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/setup/setup_assistant_controller.dart';
import 'package:codewalk/features/setup/setup_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../pairing/fakes.dart';
import '../sessions/fakes.dart';
import '../sessions/live_fakes.dart';
import '../sessions/workspace_support.dart';
import '../storage/storage_fakes.dart';

const _ok = EndpointAssessment(EndpointStatus.compatible, version: '2.7.0');
const _identity = EndpointIdentity(
  fingerprint: 'SHA256:abcdef',
  proof: 'ssh-ed25519 QUJD',
);

/// Answers for each agent as told; over SSH only once the server is known.
final class _Prober implements EndpointProber {
  final asked = <(Uri, String?)>[];
  final answers = <String, EndpointAssessment>{
    'opencode': _ok,
    'codex': const EndpointAssessment(EndpointStatus.harnessMissing),
    'claude': const EndpointAssessment(EndpointStatus.harnessSignedOut),
    'antigravity': const EndpointAssessment(EndpointStatus.belowMinimum),
    'omp': const EndpointAssessment(
      EndpointStatus.unsupportedPlatform,
      detail: EndpointDetail.unsupportedSystem,
    ),
  };
  Completer<void>? hold;

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    asked.add((endpoint, harnessKind));
    if (endpoint.scheme == 'ssh' && SshAccess.decode(secret).identity == null) {
      return FakeProbeTask(
        Future.value(
          const EndpointAssessment(
            EndpointStatus.identityUnconfirmed,
            identity: _identity,
          ),
        ),
      );
    }
    final answer = answers[harnessKind ?? 'opencode'] ?? _ok;
    final wait = hold;
    return FakeProbeTask(
      wait == null ? Future.value(answer) : wait.future.then((_) => answer),
    );
  }
}

/// Installs [kind] by turning it ready.
final class _Installer implements HarnessInstaller {
  _Installer(this.prober);
  final _Prober prober;

  @override
  bool installs(String kind) => kind == 'codex';

  @override
  Future<HarnessInstallPlan> plan(String kind) async => HarnessInstallPlan(
    kind: kind,
    computer: 'study',
    source: Uri.parse('https://example.com/file'),
    version: '1.0.0',
    bytes: 1024,
    sha256: 'digest',
    destination: '/home/me/codex',
  );

  @override
  Future<HarnessInstalled> install(
    HarnessInstallPlan plan, {
    required void Function(double? progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    prober.answers[plan.kind] = _ok;
    return const HarnessInstalled();
  }
}

void main() {
  late CatalogRig rig;
  late _Prober prober;
  late FakeMetadataBackend backend;

  Finder key(String name) => find.byKey(ValueKey(name));

  // The first read of a session list stays open, so frames are counted.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pump();
    await tester.tap(key(name));
    await settle(tester);
  }

  /// A new installation, unless [backend] holds what an earlier run left.
  Future<AppDependencies> start(
    WidgetTester tester, {
    Size size = const Size(1280, 900),
    Uri? link,
    Locale? locale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = createAppDependencies(
      initialLink: link ?? Uri(path: '/'),
      metadataStore: V2MetadataStore(backend: backend),
      profileRepository: rig.repository,
      endpointProber: prober,
      endpointPairing: FakePairing(),
      qrInput: FakeQrInput(),
      sessionCatalogFactory: rig.create,
      sessionLiveDirectory: LiveDirectory.new,
      sessionActionFactory: (_, _) => FakeActionSource(
        endpointSupport: const SessionActionSupport(SessionActionReason.none),
      ),
    );
    await app.setup!.prepare(
      existing: Future.value(false),
      oldDataWaiting: false,
    );
    if (locale != null) app.preferences.setLocale(locale);
    await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: app));
    await settle(tester);
    return app;
  }

  String at(AppDependencies app) => app.router.state.uri.path;

  /// The app's own timers end with it.
  Future<void> stop(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);
  final phone = TargetPlatformVariant.only(TargetPlatform.android);

  setUp(() {
    rig = CatalogRig();
    prober = _Prober();
    backend = FakeMetadataBackend();
  });
  tearDown(() => rig.dispose());

  testWidgets('a new computer goes from the agents found here to the first '
      'chat, without Servers', (tester) async {
    final app = await start(tester);
    final l = app.localizations.current;
    expect(at(app), '/setup');
    expect(find.text(l.setupIntro), findsOneWidget);
    expect(prober.asked, isEmpty, reason: 'it looks only when asked');

    await tap(tester, 'setup-local');
    expect(find.text(l.setupSomeReady(1)), findsOneWidget);
    expect(prober.asked.map((a) => a.$2), hasLength(5));
    expect(rig.repository.profiles, isEmpty);
    for (final state in [
      l.onboardingReady,
      l.setupStateMissing,
      l.setupStateSignedOut,
      l.setupStateOutdated,
      l.setupStateCannotRun,
    ]) {
      expect(find.text(state), findsOneWidget);
    }
    // Signing in stays with the vendor's own command.
    expect(key('harness-command'), findsNothing);
    await tap(tester, 'setup-fix-claude');
    expect(key('harness-command'), findsOneWidget);
    prober.answers['claude'] = _ok;
    await tap(tester, 'setup-recheck-claude');
    expect(key('setup-use-claude'), findsOneWidget);
    // Said before it is added, of the one whose project hooks run (#643).
    expect(key('setup-hooks-claude'), findsOneWidget);
    expect(key('setup-hooks-opencode'), findsNothing);

    expect(key('setup-continue'), findsNothing);
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles.single.isLocal, isTrue);
    expect(rig.repository.profiles.single.label, 'OpenCode');
    expect(find.text(l.setupStateAdded), findsOneWidget);
    expect(at(app), '/setup', reason: 'saving does not end it');
    await tap(tester, 'setup-use-claude');
    expect(rig.repository.profiles, hasLength(2));
    expect(key('setup-hooks-claude'), findsNothing);

    await tap(tester, 'setup-continue');
    expect(find.text(l.setupReadyTitle), findsOneWidget);
    await tap(tester, 'setup-start');
    expect(at(app), '/sessions');
    expect(key('workspace-draft'), findsOneWidget);
    expect(app.sessions!.selectedProfile!.harnessKind, 'claude');
    expect(app.tour!.busy, isFalse);
    expect(backend.values[SetupAssistantController.key], 'done');
    await stop(tester);
  }, variant: desktop);

  testWidgets('skipping leaves the empty workspace, which opens it again', (
    tester,
  ) async {
    final app = await start(tester);
    await tap(tester, 'setup-skip');
    expect(at(app), '/');
    expect(backend.values[SetupAssistantController.key], 'skipped');
    await tap(tester, 'workspace-set-up-server');
    expect(at(app), '/setup');
    expect(key('setup-skip'), findsNothing);
    await tap(tester, 'setup-back');
    expect(at(app), '/');
    await stop(tester);

    final next = await start(tester);
    expect(at(next), '/');
    await stop(tester);
  }, variant: desktop);

  testWidgets('closing is not skipping: it waits for the next run', (
    tester,
  ) async {
    final app = await start(tester);
    await tap(tester, 'setup-remote');
    expect(key('setup-how'), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle(tester);
    expect(key('setup-where'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(at(app), '/');
    expect(key('workspace-set-up-server'), findsOneWidget);
    await stop(tester);

    final next = await start(tester);
    expect(at(next), '/setup');
    expect(key('setup-where'), findsOneWidget);
    await stop(tester);
  }, variant: desktop);

  testWidgets('a phone only connects elsewhere, over one SSH sign-in', (
    tester,
  ) async {
    final app = await start(tester, size: const Size(390, 844));
    final l = app.localizations.current;
    expect(at(app), '/setup');
    expect(key('setup-local'), findsNothing);
    expect(find.text(l.setupHow), findsOneWidget);
    await tap(tester, 'setup-ssh');
    await tester.enterText(key('ssh-address'), 'desk.local');
    await tester.enterText(key('ssh-user'), 'me');
    await tester.enterText(key('ssh-password'), 'pw');
    await tap(tester, 'setup-search');
    expect(prober.asked, hasLength(1), reason: 'the server is not known yet');
    await tap(tester, 'ssh-confirm');
    expect(key('setup-found'), findsOneWidget);
    expect(prober.asked, hasLength(5));
    prober.answers['codex'] = _ok;
    await tap(tester, 'setup-again');
    await tap(tester, 'setup-use-codex');
    final saved = rig.repository.profiles.single;
    expect(saved.endpoint.host, 'desk.local');
    expect(saved.harnessKind, 'codex');
    expect(
      SshAccess.decode(rig.repository.secrets[saved.id]!).identity,
      _identity.proof,
    );
    // Leaving forgets what was typed, and no mark holds it.
    await tap(tester, 'setup-back');
    await tap(tester, 'setup-back');
    expect(backend.values.toString(), isNot(contains('desk.local')));
    await stop(tester);
  }, variant: phone);

  testWidgets('a refused sign-in is told where it was typed', (tester) async {
    final app = await start(tester, size: const Size(390, 844));
    final l = app.localizations.current;
    await tap(tester, 'setup-ssh');
    await tester.enterText(key('ssh-address'), 'desk.local');
    await tester.enterText(key('ssh-user'), 'me');
    await tester.enterText(key('ssh-password'), 'pw');
    await tap(tester, 'setup-search');
    for (final kind in prober.answers.keys.toList()) {
      prober.answers[kind] = const EndpointAssessment(
        EndpointStatus.authenticationRequired,
      );
    }
    await tap(tester, 'ssh-confirm');
    expect(key('setup-ssh'), findsOneWidget);
    expect(find.text(l.hostsAuthRequired), findsOneWidget);
    await stop(tester);
  }, variant: phone);

  testWidgets('the whole form is a step away and its server counts', (
    tester,
  ) async {
    final app = await start(tester);
    await tap(tester, 'setup-link');
    expect(at(app), '/pair');
    expect(key('pairing-link'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(key('setup-how'), findsOneWidget, reason: 'nothing was saved');
    await tap(tester, 'setup-advanced');
    await tap(tester, 'add-method-manual');
    await tester.enterText(key('endpoint-url'), 'http://127.0.0.1:4096');
    await tester.enterText(key('endpoint-secret'), 'pw');
    await tap(tester, 'save-endpoint');
    expect(at(app), '/setup');
    expect(key('setup-ready'), findsOneWidget);
    await stop(tester);
  }, variant: phone);

  testWidgets('Add server asks where first, and returns to Servers', (
    tester,
  ) async {
    final app = await start(tester);
    final l = app.localizations.current;
    app.router.go('/hosts');
    await settle(tester);
    await tap(tester, 'add-endpoint');
    expect(at(app), '/setup');
    expect(key('setup-where'), findsOneWidget);
    expect(find.text(l.setupIntro), findsNothing);
    expect(key('setup-skip'), findsNothing);
    await tap(tester, 'setup-local');
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles.single.isLocal, isTrue);
    await tap(tester, 'setup-continue');
    expect(at(app), '/hosts');

    // The form comes after the choice, and back from it is the choice.
    await tap(tester, 'add-endpoint');
    await tap(tester, 'setup-remote');
    await tap(tester, 'setup-link');
    expect(at(app), '/pair');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(key('setup-how'), findsOneWidget);
    await tap(tester, 'setup-link');
    await tap(tester, 'add-method-manual');
    await tester.enterText(key('endpoint-url'), 'http://127.0.0.1:4096');
    await tester.enterText(key('endpoint-secret'), 'pw');
    await tap(tester, 'save-endpoint');
    expect(at(app), '/hosts');
    expect(rig.repository.profiles, hasLength(2));

    // Neither visit was the first run's assistant.
    expect(app.setup!.pending, isTrue);
    await stop(tester);
    // The form looked for this computer's own agents, up to 5 seconds a time.
    await tester.pump(const Duration(seconds: 15));
  }, variant: desktop);

  testWidgets('SSH offers the access of a saved server', (tester) async {
    final app = await start(tester, size: const Size(390, 844));
    await tap(tester, 'setup-ssh');
    await tester.enterText(key('ssh-address'), 'desk.local');
    await tester.enterText(key('ssh-user'), 'me');
    await tester.enterText(key('ssh-password'), 'pw');
    await tap(tester, 'setup-search');
    prober.answers['codex'] = _ok;
    await tap(tester, 'ssh-confirm');
    await tap(tester, 'setup-use-codex');
    app.router.go('/hosts');
    await settle(tester);
    await tap(tester, 'add-endpoint');
    await tap(tester, 'setup-ssh');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await settle(tester);
    await tester.tap(find.textContaining('me@desk.local').last);
    await settle(tester);
    expect(key('ssh-saved-note'), findsOneWidget);
    prober.answers['claude'] = _ok;
    await tap(tester, 'setup-search');
    expect(key('setup-found'), findsOneWidget);
    expect(
      find.text(app.localizations.current.setupStateAdded),
      findsOneWidget,
    );

    // Another agent of that computer keeps the access when the first goes.
    await tap(tester, 'setup-use-claude');
    final hosts = app.hosts;
    expect(hosts.profiles, hasLength(2));
    await hosts.remove(hosts.profiles.first);
    await settle(tester);
    expect(key('setup-found'), findsOneWidget);

    // It moves, and what was found with the old address goes.
    final desk = hosts.profiles.single;
    await rig.repository.updateProfile(
      desk,
      label: desk.label,
      endpoint: Uri.parse('ssh://moved.local:22/'),
    );
    await hosts.load();
    await settle(tester);
    expect(key('setup-ssh'), findsOneWidget);
    expect(key('ssh-saved-note'), findsOneWidget);
    expect(find.textContaining('me@moved.local'), findsOneWidget);
    prober.asked.clear();
    await tap(tester, 'setup-search');
    expect(prober.asked.first.$1.host, 'moved.local');
    expect(key('setup-found'), findsOneWidget);

    // Removed, its access is not used any more.
    await hosts.remove(hosts.profiles.single);
    await settle(tester);
    expect(key('setup-ssh'), findsOneWidget);
    expect(key('ssh-saved-note'), findsNothing);
    expect(key('ssh-address'), findsOneWidget);
    prober.asked.clear();
    await tap(tester, 'setup-search');
    expect(prober.asked, isEmpty);
    expect(tester.takeException(), isNull);
    await stop(tester);
  }, variant: phone);

  testWidgets(
    'an access goes with its server also when the list cannot be read '
    'after that',
    (tester) async {
      final app = await start(tester, size: const Size(390, 844));
      await tap(tester, 'setup-ssh');
      await tester.enterText(key('ssh-address'), 'desk.local');
      await tester.enterText(key('ssh-user'), 'me');
      await tester.enterText(key('ssh-password'), 'pw');
      await tap(tester, 'setup-search');
      prober.answers['codex'] = _ok;
      await tap(tester, 'ssh-confirm');
      await tap(tester, 'setup-use-codex');
      app.router.go('/hosts');
      await settle(tester);
      await tap(tester, 'add-endpoint');
      await tap(tester, 'setup-ssh');
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await settle(tester);
      await tester.tap(find.textContaining('me@desk.local').last);
      await settle(tester);
      await tap(tester, 'setup-search');
      expect(key('setup-found'), findsOneWidget);

      rig.repository.failLoad = true;
      await app.hosts.remove(app.hosts.profiles.single);
      await settle(tester);
      expect(app.hosts.storageError, isTrue);
      expect(app.hosts.profiles, isEmpty);
      expect(key('setup-found'), findsNothing);
      expect(key('ssh-saved-note'), findsNothing);
      prober.asked.clear();
      await tap(tester, 'setup-search');
      expect(prober.asked, isEmpty);
      expect(tester.takeException(), isNull);
      await stop(tester);
    },
    variant: phone,
  );

  testWidgets('the form over the assistant leaves its bar alone', (
    tester,
  ) async {
    await start(tester, size: const Size(1000, 800));
    final place = tester.getRect(key('setup-how'));
    await tap(tester, 'setup-link');
    expect(key('pairing-link'), findsOneWidget);
    expect(key('workspace-back'), findsNothing);
    expect(tester.getRect(key('setup-how')), place);
    await stop(tester);
  }, variant: phone);

  testWidgets('a pairing link on the first start goes to its confirmation, '
      'then to the first chat', (tester) async {
    final app = await start(tester, link: Uri.parse('/pair'));
    expect(at(app), '/pair');
    expect(app.setup!.pending, isTrue);
    await tester.enterText(key('pairing-link'), 'fake-test-link');
    await tester.pump();
    await tap(tester, 'confirm-pairing');
    await tap(tester, 'save-pairing');
    expect(at(app), '/setup');
    expect(key('setup-ready'), findsOneWidget);
    await stop(tester);
  }, variant: phone);

  testWidgets('a server store that cannot be read is not a new start', (
    tester,
  ) async {
    rig.repository.failLoad = true;
    final app = await start(tester);
    expect(at(app), '/');
    expect(key('workspace-open-servers'), findsOneWidget);
    expect(app.setup!.pending, isTrue);
    await stop(tester);
  }, variant: desktop);

  Future<void> overSsh(WidgetTester tester) async {
    await tap(tester, 'setup-ssh');
    await tester.enterText(key('ssh-address'), 'desk.local');
    await tester.enterText(key('ssh-user'), 'me');
    await tester.enterText(key('ssh-password'), 'pw');
    await tap(tester, 'setup-search');
    await tap(tester, 'ssh-confirm');
  }

  testWidgets('an access refused on a new search is told where it was typed', (
    tester,
  ) async {
    final app = await start(tester, size: const Size(390, 844));
    await overSsh(tester);
    expect(key('setup-found'), findsOneWidget);
    prober.answers['codex'] = const EndpointAssessment(
      EndpointStatus.identityChanged,
    );
    await tap(tester, 'setup-again');
    expect(key('setup-found'), findsNothing);
    expect(find.text(app.localizations.current.sshChanged), findsOneWidget);
    await stop(tester);
  }, variant: phone);

  testWidgets('going elsewhere leaves no old results behind, and the first '
      'chat opens on the computer shown', (tester) async {
    for (final kind in prober.answers.keys.toList()) {
      prober.answers[kind] = const EndpointAssessment(
        EndpointStatus.harnessMissing,
      );
    }
    final app = await start(tester);
    await tap(tester, 'setup-local');
    await tap(tester, 'setup-elsewhere');
    await tap(tester, 'setup-ssh');
    await tap(tester, 'setup-back');
    await tap(tester, 'setup-back');
    expect(key('setup-where'), findsOneWidget);

    prober.answers['opencode'] = prober.answers['codex'] = _ok;
    await tap(tester, 'setup-local');
    await tap(tester, 'setup-use-opencode');
    await tap(tester, 'setup-back');
    await tap(tester, 'setup-remote');
    await overSsh(tester);
    expect(key('setup-continue'), findsNothing);
    await tap(tester, 'setup-use-codex');
    await tap(tester, 'setup-continue');
    await tap(tester, 'setup-start');
    expect(app.sessions!.selectedProfile!.isLocal, isFalse);
    await stop(tester);
  }, variant: desktop);

  testWidgets('Settings over the assistant stops what was being saved', (
    tester,
  ) async {
    final app = await start(tester);
    await tap(tester, 'setup-local');
    prober.hold = Completer();
    await tap(tester, 'setup-use-opencode');
    unawaited(app.router.push('/settings'));
    await settle(tester);
    prober.hold!.complete();
    prober.hold = null;
    await settle(tester);
    expect(at(app), '/settings');
    expect(rig.repository.profiles, isEmpty);
    app.router.pop();
    await settle(tester);
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles, hasLength(1));
    await stop(tester);
  }, variant: desktop);

  testWidgets('what another page stopped is not taken up on the way back', (
    tester,
  ) async {
    final app = await start(tester);
    await tap(tester, 'setup-local');
    prober.hold = Completer();
    await tap(tester, 'setup-use-opencode');
    unawaited(app.router.push('/settings'));
    await settle(tester);
    app.router.pop();
    await settle(tester);
    prober.hold!.complete();
    prober.hold = Completer();
    await settle(tester);
    expect(rig.repository.profiles, isEmpty);

    // A dialog over the whole app counts too.
    await tap(tester, 'setup-use-opencode');
    unawaited(
      showDialog<void>(
        context: tester.element(key('setup-found')),
        builder: (_) => const Dialog(child: Text('Over')),
      ),
    );
    await settle(tester);
    // Closed before the answer comes, it still counts.
    Navigator.of(tester.element(find.text('Over'))).pop();
    await settle(tester);
    expect(find.text('Over'), findsNothing);
    prober.hold!.complete();
    await settle(tester);
    expect(rig.repository.profiles, isEmpty);
    await stop(tester);
  }, variant: desktop);

  testWidgets('a list with parts unread is no empty one, and takes no more', (
    tester,
  ) async {
    rig.repository.partial = true;
    final app = await start(tester);
    expect(at(app), '/');
    expect(key('workspace-open-servers'), findsOneWidget);
    unawaited(app.router.push('/setup'));
    await settle(tester);
    await tap(tester, 'setup-local');
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles, isEmpty);
    rig.repository.partial = false;
    await tap(tester, 'setup-reload');
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles, hasLength(1));
    await stop(tester);
  }, variant: desktop);

  testWidgets('a save whose list could not be read is not made twice', (
    tester,
  ) async {
    final app = await start(tester);
    await tap(tester, 'setup-local');
    rig.repository.failLoad = true;
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles, hasLength(1));
    await tap(tester, 'setup-use-opencode');
    expect(rig.repository.profiles, hasLength(1));
    rig.repository.failLoad = false;
    await tap(tester, 'setup-reload');
    expect(key('setup-use-opencode'), findsNothing);
    expect(key('setup-continue'), findsOneWidget);
    expect(
      find.text(app.localizations.current.hostsProfileStorageError),
      findsNothing,
    );
    await stop(tester);
  }, variant: desktop);

  testWidgets('a link that arrives over the assistant leads to its last step', (
    tester,
  ) async {
    final app = await start(tester);
    app.router.go('/pair');
    await settle(tester);
    await tester.enterText(key('pairing-link'), 'fake-test-link');
    await tester.pump();
    await tap(tester, 'confirm-pairing');
    await tap(tester, 'save-pairing');
    expect(at(app), '/setup');
    expect(key('setup-ready'), findsOneWidget);
    await stop(tester);
  }, variant: phone);

  testWidgets('the tour starts only when asked, points at what is there and '
      'leaves with it', (tester) async {
    final app = await start(tester);
    final l = app.localizations.current;
    await tap(tester, 'setup-local');
    await tap(tester, 'setup-use-opencode');
    await tap(tester, 'setup-continue');
    await tap(tester, 'setup-tour');
    expect(key('tour-card'), findsOneWidget);
    expect(app.tour!.busy, isTrue);
    expect(find.text(l.tourConversations), findsOneWidget);
    expect(key('tour-back'), findsNothing);
    final seen = <String>[];
    while (key('tour-skip').evaluate().isNotEmpty) {
      await tester.tap(key('tour-next'));
      await settle(tester);
      for (final text in [
        l.tourNewChat,
        l.tourFolder,
        l.tourMessage,
        l.tourSend,
      ]) {
        if (find.text(text).evaluate().isNotEmpty) seen.add(text);
      }
    }
    expect(seen, [l.tourNewChat, l.tourFolder, l.tourMessage, l.tourSend]);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text(l.tourMessage), findsOneWidget);
    await tester.tap(key('tour-skip'));
    await settle(tester);
    expect(key('tour-card'), findsNothing);
    expect(app.tour!.busy, isFalse);

    // Again from Settings; another page takes the overlay with it.
    app.router.go('/settings');
    await settle(tester);
    await tester.scrollUntilVisible(
      key('settings_tour'),
      200,
      scrollable: find
          .descendant(
            of: key('settings_destinations'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tap(tester, 'settings_tour');
    expect(key('tour-card'), findsOneWidget);
    app.router.go('/hosts');
    await settle(tester);
    expect(key('tour-card'), findsNothing);
    expect(app.tour!.busy, isFalse);
    await stop(tester);
  }, variant: desktop);

  testWidgets('a phone starts the tour at its menu, with no motion when none '
      'is wanted', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await rig.save('a');
    final app = await start(tester, size: const Size(390, 844));
    expect(at(app), '/');
    expect(app.setup!.pending, isFalse, reason: 'a server is there');
    app.tour!.request();
    await tester.tap(key('workspace-new-chat'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(key('tour-card'), findsOneWidget);
    expect(sessionListDrawerOpen(tester), isFalse);
    await settle(tester);
    expect(tester.takeException(), isNull);
    // A tour with no chat to show itself on gives up by itself.
    await tester.tap(key('tour-skip'));
    await settle(tester);
    app.router.go('/hosts');
    await settle(tester);
    app.tour!.request();
    await tester.pump(app.tour!.patience);
    expect(app.tour!.busy, isFalse);
    await stop(tester);
  }, variant: phone);

  for (final locale in ['en', 'de', 'ar', 'ur']) {
    testWidgets('every step fits a narrow phone with large text in $locale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final handle = tester.ensureSemantics();
      final hosts = HostsController(
        repository: MemoryProfiles(),
        prober: prober,
        installer: _Installer(prober),
        harnesses: HarnessOptions([
          for (final (kind, name) in const [
            ('opencode', 'OpenCode'),
            ('codex', 'Codex'),
            ('claude', 'Claude Code'),
            ('antigravity', 'Antigravity'),
            ('omp', 'Oh My Pi'),
          ])
            HarnessOption(
              kind: kind,
              displayName: name,
              availability: HarnessAvailability.available,
              methods: const {
                HarnessConnectMethod.local,
                HarnessConnectMethod.ssh,
              },
              installCommand: 'curl -fsSL https://example.com/install | sh',
            ),
        ], defaultKind: 'opencode'),
      );
      addTearDown(hosts.dispose);
      await hosts.load();
      await tester.pumpWidget(
        ChangeNotifierProvider<HostsController>.value(
          value: hosts,
          child: MaterialApp(
            locale: Locale(locale),
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const SetupPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> fits() async {
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await fits();
      await tap(tester, 'setup-remote');
      await fits();
      await tap(tester, 'setup-ssh');
      await fits();
      await tap(tester, 'setup-back');
      await tap(tester, 'setup-back');
      await tap(tester, 'setup-local');
      await fits();
      // The app installs what it can, then only looks again.
      await tap(tester, 'setup-fix-codex');
      expect(key('harness-command'), findsOneWidget);
      await tap(tester, 'setup-install-codex');
      await tester.tap(key('install-confirm'));
      await settle(tester);
      await tester.tap(key('install-close'));
      await settle(tester);
      expect(key('setup-use-codex'), findsOneWidget);
      expect(hosts.profiles, isEmpty);
      await tap(tester, 'setup-use-opencode');
      await tap(tester, 'setup-continue');
      await fits();
      handle.dispose();
      await stop(tester);
    });
  }

  testWidgets('leaving while an agent is looked for drops the answer', (
    tester,
  ) async {
    prober.hold = Completer();
    final app = await start(tester);
    final l = app.localizations.current;
    await tap(tester, 'setup-local');
    expect(find.text(l.setupStateLooking), findsNWidgets(5));
    await tap(tester, 'setup-back');
    prober.hold!.complete();
    await settle(tester);
    expect(key('setup-where'), findsOneWidget);
    await stop(tester);
  }, variant: desktop);
}
