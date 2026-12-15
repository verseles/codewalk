import 'package:codewalk/features/sessions/leaf_wind_icon.dart';
import 'package:codewalk/features/sessions/session_composer_status.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/theme/appearance_theme_resolver.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:codewalk/shared/theme/leaf_palette.dart';
import 'package:codewalk/shared/theme/opencode_theme_preferences.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpStatus(
  WidgetTester tester,
  ComposerStatusKind kind, {
  bool reduced = false,
  ThemeData? theme,
}) => tester.pumpWidget(
  MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: MaterialApp(
      theme: theme,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        body: ChatAppearance(
          mathRendering: true,
          conversationTextScale: 1,
          composerTips: false,
          child: SessionComposerStatus(
            activity: (kind: kind, label: 'Thinking'),
            pick: (_) => 0,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  test('the keyframes start at the drawing\'s first pose (#632)', () {
    // folhas-vento-max.svg: each leaf's opacity, translation, rotation and
    // scale before its animations move them.
    const first = [
      [0.908, 7.55, 1.5, 55.3, 4.92, 6.81],
      [0.813, -8.74, 2.29, 32.2, 4.67, 5.37],
      [0.744, 1.23, -8.07, 26.3, 1.53, 2.85],
    ];
    for (var leaf = 0; leaf < 3; leaf++) {
      for (var series = 0; series < 6; series++) {
        expect(
          LeafWindPainter.value(leaf, series, 0),
          closeTo(first[leaf][series], 1e-3),
          reason: 'leaf $leaf series $series',
        );
      }
    }
  });

  test('every theme has its leaves (#632)', () {
    for (final preset in OpenCodeThemePreset.values) {
      expect(leafPresetPalettes, contains(preset), reason: preset.name);
    }
    LeafPalette of(OpenCodeThemePreset preset, Brightness brightness) =>
        leafPaletteFor(brightness: brightness, preset: preset);
    // Themes whose main color changes between light and dark follow it.
    for (final (preset, light, dark) in [
      (OpenCodeThemePreset.opencode, LeafPalette.oceano, LeafPalette.ambar),
      (OpenCodeThemePreset.flexoki, LeafPalette.oceano, LeafPalette.ambar),
      (OpenCodeThemePreset.solarized, LeafPalette.oceano, LeafPalette.aurora),
      (OpenCodeThemePreset.gruvbox, LeafPalette.oceano, LeafPalette.jade),
      (OpenCodeThemePreset.zenburn, LeafPalette.grafite, LeafPalette.oceano),
    ]) {
      expect(of(preset, Brightness.light), light, reason: preset.name);
      expect(of(preset, Brightness.dark), dark, reason: preset.name);
    }
    expect(
      of(OpenCodeThemePreset.dracula, Brightness.dark),
      LeafPalette.aurora,
    );
    expect(of(OpenCodeThemePreset.orng, Brightness.light), LeafPalette.coral);
    expect(of(OpenCodeThemePreset.nord, Brightness.dark), LeafPalette.oceano);
    // The app's own colors take Jade; a chosen one the nearest hue, gray
    // Grafite.
    expect(leafPaletteFor(brightness: Brightness.dark), LeafPalette.jade);
    expect(
      leafPaletteFor(brightness: Brightness.light, customColorSeed: 0xffd32f2f),
      LeafPalette.coral,
    );
    expect(
      leafPaletteFor(brightness: Brightness.light, customColorSeed: 0xff1e88e5),
      LeafPalette.oceano,
    );
    expect(
      leafPaletteFor(brightness: Brightness.light, customColorSeed: 0xff777777),
      LeafPalette.grafite,
    );
    // The wallpaper's colors (Material You) take Jade, as the default does.
    final themes = resolveAppearanceThemes(
      customColorSeed: 0xffd32f2f,
      lightDynamic: ColorScheme.fromSeed(seedColor: Colors.purple),
      darkDynamic: ColorScheme.fromSeed(
        seedColor: Colors.purple,
        brightness: Brightness.dark,
      ),
    );
    expect(
      themes.light.extension<LeafPaletteTheme>()?.palette,
      LeafPalette.jade,
    );
    final chosen = resolveAppearanceThemes(
      customColorSeed: 0xffd32f2f,
      useDynamicColor: false,
    );
    expect(
      chosen.dark.extension<LeafPaletteTheme>()?.palette,
      LeafPalette.coral,
    );
    for (final colors in leafPaletteColors.values) {
      expect(colors.dark, hasLength(11));
      expect(colors.light, hasLength(11));
    }
  });

  testWidgets('Thinking and Reasoning show the leaves in the wind (#632)', (
    tester,
  ) async {
    await _pumpStatus(tester, ComposerStatusKind.reasoning);
    expect(find.byType(LeafWindIcon), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(const Duration(seconds: 1));
    await _pumpStatus(tester, ComposerStatusKind.progress);
    await tester.pumpAndSettle();
    expect(find.byType(LeafWindIcon), findsNothing);
  });

  testWidgets('with reduced motion the leaves hold their first pose', (
    tester,
  ) async {
    await _pumpStatus(tester, ComposerStatusKind.working, reduced: true);
    await tester.pump(SessionComposerStatus.showDelay);
    await tester.pump();
    expect(find.byType(LeafWindIcon), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
    final painter =
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('leaf-wind-icon')),
                )
                .painter!
            as LeafWindPainter;
    expect(painter.clock.value, 0);
    // The leaves take the theme's palette, darker on a light theme.
    expect(painter.colors, leafPaletteColors[LeafPalette.jade]!.light);
  });
}
