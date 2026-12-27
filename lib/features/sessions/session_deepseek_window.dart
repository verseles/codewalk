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

// A dot also leads: Bedrock's ids read `us.deepseek.r1-v1:0`.
final _idBrand = RegExp(
  r'(?:^|[./:])deepseek(?:$|[-_/\s.\d])',
  caseSensitive: false,
);
final _labelBrand = RegExp(r'^deepseek(?:$|[-_\s.\d])', caseSensitive: false);

/// Whether [model] is a recognizable DeepSeek model, whatever provider serves
/// it (#746): the brand in its id, family or label, never the provider's name
/// alone, a generic `DS` or a word such as `deepseeker`.
bool isDeepSeekModel(ModelEntry model) =>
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

/// Whether [state]'s effective model is a recognizable DeepSeek model of any
/// provider (#576, #746): by its id, its catalog entry, or the default's id or
/// name when nothing else tells it.
bool isDeepSeekSelection(SessionSelectionState state) {
  final selection = state.selection;
  if (selection == null) return false;
  final catalog = state.effectiveCatalogModel;
  final modelId = selection.modelId;
  if (modelId != null) {
    return _idBrand.hasMatch(modelId) ||
        (catalog != null && isDeepSeekModel(catalog));
  }
  if (catalog != null) return isDeepSeekModel(catalog);
  final defaultRef = state.defaultModelRef;
  if (defaultRef != null && _idBrand.hasMatch(defaultRef.id)) return true;

  final name = _stripDefaultVariant(state.defaultModel ?? '').trim();
  if (name.isEmpty) return false;
  if (_idBrand.hasMatch(name) || _labelBrand.hasMatch(name)) return true;
  // The server named the model by id, so an alias cannot stand for another.
  if (defaultRef != null) return false;
  // A default known only by name: every model that has it must be DeepSeek.
  final named = state.models.where((model) {
    final label = model.label.trim();
    return model.id == name || (label.isEmpty ? model.id : label) == name;
  });
  return named.isNotEmpty && named.every(isDeepSeekModel);
}
