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

/// Provider id of DeepSeek's own service, the only one this schedule is known
/// to price (#671).
const deepSeekProviderId = 'deepseek';

final _idBrand = RegExp(
  r'(?:^|[/:])deepseek(?:$|[-_/\s.\d])',
  caseSensitive: false,
);
final _labelBrand = RegExp(r'^deepseek(?:$|[-_\s.\d])', caseSensitive: false);

bool _matchesModelEntry(ModelEntry model) =>
    _idBrand.hasMatch(model.id) ||
    (model.family != null && _idBrand.hasMatch(model.family!)) ||
    _labelBrand.hasMatch(model.label.trim());

/// Whether [model] is a recognizable DeepSeek model served by DeepSeek's own
/// provider (#671). The same model through any other provider is not: that
/// provider sets its own prices.
bool isOfficialDeepSeekModel(ModelEntry model) =>
    model.providerId == deepSeekProviderId && _matchesModelEntry(model);

/// Whether [state]'s effective model is an official DeepSeek model (#576,
/// #671): its catalog entry, or its own or the default's provider and model
/// ids while the catalog does not list it.
///
/// An unknown provider (a default known only by name, an id several providers
/// share) never matches.
bool isDeepSeekSelection(SessionSelectionState state) {
  final selection = state.selection;
  if (selection == null) return false;
  final catalog = state.effectiveCatalogModel;
  if (catalog != null) return isOfficialDeepSeekModel(catalog);
  final modelId = selection.modelId;
  final (providerId, id) = modelId != null
      ? (selection.modelProviderId, modelId)
      : (state.defaultModelRef?.providerId, state.defaultModelRef?.id);
  return providerId == deepSeekProviderId &&
      id != null &&
      _idBrand.hasMatch(id);
}
