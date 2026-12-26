import 'package:codewalk/features/quotas/provider_quota_brand.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk/shared/theme/appearance_theme_resolver.dart';
import 'package:codewalk/shared/theme/codewalk_palettes.dart';
import 'package:codewalk/shared/theme/contrast_color.dart';
import 'package:codewalk/shared/theme/opencode_theme_preferences.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _colored = {
  QuotaProvider.chatGpt,
  QuotaProvider.anthropic,
  QuotaProvider.gemini,
};

void main() {
  final themes = <String, ThemeData>{
    for (final preset in [null, ...OpenCodeThemePreset.values])
      for (final amoled in [false, true])
        if (resolveAppearanceThemes(preset: preset, useAmoledDark: amoled)
            case final pair) ...{
          if (!amoled) '${preset?.name ?? 'classic'} light': pair.light,
          '${preset?.name ?? 'classic'} ${amoled ? 'amoled' : 'dark'}':
              pair.dark,
        },
    for (final palette in CodeWalkPalette.values.skip(1))
      for (final amoled in [false, true])
        if (resolveAppearanceThemes(
              customColorSeed: palette.seed,
              useAmoledDark: amoled,
            )
            case final pair) ...{
          if (!amoled) '${palette.name} palette light': pair.light,
          '${palette.name} palette ${amoled ? 'amoled' : 'dark'}': pair.dark,
        },
  };

  test('each color of its own reads on every surface that shows it (#662)', () {
    expect(
      themes,
      hasLength(
        3 * (OpenCodeThemePreset.values.length + CodeWalkPalette.values.length),
      ),
    );
    for (final MapEntry(key: name, value: theme) in themes.entries) {
      final scheme = theme.colorScheme;
      final surfaces = {
        'sheet': scheme.surfaceContainerLow,
        'popover': scheme.surfaceContainer,
        'dialog': scheme.surfaceContainerHigh,
        'settings card': theme.surfaceTokens.cardSurface,
      };
      for (final provider in QuotaProvider.values) {
        // The others are the theme's own text.
        if (!_colored.contains(provider)) {
          expect(providerQuotaColor(scheme, provider), scheme.onSurface);
          continue;
        }
        final color = providerQuotaColor(scheme, provider);
        for (final MapEntry(key: where, value: surface) in surfaces.entries) {
          expect(
            contrastRatio(color, surface),
            greaterThanOrEqualTo(4.5),
            reason: '${provider.name} on the $where in $name',
          );
          // While its row flashes (#661).
          final flash = Color.alphaBlend(
            scheme.onSurface.withValues(alpha: 0.12),
            surface,
          );
          expect(
            contrastRatio(color, flash),
            greaterThanOrEqualTo(3),
            reason: '${provider.name} on the flashing $where in $name',
          );
        }
      }
    }
  });

  test('Claude Code is orange, Gemini blue and Codex black or white', () {
    for (final theme in themes.values) {
      final scheme = theme.colorScheme;
      Color of(QuotaProvider provider) => providerQuotaColor(scheme, provider);
      final orange = HSLColor.fromColor(of(QuotaProvider.anthropic));
      expect(orange.hue, inInclusiveRange(15, 35));
      final blue = HSLColor.fromColor(of(QuotaProvider.gemini));
      expect(blue.hue, inInclusiveRange(205, 230));
      expect(of(QuotaProvider.chatGpt), anyOf(Colors.black, Colors.white));
    }
    final classic = resolveAppearanceThemes();
    expect(
      providerQuotaColor(classic.light.colorScheme, QuotaProvider.chatGpt),
      Colors.black,
    );
    expect(
      providerQuotaColor(classic.dark.colorScheme, QuotaProvider.chatGpt),
      Colors.white,
    );
  });

  testWidgets('every service has a logo that grows with the text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Row(
            children: [
              for (final provider in QuotaProvider.values)
                ProviderQuotaLogo(provider, color: Colors.red),
            ],
          ),
        ),
      ),
    );
    final logos = find.byType(ProviderQuotaLogo);
    expect(logos, findsNWidgets(QuotaProvider.values.length));
    for (var i = 0; i < QuotaProvider.values.length; i++) {
      expect(tester.getSize(logos.at(i)), const Size.square(24));
    }
    // One is drawn, the others are glyphs of the icon font.
    expect(find.byType(Icon), findsNWidgets(QuotaProvider.values.length - 1));
    expect(
      find.descendant(
        of: logos.at(QuotaProvider.chatGpt.index),
        matching: find.byType(CustomPaint),
      ),
      paints..path(color: Colors.red),
    );
  });

  test('the OpenAI mark keeps its box, its ring and its open center', () {
    final bounds = openAiMark.getBounds();
    expect(bounds.left, closeTo(0, 0.05));
    expect(bounds.top, closeTo(0, 0.05));
    expect(bounds.right, closeTo(24, 0.05));
    expect(bounds.bottom, closeTo(23.787, 0.05));
    expect(openAiMark.contains(const Offset(10.2, 0.7)), isTrue);
    expect(openAiMark.contains(const Offset(12, 12)), isFalse);
  });
}
