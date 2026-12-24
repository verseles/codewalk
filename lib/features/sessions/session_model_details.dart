import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import 'session_context_usage.dart';
import 'session_message_info.dart';

/// What [model] is said to accept, in a fixed order. Only what the harness
/// states: a kind it leaves out is not one the model refuses.
List<String> _accepted(ModelEntry model, V2Localizations l10n) => [
  for (final (kind, label) in [
    ('text', l10n.modelInputText),
    ('image', l10n.composerAttachImage),
    ('pdf', 'PDF'),
    ('audio', l10n.composerAttachAudio),
    ('video', l10n.modelInputVideo),
  ])
    if (model.inputModalities[kind] == true) label,
];

bool _stated(int? limit) => limit != null && limit > 0;

/// Whether the catalog states anything about [model] that its row does not
/// show (#693).
bool hasModelDetails(ModelEntry model) =>
    _stated(model.contextLimit) ||
    _stated(model.outputLimit) ||
    model.tools != null ||
    const [
      'text',
      'image',
      'pdf',
      'audio',
      'video',
    ].any((kind) => model.inputModalities[kind] == true);

/// Shows what the catalog states about [model]; what it does not state has no
/// line.
Future<void> showModelDetails(
  BuildContext context,
  ModelEntry model, {
  required String provider,
}) => showDialog<void>(
  context: context,
  builder: (context) {
    final l10n = context.v2L10n;
    final locale = Localizations.localeOf(context);
    final accepted = _accepted(model, l10n);
    return InfoDialog(
      key: const ValueKey('model-details'),
      title: model.label.trim().isEmpty ? model.id : model.label,
      rows: [
        InfoRow(
          Symbols.dns,
          l10n.chatMessageProviderMessageProviderId(provider),
        ),
        if (_stated(model.contextLimit))
          InfoRow(
            Symbols.data_usage,
            l10n.modelContextLimit(
              formatUsageCount(model.contextLimit!, locale),
            ),
          ),
        if (_stated(model.outputLimit))
          InfoRow(
            Symbols.output,
            l10n.modelOutputLimit(formatUsageCount(model.outputLimit!, locale)),
          ),
        if (accepted.isNotEmpty)
          InfoRow(Symbols.attach_file, l10n.modelAccepts(accepted.join(', '))),
        if (model.tools case final tools?)
          InfoRow(
            Symbols.build,
            tools ? l10n.modelUsesTools : l10n.modelNoTools,
          ),
      ],
    );
  },
);
