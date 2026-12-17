import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

/// Codex answers with the models of the account it is signed in to and does
/// not name their provider; a thread names it.
const codexProvider = 'openai';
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

/// What a new conversation starts with.
Selection codexDefaultSelection(List<Json> models) {
  final model =
      models.where((m) => m['isDefault'] == true).firstOrNull ??
      models.firstOrNull;
  return Selection(
    modelId: jsonText(model?['model']) ?? jsonText(model?['id']),
    modelProviderId: model == null ? null : codexProvider,
    modelVariant: jsonText(model?['defaultReasoningEffort']),
  );
}
