import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_acp.dart';
import 'antigravity_models.dart';
import 'antigravity_projection_json.dart';

bool _validMode(String? mode) =>
    mode != null && const {'default', 'accept-edits', 'plan'}.contains(mode);

void validateAntigravitySelection(Selection change) {
  if (change.agentId != null ||
      (change.modelProviderId != null &&
          change.modelProviderId != antigravityProviderId)) {
    throw ArgumentError();
  }
  for (final mode in [change.modeId, change.permissionMode]) {
    if (mode != null && !_validMode(mode)) {
      throw ArgumentError();
    }
  }
}

/// What a taken change says beyond its reply, which may only acknowledge it or
/// leave out the option it set. Null when the reply reports that option.
Selection? acknowledgedAntigravitySelection(
  AcpRequest call,
  AcpResponse reply,
) {
  if (call.method != AcpMethod.setConfigOption || reply.error != null) {
    return null;
  }
  final reported = {
    for (final option in objects(object(reply.result)['configOptions']))
      option['id']: nonempty(option['currentValue']),
  };
  final id = call.params['configId'];
  final value = nonempty(call.params['value']);
  if (value == null || reported[id] != null) return null;
  return switch (id) {
    // The level reported beside it is the new model's.
    'model' => Selection(modelId: value, effort: reported['thought_level']),
    'thought_level' => Selection(effort: value),
    'mode' when value != 'auto' => Selection(modeId: value),
    _ => null,
  };
}

/// What is saved beside a session for its next run.
String encodeAntigravitySelection(Selection selection) => jsonEncode({
  'model': selection.modelId,
  'effort': selection.effort,
  'mode': selection.modeId,
});

/// The selection saved beside a session, or null when it cannot be read.
Selection? savedAntigravitySelection(String? saved) {
  if (saved == null || saved.length > 16384) return null;
  try {
    final value = object(jsonDecode(saved));
    return Selection(
      modelId: nonempty(value['model']),
      effort: nonempty(value['effort']),
      modeId: nonempty(value['mode']),
    );
  } on FormatException {
    return null;
  }
}

/// What the next run starts with: the [saved] selection as far as [catalog]
/// still offers it.
Selection rememberedAntigravitySelection(
  AntigravityModels? catalog,
  String? saved,
) {
  final remembered = savedAntigravitySelection(saved);
  return mergeAntigravitySelection(
    catalog?.selection ?? const Selection(),
    remembered == null
        ? const Selection()
        : compatibleAntigravitySelection(catalog, remembered),
  );
}

/// What [catalog] still offers of a remembered selection.
Selection compatibleAntigravitySelection(
  AntigravityModels? catalog,
  Selection remembered,
) {
  final mode = _validMode(remembered.modeId) ? remembered.modeId : null;
  if (catalog == null) {
    return Selection(
      modelId: remembered.modelId,
      effort: remembered.effort,
      modeId: mode,
    );
  }
  final validMode = mode != null && catalog.modes.any((m) => m.id == mode)
      ? mode
      : null;
  final savedId = remembered.modelId;
  final savedModel = savedId == null
      ? null
      : catalog.models.where((m) => m.id == savedId).firstOrNull;
  final droppedModel = savedId != null && savedModel == null;
  final baseId = catalog.selection.modelId;
  final target =
      savedModel ??
      (baseId == null
          ? null
          : catalog.models.where((m) => m.id == baseId).firstOrNull);
  final effort =
      !droppedModel &&
          remembered.effort != null &&
          target?.variants.contains(remembered.effort) == true
      ? remembered.effort
      : null;
  return Selection(modelId: savedModel?.id, effort: effort, modeId: validMode);
}

/// [change] over [current]. Another model drops the effort of the last one.
Selection mergeAntigravitySelection(Selection current, Selection change) {
  validateAntigravitySelection(change);
  final model = change.modelId ?? current.modelId;
  final effort =
      change.effort ??
      change.modelVariant ??
      (model == current.modelId ? current.effort : null);
  final mode = change.modeId ?? change.permissionMode ?? current.modeId;
  return Selection(
    modelId: model,
    modelProviderId: model == null ? null : antigravityProviderId,
    modelVariant: effort,
    effort: effort,
    permissionMode: mode,
    modeId: mode,
  );
}
