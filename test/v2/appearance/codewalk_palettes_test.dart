import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk/shared/theme/appearance_theme_resolver.dart';
import 'package:codewalk/shared/theme/codewalk_palettes.dart';
import 'package:codewalk/shared/theme/contrast_color.dart';
import 'package:codewalk/shared/theme/leaf_palette.dart';
import 'package:codewalk/shared/theme/opencode_theme_preferences.dart';
import 'package:codewalk/shared/theme/opencode_theme_presets.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThemeData _theme(
  CodeWalkPalette palette,
  Brightness brightness, {
  double contrast = 0,
  bool amoled = false,
}) {
  final pair = resolveAppearanceThemes(
    customColorSeed: palette.seed,
    contrastLevel: contrast,
    useAmoledDark: amoled,
  );
  return brightness == Brightness.light ? pair.light : pair.dark;
}

/// The user's bubble as drawn over the conversation.
Color _bubble(ColorScheme scheme) => Color.alphaBlend(
  scheme.primaryContainer.withValues(alpha: userBubbleAlpha),
  scheme.surface,
);

/// What the app draws text on, and in which colors.
Map<String, (Color, Color)> _pairs(ThemeData theme) {
  final s = theme.colorScheme;
  final t = theme.surfaceTokens;
  final code = theme.extension<OpenCodeThemeTokens>()!;
  final surfaces = {
    'surface': s.surface,
    'low': s.surfaceContainerLow,
    'container': s.surfaceContainer,
    'high': s.surfaceContainerHigh,
    'highest': s.surfaceContainerHighest,
    'card': t.cardSurface,
    'panel': t.panelSurface,
    'composer': t.composerSurface,
    'control': t.mutedControlSurface,
    'selected': t.selectedSurface,
    'dim': s.surfaceDim,
    'bright': s.surfaceBright,
    'chosen': s.secondaryContainer,
  };
  return {
    for (final MapEntry(key: name, value: on) in surfaces.entries) ...{
      'text on $name': (s.onSurface, on),
      'muted on $name': (s.onSurfaceVariant, on),
      'primary on $name': (s.primary, on),
      'secondary on $name': (s.secondary, on),
      'attention on $name': (s.tertiary, on),
      'error on $name': (s.error, on),
      'done on $name': (t.statusOnline, on),
    },
    'text on bubble': (s.onSurface, _bubble(s)),
    'muted on bubble': (s.onSurfaceVariant, _bubble(s)),
    'link on bubble': (code.markdownLink, _bubble(s)),
    'primary button': (s.onPrimary, s.primary),
    'secondary button': (s.onSecondary, s.secondary),
    'tertiary button': (s.onTertiary, s.tertiary),
    'error button': (s.onError, s.error),
    'primary container': (s.onPrimaryContainer, s.primaryContainer),
    'secondary container': (s.onSecondaryContainer, s.secondaryContainer),
    'tertiary container': (s.onTertiaryContainer, s.tertiaryContainer),
    'error container': (s.onErrorContainer, s.errorContainer),
    'snack bar': (s.onInverseSurface, s.inverseSurface),
    'snack bar action': (s.inversePrimary, s.inverseSurface),
    for (final (name, color) in [
      ('string', code.syntaxString),
      ('keyword', code.syntaxKeyword),
      ('number', code.syntaxNumber),
      ('property', code.syntaxProperty),
      ('comment', code.syntaxComment),
    ])
      'code $name': (color, code.codeBlockBackground),
    'inline code': (code.markdownInlineCode, code.inlineCodeBackground),
  };
}

void main() {
  for (final palette in CodeWalkPalette.values) {
    test('${palette.name} reads in light, dark, AMOLED and any contrast', () {
      for (final brightness in Brightness.values) {
        for (final amoled in [false, brightness == Brightness.dark]) {
          // Every stop of the slider.
          for (final contrast in [for (var i = -3; i <= 3; i++) i / 3]) {
            final theme = _theme(
              palette,
              brightness,
              contrast: contrast,
              amoled: amoled,
            );
            for (final MapEntry(key: name, value: (text, on)) in _pairs(
              theme,
            ).entries) {
              expect(
                contrastRatio(text, on),
                greaterThanOrEqualTo(4.5),
                reason: '$name, ${brightness.name}, $contrast, amoled $amoled',
              );
            }
          }
        }
      }
    });
  }

  test('the approved colors are the ones shown', () {
    // Surface, panel, text, muted, primary, on primary, visible bubble.
    const approved = {
      (CodeWalkPalette.classic, Brightness.light): [
        0xFFFCFCFD, 0xFFF0F2F6, 0xFF15181E, 0xFF525A67, //
        0xFF1F5FD0, 0xFFFFFFFF, 0xFFDBE7FF,
      ],
      (CodeWalkPalette.classic, Brightness.dark): [
        0xFF101216, 0xFF1B1E25, 0xFFE8EAEF, 0xFFAEB5C2, //
        0xFF8AB4FF, 0xFF062A66, 0xFF23447C,
      ],
      (CodeWalkPalette.jade, Brightness.light): [
        0xFFFBFCFB, 0xFFEFF3F1, 0xFF141917, 0xFF51605A, //
        0xFF00705C, 0xFFFFFFFF, 0xFFCDEFE2,
      ],
      (CodeWalkPalette.jade, Brightness.dark): [
        0xFF101312, 0xFF1B201E, 0xFFE7ECEA, 0xFFACB8B3, //
        0xFF5FDCBC, 0xFF00382D, 0xFF0F4F42,
      ],
    };
    for (final MapEntry(key: (palette, brightness), value: colors)
        in approved.entries) {
      final theme = _theme(palette, brightness);
      final s = theme.colorScheme;
      expect([
        s.surface,
        theme.surfaceTokens.cardSurface,
        s.onSurface,
        s.onSurfaceVariant,
        s.primary,
        s.onPrimary,
      ], colors.take(6).map(Color.new).toList());
      expect(
        theme.extension<OpenCodeThemeTokens>()!.codeBlockBackground,
        theme.surfaceTokens.composerSurface,
      );
    }
    for (final palette in CodeWalkPalette.values) {
      for (final brightness in Brightness.values) {
        final shown = _bubble(_theme(palette, brightness).colorScheme);
        final wanted = palette.bubble(brightness);
        if (approved[(palette, brightness)] case final colors?) {
          expect(wanted, Color(colors.last));
        }
        for (final (a, b) in [
          (shown.r, wanted.r),
          (shown.g, wanted.g),
          (shown.b, wanted.b),
        ]) {
          expect(a, closeTo(b, 1.01 / 255), reason: '$palette $brightness');
        }
      }
    }
  });

  test('a selected row and a chip\'s check mark stand out', () {
    for (final palette in CodeWalkPalette.values) {
      for (final brightness in Brightness.values) {
        final s = _theme(palette, brightness).colorScheme;
        final row = s.secondaryContainer;
        for (final back in [s.surface, s.surfaceContainerHigh]) {
          final apart = [
            (row.r - back.r).abs(),
            (row.g - back.g).abs(),
            (row.b - back.b).abs(),
          ].reduce((a, b) => a > b ? a : b);
          expect(
            apart * 255,
            greaterThanOrEqualTo(12),
            reason: '$palette $brightness $row on $back',
          );
        }
        final check = chipCheckmarkColor(s.primary);
        final scrimmed = Color.alphaBlend(const Color(0x60191919), s.primary);
        expect(contrastRatio(check, scrimmed), greaterThanOrEqualTo(3));
      }
    }
  });

  test('contrast moves text and lines both ways', () {
    for (final palette in CodeWalkPalette.values) {
      for (final brightness in Brightness.values) {
        double text(double contrast) {
          final s = _theme(palette, brightness, contrast: contrast).colorScheme;
          return contrastRatio(s.onSurface, s.surface);
        }

        double line(double contrast) {
          final s = _theme(palette, brightness, contrast: contrast).colorScheme;
          return contrastRatio(s.outlineVariant, s.surface);
        }

        for (final of in [text, line]) {
          expect(of(1), greaterThan(of(0.5)));
          expect(of(0.5), greaterThan(of(0)));
          expect(of(0), greaterThan(of(-1)));
        }
      }
    }
  });

  test('AMOLED blacks the surfaces and keeps the accents', () {
    for (final palette in CodeWalkPalette.values) {
      final theme = _theme(palette, Brightness.dark, amoled: true);
      final s = theme.colorScheme;
      expect(
        {
          s.surface,
          s.surfaceContainer,
          s.surfaceContainerHighest,
          theme.surfaceTokens.cardSurface,
          theme.surfaceTokens.composerSurface,
          theme.extension<OpenCodeThemeTokens>()!.codeBlockBackground,
        },
        {Colors.black},
      );
      expect(s.primary, _theme(palette, Brightness.dark).colorScheme.primary);
    }
  });

  test('a color saved before the palettes keeps the nearest one', () {
    for (final (seed, palette) in [
      (null, CodeWalkPalette.classic),
      // CodeWalk Blue, Deep Purple, Ocean Teal, Sunset Orange, Forest Green.
      (0xFF3A6EA5, CodeWalkPalette.classic),
      (0xFF6750A4, CodeWalkPalette.aurora),
      (0xFF006B5E, CodeWalkPalette.jade),
      (0xFFBC5B2E, CodeWalkPalette.coral),
      (0xFF386A20, CodeWalkPalette.jade),
      // Any other value the storage accepts.
      (0xFF777777, CodeWalkPalette.grafite),
      (0xFFE0A000, CodeWalkPalette.ambar),
      (0xFF0088A8, CodeWalkPalette.oceano),
      (0, CodeWalkPalette.grafite),
    ]) {
      expect(codeWalkPaletteFor(seed), palette, reason: '$seed');
    }
    for (final palette in CodeWalkPalette.values) {
      expect(codeWalkPaletteFor(palette.seed), palette);
      expect(
        _theme(palette, Brightness.dark).extension<LeafPaletteTheme>()!.palette,
        palette.leaves,
      );
    }
    expect(CodeWalkPalette.claude.leaves, LeafPalette.coral);
    expect(CodeWalkPalette.codex.leaves, LeafPalette.grafite);
  });

  testWidgets('links in a message take the palette; other themes keep theirs', (
    tester,
  ) async {
    Future<Color?> link(ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          themeAnimationDuration: Duration.zero,
          localizationsDelegates: V2Localizations.localizationsDelegates,
          home: const Scaffold(
            body: CanonicalMessageBody(
              source: '[docs](https://example.com)',
              complete: true,
            ),
          ),
        ),
      );
      Color? color;
      tester
          .widget<RichText>(
            find.textContaining('docs', findRichText: true).first,
          )
          .text
          .visitChildren((span) {
            if (span is TextSpan && span.text == 'docs') {
              color = span.style?.color;
            }
            return color == null;
          });
      return color;
    }

    final classic = _theme(CodeWalkPalette.classic, Brightness.light);
    expect(await link(classic), classic.colorScheme.primary);
    final claude = _theme(CodeWalkPalette.claude, Brightness.dark);
    expect(await link(claude), claude.colorScheme.secondary);
    final github = resolveAppearanceThemes(preset: OpenCodeThemePreset.github);
    expect(await link(github.light), Colors.blue);
  });

  testWidgets('the chips choose a palette, and Classic clears the choice', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final graph = createAppDependencies(initialLink: Uri(path: '/settings'));
    // Saved by an older version, as Deep Purple.
    graph.preferences.setCustomColorSeed(0xFF6750A4);
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: graph,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('settings_destination_appearance')),
    );
    await tester.pumpAndSettle();
    List<String> selected() => [
      for (final palette in CodeWalkPalette.values)
        if (tester
            .widget<FilterChip>(
              find.byKey(ValueKey('settings_brand_${palette.name}')),
            )
            .selected)
          palette.name,
    ];
    Future<void> tap(CodeWalkPalette palette) async {
      final chip = find.byKey(ValueKey('settings_brand_${palette.name}'));
      await Scrollable.ensureVisible(tester.element(chip), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    final chip = find.byKey(const ValueKey('settings_brand_aurora'));
    expect(
      tester.widget<FilterChip>(chip).checkmarkColor,
      chipCheckmarkColor(Theme.of(tester.element(chip)).colorScheme.primary),
    );
    expect(selected(), ['aurora']);
    expect(graph.preferences.customColorSeed, 0xFF6750A4);
    for (final palette in [CodeWalkPalette.claude, CodeWalkPalette.codex]) {
      await tap(palette);
      expect(selected(), [palette.name]);
      expect(graph.preferences.customColorSeed, palette.seed);
    }
    await tap(CodeWalkPalette.classic);
    expect(selected(), ['classic']);
    expect(graph.preferences.customColorSeed, isNull);
    graph.preferences.setThemePreset(OpenCodeThemePreset.github);
    await tester.pumpAndSettle();
    expect(selected(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
