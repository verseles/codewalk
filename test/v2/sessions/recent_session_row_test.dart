import 'package:codewalk/features/sessions/project_icon_view.dart';
import 'package:codewalk/features/sessions/recent_sessions_section.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _host = HostId('h');
const _harness = HarnessRef(_host, HarnessInstanceId('h'));

SessionSummary _row(String directory) => SessionSummary(
  info: SessionInfo(
    ref: SessionRef(_harness.host, _harness.harness, 'ses_one'),
    lineage: const SessionLineage(),
    title: 'One',
    ownership: const OwnershipInfo.unknown(reason: 'not observed'),
    project: ProjectRef(_host, directory),
  ),
  updatedAt: DateTime.utc(2026, 12, 15),
);

Future<void> _pump(WidgetTester tester, {Uri? icon}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: Scaffold(
      body: SizedBox(
        width: 300,
        child: RecentSessionRow(
          row: _row('/work/alpha'),
          running: false,
          emphasized: false,
          onTap: () {},
          projectIcon: icon,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('a project with an icon shows it in place of its name (#613)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      icon: Uri.parse(
        'data:image/svg+xml,%3Csvg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"/%3E',
      ),
    );
    expect(find.byType(ProjectIconView), findsOneWidget);
    expect(find.text('alpha'), findsNothing);
    // The project's name is still what a screen reader hears.
    expect(find.bySemanticsLabel(RegExp('alpha')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a project without an icon keeps its name chip (#613)', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.byType(ProjectIconView), findsNothing);
    expect(find.text('alpha'), findsOneWidget);
  });
}
