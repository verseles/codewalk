import 'catalog.dart';
import 'session.dart';

/// The model a harness recommends for a short errand of the app itself
/// (#744): cheap or free, still able to use tools.
final class LightModel {
  const LightModel({
    required this.selection,
    required this.label,
    this.free = false,
  });

  /// The model and its variant; nothing else of a selection.
  final Selection selection;

  /// The model's name and, when one was chosen, its effort.
  final String label;

  /// Whether the harness's own free tier serves it.
  final bool free;
}

/// One line of a harness's preference: the models whose id matches [id].
final class LightModelRule {
  const LightModelRule(
    this.id, {
    this.providerId,
    this.efforts = const [],
    this.free = false,
  });

  final RegExp id;
  final String? providerId;

  /// The variants to run it with, the first one it offers.
  final List<String> efforts;

  /// Only models the catalog states to be free.
  final bool free;
}

/// The model of the first of [rules] that [models] can satisfy, the newest
/// when several do; null when none does.
LightModel? pickLightModel(
  Iterable<ModelEntry> models,
  Iterable<LightModelRule> rules,
) {
  for (final rule in rules) {
    ModelEntry? best;
    for (final model in models) {
      if (model.deprecated ||
          model.tools == false ||
          (rule.providerId != null && rule.providerId != model.providerId) ||
          (rule.free && !model.free) ||
          !rule.id.hasMatch(model.id)) {
        continue;
      }
      if (best == null || _compare(model, best) > 0) best = model;
    }
    if (best == null) continue;
    final effort = rule.efforts.where(best.variants.contains).firstOrNull;
    final name = best.label.isEmpty ? best.id : best.label;
    return LightModel(
      selection: Selection(
        modelId: best.id,
        modelProviderId: best.providerId,
        modelVariant: effort,
      ),
      label: effort == null ? name : '$name · $effort',
      free: rule.free,
    );
  }
  return null;
}

/// By release date where both state it, else by the numbers in the id.
int _compare(ModelEntry a, ModelEntry b) {
  if ((a.released, b.released) case (final x?, final y?) when x != y) {
    return x.compareTo(y);
  }
  final left = _numbers(a.id), right = _numbers(b.id);
  for (var i = 0; i < left.length && i < right.length; i++) {
    if (left[i] != right[i]) return left[i].compareTo(right[i]);
  }
  return left.length.compareTo(right.length);
}

List<int> _numbers(String id) => [
  for (final match in RegExp(r'\d{1,9}').allMatches(id)) int.parse(match[0]!),
];
