import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_projection_json.dart';
import 'antigravity_runs.dart';
import 'antigravity_shell.dart';

const antigravityProviderId = 'antigravity';
const _modes = {'default', 'accept-edits', 'plan'};
const _levels = {'low', 'medium', 'high', 'xhigh'};

/// ACP select options describe only the *current* model's thinking levels.
/// The combined IDs in availableModels describe the other families.
final class AntigravityModels {
  AntigravityModels._(this.models, this.efforts, this.modes, this.selection);

  final List<ModelEntry> models;
  final List<CatalogEntry> efforts;
  final List<CatalogEntry> modes;
  final Selection selection;

  /// Reads the account's available models without opening a conversation.
  /// ACP remains authoritative once a session exists.
  static Future<AntigravityModels?> discover(
    AntigravityShell shell,
    String agyPath,
  ) async {
    final result = await shell.run(
      r'unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE; exec "$1" models',
      [agyPath],
      timeout: const Duration(seconds: 15),
    );
    final exitCode = result.exitCode;
    if (exitCode == null) {
      throw const AntigravityRunException('models', null);
    }
    if (exitCode != 0) return null;
    final rows = <Map<String, String>>[];
    final rowPattern = RegExp(r'^([a-zA-Z0-9][a-zA-Z0-9._-]*)\t(.+)$');
    for (final line in const LineSplitter().convert(result.stdoutText)) {
      if (rowPattern.firstMatch(line) case final row?) {
        rows.add({'modelId': row[1]!, 'name': row[2]!.trim()});
      }
    }
    return rows.isEmpty
        ? null
        : AntigravityModels.fromResult({
            'models': {'availableModels': rows},
          });
  }

  factory AntigravityModels.fromResult(
    Map<String, Object?> result, {
    AntigravityModels? previous,
  }) {
    final selects = {
      for (final option in objects(result['configOptions']))
        if (option['type'] == 'select') option['id']: option,
    };
    final model = object(selects['model']);
    final thought = object(selects['thought_level']);
    final mode = object(selects['mode']);
    final combined = object(result['models']);
    final legacyModes = object(result['modes']);
    final labels = <String, String>{};
    for (final row in objects(model['options'])) {
      final id = nonempty(row['value']);
      if (id != null) labels[id] = nonempty(row['name']) ?? id;
    }
    final variants = <String, Set<String>>{};
    final efforts = _entries(thought['options'], CatalogKind.effort);
    final levels = {..._levels, ...efforts.keys};
    var current = nonempty(model['currentValue']);
    var effort = nonempty(thought['currentValue']);
    final fallback = labels.isEmpty;
    for (final row in objects(combined['availableModels'])) {
      final id = nonempty(row['modelId']);
      if (id == null) continue;
      final split = id.lastIndexOf('-');
      final suffix = id.substring(split + 1);
      final hasLevel =
          split > 0 && !labels.containsKey(id) && levels.contains(suffix);
      final family = hasLevel ? id.substring(0, split) : id;
      if (fallback) {
        final name = nonempty(row['name']) ?? family;
        labels[family] = hasLevel
            ? name.replaceFirst(RegExp(r' \([^()]+\)$'), '')
            : name;
      }
      final supported = variants.putIfAbsent(family, () => {});
      if (hasLevel) supported.add(suffix);
      if (combined['currentModelId'] == id &&
          (current == null || current == family)) {
        current = family;
        if (hasLevel && thought.isEmpty) effort = suffix;
      }
    }
    current ??= previous?.selection.modelId;
    if (previous != null) {
      for (final entry in previous.models) {
        if (fallback && combined['availableModels'] == null) {
          labels[entry.id] = entry.label;
        }
        variants.putIfAbsent(entry.id, () => entry.variants.toSet());
      }
      if (thought.isEmpty && current == previous.selection.modelId) {
        effort ??= previous.selection.effort;
      }
    }
    if (current != null && thought.isNotEmpty) {
      variants[current] = efforts.keys.toSet();
    }
    for (final id in labels.keys) {
      for (final value in variants[id] ?? const <String>{}) {
        efforts.putIfAbsent(
          value,
          () => CatalogEntry(
            id: value,
            label: value,
            kind: const OpenValue.known(CatalogKind.effort),
          ),
        );
      }
    }
    final modes = _entries(
      mode['options'] ?? legacyModes['availableModes'],
      CatalogKind.mode,
    );
    final modeId =
        nonempty(mode['currentValue'] ?? legacyModes['currentModeId']) ??
        previous?.selection.modeId;
    final selectedMode = _modes.contains(modeId) ? modeId : null;
    return AntigravityModels._(
      List.unmodifiable([
        for (final entry in labels.entries)
          ModelEntry(
            id: entry.key,
            providerId: antigravityProviderId,
            label: safeText(entry.value, 200),
            variants: variants[entry.key] ?? const [],
          ),
      ]),
      List.unmodifiable(efforts.values),
      mode.isEmpty && legacyModes['availableModes'] == null && previous != null
          ? previous.modes
          : List.unmodifiable(modes.values),
      Selection(
        modelId: current,
        modelProviderId: current == null ? null : antigravityProviderId,
        modelVariant: effort,
        effort: effort,
        permissionMode: selectedMode,
        modeId: selectedMode,
      ),
    );
  }

  /// The same catalog with [selection] as the current one.
  AntigravityModels select(Selection selection) =>
      AntigravityModels._(models, efforts, modes, selection);

  /// Send in order after new/resume/load, even if the prior run already
  /// selected these values. [current] is what the run reports now: a value it
  /// already has is left out. A model change resets its thinking level, so
  /// the level always follows one.
  List<({String method, Map<String, Object?> params})> reapply(
    String sessionId,
    Selection chosen, {
    Selection current = const Selection(),
  }) {
    final id = chosen.modelId ?? selection.modelId;
    final model = models.where((m) => m.id == id).firstOrNull;
    if ((chosen.modelProviderId != null &&
            chosen.modelProviderId != antigravityProviderId) ||
        (chosen.modelId != null && model == null) ||
        (chosen.effort != null &&
            model?.variants.contains(chosen.effort) != true) ||
        (chosen.modeId != null && !modes.any((m) => m.id == chosen.modeId))) {
      throw ArgumentError('Unsupported Antigravity selection');
    }
    final switches =
        chosen.modelId != null && chosen.modelId != current.modelId;
    return [
      for (final entry in {
        if (switches) 'model': chosen.modelId,
        if (switches || chosen.effort != current.effort)
          'thought_level': ?chosen.effort,
        if (chosen.modeId != current.modeId) 'mode': ?chosen.modeId,
      }.entries)
        (
          method: 'session/set_config_option',
          params: {
            'sessionId': sessionId,
            'configId': entry.key,
            'value': entry.value,
          },
        ),
    ];
  }
}

Map<String, CatalogEntry> _entries(Object? rows, CatalogKind kind) {
  final result = <String, CatalogEntry>{};
  for (final row in objects(rows)) {
    final id = nonempty(row['value'] ?? row['id']);
    if (id == null || (kind == CatalogKind.mode && !_modes.contains(id))) {
      continue;
    }
    final description = nonempty(row['description']);
    result[id] = CatalogEntry(
      id: id,
      kind: OpenValue.known(kind),
      label: safeText(nonempty(row['name']) ?? id, 200),
      description: description == null ? null : safeText(description, 2000),
    );
  }
  return result;
}
