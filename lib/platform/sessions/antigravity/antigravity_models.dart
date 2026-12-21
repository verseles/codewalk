import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

const antigravityProvider = antigravityProviderId;

String antigravitySafeText(String text, int limit) {
  if (text.length <= limit) return redactCredentialText(text);
  var end = limit;
  if (end > 0 && (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return redactCredentialSlice(text, 0, end);
}

const antigravityProviders = {antigravityProvider: 'Antigravity'};

const _modes = [
  ('default', 'Ask', 'ask'),
  ('accept-edits', 'Accept edits', 'acceptEdits'),
  ('plan', 'Plan', 'plan'),
];

List<ModelEntry> antigravityModels(Iterable<ModelEntry>? models) => [
  for (final model in models ?? const <ModelEntry>[])
    if (model.id.isNotEmpty)
      ModelEntry(
        id: model.id,
        providerId: antigravityProvider,
        label: antigravitySafeText(
          model.label.isEmpty ? model.id : model.label,
          200,
        ),
        variants: model.variants
            .where((variant) => variant.trim().isNotEmpty)
            .toList(growable: false),
      ),
];

List<CatalogEntry> antigravityModes(
  Iterable<CatalogEntry>? modes,
  Selection selection,
) {
  final offered = <String, ({String id, String label, String policy})>{};
  for (final entry in modes ?? const <CatalogEntry>[]) {
    final known = _modes.where((mode) => mode.$1 == entry.id).firstOrNull;
    if (known != null) {
      offered[entry.id] = (
        id: known.$1,
        label: entry.label.isEmpty ? known.$2 : entry.label,
        policy: known.$3,
      );
    }
  }
  if (offered.isEmpty) {
    for (final mode in _modes) {
      offered[mode.$1] = (id: mode.$1, label: mode.$2, policy: mode.$3);
    }
  }
  return [
    for (final mode in offered.values)
      CatalogEntry(
        id: mode.id,
        kind: const OpenValue.known(CatalogKind.mode),
        label: antigravitySafeText(mode.label, 200),
        metadata: CanonicalValue({'permissionPolicy': mode.policy}),
      ),
  ];
}

List<CatalogEntry> antigravityCommandEntries(Iterable<CatalogEntry>? entries) =>
    [
      for (final entry in entries ?? const <CatalogEntry>[])
        if (entry.id.trim().isNotEmpty)
          CatalogEntry(
            id: entry.id,
            kind: const OpenValue.known(CatalogKind.command),
            label: antigravitySafeText(
              entry.label.isEmpty ? entry.id : entry.label,
              200,
            ),
          ),
    ];

List<CatalogEntry> antigravityEffortEntries(Iterable<CatalogEntry>? entries) =>
    [
      for (final entry in entries ?? const <CatalogEntry>[])
        if (entry.id.trim().isNotEmpty)
          CatalogEntry(
            id: entry.id,
            kind: const OpenValue.known(CatalogKind.effort),
            label: antigravitySafeText(
              entry.label.isEmpty ? entry.id : entry.label,
              200,
            ),
          ),
    ];

Selection antigravityAppSelection(Selection value) => Selection(
  modelId: value.modelId,
  modelProviderId: value.modelId == null ? null : antigravityProvider,
  modelVariant: value.effort ?? value.modelVariant,
  permissionMode: value.permissionMode ?? value.modeId ?? 'default',
  modeId: value.modeId ?? value.permissionMode ?? 'default',
);

Selection antigravityLaunchSelection(Selection? value) => Selection(
  modelId: value?.modelId,
  modelProviderId: value?.modelId == null ? null : antigravityProvider,
  modelVariant: value?.modelVariant ?? value?.effort,
  effort: value?.modelVariant ?? value?.effort,
  permissionMode: value?.modeId ?? value?.permissionMode,
  modeId: value?.modeId ?? value?.permissionMode,
);
