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

const _identity = EndpointIdentity(
  fingerprint: 'SHA256:abcdef',
  proof: 'ssh-ed25519 QUJD',
);

/// A server over SSH: it answers once its identity was confirmed.
final class _SshProber implements EndpointProber {
  final asked = <(Uri, SshAccess)>[];
  final kinds = <String?>[];
  bool offline = false;
  EndpointAssessment then = const EndpointAssessment(
    EndpointStatus.compatible,
    version: '0.173.0',
  );

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    final access = SshAccess.decode(secret);
    asked.add((endpoint, access));
    kinds.add(harnessKind);
    return FakeProbeTask(
      Future.value(
        offline
            ? const EndpointAssessment(EndpointStatus.unreachable)
            : access.identity == _identity.proof
            ? then
            : const EndpointAssessment(
                EndpointStatus.identityUnconfirmed,
                identity: _identity,
              ),
      ),
    );
  }
}

void main() {
  late MemoryProfiles profiles;
  late _SshProber prober;
  late HostsController hosts;
  late int done;

  Finder key(String name) => find.byKey(ValueKey(name));

  /// The add screen, opened anew.
  Future<void> show(WidgetTester tester, {Locale? locale}) async {
    await tester.pumpWidget(const SizedBox());
    final pairing = PairingController(
      hosts: hosts,
      pairing: FakePairing(),
      qr: FakeQrInput(),
    );
    addTearDown(pairing.dispose);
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
              child: AddServerPanel(onDone: () => done++),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, {Size? size, Locale? locale}) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    done = 0;
    profiles = MemoryProfiles();
    prober = _SshProber();
    hosts = HostsController(
      repository: profiles,
      prober: prober,
      harnesses: HarnessOptions(const [
        HarnessOption(
          kind: 'desk',
          displayName: 'Desk',
          availability: HarnessAvailability.available,
          methods: {HarnessConnectMethod.ssh},
        ),
        HarnessOption(
          kind: 'lamp',
          displayName: 'Lamp',
          availability: HarnessAvailability.available,
          methods: {HarnessConnectMethod.ssh},
          runsProjectHooks: true,
        ),
      ], defaultKind: 'desk'),
    );
    addTearDown(hosts.dispose);
    await hosts.load();
    await show(tester, locale: locale);
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pump();
    await tester.tap(key(name));
    await tester.pump();
    await tester.pump();
  }

  Future<void> fill(WidgetTester tester) async {
    await tester.enterText(key('ssh-address'), ' desk.local ');
    await tester.enterText(key('ssh-user'), 'me');
    await tester.enterText(key('ssh-password'), 'p4ss "word"');
  }

  testWidgets('asks for an address and a sign-in, never a link or a URL', (
    tester,
  ) async {
    await open(tester);
    for (final absent in ['pairing-link', 'endpoint-url', 'endpoint-secret']) {
      expect(key(absent), findsNothing);
    }
    await tap(tester, 'save-endpoint');
    expect(prober.asked, isEmpty);
    expect(find.text('Required'), findsOneWidget);
  });

  testWidgets('saves nothing until the user recognizes the server', (
    tester,
  ) async {
    await open(tester);
    await fill(tester);
    await tap(tester, 'save-endpoint');
    expect(find.text('SHA256:abcdef'), findsOneWidget);
    expect(profiles.profiles, isEmpty);
    expect(key('save-endpoint-anyway'), findsNothing);
    expect(prober.asked.single.$1, Uri.parse('ssh://desk.local:22/'));
    expect(prober.kinds.single, 'desk');

    await tap(tester, 'ssh-confirm');
    expect(done, 1);
    final saved = profiles.profiles.single;
    expect(saved.endpoint, Uri.parse('ssh://desk.local:22/'));
    expect((saved.label, saved.harnessKind), ('desk.local', 'desk'));
    final credential = profiles.credentials[saved.id]!;
    expect(credential.kind, EndpointAuthKind.sshLogin);
    final access = SshAccess.decode(credential.secret);
    expect((access.user, access.password), ('me', 'p4ss "word"'));
    expect(access.identity, _identity.proof);
  });

  testWidgets('says before it is added when project hooks run unasked (#643)', (
    tester,
  ) async {
    await open(tester);
    expect(key('project-hooks-note'), findsNothing);
    await tap(tester, 'add-harness');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lamp').last);
    await tester.pumpAndSettle();
    expect(key('project-hooks-note'), findsOneWidget);
  });

  testWidgets('another harness uses the access of a saved server (#711)', (
    tester,
  ) async {
    await open(tester);
    Finder saved() => find.byWidgetPredicate(
      (w) =>
          w is DropdownButtonFormField<String> &&
          '${w.key}'.contains('ssh-saved'),
    );
    expect(saved(), findsNothing);
    await fill(tester);
    await tap(tester, 'save-endpoint');
    await tap(tester, 'ssh-confirm');
    expect(done, 1);
    // A second one, so the choices do not empty once the first is used.
    await show(tester);
    await fill(tester);
    await tester.enterText(key('ssh-address'), 'other.local');
    await tap(tester, 'save-endpoint');
    await tap(tester, 'ssh-confirm');
    expect(done, 2);
    await show(tester);
    // Not for the harness that server already is.
    expect(saved(), findsNothing);
    await tap(tester, 'add-harness');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lamp').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(saved());
    await tester.tap(saved());
    await tester.pumpAndSettle();
    await tester.tap(find.text('desk.local · me@desk.local').last);
    await tester.pumpAndSettle();
    // The secret is never put in a field.
    expect(key('ssh-saved-note'), findsOneWidget);
    expect(key('ssh-password'), findsNothing);
    expect(find.textContaining('p4ss'), findsNothing);
    // It fails, and then the server it came from moves: nothing found with the
    // old address stays, and the new one is used.
    final working = prober.then;
    prober.then = const EndpointAssessment(EndpointStatus.harnessMissing);
    await tap(tester, 'save-endpoint');
    expect(find.textContaining('was not found there'), findsOneWidget);
    final moved = Uri.parse('ssh://moved.local:22/');
    final desk = profiles.profiles.first;
    await profiles.updateProfile(desk, label: desk.label, endpoint: moved);
    await hosts.load();
    await tester.pumpAndSettle();
    expect(find.textContaining('was not found there'), findsNothing);
    expect(find.text('desk.local · me@moved.local'), findsOneWidget);
    prober.then = working;
    // The server was recognized before: it is not asked again.
    prober.asked.clear();
    await tap(tester, 'save-endpoint');
    expect(key('ssh-confirm'), findsNothing);
    expect(done, 3);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(prober.asked.single.$2.identity, _identity.proof);
    expect(prober.kinds.last, 'lamp');
    final [first, _, second] = profiles.profiles;
    expect(second.endpoint, first.endpoint);
    expect(second.harnessKind, 'lamp');
    expect(
      profiles.credentials[second.id]!.secret,
      profiles.credentials[first.id]!.secret,
    );
  });

  testWidgets('a confirmation counts only for what was typed then', (
    tester,
  ) async {
    await open(tester);
    prober.then = const EndpointAssessment(EndpointStatus.harnessMissing);
    await fill(tester);
    await tap(tester, 'save-endpoint');
    await tap(tester, 'ssh-confirm');
    expect(prober.asked.last.$2.identity, _identity.proof);
    expect(find.textContaining('was not found there'), findsOneWidget);
    expect(profiles.profiles, isEmpty);
    await tester.enterText(key('ssh-address'), 'other.local');
    await tap(tester, 'save-endpoint');
    expect(prober.asked.last.$2.identity, isNull);
    expect(key('ssh-identity'), findsOneWidget);
  });

  testWidgets('a server that changed, or a key that does not open, cannot be '
      'saved anyway', (tester) async {
    await open(tester);
    await fill(tester);
    await tap(tester, 'save-endpoint');
    for (final status in [
      EndpointStatus.identityChanged,
      EndpointStatus.credentialUnusable,
    ]) {
      prober.then = EndpointAssessment(status, identity: _identity);
      if (key('ssh-confirm').evaluate().isNotEmpty) {
        await tap(tester, 'ssh-confirm');
      } else {
        await tap(tester, 'save-endpoint');
      }
      expect(key('save-endpoint-anyway'), findsNothing);
      expect(key('ssh-identity'), findsNothing);
    }
    expect(profiles.profiles, isEmpty);
  });

  testWidgets('a server nobody recognized is not saved, not even offline', (
    tester,
  ) async {
    await open(tester);
    prober.offline = true;
    await fill(tester);
    await tap(tester, 'save-endpoint');
    expect(key('save-endpoint'), findsOneWidget);
    expect(key('save-endpoint-anyway'), findsNothing);
    const access = SshAccess.password(user: 'me', password: 'x');
    final found = await hosts.probe(
      Uri.parse('ssh://desk.local'),
      access.encode(),
    );
    Future<bool> save(SshAccess access) => hosts.addCredential(
      Uri.parse('ssh://desk.local'),
      '',
      EndpointCredential(
        kind: EndpointAuthKind.sshLogin,
        secret: access.encode(),
      ),
      found!,
      harnessKind: 'desk',
      acceptFailure: true,
    );
    expect(await save(access), isFalse);
    expect(profiles.profiles, isEmpty);
  });

  testWidgets('what does not fit a saved sign-in is said on its field', (
    tester,
  ) async {
    await open(tester);
    await fill(tester);
    await tester.enterText(key('ssh-password'), 'a\u007fb');
    await tap(tester, 'save-endpoint');
    expect(prober.asked, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Private key'));
    await tester.pump();
    await tester.enterText(key('ssh-private-key'), 'x' * 17000);
    await tap(tester, 'save-endpoint');
    expect(prober.asked, isEmpty);
    expect(find.textContaining('cannot be read'), findsOneWidget);
  });

  testWidgets('signs in with a pasted private key', (tester) async {
    await open(tester);
    await fill(tester);
    await tester.tap(find.text('Private key'));
    await tester.pump();
    expect(key('ssh-password'), findsNothing);
    await tester.enterText(
      key('ssh-private-key'),
      '\n-----BEGIN X-----\nQUJD\n-----END X-----\n\n',
    );
    await tester.enterText(key('ssh-passphrase'), 'open');
    await tap(tester, 'save-endpoint');
    await tap(tester, 'ssh-confirm');
    final access = SshAccess.decode(profiles.credentials.values.single.secret);
    expect(access.privateKey, '-----BEGIN X-----\nQUJD\n-----END X-----\n');
    expect((access.passphrase, access.password), ('open', null));
  });

  for (final locale in const [Locale('de'), Locale('ar'), Locale('ru')]) {
    testWidgets('fits a small phone in $locale', (tester) async {
      await open(tester, size: const Size(320, 900), locale: locale);
      await fill(tester);
      await tap(tester, 'save-endpoint');
      expect(key('ssh-identity'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
