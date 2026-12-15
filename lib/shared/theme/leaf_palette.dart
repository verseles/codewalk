import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'opencode_theme_preferences.dart';
import 'opencode_theme_presets.dart';

/// The six color families of the composer's "Leaves in the wind" (#632).
enum LeafPalette { jade, oceano, aurora, coral, ambar, grafite }

/// Each palette's 11 colors, per brightness: three gradients of three stops
/// (one per leaf), then the vein's shadow and its highlight. Jade is the
/// owner's; the others turn Jade's hue in HCT (`material_color_utilities`)
/// to 245° (Oceano), 315° (Aurora), 30° (Coral) and 70° (Ambar), keeping
/// tone and chroma where the color exists (Coral's and Ambar's darker stops
/// are lifted 8 tones and made more vivid so they do not turn brown);
/// Grafite keeps only the tones. The light theme's are 8 tones darker, so
/// the leaves hold on white. Generated once by a script; edit by hand only
/// with the same rule.
const leafPaletteColors =
    <LeafPalette, ({List<Color> dark, List<Color> light})>{
      LeafPalette.jade: (
        dark: [
          Color(0xffa0f591),
          Color(0xff2bce89),
          Color(0xff009e83),
          Color(0xffc4fba3),
          Color(0xff74df98),
          Color(0xff29ae72),
          Color(0xff9fffe3),
          Color(0xff2cc9b4),
          Color(0xff17988e),
          Color(0xff024c49),
          Color(0xfff3ffe1),
        ],
        light: [
          Color(0xff8ade7d),
          Color(0xff00b776),
          Color(0xff008770),
          Color(0xffaee48e),
          Color(0xff5dc884),
          Color(0xff00985f),
          Color(0xff88e8cd),
          Color(0xff00b29f),
          Color(0xff008279),
          Color(0xff003836),
          Color(0xfff3ffe1),
        ],
      ),
      LeafPalette.oceano: (
        dark: [
          Color(0xffb1e9ff),
          Color(0xff59bfff),
          Color(0xff558ed4),
          Color(0xffcaf2ff),
          Color(0xff88d2ff),
          Color(0xff0aa3e6),
          Color(0xffe4edff),
          Color(0xff8bb5ff),
          Color(0xff6a87cb),
          Color(0xff354268),
          Color(0xfff3fcff),
        ],
        light: [
          Color(0xff9bd2e8),
          Color(0xff3da9e8),
          Color(0xff3e79be),
          Color(0xffb4dbe8),
          Color(0xff71bce8),
          Color(0xff008dc8),
          Color(0xffcdd6e8),
          Color(0xff759fe8),
          Color(0xff5572b5),
          Color(0xff233055),
          Color(0xfff3fcff),
        ],
      ),
      LeafPalette.aurora: (
        dark: [
          Color(0xffe4dcff),
          Color(0xffd3a1ff),
          Color(0xffb674bd),
          Color(0xffede9ff),
          Color(0xffdabeff),
          Color(0xffb683e9),
          Color(0xffffe5fd),
          Color(0xffec97e4),
          Color(0xffb771a7),
          Color(0xff5f3652),
          Color(0xfffdf9ff),
        ],
        light: [
          Color(0xffcdc6e8),
          Color(0xffbc8ce8),
          Color(0xffa060a7),
          Color(0xffd6d2e8),
          Color(0xffc3a8e8),
          Color(0xffa06ed2),
          Color(0xffe8cfe6),
          Color(0xffd482cd),
          Color(0xffa05d92),
          Color(0xff4b243f),
          Color(0xfffdf9ff),
        ],
      ),
      LeafPalette.coral: (
        dark: [
          Color(0xffffd7db),
          Color(0xffff9b8d),
          Color(0xfffb7d41),
          Color(0xffffe5ea),
          Color(0xffffb8b4),
          Color(0xffff8f82),
          Color(0xffffe8e0),
          Color(0xffff9b5f),
          Color(0xffe9822f),
          Color(0xff623a16),
          Color(0xfffff9f9),
        ],
        light: [
          Color(0xffe7c1c5),
          Color(0xffe68679),
          Color(0xffe0692e),
          Color(0xffe8cfd4),
          Color(0xffe7a39f),
          Color(0xffe57a6e),
          Color(0xffe8d2ca),
          Color(0xffe5864c),
          Color(0xffcf6e1a),
          Color(0xff4d2906),
          Color(0xfffff9f9),
        ],
      ),
      LeafPalette.ambar: (
        dark: [
          Color(0xffffd9c5),
          Color(0xffffa01f),
          Color(0xffd09700),
          Color(0xffffe7dd),
          Color(0xffffbc81),
          Color(0xfffa9700),
          Color(0xffffeacb),
          Color(0xffdcae2e),
          Color(0xffbd9900),
          Color(0xff4f430b),
          Color(0xfffff9f8),
        ],
        light: [
          Color(0xffe7c3af),
          Color(0xffe48b00),
          Color(0xffb58300),
          Color(0xffe8d1c7),
          Color(0xffe6a66d),
          Color(0xffdc8400),
          Color(0xffe8d3b5),
          Color(0xffc49915),
          Color(0xffa48500),
          Color(0xff3b3100),
          Color(0xfffff9f8),
        ],
      ),
      LeafPalette.grafite: (
        dark: [
          Color(0xffe0e0e4),
          Color(0xffb5b5b9),
          Color(0xff8b8c8f),
          Color(0xffebebef),
          Color(0xffc9c9cd),
          Color(0xff98999c),
          Color(0xffedecf0),
          Color(0xffb3b4b7),
          Color(0xff87888b),
          Color(0xff424346),
          Color(0xfffbfafe),
        ],
        light: [
          Color(0xffc9cace),
          Color(0xff9fa0a3),
          Color(0xff76787b),
          Color(0xffd4d4d8),
          Color(0xffb3b3b7),
          Color(0xff838487),
          Color(0xffd6d5d9),
          Color(0xff9d9fa2),
          Color(0xff727477),
          Color(0xff303134),
          Color(0xfffbfafe),
        ],
      ),
    };

/// Which palette each theme's leaves take (#632): its primary color's hue,
/// with the owner's adjustments; a theme whose primary changes between light
/// and dark follows the variant in use.
const leafPresetPalettes =
    <OpenCodeThemePreset, ({LeafPalette light, LeafPalette dark})>{
      OpenCodeThemePreset.everforest: (
        light: LeafPalette.jade,
        dark: LeafPalette.jade,
      ),
      OpenCodeThemePreset.matrix: (
        light: LeafPalette.jade,
        dark: LeafPalette.jade,
      ),
      OpenCodeThemePreset.osakaJade: (
        light: LeafPalette.jade,
        dark: LeafPalette.jade,
      ),
      OpenCodeThemePreset.ayu: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.carbonfox: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.catppuccinFrappe: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.catppuccinMacchiato: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.cobalt2: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.cursor: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.github: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.kanagawa: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.material: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.nightowl: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.nord: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.oneDark: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.onedarkPro: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.palenight: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.rosepine: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.synthwave84: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.tokyonight: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.vercel: (
        light: LeafPalette.oceano,
        dark: LeafPalette.oceano,
      ),
      OpenCodeThemePreset.amoled: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.aura: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.catppuccin: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.dracula: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.mercury: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.monokai: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.shadesofpurple: (
        light: LeafPalette.aurora,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.orng: (
        light: LeafPalette.coral,
        dark: LeafPalette.coral,
      ),
      OpenCodeThemePreset.lucentOrng: (
        light: LeafPalette.coral,
        dark: LeafPalette.coral,
      ),
      OpenCodeThemePreset.oc2: (
        light: LeafPalette.ambar,
        dark: LeafPalette.ambar,
      ),
      OpenCodeThemePreset.vesper: (
        light: LeafPalette.ambar,
        dark: LeafPalette.ambar,
      ),
      OpenCodeThemePreset.opencode: (
        light: LeafPalette.oceano,
        dark: LeafPalette.ambar,
      ),
      OpenCodeThemePreset.flexoki: (
        light: LeafPalette.oceano,
        dark: LeafPalette.ambar,
      ),
      OpenCodeThemePreset.solarized: (
        light: LeafPalette.oceano,
        dark: LeafPalette.aurora,
      ),
      OpenCodeThemePreset.gruvbox: (
        light: LeafPalette.oceano,
        dark: LeafPalette.jade,
      ),
      OpenCodeThemePreset.zenburn: (
        light: LeafPalette.grafite,
        dark: LeafPalette.oceano,
      ),
    };

/// The palette for the theme in use: a preset's own; the wallpaper's color
/// (Material You) and the app's default take Jade; a chosen color takes the
/// palette nearest its hue, or Grafite when it is almost gray.
LeafPalette leafPaletteFor({
  required Brightness brightness,
  OpenCodeThemePreset? preset,
  int? customColorSeed,
}) {
  if (preset case final preset?) {
    final pair = leafPresetPalettes[preset];
    if (pair != null) {
      return brightness == Brightness.light ? pair.light : pair.dark;
    }
    final scheme = brightness == Brightness.light
        ? openCodeLightSchemeFor(preset)
        : openCodeDarkSchemeFor(preset);
    return leafPaletteForColor(scheme?.primary);
  }
  if (customColorSeed case final seed?) return leafPaletteForColor(Color(seed));
  return LeafPalette.jade;
}

/// The palette nearest [color]'s OKLCH hue: Coral 30°, Ambar 70°, Jade 150°,
/// Oceano 230°, Aurora 310°; Grafite below 0.045 of chroma.
LeafPalette leafPaletteForColor(Color? color) {
  if (color == null) return LeafPalette.jade;
  double lin(double c) =>
      c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  final r = lin(color.r);
  final g = lin(color.g);
  final b = lin(color.b);
  double cbrt(double x) => math.pow(x, 1 / 3).toDouble();
  final l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  final a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  final bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
  final chroma = math.sqrt(a * a + bb * bb);
  if (chroma < 0.045) return LeafPalette.grafite;
  final hue = (math.atan2(bb, a) * 180 / math.pi + 360) % 360;
  const centers = {
    LeafPalette.coral: 30.0,
    LeafPalette.ambar: 70.0,
    LeafPalette.jade: 150.0,
    LeafPalette.oceano: 230.0,
    LeafPalette.aurora: 310.0,
  };
  double distance(double x, double y) {
    final d = (x - y).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  return centers.entries
      .reduce(
        (p, q) => distance(hue, p.value) <= distance(hue, q.value) ? p : q,
      )
      .key;
}

/// The leaves' palette carried by the theme, so the icon reads it like any
/// other theme color; a theme without it shows Jade.
@immutable
class LeafPaletteTheme extends ThemeExtension<LeafPaletteTheme> {
  const LeafPaletteTheme(this.palette);

  final LeafPalette palette;

  static LeafPalette of(BuildContext context) =>
      Theme.of(context).extension<LeafPaletteTheme>()?.palette ??
      LeafPalette.jade;

  @override
  LeafPaletteTheme copyWith({LeafPalette? palette}) =>
      LeafPaletteTheme(palette ?? this.palette);

  @override
  LeafPaletteTheme lerp(LeafPaletteTheme? other, double t) =>
      t < 0.5 || other == null ? this : other;
}
