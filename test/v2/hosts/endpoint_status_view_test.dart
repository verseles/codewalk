import 'package:codewalk/features/hosts/endpoint_status_view.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _show(WidgetTester tester, EndpointStatus status) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: EndpointStatusView(assessment: EndpointAssessment(status)),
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
        'Connecting to a server is not available in the browser yet. '
        'Use the CodeWalk app for Android, Linux, Windows or macOS.';
    expect(find.text(sentence), findsOneWidget);
    expect(find.byType(Chip), findsNothing);
    expect(tester.getSize(find.text(sentence)).height, greaterThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('other statuses keep their chip', (tester) async {
    await _show(tester, EndpointStatus.compatible);
    expect(find.byType(Chip), findsOneWidget);
  });
}
