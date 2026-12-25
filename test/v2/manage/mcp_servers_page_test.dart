import 'dart:async';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/manage/manage_screen.dart';
import 'package:codewalk/features/manage/mcp_servers_page.dart';
import 'package:codewalk/features/manage/mcp_sign_in_dialog.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import 'manage_support.dart';

class _Feed implements SessionCatalogChanges {
  final _signals = StreamController<SessionCatalogSignal>.broadcast();
  bool closed = false;
  @override
  Stream<SessionCatalogSignal> get signals => _signals.stream;
  void add(SessionCatalogSignal signal) => _signals.add(signal);
  @override
  void close() => closed = true;
}

void main() {
  final l10n = lookupV2Localizations(const Locale('en'));
  const address = 'http://127.0.0.1:1455/cb?code=SENTINEL&state=s1';
  late HostsController hosts;
  late MemoryProfiles repository;
  late FakeManage manage;
  late List<Uri> launched;

  Future<FakeMcp> open(
    WidgetTester tester,
    List<McpServer> rows, {
    SessionCatalogChanges? feed,
    Size size = const Size(390, 844),
    double scale = 1,
    Locale? locale,
    bool kept = false,
  }) async {
    (hosts, repository) = await manageHosts();
    addTearDown(hosts.dispose);
    manage = FakeManage(mcp: FakeMcp(rows));
    if (kept) manage.offered = {...manage.offered, ManageCapabilities.mcpKept};
    launched = [];
    await pumpManage(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => unawaited(
            showManageScreen(
              context,
              builder: (_) => McpServersPage(
                hosts: hosts,
                manage: manage,
                profile: manageProfile,
                version: '2.6.7',
                directory: '/work/alpha',
                events: feed == null ? null : (_, _) async => feed,
                launcher: (uri) async {
                  launched.add(uri);
                  return true;
                },
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
      size: size,
      scale: scale,
      locale: locale,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return manage.mcp;
  }

  Finder button(String action, String name) =>
      find.byKey(ValueKey('manage-mcp-$action-$name'));
  final field = find.byKey(const ValueKey('mcp-sign-in-address'));
  final send = find.byKey(const ValueKey('mcp-sign-in-send'));

  final waiting = mcpServer(
    'docs',
    status: McpServerStatus.needsSignIn,
    signIn: McpSignInSupport.browser,
  );

  Future<FakeMcp> signIn(WidgetTester tester, {Size? size}) async {
    final port = await open(tester, [
      waiting,
    ], size: size ?? const Size(390, 844));
    await tester.tap(button('sign-in', 'docs'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return port;
  }

  testWidgets('says how long a choice lasts on this server (#725)', (
    tester,
  ) async {
    await open(tester, [waiting]);
    expect(find.text(l10n.manageMcpNote), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await open(tester, [waiting], kept: true);
    expect(find.text(l10n.manageMcpKeptNote), findsOneWidget);
    expect(find.text(l10n.manageMcpNote), findsNothing);
  });

  testWidgets('each state has its words and its actions', (tester) async {
    await open(tester, [
      mcpServer('a', title: 'Alpha docs'),
      mcpServer('b', status: McpServerStatus.starting),
      mcpServer('c', status: McpServerStatus.disabled),
      mcpServer('d', status: McpServerStatus.failed, problem: 'no route'),
      waiting,
      mcpServer(
        'f',
        status: McpServerStatus.needsSignIn,
        signIn: McpSignInSupport.elsewhere,
      ),
    ], size: const Size(800, 1600));
    expect(find.text('Server A · alpha'), findsOneWidget);
    expect(find.text(l10n.manageMcpNote), findsOneWidget);
    expect(find.text('Alpha docs'), findsOneWidget);
    expect(find.text('no route'), findsOneWidget);
    expect(find.text(l10n.manageMcpElsewhere), findsOneWidget);
    for (final (name, actions) in [
      ('a', {'disconnect'}),
      ('b', {'disconnect'}),
      ('c', {'connect'}),
      ('d', {'connect'}),
      ('docs', {'sign-in'}),
      ('f', <String>{}),
    ]) {
      for (final action in ['connect', 'disconnect', 'sign-in', 'sign-out']) {
        expect(
          button(action, name),
          actions.contains(action) ? findsOneWidget : findsNothing,
          reason: '$action $name',
        );
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('connecting is followed without a stream', (tester) async {
    final port = await open(tester, [
      mcpServer('a', status: McpServerStatus.disabled),
    ]);
    port.onAction = (_, _) =>
        port.rows = [mcpServer('a', status: McpServerStatus.starting)];
    await tester.tap(button('connect', 'a'));
    await tester.pump();
    await tester.pump();
    expect(port.sent, ['connect a']);
    expect(find.text(l10n.manageMcpStarting), findsOneWidget);
    final reads = port.reads;
    port.rows = [mcpServer('a')];
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(port.reads, reads + 1);
    expect(find.text(l10n.manageMcpConnected), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(port.reads, reads + 1);
  });

  testWidgets('with a live stream the server tells and no clock asks', (
    tester,
  ) async {
    final feed = _Feed();
    final port = await open(tester, [
      mcpServer('a', status: McpServerStatus.starting),
    ], feed: feed);
    feed.add(const SessionCatalogConnection(true));
    await tester.pump();
    final reads = port.reads;
    await tester.pump(const Duration(minutes: 1));
    expect(port.reads, reads);
    feed.add(const SessionCatalogChanged());
    await tester.pump();
    expect(port.reads, reads);
    port.rows = [mcpServer('a')];
    feed.add(const McpServersChanged());
    await tester.pump();
    await tester.pump();
    expect(find.text(l10n.manageMcpConnected), findsOneWidget);

    // Once it drops, the clock is back.
    port.rows = [mcpServer('a', status: McpServerStatus.starting)];
    feed.add(const McpServersChanged());
    await tester.pump();
    feed.add(const SessionCatalogConnection(false));
    await tester.pump();
    final before = port.reads;
    await tester.pump(const Duration(seconds: 4));
    expect(port.reads, before + 1);
    await tester.tap(find.byKey(const ValueKey('manage-close')));
    await tester.pumpAndSettle();
    expect(feed.closed, isTrue);
  });

  testWidgets('signing out tells what it reaches and removes what it showed', (
    tester,
  ) async {
    final port = await open(tester, [
      mcpServer(
        'a',
        signIn: McpSignInSupport.elsewhere,
        accounts: [
          McpAccount(id: 'c1', sharedWith: ['Gateway']),
          McpAccount(id: 'c2'),
        ],
      ),
    ]);
    port.onAction = (_, _) =>
        port.rows = [mcpServer('a', status: McpServerStatus.needsSignIn)];
    await tester.tap(button('sign-out', 'a'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.manageMcpSignOutTitle('a')), findsOneWidget);
    expect(find.text(l10n.manageMcpSignOutBody), findsOneWidget);
    expect(find.text(l10n.manageMcpSharedWith('Gateway')), findsOneWidget);
    expect(find.text(l10n.manageMcpBackElsewhere), findsOneWidget);
    expect(port.sent, isEmpty);
    await tester.tap(find.byKey(const ValueKey('manage-confirm')));
    await tester.pumpAndSettle();
    expect(port.sent, ['sign-out c1,c2']);
    expect(button('sign-out', 'a'), findsNothing);
    expect(find.byKey(const ValueKey('manage-problem')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a sign-in names its site, takes the address and closes', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final port = await signIn(tester);
    expect(find.text(l10n.manageMcpOpens('login.test')), findsOneWidget);
    expect(find.text('Terms apply'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mcp-sign-in-open')));
    await tester.pump();
    expect(launched.single.host, 'login.test');

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': address} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final input = tester.widget<TextField>(field);
    expect(input.obscureText, isTrue);
    expect(input.autocorrect, isFalse);
    expect(input.enableSuggestions, isFalse);
    expect(input.enableIMEPersonalizedLearning, isFalse);
    expect(input.autofillHints, isNull);
    expect(input.restorationId, isNull);
    await tester.tap(find.byKey(const ValueKey('mcp-sign-in-paste')));
    await tester.pump();
    expect(input.controller!.text, address);
    port.finishGate = Completer();
    await tester.ensureVisible(send);
    await tester.tap(send);
    expect(input.controller!.text, isEmpty);
    await tester.pump();
    expect(port.addresses, [address]);
    expect(find.textContaining('SENTINEL', findRichText: true), findsNothing);
    expect(
      tester.getSemantics(find.byType(McpSignInDialog)).toStringDeep(),
      isNot(contains('SENTINEL')),
    );
    port.rows = [mcpServer('docs')];
    port.state = McpSignInState.complete;
    port.finishGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(McpSignInDialog), findsNothing);
    expect(find.text(l10n.manageMcpConnected), findsOneWidget);
    expect(port.sent, ['sign-in docs']);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a wrong address is refused here and cleared', (tester) async {
    final port = await signIn(tester);
    await tester.enterText(field, 'https://example.com/?code=1&state=other');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(find.text(l10n.manageMcpAddressWrong), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(port.addresses, isEmpty);
    port.finished = ManageOutcome.refused;
    await tester.enterText(field, address);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump();
    expect(find.text(l10n.manageMcpAddressRefused), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a clipboard the platform refuses leaves the field', (
    tester,
  ) async {
    await signIn(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? throw PlatformException(code: 'denied')
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('mcp-sign-in-paste')));
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an older server says where it can be finished before opening', (
    tester,
  ) async {
    final port = await open(tester, [waiting]);
    port.started = (
      result: const ManageResult(ManageOutcome.done),
      attempt: signInAttempt(takesReturnAddress: false),
    );
    await tester.tap(button('sign-in', 'docs'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.manageMcpHereOnly), findsOneWidget);
    expect(field, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancel and back end it; a tap outside does not', (tester) async {
    final port = await signIn(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(McpSignInDialog), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mcp-sign-in-cancel')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(port.sent, ['sign-in docs', 'cancel con_1']);
    expect(find.byType(McpServersPage), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(button('sign-in', 'docs'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(port.sent.last, 'cancel con_1');
    // Leaving everything at once cancels before the connection closes.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(button('sign-in', 'docs'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    port.sent.clear();
    await tester.pumpWidget(const SizedBox());
    expect(port.sent, ['cancel con_1']);
    expect(manage.sources.single.closed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another password ends the sign-in', (tester) async {
    await signIn(tester);
    repository.secrets['profile_a'] = 'second';
    await hosts.load();
    await tester.pump();
    expect(find.text(l10n.manageMcpSignInFailed), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a refused start says why', (tester) async {
    final port = await open(tester, [waiting]);
    port.started = (
      result: const ManageResult(ManageOutcome.refused, detail: 'port in use'),
      attempt: null,
    );
    await tester.tap(button('sign-in', 'docs'));
    await tester.pumpAndSettle();
    expect(find.text('${l10n.manageMcpNotBegun}\nport in use'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, scale, locale) in [
    (const Size(320, 640), 2.0, const Locale('fr')),
    (const Size(390, 844), 1.0, const Locale('ar')),
    (const Size(1200, 800), 1.0, const Locale('hi')),
  ]) {
    testWidgets('fits $size at ${scale}x in $locale', (tester) async {
      final port = await open(
        tester,
        [
          mcpServer(
            'docs',
            status: McpServerStatus.needsSignIn,
            signIn: McpSignInSupport.browser,
            problem: 'https://${'long.' * 60}test failed',
            accounts: [
              McpAccount(id: 'c', sharedWith: ['Other']),
            ],
          ),
        ],
        size: size,
        scale: scale,
        locale: locale,
      );
      await tester.scrollUntilVisible(
        button('sign-in', 'docs'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(button('sign-in', 'docs'));
      await tester.pumpAndSettle();
      await tester.tap(button('sign-in', 'docs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(field, findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(port.sent, ['sign-in docs']);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
