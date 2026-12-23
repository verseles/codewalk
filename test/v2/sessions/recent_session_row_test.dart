import 'package:codewalk/features/sessions/project_icon_view.dart';
import 'package:codewalk/features/sessions/recent_sessions_section.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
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

final _icon = Uri.parse(
  'data:image/svg+xml,%3Csvg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"/%3E',
);

final _surface = ValueKey(
  'recent-surface-${_row('/work/alpha').info.ref.storageKey}',
);

Future<void> _pump(
  WidgetTester tester, {
  Uri? icon,
  Size window = const Size(390, 800),
  double scale = 1,
  bool selected = false,
  bool nameOnLongPress = true,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(size: window, textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            child: RecentSessionRow(
              row: _row('/work/alpha'),
              selected: selected,
              onTap: () {},
              projectIcon: icon,
              nameOnLongPress: nameOnLongPress,
            ),
          ),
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
    await _pump(tester, icon: _icon);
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

  for (final (width, height) in const [(390.0, 48.0), (1280.0, 40.0)]) {
    testWidgets('a row is $height dp tall at $width (#666)', (tester) async {
      await _pump(tester, window: Size(width, 800));
      final row = find.byType(RecentSessionRow);
      expect(tester.getSize(row), Size(300, height));
      expect(
        tester.getCenter(find.text('One')).dy,
        closeTo(tester.getCenter(row).dy, 0.5),
      );
      // Large text grows the row instead of being cut.
      await _pump(tester, window: Size(width, 800), scale: 3);
      expect(tester.getSize(row).height, greaterThan(height));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the session on screen is filled and says so (#666)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester);
    expect(
      tester.widget<Material>(find.byKey(_surface)).color,
      Colors.transparent,
    );
    expect(
      tester.getSemantics(find.text('One')),
      isSemantics(isSelected: false),
    );
    await _pump(tester, selected: true);
    final theme = Theme.of(tester.element(find.text('One')));
    expect(
      tester.widget<Material>(find.byKey(_surface)).color,
      theme.surfaceTokens.selectedSurface,
    );
    final title = tester.widget<Text>(find.text('One')).style!;
    expect(title.color, theme.colorScheme.primary);
    expect(title.fontWeight, FontWeight.w600);
    expect(
      tester.getSemantics(find.text('One')),
      isSemantics(isSelected: true),
    );
    semantics.dispose();
  });

  testWidgets('the project name shows on hover, and on a long press only '
      'where no menu opens (#666)', (tester) async {
    await _pump(tester, icon: _icon, nameOnLongPress: false);
    await tester.longPress(find.byType(ProjectIconView));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(ProjectIconView)));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsOneWidget);
    await mouse.moveTo(const Offset(380, 700));
    await tester.pumpAndSettle();
    expect(find.text('alpha'), findsNothing);

    await _pump(tester, icon: _icon);
    await tester.longPress(find.byType(ProjectIconView));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('alpha'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });
}
