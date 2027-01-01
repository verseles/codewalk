import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/hosts/endpoint_health_view.dart';
import 'package:codewalk/features/hosts/endpoint_status_view.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  group('on this computer (#763)', () {
    const lamp = HarnessOption(
      kind: 'lamp',
      displayName: 'Lamp',
      availability: HarnessAvailability.available,
      minimumVersion: '1.2.3',
      installCommand: 'curl https://lamp.example/install | sh',
      updateCommand: 'lamp update',
    );

    Future<void> show(
      WidgetTester tester,
      EndpointAssessment assessment, {
      HarnessOption? option = lamp,
      bool local = true,
    }) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: EndpointStatusView(
            assessment: assessment,
            harnessName: 'Lamp',
            option: option,
            local: local,
          ),
        ),
      ),
    );

    testWidgets('a missing or old one names its own command, to copy', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      for (final local in [true, false]) {
        for (final (status, text, command) in [
          (
            EndpointStatus.harnessMissing,
            'To install Lamp, run:',
            lamp.installCommand!,
          ),
          (
            EndpointStatus.belowMinimum,
            'Update Lamp to 1.2.3 or newer:',
            lamp.updateCommand!,
          ),
        ]) {
          await show(tester, EndpointAssessment(status), local: local);
          expect(find.text(text), findsOneWidget);
          expect(find.text(command), findsOneWidget);
          expect(find.textContaining('opencode'), findsNothing);
          await tester.tap(find.byKey(const ValueKey('harness-command-copy')));
          expect(copied.removeLast(), command);
        }
      }
      // One without a command to name says only what happened.
      await show(
        tester,
        const EndpointAssessment(EndpointStatus.harnessMissing),
        option: null,
      );
      expect(find.text('Lamp was not found on this computer.'), findsOneWidget);
      expect(find.byKey(const ValueKey('harness-command')), findsNothing);
      expect(find.textContaining('opencode'), findsNothing);
    });

    testWidgets('commands of this computer are not those of a server', (
      tester,
    ) async {
      const desk = HarnessOption(
        kind: 'lamp',
        displayName: 'Lamp',
        availability: HarnessAvailability.available,
        minimumVersion: '1.2.3',
        installCommand: 'there install',
        updateCommand: 'there update',
        localInstallCommand: 'here install',
        localUpdateCommand: 'here update',
      );
      for (final local in [true, false]) {
        for (final (status, what) in [
          (EndpointStatus.harnessMissing, 'install'),
          (EndpointStatus.belowMinimum, 'update'),
        ]) {
          await show(
            tester,
            EndpointAssessment(status),
            option: desk,
            local: local,
          );
          expect(
            find.text('${local ? 'here' : 'there'} $what'),
            findsOneWidget,
          );
        }
      }
    });

    testWidgets('a service that cannot start shows what it said', (
      tester,
    ) async {
      await show(
        tester,
        const EndpointAssessment(
          EndpointStatus.serviceFailed,
          message: 'port 1 is taken',
        ),
      );
      expect(
        find.text('Lamp could not start on this computer.'),
        findsOneWidget,
      );
      expect(find.text('port 1 is taken'), findsOneWidget);
    });

    test('no failure speaks of an address, a network or a server', () async {
      final l = await V2Localizations.delegate.load(const Locale('en'));
      for (final (status, detail) in [
        (EndpointStatus.unreachable, null),
        (EndpointStatus.harnessMissing, null),
        (EndpointStatus.harnessSignedOut, null),
        (EndpointStatus.serviceFailed, null),
        (EndpointStatus.serviceUnavailable, null),
        (EndpointStatus.serviceUnavailable, EndpointDetail.serviceDisabled),
      ]) {
        final text = endpointHealthReason(
          l,
          EndpointHealthView(
            assessment: EndpointAssessment(status, detail: detail),
          ),
          pageOrigin: () => null,
          harnessName: 'Lamp',
          local: true,
        );
        expect(text, contains('Lamp'), reason: '$status $detail');
        expect(text, isNot(matches('URL|VPN|server')), reason: '$status');
      }
    });

    test('one that is only stopped is no failure', () async {
      final l = await V2Localizations.delegate.load(const Locale('en'));
      const view = EndpointHealthView(
        assessment: EndpointAssessment(
          EndpointStatus.serviceUnavailable,
          detail: EndpointDetail.notStarted,
        ),
      );
      expect(view.status, EndpointHealthStatus.stopped);
      expect(healthStatusText(l, view.status), 'Not running');
      expect(endpointHealthReason(l, view, local: true), isNull);
    });
  });
}
