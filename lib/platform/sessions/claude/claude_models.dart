import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

const claudeProvider = 'anthropic';
const claudeProviders = {claudeProvider: 'Anthropic'};

List<ModelEntry> claudeModels(ClaudeInitialize? catalog) => [
  for (final model in catalog?.models ?? const <ClaudeModel>[])
    if (model.value case final id?)
      ModelEntry(
        id: id,
        providerId: claudeProvider,
        label: safeText(model.displayName ?? id, 200),
        variants: model.supportsEffort == true
            ? model.supportedEffortLevels
            : const [],
      ),
];

List<CatalogEntry> claudeModes(
  ClaudeInitialize? catalog,
  Selection selection,
) => [
  for (final (id, label, meaning) in const [
    ('default', 'Ask', 'ask'),
    ('acceptEdits', 'Accept edits', 'acceptEdits'),
    ('plan', 'Plan', 'plan'),
    ('auto', 'Auto', 'auto'),
  ])
    if (id != 'auto' || claudeModelSupportsAuto(selection, catalog))
      CatalogEntry(
        id: id,
        kind: const OpenValue.known(CatalogKind.mode),
        label: label,
        metadata: CanonicalValue({'permissionPolicy': meaning}),
      ),
];

List<CatalogEntry> claudeEntries(
  List<ClaudeCatalogEntry>? entries,
  CatalogKind kind,
) => [
  for (final entry in entries ?? const <ClaudeCatalogEntry>[])
    if (entry.name case final name?)
      CatalogEntry(
        id: name,
        kind: OpenValue.known(kind),
        label: safeText(name, 200),
        description: entry.description == null
            ? null
            : safeText(entry.description!, 1000),
        metadata: entry.argumentHint == null
            ? null
            : CanonicalValue({
                'argumentHint': safeText(entry.argumentHint!, 200),
              }),
      ),
];

/// [value] as the app shows it: a model known by its full id, as a run reports
/// it, is the one [catalog] offers for it.
Selection claudeAppSelection(Selection value, [ClaudeInitialize? catalog]) =>
    Selection(
      modelId: value.modelId == null
          ? null
          : claudeCatalogModel(catalog, value.modelId)?.value ?? value.modelId,
      modelProviderId: value.modelId == null ? null : claudeProvider,
      modelVariant: value.effort,
      agentId: value.agentId,
      permissionMode: value.permissionMode ?? 'default',
      modeId: value.permissionMode ?? 'default',
    );

Selection claudeLaunchSelection(Selection? value) => Selection(
  modelId: value?.modelId,
  effort: value?.modelVariant ?? value?.effort,
  agentId: value?.agentId,
  permissionMode: value?.modeId ?? value?.permissionMode,
);
