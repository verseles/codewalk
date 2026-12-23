import 'package:codewalk/features/sessions/project_context_list.dart';
import 'package:codewalk/features/sessions/project_icon_view.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a menu with several entries fits large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final chosen = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: ProjectContextRow(
            directory: '/app',
            active: true,
            count: 1,
            complete: true,
            compact: true,
            onTap: () => chosen.add('row'),
            onClose: () => chosen.add('close'),
            actions: [
              for (final key in ['one', 'two'])
                (
                  key: key,
                  icon: Icons.abc,
                  label: 'An entry of some length, $key',
                  onTap: () => chosen.add(key),
                ),
            ],
          ),
        ),
      ),
    );
    for (final key in ['two', 'close']) {
      await tester.longPress(find.byType(ProjectContextRow));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(ValueKey('project-$key-/app')));
      await tester.pumpAndSettle();
    }
    expect(chosen, ['two', 'close']);
  });

  testWidgets(
    'project rows receive their image and keep active fallback tint',
    (tester) async {
      final uri = Uri.dataFromString(
        '<svg xmlns="http://www.w3.org/2000/svg"/>',
        mimeType: 'image/svg+xml',
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: ProjectContextRow(
              directory: '/app',
              icon: uri,
              active: true,
              count: 1,
              complete: true,
              compact: false,
              onTap: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      final view = tester.widget<ProjectIconView>(find.byType(ProjectIconView));
      expect(view.source, uri);
      expect(
        view.color,
        Theme.of(
          tester.element(find.byType(ProjectContextRow)),
        ).colorScheme.primary,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  // A narrow pane at 2x text keeps the name and the path inside the row, even
  // when the count is three digits and the folder and chevron are dropped.
  for (final width in [120.0, 160.0]) {
    testWidgets('a project row at ${width.toInt()} dp keeps a large count', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: ProjectContextRow(
                  directory:
                      '/a/very/long/workspace/path/that/should/ellipsize',
                  active: true,
                  count: 100,
                  complete: false,
                  compact: true,
                  onTap: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('100+'), findsOneWidget);
    });
  }

  // The needs-you mark goes before the name (#687): a narrow row shows it in
  // place of the count, and the name keeps some width.
  for (final width in [120.0, 160.0, 200.0, 320.0]) {
    for (final direction in TextDirection.values) {
      testWidgets('a marked project row fits ${width.toInt()} dp, $direction', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: Directionality(textDirection: direction, child: child!),
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: ProjectContextRow(
                    directory: '/work/project-with-a-long-name',
                    active: false,
                    count: 100,
                    complete: false,
                    needsYou: true,
                    compact: true,
                    onTap: () {},
                    onClose: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        final mark = find.byKey(
          const ValueKey('project-needs-you-/work/project-with-a-long-name'),
        );
        final name = find.text('project-with-a-long-name');
        expect(mark, findsOneWidget);
        expect(tester.getSize(name).width, greaterThan(16));
        expect(
          tester.getCenter(mark).dx < tester.getCenter(name).dx,
          direction == TextDirection.ltr,
        );
        expect(find.text('100+'), width < 200 ? findsNothing : findsOneWidget);
        // The mark is heard with the row, in its own node.
        final l10n = V2Localizations.of(tester.element(mark));
        expect(
          tester
              .getSemantics(
                find.byKey(
                  const ValueKey(
                    'project-context-/work/project-with-a-long-name',
                  ),
                ),
              )
              .label,
          allOf(contains(l10n.liveNeedsYou), contains('project-with-a-long')),
        );
        semantics.dispose();
      });
    }
  }
}
