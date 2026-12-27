import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

const codexProviders = {codexProvider: 'OpenAI'};

/// The offered models, each with its efforts as the variants.
List<ModelEntry> codexModels(List<Json> models) => [
  for (final model in models)
    if (jsonText(model['model']) ?? jsonText(model['id']) case final id?
        when model['hidden'] != true)
      ModelEntry(
        id: id,
        providerId: codexProvider,
        label: safeText(jsonText(model['displayName']) ?? id, 200),
        inputModalities: {
          for (final kind in jsonList(
            model['inputModalities'],
          ).whereType<String>())
            kind: true,
          if (!jsonList(model['inputModalities']).contains('image'))
            'image': model['inputModalities'] == null ? null : false,
        },
        variants: [
          for (final effort in jsonObjects(model['supportedReasoningEfforts']))
            ?jsonText(effort['reasoningEffort']),
        ],
      ),
];

/// Codex's two ways of working. Its Default is the one that builds.
List<CatalogEntry> codexModes(List<Json> modes) => [
  for (final (id, label) in const [('default', 'Build'), ('plan', 'Plan')])
    if (modes.any((mode) => mode['mode'] == id))
      CatalogEntry(
        id: id,
        kind: const OpenValue.known(CatalogKind.mode),
        label: label,
      ),
];

/// The settings [selection] asks for. A mode carries the model it runs with,
/// so both are always said together, and without a model no mode is.
Json codexSettings(Selection selection) {
  final model = codexModelId(selection.modelId);
  return {
    'model': ?model,
    'effort': ?selection.modelVariant,
    if (selection.modeId case final mode? when model != null)
      'collaborationMode': {
        'mode': mode,
        'settings': {
          'model': model,
          'reasoning_effort': selection.modelVariant,
          // Codex's own instructions for the mode.
          'developer_instructions': null,
        },
      },
  };
}

/// [value] when it names a model; a blank one does not.
String? codexModelId(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

/// What a new conversation starts with: what the user's own Codex [config]
/// says, else the model the account starts with.
Selection codexDefaultSelection(List<Json> models, Json config) {
  final configured = jsonText(config['model']);
  final model = configured == null
      ? models.where((m) => m['isDefault'] == true).firstOrNull ??
            models.firstOrNull
      : models.where((m) => (m['model'] ?? m['id']) == configured).firstOrNull;
  final id = configured ?? jsonText(model?['model']) ?? jsonText(model?['id']);
  return Selection(
    modelId: id,
    modelProviderId: id == null ? null : codexProvider,
    modelVariant:
        jsonText(config['model_reasoning_effort']) ??
        jsonText(model?['defaultReasoningEffort']),
    modeId: 'default',
  );
}
