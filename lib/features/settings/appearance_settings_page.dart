// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/codewalk_palettes.dart';
import '../../shared/theme/contrast_color.dart';
import '../../shared/theme/conversation_fonts.dart';
import '../../shared/theme/opencode_theme_preferences.dart';
import '../../shared/theme/opencode_theme_presets.dart';
import '../../shared/theme/theme_preferences.dart';
import '../../shared/widgets/searchable_picker.dart';

enum _ThemeFamily { classic, presets }

/// Ported appearance controls; the broader settings shell belongs to V2-071C.
class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppPreferencesController>();
    final l = context.v2L10n;
    final presetActive = p.themePreset != null;
    final dynamicActive = p.useDynamicColor && p.dynamicColorAvailable;
    final colorsEnabled = !presetActive && !dynamicActive;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final densityLabels = [
      l.settingsAppearanceDensityExtraDense,
      l.settingsAppearanceDensityDense,
      l.settingsAppearanceDensityNormal,
      l.settingsAppearanceDensitySpacious,
      l.settingsAppearanceDensityExtraSpacious,
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('appearance_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            if (p.hasPersistenceError)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.settingsStorageError),
                      TextButton(
                        onPressed: p.retryPersistence,
                        child: Text(l.chatRetry),
                      ),
                    ],
                  ),
                ),
              ),
            _card(context, l.settingsAppearanceTheme, [
              Text(l.settingsAppearanceThemeDescription),
              const SizedBox(height: 12),
              _choice<ThemeMode>(
                key: const ValueKey('settings_theme_mode_segmented'),
                label: l.settingsAppearanceTheme,
                value: p.themeMode,
                options: {
                  ThemeMode.system: l.settingsAppearanceSystem,
                  ThemeMode.light: l.settingsAppearanceLight,
                  ThemeMode.dark: l.settingsAppearanceDark,
                },
                onChanged: p.setThemeMode,
              ),
              const SizedBox(height: 12),
              _choice<_ThemeFamily>(
                key: const ValueKey('settings_theme_family_segmented'),
                label: l.settingsAppearancePresetPalette,
                value: presetActive
                    ? _ThemeFamily.presets
                    : _ThemeFamily.classic,
                options: {
                  _ThemeFamily.classic: l.settingsAppearanceCodeWalkClassic,
                  _ThemeFamily.presets: l.settingsAppearanceOpenCodePresets,
                },
                onChanged: (family) => p.setThemePreset(
                  family == _ThemeFamily.classic
                      ? null
                      : kDefaultOpenCodeThemePreset,
                ),
              ),
              if (presetActive) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const ValueKey('settings_theme_preset_dropdown'),
                  onPressed: () => _pickPreset(context, p),
                  child: Text(
                    '${l.settingsAppearancePresetPalette}: ${openCodeThemePresetLabel(p.themePreset!)}',
                  ),
                ),
                Text(
                  l.settingsAppearancePresetHelper,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_amoled_dark'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.settingsAppearanceAmoledDark),
                subtitle: Text(
                  dark
                      ? l.settingsAppearanceAmoledDarkActive
                      : l.settingsAppearanceAmoledDarkInactive,
                ),
                value: p.useAmoledDark,
                onChanged: dark ? p.setUseAmoledDark : null,
              ),
            ]),
            _card(context, l.settingsAppearanceBrandColor, [
              if (p.dynamicColorAvailable)
                SwitchListTile.adaptive(
                  key: const ValueKey('settings_toggle_dynamic_color'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.settingsAppearanceWallpaperColors),
                  subtitle: Text(
                    presetActive
                        ? l.settingsAppearanceWallpaperPresetBlocked
                        : l.settingsAppearanceWallpaperNormal,
                  ),
                  value: p.useDynamicColor,
                  onChanged: presetActive ? null : p.setUseDynamicColor,
                ),
              Text(
                presetActive
                    ? l.settingsAppearanceBrandColorPresetBlocked
                    : dynamicActive
                    ? l.settingsAppearanceBrandColorDynamicBlocked
                    : l.settingsAppearanceBrandColorNormal,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (palette, color) in [
                    for (final palette in CodeWalkPalette.values)
                      (
                        palette,
                        codeWalkSchemeFor(
                          palette,
                          Theme.of(context).brightness,
                        ).primary,
                      ),
                  ])
                    FilterChip(
                      key: ValueKey('settings_brand_${palette.name}'),
                      checkmarkColor: chipCheckmarkColor(color),
                      label: Text(palette.label(l)),
                      avatar: CircleAvatar(backgroundColor: color),
                      selected:
                          colorsEnabled &&
                          codeWalkPaletteFor(p.customColorSeed) == palette,
                      // Classic is what no choice means.
                      onSelected: colorsEnabled
                          ? (selected) => p.setCustomColorSeed(
                              selected && palette != CodeWalkPalette.classic
                                  ? palette.seed
                                  : null,
                            )
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                l.settingsAppearancePaletteInspired,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Text(
                '${l.settingsAppearanceContrast}: ${_contrastLabel(l, p.contrastLevel)}',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                presetActive
                    ? l.settingsAppearanceContrastPresetBlocked
                    : dynamicActive
                    ? l.settingsAppearanceContrastDynamicBlocked
                    : l.settingsAppearanceContrastNormal,
              ),
              Slider(
                key: const ValueKey('settings_contrast_slider'),
                min: -1,
                max: 1,
                divisions: 6,
                value: p.contrastLevel,
                label: _contrastLabel(l, p.contrastLevel),
                onChanged: colorsEnabled ? p.setContrastLevel : null,
              ),
            ]),
            _card(context, l.settingsAppearanceDensity, [
              Text(l.settingsAppearanceDensityDescription),
              const SizedBox(height: 12),
              SearchablePickerField<AppDensity>(
                key: ValueKey('settings_density_${p.density.name}'),
                label: l.settingsAppearanceDensity,
                value: p.density,
                options: {
                  for (final density in AppDensity.values)
                    density: densityLabels[density.index],
                },
                onChanged: p.setDensity,
              ),
            ]),
            _card(context, l.settingsAppearanceFontSize, [
              _scale(
                context,
                key: const ValueKey('settings_system_text_scale'),
                title: l.settingsAppearanceSystemFontScale,
                description: l.settingsAppearanceSystemFontScaleDescription,
                value: p.systemTextScale,
                onChanged: p.setSystemTextScale,
              ),
              const SizedBox(height: 12),
              _scale(
                context,
                key: const ValueKey('settings_conversation_text_scale'),
                title: l.settingsAppearanceChatFontScale,
                description: l.settingsAppearanceChatFontScaleDescription,
                value: p.conversationTextScale,
                onChanged: p.setConversationTextScale,
              ),
            ]),
            _card(context, l.settingsAppearanceFonts, [
              Text(l.settingsAppearanceFontsDescription),
              const SizedBox(height: 12),
              SearchablePickerField<ConversationTextFont>(
                key: ValueKey('settings_text_font_${p.textFont.name}'),
                label: l.settingsAppearanceTextFont,
                value: p.textFont,
                options: {
                  ConversationTextFont.robotoFlex: 'Roboto Flex',
                  ConversationTextFont.system: l.settingsAppearanceSystemFont,
                },
                onChanged: p.setTextFont,
              ),
              const SizedBox(height: 12),
              SearchablePickerField<ConversationCodeFont>(
                key: ValueKey('settings_code_font_${p.codeFont.name}'),
                label: l.settingsAppearanceCodeFont,
                value: p.codeFont,
                options: {
                  ConversationCodeFont.monaspaceNeon: 'Monaspace Neon',
                  ConversationCodeFont.system: l.settingsAppearanceSystemFont,
                },
                onChanged: p.setCodeFont,
              ),
            ]),
            _card(context, l.settingsAppearanceQuotaBars, [
              Text(l.settingsAppearanceQuotaBarsDescription),
              const SizedBox(height: 12),
              _choice<bool>(
                key: const ValueKey('settings_quota_bar_style'),
                label: l.settingsAppearanceQuotaBarStyle,
                value: p.quotaBarBlocks,
                options: {
                  true: l.settingsAppearanceQuotaBarBlocks,
                  false: l.settingsAppearanceQuotaBarContinuous,
                },
                onChanged: p.setQuotaBarBlocks,
              ),
              const SizedBox(height: 12),
              _choice<bool>(
                key: const ValueKey('settings_quota_show'),
                label: l.settingsAppearanceQuotaShow,
                value: p.quotaShowRemaining,
                options: {
                  false: l.settingsAppearanceQuotaUsed,
                  true: l.settingsAppearanceQuotaRemaining,
                },
                onChanged: p.setQuotaShowRemaining,
              ),
              const SizedBox(height: 16),
              Text(l.settingsAppearanceQuotaRingDescription),
              const SizedBox(height: 12),
              _choice<bool>(
                key: const ValueKey('settings_quota_ring'),
                label: l.settingsAppearanceQuotaRing,
                value: p.quotaRingEveryWindow,
                options: {
                  true: l.settingsAppearanceQuotaRingEvery,
                  false: l.settingsAppearanceQuotaRingMostUsed,
                },
                onChanged: p.setQuotaRingEveryWindow,
              ),
            ]),
            _card(context, l.settingsAppearanceMathRendering, [
              SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_math_rendering'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.settingsAppearanceMathRenderingDescription),
                value: p.mathRendering,
                onChanged: p.setMathRendering,
              ),
            ]),
            // The retained reference's display toggles: reasoning and tool
            // calls can leave the timeline without leaving the session.
            _card(context, l.settingsAppearanceThinkingBubbles, [
              SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_thinking_bubbles'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.settingsAppearanceThinkingBubblesDescription),
                value: p.showReasoning,
                onChanged: p.setShowReasoning,
              ),
            ]),
            _card(context, l.settingsAppearanceToolCallBubbles, [
              SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_tool_call_bubbles'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.settingsAppearanceToolCallBubblesDescription),
                value: p.showToolCalls,
                onChanged: p.setShowToolCalls,
              ),
            ]),
            _card(context, l.settingsAppearanceComposerTips, [
              SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_composer_tips'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.settingsAppearanceComposerTipsDescription),
                value: p.composerTips,
                onChanged: p.setComposerTips,
              ),
            ]),
            _card(context, l.settingsAppearanceSessionTabs, [
              SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_session_tabs'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.settingsAppearanceSessionTabsDescription),
                value: p.showSessionTabs,
                onChanged: p.setShowSessionTabs,
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, String title, List<Widget> children) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _scale(
    BuildContext context, {
    required Key key,
    required String title,
    required String description,
    required double value,
    required ValueChanged<double> onChanged,
  }) {
    final percent = '${(value * 100).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('$title: $percent', style: Theme.of(context).textTheme.titleSmall),
        Text(description),
        Slider(
          key: key,
          min: AppPreferencesController.textScaleMin,
          max: AppPreferencesController.textScaleMax,
          divisions: 16,
          value: value,
          label: percent,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Future<void> _pickPreset(
    BuildContext context,
    AppPreferencesController p,
  ) async {
    final selected = await showSearchablePicker<OpenCodeThemePreset>(
      context,
      title: context.v2L10n.settingsAppearancePresetPalette,
      options: {
        for (final preset in openCodeThemePresetOptions())
          preset: openCodeThemePresetLabel(preset),
      },
      selected: p.themePreset,
    );
    if (selected != null && !p.isDisposed) p.setThemePreset(selected);
  }
}

Widget _choice<T extends Object>({
  required Key key,
  required String label,
  required T value,
  required Map<T, String> options,
  required ValueChanged<T> onChanged,
}) => LayoutBuilder(
  builder: (context, constraints) {
    // Long translations and enlarged text retain usable controls on phones.
    if (constraints.maxWidth < 380 ||
        MediaQuery.textScalerOf(context).scale(14) > 18) {
      return SearchablePickerField<T>(
        key: ValueKey((key, value)),
        label: label,
        value: value,
        options: options,
        onChanged: onChanged,
      );
    }
    return SegmentedButton<T>(
      key: key,
      segments: [
        for (final option in options.entries)
          ButtonSegment(value: option.key, label: Text(option.value)),
      ],
      selected: {value},
      onSelectionChanged: (next) => onChanged(next.first),
    );
  },
);

String _contrastLabel(V2Localizations l, double value) {
  if (value <= -0.83) return l.settingsAppearanceContrastReduced;
  if (value <= -0.17) return l.settingsAppearanceContrastLow;
  if (value <= 0.17) return l.settingsAppearanceContrastStandard;
  if (value <= 0.58) return l.settingsAppearanceContrastMedium;
  if (value <= 0.83) return l.settingsAppearanceContrastMediumHigh;
  return l.settingsAppearanceContrastHigh;
}
