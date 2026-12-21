import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/hosts/endpoint_health_view.dart';
import 'package:codewalk/features/hosts/endpoint_status_view.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _show(
  WidgetTester tester,
  EndpointStatus status, {
  EndpointDetail? detail,
  String? origin,
  String? harnessName,
}) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: EndpointStatusView(
          assessment: EndpointAssessment(status, detail: detail),
          pageOrigin: () => origin,
          harnessName: harnessName ?? 'the harness',
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the browser sentence wraps whole on a phone, outside a chip', (
    tester,
  ) async {
    await _show(tester, EndpointStatus.unsupportedPlatform);
    const sentence =
        'This browser blocks plain HTTP from a secure page. Use an https:// '
        'address for this server, or the CodeWalk app for Android, Linux, '
        'Windows or macOS.';
    expect(find.text(sentence), findsOneWidget);
    expect(find.byType(Chip), findsNothing);
    expect(tester.getSize(find.text(sentence)).height, greaterThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('in a browser, an unreachable server names the CORS command', (
    tester,
  ) async {
    await _show(
      tester,
      EndpointStatus.unreachable,
      origin: 'https://codewalk.verseles.com',
    );
    expect(
      find.textContaining(
        'opencode service set cors https://codewalk.verseles.com',
      ),
      findsOneWidget,
    );
    expect(find.byType(Chip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a harness signed out and unsupported servers say what to do', (
    tester,
  ) async {
    const harness = 'Codex';
    final l = await V2Localizations.delegate.load(const Locale('en'));
    await _show(tester, EndpointStatus.harnessSignedOut, harnessName: harness);
    expect(find.text(l.sshHarnessSignedOut(harness)), findsOneWidget);
    expect(find.textContaining(harness), findsOneWidget);
    expect(find.byType(Chip), findsNothing);
    for (final (detail, text) in [
      (EndpointDetail.unsupportedSystem, l.sshUnsupportedServer(harness)),
      (EndpointDetail.cannotKeepRunning, l.sshCannotDetach(harness)),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: EndpointStatusView(
              assessment: EndpointAssessment(
                EndpointStatus.unsupportedPlatform,
                detail: detail,
              ),
              pageOrigin: () => null,
              harnessName: harness,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(text), findsOneWidget);
      expect(find.byType(Chip), findsNothing);
    }
  });

  testWidgets('other statuses keep their chip', (tester) async {
    await _show(tester, EndpointStatus.compatible);
    expect(find.byType(Chip), findsOneWidget);
    // Natively, an unreachable server keeps its short chip.
    await _show(tester, EndpointStatus.unreachable);
    expect(find.byType(Chip), findsOneWidget);
  });

  test('an offline server names the CORS command only in a browser', () async {
    final l = await V2Localizations.delegate.load(const Locale('en'));
    const view = EndpointHealthView(
      assessment: EndpointAssessment(EndpointStatus.unreachable),
    );
    expect(
      endpointHealthReason(
        l,
        view,
        pageOrigin: () => 'https://codewalk.verseles.com',
      ),
      contains('opencode service set cors https://codewalk.verseles.com'),
    );
    expect(
      endpointHealthReason(l, view, pageOrigin: () => null),
      l.hostsTransportHelp,
    );
  });

  test('a health reason names the server harness', () async {
    final l = await V2Localizations.delegate.load(const Locale('en'));
    const view = EndpointHealthView(
      assessment: EndpointAssessment(
        EndpointStatus.unsupportedPlatform,
        detail: EndpointDetail.unsupportedSystem,
      ),
    );
    expect(
      endpointHealthReason(l, view, harnessName: 'Codex'),
      l.sshUnsupportedServer('Codex'),
    );
  });
}
