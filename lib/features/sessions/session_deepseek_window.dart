import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_selection.dart';

/// Fixed DeepSeek peak/off-peak schedule state (#576).
enum DeepSeekPricingWindow { offPeak, peak }

/// Short, untranslated status literals displayed beside the model chip (#576).
const deepSeekOffPeakLabel = 'OFF-PEAK';
const deepSeekPeakLabel = 'PEAK 2x';

/// Classification of an instant under DeepSeek's fixed weekly UTC schedule and
/// the exact UTC instant when the state next changes.
final class DeepSeekWindowStatus {
  const DeepSeekWindowStatus({
    required this.window,
    required this.nextTransitionUtc,
  });

  final DeepSeekPricingWindow window;
  final DateTime nextTransitionUtc;

  bool get isPeak => window == DeepSeekPricingWindow.peak;
  String get label => isPeak ? deepSeekPeakLabel : deepSeekOffPeakLabel;

  @override
  bool operator ==(Object other) =>
      other is DeepSeekWindowStatus &&
      other.window == window &&
      other.nextTransitionUtc == nextTransitionUtc;

  @override
  int get hashCode => Object.hash(window, nextTransitionUtc);
}

/// Evaluates DeepSeek's hardcoded peak pricing schedule for [now] (#576).
///
/// The supplied local or UTC instant is converted via [DateTime.toUtc] so the
/// device's clock and timezone determine the exact UTC instant:
/// - Peak (2x): Monday–Friday `[01:00, 04:00)` and `[06:00, 10:00)` UTC
///   (`09:00–12:00` and `14:00–18:00` CST / UTC+8).
/// - Off-peak: all other weekday hours and all day Saturday & Sunday.
///
/// Official Chinese public holidays are intentionally not modeled in this
/// hardcoded reference schedule.
DeepSeekWindowStatus deepSeekWindowAt(DateTime now) {
  final utc = now.toUtc();
  final weekday = utc.weekday;
  final minuteOfDay = utc.hour * 60 + utc.minute;

  if (weekday == DateTime.saturday) {
    return DeepSeekWindowStatus(
      window: DeepSeekPricingWindow.offPeak,
      nextTransitionUtc: DateTime.utc(utc.year, utc.month, utc.day + 2, 1),
    );
  }
  if (weekday == DateTime.sunday) {
    return DeepSeekWindowStatus(
      window: DeepSeekPricingWindow.offPeak,
      nextTransitionUtc: DateTime.utc(utc.year, utc.month, utc.day + 1, 1),
    );
  }

  // Monday–Friday in UTC.
  if (minuteOfDay < 60) {
    return DeepSeekWindowStatus(
      window: DeepSeekPricingWindow.offPeak,
      nextTransitionUtc: DateTime.utc(utc.year, utc.month, utc.day, 1),
    );
  }
  if (minuteOfDay < 240) {
    return DeepSeekWindowStatus(
      window: DeepSeekPricingWindow.peak,
      nextTransitionUtc: DateTime.utc(utc.year, utc.month, utc.day, 4),
    );
  }
  if (minuteOfDay < 360) {
    return DeepSeekWindowStatus(
      window: DeepSeekPricingWindow.offPeak,
      nextTransitionUtc: DateTime.utc(utc.year, utc.month, utc.day, 6),
    );
  }
  if (minuteOfDay < 600) {
    return DeepSeekWindowStatus(
      window: DeepSeekPricingWindow.peak,
      nextTransitionUtc: DateTime.utc(utc.year, utc.month, utc.day, 10),
    );
  }
  final daysToNextWeekday = weekday == DateTime.friday ? 3 : 1;
  return DeepSeekWindowStatus(
    window: DeepSeekPricingWindow.offPeak,
    nextTransitionUtc: DateTime.utc(
      utc.year,
      utc.month,
      utc.day + daysToNextWeekday,
      1,
    ),
  );
}

final _idBrand = RegExp(
  r'(?:^|[/:])deepseek(?:$|[-_/\s.\d])',
  caseSensitive: false,
);
final _labelBrand = RegExp(r'^deepseek(?:$|[-_\s.\d])', caseSensitive: false);

bool _matchesModelEntry(ModelEntry model) =>
    _idBrand.hasMatch(model.id) ||
    (model.family != null && _idBrand.hasMatch(model.family!)) ||
    _labelBrand.hasMatch(model.label.trim());

String _stripDefaultVariant(String value) {
  final hash = value.lastIndexOf('#');
  if (hash <= 0) return value;
  final variant = value.substring(hash + 1);
  if (variant.isEmpty || variant.contains(RegExp(r'\s'))) return value;
  final name = value.substring(0, hash);
  if (name.trimRight() != name) return value;
  return name;
}

/// Whether [state]'s effective model is a recognizable DeepSeek model (#576).
///
/// Uses only unshortened canonical model IDs, catalog family/label, and
/// server-default identity; never branches on harness name, never matches
/// provider names alone, generic `DS`, or unrelated words such as `deepseeker`.
bool isDeepSeekSelection(SessionSelectionState state) {
  final selection = state.selection;
  if (selection == null) return false;

  final catalog = state.effectiveCatalogModel;
  final explicitModelId = selection.modelId;
  if (explicitModelId != null) {
    if (_idBrand.hasMatch(explicitModelId)) return true;
    return catalog != null && _matchesModelEntry(catalog);
  }

  // Server/agent default path when no explicit model is selected.
  if (catalog != null) return _matchesModelEntry(catalog);
  final defaultRef = state.defaultModelRef;
  if (defaultRef != null) return _idBrand.hasMatch(defaultRef.id);

  final rawDefault = state.defaultModel;
  if (rawDefault == null || rawDefault.trim().isEmpty) return false;
  final base = _stripDefaultVariant(rawDefault).trim();
  if (_idBrand.hasMatch(base) || _labelBrand.hasMatch(base)) return true;

  // Fallback for hosts that supply only a default display name/id without ref:
  // use catalog metadata only when it uniquely identifies one model.
  ModelEntry? unique;
  for (final m in state.models) {
    final label = m.label.trim().isEmpty ? m.id : m.label.trim();
    if (m.id == base || label == base) {
      if (unique != null) return false;
      unique = m;
    }
  }
  return unique != null && _matchesModelEntry(unique);
}
