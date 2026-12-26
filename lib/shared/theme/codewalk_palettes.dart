// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/generated/v2_localizations.dart';
import 'app_surface_tokens.dart';
import 'contrast_color.dart';
import 'leaf_palette.dart';
import 'opencode_theme_presets.dart';

/// CodeWalk's own palettes (#705), each an explicit pair of color schemes.
/// [seed] is what `customColorSeed` stores for a choice; Classic is also what
/// no choice means. Claude and Codex are inspired by the looks of those apps.
enum CodeWalkPalette {
  classic(0xFF3A6EA5, LeafPalette.jade, _classicLight, _classicDark),
  jade(0xFF00705C, LeafPalette.jade, _jadeLight, _jadeDark),
  oceano(0xFF006590, LeafPalette.oceano, _oceanoLight, _oceanoDark),
  coral(0xFFA83222, LeafPalette.coral, _coralLight, _coralDark),
  ambar(0xFF835500, LeafPalette.ambar, _ambarLight, _ambarDark),
  aurora(0xFF7838C1, LeafPalette.aurora, _auroraLight, _auroraDark),
  grafite(0xFF4A515D, LeafPalette.grafite, _grafiteLight, _grafiteDark),
  claude(0xFFD97757, LeafPalette.coral, _claudeLight, _claudeDark),
  codex(0xFF10A37F, LeafPalette.grafite, _codexLight, _codexDark);

  const CodeWalkPalette(this.seed, this.leaves, this._light, this._dark);

  final int seed;

  /// The composer's "Leaves in the wind" (#632).
  final LeafPalette leaves;
  final _Tones _light;
  final _Tones _dark;

  _Tones _tones(Brightness brightness) =>
      brightness == Brightness.light ? _light : _dark;

  /// The name the user reads; Claude and Codex are the apps' own.
  String label(V2Localizations l) => switch (this) {
    classic => l.settingsAppearancePaletteClassic,
    jade => l.settingsAppearancePaletteJade,
    oceano => l.settingsAppearancePaletteOcean,
    coral => l.settingsAppearancePaletteCoral,
    ambar => l.settingsAppearancePaletteAmber,
    aurora => l.settingsAppearancePaletteAurora,
    grafite => l.settingsAppearancePaletteGraphite,
    claude => 'Claude',
    codex => 'Codex',
  };

  /// The user's message bubble as it shows on the conversation.
  Color bubble(Brightness brightness) => Color(_tones(brightness).bubble);
}

/// The palette a saved seed stands for: its own, or for one saved before
/// #705 the nearest in hue, where a blue from 205° on is Classic's.
CodeWalkPalette codeWalkPaletteFor(int? seed) {
  if (seed == null) return CodeWalkPalette.classic;
  for (final palette in CodeWalkPalette.values) {
    if (palette.seed == seed) return palette;
  }
  final color = Color(seed).withValues(alpha: 1);
  return switch (leafPaletteForColor(color)) {
    LeafPalette.jade => CodeWalkPalette.jade,
    LeafPalette.oceano =>
      HSLColor.fromColor(color).hue >= 205
          ? CodeWalkPalette.classic
          : CodeWalkPalette.oceano,
    LeafPalette.coral => CodeWalkPalette.coral,
    LeafPalette.ambar => CodeWalkPalette.ambar,
    LeafPalette.aurora => CodeWalkPalette.aurora,
    LeafPalette.grafite => CodeWalkPalette.grafite,
  };
}

/// The colors a palette chooses for one brightness; the other roles follow.
class _Tones {
  const _Tones({
    required this.surface,
    required this.panel,
    required this.text,
    required this.muted,
    required this.primary,
    required this.onPrimary,
    required this.bubble,
    required this.onBubble,
    required this.accent,
    required this.success,
    required this.attention,
    this.link,
    this.composer,
    this.control,
    this.selected,
    this.line,
  });

  final int surface;

  /// Cards, code blocks and the composer.
  final int panel;
  final int text;
  final int muted;
  final int primary;
  final int onPrimary;
  final int bubble;
  final int onBubble;

  /// Strings in code.
  final int accent;

  /// Done, online and added lines.
  final int success;

  /// What waits for the user, and quotas running out.
  final int attention;

  /// Links and running work, where [primary] is black or white.
  final int? link;
  final int? composer;
  final int? control;
  final int? selected;
  final int? line;
}

const _green = 0xFF00795F;
const _greenDark = 0xFF4FD1A8;
const _amber = 0xFF855300;
const _amberDark = 0xFFF5B84A;
const _error = 0xFFBA1A1A;
const _errorDark = 0xFFFFB4AB;

const _classicLight = _Tones(
  surface: 0xFFFCFCFD,
  panel: 0xFFF0F2F6,
  text: 0xFF15181E,
  muted: 0xFF525A67,
  primary: 0xFF1F5FD0,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFDBE7FF,
  onBubble: 0xFF0B2A5C,
  accent: _green,
  success: _green,
  attention: _amber,
);
const _classicDark = _Tones(
  surface: 0xFF101216,
  panel: 0xFF1B1E25,
  text: 0xFFE8EAEF,
  muted: 0xFFAEB5C2,
  primary: 0xFF8AB4FF,
  onPrimary: 0xFF062A66,
  bubble: 0xFF23447C,
  onBubble: 0xFFE6EEFF,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
);
const _jadeLight = _Tones(
  surface: 0xFFFBFCFB,
  panel: 0xFFEFF3F1,
  text: 0xFF141917,
  muted: 0xFF51605A,
  primary: 0xFF00705C,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFCDEFE2,
  onBubble: 0xFF00382D,
  accent: 0xFF1F5FD0,
  success: 0xFF00705C,
  attention: _amber,
);
const _jadeDark = _Tones(
  surface: 0xFF101312,
  panel: 0xFF1B201E,
  text: 0xFFE7ECEA,
  muted: 0xFFACB8B3,
  primary: 0xFF5FDCBC,
  onPrimary: 0xFF00382D,
  bubble: 0xFF0F4F42,
  onBubble: 0xFFD6F8EC,
  accent: 0xFF8AB4FF,
  success: 0xFF5FDCBC,
  attention: _amberDark,
);
const _oceanoLight = _Tones(
  surface: 0xFFFAFCFD,
  panel: 0xFFEDF2F5,
  text: 0xFF131A1E,
  muted: 0xFF4F5D66,
  primary: 0xFF006590,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFCDEAFF,
  onBubble: 0xFF00324A,
  accent: _green,
  success: _green,
  attention: _amber,
);
const _oceanoDark = _Tones(
  surface: 0xFF101316,
  panel: 0xFF1A1F23,
  text: 0xFFE6EBEE,
  muted: 0xFFABB6BE,
  primary: 0xFF88CEFF,
  onPrimary: 0xFF00344D,
  bubble: 0xFF0D4A68,
  onBubble: 0xFFD6EFFF,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
);
const _coralLight = _Tones(
  surface: 0xFFFDFBFA,
  panel: 0xFFF6F0EE,
  text: 0xFF1E1614,
  muted: 0xFF675753,
  primary: 0xFFA83222,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFFFDDD6,
  onBubble: 0xFF55120A,
  accent: _green,
  success: _green,
  attention: _amber,
);
const _coralDark = _Tones(
  surface: 0xFF151211,
  panel: 0xFF211C1A,
  text: 0xFFEFE8E6,
  muted: 0xFFB8ACA8,
  primary: 0xFFFFB4A7,
  onPrimary: 0xFF5C1409,
  bubble: 0xFF6E2A1F,
  onBubble: 0xFFFFE6E1,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
);
const _ambarLight = _Tones(
  surface: 0xFFFDFCF9,
  panel: 0xFFF5F1EA,
  text: 0xFF1C1810,
  muted: 0xFF635A4B,
  primary: 0xFF835500,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFFFE3B8,
  onBubble: 0xFF432B00,
  accent: _green,
  success: _green,
  attention: _amber,
);
const _ambarDark = _Tones(
  surface: 0xFF141210,
  panel: 0xFF201C18,
  text: 0xFFEDE8E1,
  muted: 0xFFBBB2A5,
  primary: 0xFFFFB955,
  onPrimary: 0xFF452B00,
  bubble: 0xFF5C3F0C,
  onBubble: 0xFFFFECD0,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
);
const _auroraLight = _Tones(
  surface: 0xFFFCFBFD,
  panel: 0xFFF3F0F6,
  text: 0xFF19161E,
  muted: 0xFF5D5767,
  primary: 0xFF7838C1,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFECDCFF,
  onBubble: 0xFF3A0D6B,
  accent: _green,
  success: _green,
  attention: _amber,
);
const _auroraDark = _Tones(
  surface: 0xFF131215,
  panel: 0xFF1E1C22,
  text: 0xFFEAE7EE,
  muted: 0xFFB0AABA,
  primary: 0xFFDAB9FF,
  onPrimary: 0xFF451078,
  bubble: 0xFF522B7C,
  onBubble: 0xFFF2E4FF,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
);
const _grafiteLight = _Tones(
  surface: 0xFFFBFBFC,
  panel: 0xFFF1F2F4,
  text: 0xFF17191D,
  muted: 0xFF565B64,
  primary: 0xFF4A515D,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFE0E4EC,
  onBubble: 0xFF23282F,
  accent: _green,
  success: _green,
  attention: _amber,
);
const _grafiteDark = _Tones(
  surface: 0xFF121315,
  panel: 0xFF1D1F22,
  text: 0xFFE8E9EB,
  muted: 0xFFACB0B7,
  primary: 0xFFC0C6D5,
  onPrimary: 0xFF2A313C,
  bubble: 0xFF3A414D,
  onBubble: 0xFFE4E8F1,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
);

// Sampled from the apps they are inspired by; the main button is black or
// white.
const _claudeLight = _Tones(
  surface: 0xFFFFFFFF,
  panel: 0xFFF5F6F5,
  text: 0xFF191919,
  muted: 0xFF5C5F5E,
  primary: 0xFF191919,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFE8F2FB,
  onBubble: 0xFF191919,
  accent: _green,
  success: _green,
  attention: _amber,
  link: 0xFF1F5FD0,
  composer: 0xFFFEFEFE,
  control: 0xFFEEF0EF,
  selected: 0xFFF2F2F2,
);
const _claudeDark = _Tones(
  surface: 0xFF191919,
  panel: 0xFF212121,
  text: 0xFFEEF0EF,
  muted: 0xFFABAEAD,
  primary: 0xFFEEF0EF,
  onPrimary: 0xFF191919,
  bubble: 0xFF1A2C40,
  onBubble: 0xFFEEF0EF,
  accent: _greenDark,
  success: _greenDark,
  attention: 0xFFF6A800,
  link: 0xFF8AB4FF,
  composer: 0xFF212121,
  control: 0xFF2F2F2F,
  selected: 0xFF2A2A2A,
);
const _codexLight = _Tones(
  surface: 0xFFFBFDFC,
  panel: 0xFFF3F3F3,
  text: 0xFF0D0D0D,
  muted: 0xFF5D5D5D,
  primary: 0xFF0D0D0D,
  onPrimary: 0xFFFFFFFF,
  bubble: 0xFFEAF7FD,
  onBubble: 0xFF0D0D0D,
  accent: _green,
  success: _green,
  attention: _amber,
  link: 0xFF0A62A8,
  composer: 0xFFFFFFFF,
  control: 0xFFEAECEB,
  selected: 0xFFF0F0F0,
  line: 0xFFE4E6E5,
);
const _codexDark = _Tones(
  surface: 0xFF000000,
  panel: 0xFF181818,
  text: 0xFFF3F3F3,
  muted: 0xFFAFAFAF,
  primary: 0xFFF3F3F3,
  onPrimary: 0xFF0D0D0D,
  bubble: 0xFF022835,
  onBubble: 0xFFF3F3F3,
  accent: _greenDark,
  success: _greenDark,
  attention: _amberDark,
  link: 0xFF7CC4F5,
  composer: 0xFF303030,
  control: 0xFF303030,
  selected: 0xFF1F1F1F,
  line: 0xFF414141,
);

/// The full scheme of [palette]. [contrast], from -1 to 1, moves text,
/// accents and lines away from their surfaces or closer to them, never under
/// 4.5:1 for text.
ColorScheme codeWalkSchemeFor(
  CodeWalkPalette palette,
  Brightness brightness, {
  double contrast = 0,
}) {
  final light = brightness == Brightness.light;
  final t = palette._tones(brightness);
  final surface = Color(t.surface);
  final panel = Color(t.panel);
  final text = Color(t.text);
  final far = light ? Colors.black : Colors.white;
  final near = light ? Colors.white : Colors.black;
  final control = switch (t.control) {
    final control? => Color(control),
    null => _mix(panel, text, light ? 0.06 : 0.1),
  };
  final visibleBubble = palette.bubble(brightness);
  final c = contrast.isFinite ? contrast.clamp(-1.0, 1.0) : 0.0;

  // The strongest step from [from] to [to] that text and icons still read on.
  Color readable(Color from, Color to) {
    final inks = [
      for (final ink in [
        t.primary,
        t.muted,
        t.link ?? t.primary,
        t.attention,
        light ? _error : _errorDark,
      ])
        Color(ink),
    ];
    var back = to;
    for (
      var step = 20;
      step > 0 && inks.any((ink) => contrastRatio(ink, back) < 4.55);
      step--
    ) {
      back = _mix(from, to, (step - 1) / 20);
    }
    return back;
  }

  // A selected row: tinted as the bubble, or grey where the accent is.
  final chosen = readable(
    panel,
    t.link == null
        ? _mix(visibleBubble, Color(t.primary), 0.12)
        : _mix(control, text, light ? 0.1 : 0.14),
  );
  // The surface farthest from the page: `surfaceDim` or `surfaceBright`.
  final extreme = readable(control, _mix(control, text, light ? 0.06 : 0.08));

  // [color] kept readable on [on], or on every surface, the user's bubble and
  // a selected row.
  Color legible(Color color, [Color? on]) {
    for (final back
        in on == null ? [control, extreme, visibleBubble, chosen] : [on]) {
      color = ensureForegroundContrast(color, back, minRatio: 4.55);
    }
    return color;
  }

  // A color that text or an icon is drawn in, on [on] or anywhere.
  Color ink(Color color, [Color? on]) {
    if (c == 0) return color;
    if (c > 0) return _mix(color, far, c * 0.5);
    return legible(_mix(color, on ?? surface, -c * 0.2), on);
  }

  Color rule(Color color) =>
      c >= 0 ? _mix(color, text, c * 0.5) : _mix(color, surface, -c * 0.4);

  final primary = ink(Color(t.primary));
  // Dark text on a button of its own lightness grows darker with contrast.
  final onPrimary = ensureForegroundContrast(
    c > 0 ? _mix(Color(t.onPrimary), near, c) : Color(t.onPrimary),
    primary,
    minRatio: 4.5,
  );
  final link = t.link == null
      ? legible(_mix(primary, ink(Color(t.muted)), 0.35))
      : ink(Color(t.link!));
  final attention = ink(Color(t.attention));
  final error = ink(Color(light ? _error : _errorDark));
  // The conversation draws the bubble at [userBubbleAlpha] over the surface.
  final bubble = _under(visibleBubble, surface);
  final attentionContainer = Color(light ? 0xFFFFE6B8 : 0xFF513800);
  final errorContainer = Color(light ? 0xFFFFDAD6 : 0xFF7A1710);
  final inverseSurface = _mix(surface, text, 0.9);
  return ColorScheme(
    brightness: brightness,
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: bubble,
    onPrimaryContainer: ink(Color(t.onBubble), bubble),
    secondary: link,
    onSecondary: near,
    secondaryContainer: chosen,
    onSecondaryContainer: ink(text, chosen),
    tertiary: attention,
    onTertiary: near,
    tertiaryContainer: attentionContainer,
    onTertiaryContainer: ink(
      Color(light ? 0xFF3D2800 : 0xFFFFE6B8),
      attentionContainer,
    ),
    error: error,
    onError: near,
    errorContainer: errorContainer,
    onErrorContainer: ink(
      Color(light ? 0xFF6B0A08 : 0xFFFFDAD6),
      errorContainer,
    ),
    surface: surface,
    onSurface: ink(text),
    surfaceDim: light ? extreme : surface,
    surfaceBright: light ? surface : extreme,
    surfaceContainerLowest: light ? Colors.white : _mix(surface, near, 0.4),
    surfaceContainerLow: _mix(surface, panel, 0.5),
    surfaceContainer: panel,
    surfaceContainerHigh: _mix(panel, control, 0.5),
    surfaceContainerHighest: control,
    onSurfaceVariant: ink(Color(t.muted)),
    outline: rule(_mix(Color(t.muted), surface, 0.25)),
    outlineVariant: rule(
      t.line == null ? _mix(panel, text, light ? 0.13 : 0.18) : Color(t.line!),
    ),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: inverseSurface,
    onInverseSurface: surface,
    inversePrimary: ensureForegroundContrast(
      Color(palette._tones(light ? Brightness.dark : Brightness.light).primary),
      inverseSurface,
      minRatio: 4.55,
    ),
    surfaceTint: primary,
  );
}

/// The surfaces the palette fills; with [amoled] only the black scheme's.
AppSurfaceTokens codeWalkSurfaceTokensFor(
  CodeWalkPalette palette,
  ColorScheme scheme, {
  bool amoled = false,
}) {
  final t = palette._tones(scheme.brightness);
  final derived = AppSurfaceTokens.fromScheme(scheme, scheme.brightness);
  var done = Color(t.success);
  for (final back in [
    scheme.surfaceContainerHighest,
    scheme.surfaceDim,
    scheme.surfaceBright,
    scheme.secondaryContainer,
    derived.selectedSurface,
  ]) {
    done = ensureForegroundContrast(done, back, minRatio: 4.55);
  }
  final base = derived.copyWith(
    statusOnline: done,
    statusDelayed: scheme.tertiary,
  );
  if (amoled) return base;
  return base.copyWith(
    cardSurface: Color(t.panel),
    panelSurface: Color(t.panel),
    composerSurface: Color(t.composer ?? t.panel),
    mutedControlSurface: scheme.surfaceContainerHigh,
    // A composer as light as the page needs its shadow to show.
    composerShadow: scheme.brightness == Brightness.light && t.composer != null
        ? const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 8,
              offset: Offset(0, 1),
            ),
          ]
        : null,
    selectedSurface: t.selected == null ? null : Color(t.selected!),
  );
}

const _paletteId = 'codewalk-palette-';

extension CodeWalkPaletteLink on OpenCodeThemeTokens {
  /// The color of links in messages, which only CodeWalk's palettes set; the
  /// other themes keep the renderer's own blue.
  Color? get paletteLink =>
      themeId.startsWith(_paletteId) ? markdownLink : null;
}

OpenCodeThemeTokens codeWalkThemeTokensFor(
  CodeWalkPalette palette,
  ColorScheme scheme, {
  bool amoled = false,
}) {
  final base = classicThemeTokensFrom(scheme);
  final neutral = palette._tones(scheme.brightness).link != null;
  return base.copyWith(
    themeId: '$_paletteId${palette.name}',
    codeBlockBackground: amoled ? null : scheme.surfaceContainer,
    inlineCodeBackground: amoled ? null : scheme.surfaceContainerHighest,
    syntaxString: Color(palette._tones(scheme.brightness).accent),
    markdownLink: neutral ? scheme.secondary : null,
    markdownLinkText: neutral ? scheme.secondary : scheme.primary,
  );
}

/// How much of `primaryContainer` the user's bubble shows.
const userBubbleAlpha = 0.7;

/// The color that at [userBubbleAlpha] over [surface] shows as [visible].
Color _under(Color visible, Color surface) {
  double solve(double v, double s) =>
      ((v - (1 - userBubbleAlpha) * s) / userBubbleAlpha).clamp(0.0, 1.0);
  return Color.from(
    alpha: 1,
    red: solve(visible.r, surface.r),
    green: solve(visible.g, surface.g),
    blue: solve(visible.b, surface.b),
  );
}

Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;
