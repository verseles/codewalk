import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/theme/contrast_color.dart';

/// Whether a quota ring shows each window of its service, instead of only the
/// most used one (#781).
bool quotaRingShowsEveryWindow(BuildContext context) =>
    context.watch<AppPreferencesController?>()?.quotaRingEveryWindow ?? true;

/// Whether only the windows of the service itself count for its ring: Gemini's
/// login also tells the limits of a group of other models (#764).
bool quotaRingOwnServiceOnly(QuotaProvider provider) =>
    provider == QuotaProvider.gemini;

/// A window that a quota ring shows, and the color of its arc.
typedef QuotaRingWindow = ({ProviderQuotaWindow window, Color color});

/// What the ring of [provider] shows of [windows] when it shows each of them
/// (#781): the short one in blue, the weekly one in yellow and the monthly one
/// in red, or blue for the only one there is.
List<QuotaRingWindow> quotaRingWindows(
  ColorScheme scheme,
  QuotaProvider provider,
  Iterable<ProviderQuotaWindow> windows,
) {
  final slots = selectQuotaRingWindows(
    windows,
    ownServiceOnly: quotaRingOwnServiceOnly(provider),
  );
  return [
    for (final MapEntry(key: slot, value: window) in slots.entries)
      (
        window: window,
        color: _color(scheme, slots.length == 1 ? QuotaRingSlot.short : slot),
      ),
  ];
}

/// The same in every theme, so a color always means the same window; only
/// darker or lighter where it would not show on the toolbar.
Color _color(ColorScheme scheme, QuotaRingSlot slot) =>
    ensureForegroundContrast(
      switch (slot) {
        QuotaRingSlot.short => const Color(0xFF4C9AFF),
        // A stronger one on light, where it has to be darkened.
        QuotaRingSlot.weekly =>
          scheme.brightness == Brightness.dark
              ? const Color(0xFFF5C242)
              : const Color(0xFFFFB300),
        QuotaRingSlot.monthly => const Color(0xFFEF5350),
      },
      scheme.surface,
      minRatio: 3,
    );
