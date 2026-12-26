// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'codewalk_palettes.dart';
import 'leaf_palette.dart';
import 'opencode_theme_preferences.dart';
import 'opencode_theme_presets.dart';
import 'theme_preferences.dart';

/// Preset, then wallpaper, then CodeWalk's own palette; independent of storage
/// and platform plugins.
({ThemeData light, ThemeData dark}) resolveAppearanceThemes({
  OpenCodeThemePreset? preset,
  int? customColorSeed,
  double contrastLevel = 0,
  bool useDynamicColor = true,
  bool useAmoledDark = false,
  AppDensity density = AppDensity.normal,
  ColorScheme? lightDynamic,
  ColorScheme? darkDynamic,
}) {
  final palette = codeWalkPaletteFor(customColorSeed);
  ColorScheme resolve(Brightness brightness, ColorScheme? dynamic) =>
      (brightness == Brightness.light
          ? openCodeLightSchemeFor(preset)
          : openCodeDarkSchemeFor(preset)) ??
      (useDynamicColor ? dynamic : null) ??
      codeWalkSchemeFor(palette, brightness, contrast: contrastLevel);
  final light = resolve(Brightness.light, lightDynamic);
  var dark = resolve(Brightness.dark, darkDynamic);
  if (useAmoledDark) {
    dark = dark.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceBright: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: Colors.black,
      surfaceContainer: Colors.black,
      surfaceContainerHigh: Colors.black,
      surfaceContainerHighest: Colors.black,
    );
  }
  List<ThemeExtension<dynamic>> extensions(
    ColorScheme scheme,
    ColorScheme? dynamic,
  ) {
    final brightness = scheme.brightness;
    if (preset != null || (useDynamicColor && dynamic != null)) {
      return [
        openCodeThemeTokensFor(preset, brightness) ??
            classicThemeTokensFrom(scheme),
        LeafPaletteTheme(
          leafPaletteFor(brightness: brightness, preset: preset),
        ),
      ];
    }
    final amoled = useAmoledDark && brightness == Brightness.dark;
    return [
      codeWalkThemeTokensFor(palette, scheme, amoled: amoled),
      codeWalkSurfaceTokensFor(palette, scheme, amoled: amoled),
      LeafPaletteTheme(palette.leaves),
    ];
  }

  return (
    light: AppTheme.lightFrom(
      light,
      appDensity: density,
      themeExtensions: extensions(light, lightDynamic),
    ),
    dark: AppTheme.darkFrom(
      dark,
      appDensity: density,
      themeExtensions: extensions(dark, darkDynamic),
    ),
  );
}
