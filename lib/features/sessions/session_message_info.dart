import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_surface_tokens.dart';

/// Whether [items] at [index] is the first part of its harness message.
bool opensMessage(List<TimelineItem> items, int index) {
  final message = items[index].meta.message?.message;
  return message != null &&
      (index == 0 || items[index - 1].meta.message?.message != message);
}

/// Compact duration formatting shared by message elapsed chips and reasoning
/// summaries. Null when missing or negative.
String? formatCompactDuration(Duration? elapsed) {
  if (elapsed == null || elapsed.isNegative) return null;
  if (elapsed.inMilliseconds < 1000) return '${elapsed.inMilliseconds}ms';
  if (elapsed.inSeconds < 60) return '${elapsed.inSeconds}s';
  if (elapsed.inMinutes < 60) {
    final seconds = elapsed.inSeconds % 60;
    return seconds == 0
        ? '${elapsed.inMinutes}m'
        : '${elapsed.inMinutes}m ${seconds}s';
  }
  final minutes = elapsed.inMinutes % 60;
  return minutes == 0
      ? '${elapsed.inHours}h'
      : '${elapsed.inHours}h ${minutes}m';
}

/// Compact time from the message's creation to its completion, both as the
/// harness reported them. Null while it runs or when the times disagree.
String? formatMessageElapsed(MessageContext context) {
  final created = context.created;
  final completed = context.completed;
  if (created == null || completed == null) return null;
  return formatCompactDuration(completed.difference(created));
}

/// The reported token count, only when input and output are both known.
int? _tokenTotal(TokenBreakdown? tokens) {
  if (tokens == null || tokens.input == null || tokens.output == null) {
    return null;
  }
  final total = [
    tokens.input,
    tokens.output,
    tokens.reasoning,
    tokens.cacheRead,
    tokens.cacheWrite,
  ].whereType<num>().fold<double>(0, (sum, value) => sum + value.toDouble());
  // Summed as doubles: integer parts would wrap on native platforms, and
  // finite parts can still add up past what a count can show.
  return total.isFinite && total <= 9007199254740991 ? total.round() : null;
}

/// Formats a finite tokens-per-second rate with one localized decimal digit
/// and the stable `tok/s` unit (#499).
String formatTokensPerSecond(double tps, BuildContext context) {
  final locale = Localizations.localeOf(context);
  String value;
  try {
    value = NumberFormat.decimalPatternDigits(
      locale: locale.toLanguageTag(),
      decimalDigits: 1,
    ).format(tps);
  } on ArgumentError {
    value = tps.toStringAsFixed(1);
  }
  return context.v2L10n.msgInfoTokensPerSecondValue(value);
}

/// A final answer's speed, time and optional turn cache hit share as one
/// discreet run of text after its last word: "138 tok/s • 28s • 92% cache"
/// (#538, #575, #762).
String formatInlineTurnStats(
  double tps,
  MessageContext message, {
  num? cachePercent,
  String Function(String percent)? cacheSuffix,
  Locale? locale,
}) {
  final parts = <String>[
    '${tps.round()} tok/s',
    ?formatMessageElapsed(message),
    if (cachePercent != null && cachePercent.isFinite && cacheSuffix != null)
      cacheSuffix(formatCachePercentValue(cachePercent, locale: locale)),
  ];
  return parts.join(' • ');
}

/// Formats a cache percentage keeping one decimal only between 99 and 100
/// (#696, #762), honoring [locale]'s decimal separator when supplied.
String formatCachePercentValue(num value, {Locale? locale}) {
  if (locale != null) {
    try {
      return NumberFormat.decimalPattern(locale.toLanguageTag()).format(value);
    } on ArgumentError {
      // Fall through to invariant formatting.
    }
  }
  return value is int || value == value.roundToDouble()
      ? '${value.round()}'
      : value.toStringAsFixed(1);
}

/// The elapsed time of a message's response; it opens the message details.
class MessageElapsedChip extends StatelessWidget {
  const MessageElapsedChip({
    super.key,
    required this.message,
    this.tokensPerSecond,
  });

  final MessageContext message;
  final double? tokensPerSecond;

  @override
  Widget build(BuildContext context) => ElapsedChip(
    inkKey: ValueKey('message-elapsed-${message.message.value}'),
    label: formatMessageElapsed(message) ?? '…',
    tooltip: context.v2L10n.msgInfoMessageInfo,
    onTap: () => showMessageInfoDialog(
      context,
      message,
      tokensPerSecond: tokensPerSecond,
    ),
  );
}

/// A clock and a compact time that open their details: a message's, or a
/// collapsed stretch's (#598).
class ElapsedChip extends StatelessWidget {
  const ElapsedChip({
    super.key,
    required this.inkKey,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final Key inkKey;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: inkKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Semantics(
            button: true,
            label: '$tooltip: $label',
            excludeSemantics: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Symbols.schedule,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontSize: 11,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The summed time of [steps], several model steps (#598): each one's
/// creation to completion, added up. Null while the session runs and a step
/// that started has not ended, as a message's own chip shows, or when none
/// has a valid time; once [settled], a step without both times is left out.
Duration? sumStepsElapsed(List<MessageContext> steps, {required bool settled}) {
  var total = Duration.zero;
  var timed = 0;
  for (final step in steps) {
    final created = step.created;
    final completed = step.completed;
    if (created != null && completed == null && !settled) return null;
    if (created == null || completed == null) continue;
    final elapsed = completed.difference(created);
    if (elapsed.isNegative) continue;
    total += elapsed;
    timed++;
  }
  return timed == 0 ? null : total;
}

/// What a collapsed stretch of several model steps took, in the same bounded
/// dialog as a message's details (#598): the summed time, the average speed
/// by the official formula over those steps, how many steps and tokens, and
/// the stretch's summary line.
Future<void> showActivityInfoDialog(
  BuildContext context, {
  required String id,
  required List<MessageContext> steps,
  required String summary,
  required bool settled,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) {
    final l10n = dialogContext.v2L10n;
    final total = formatCompactDuration(
      sumStepsElapsed(steps, settled: settled),
    );
    final rawTps = computeTurnTokensPerSecond(steps);
    final tps = rawTps != null && rawTps.isFinite && rawTps > 0 ? rawTps : null;
    final totals = [for (final step in steps) _tokenTotal(step.tokens)];
    final tokens = totals.isNotEmpty && !totals.contains(null)
        ? totals.fold<int>(0, (sum, value) => sum + value!)
        : null;
    return InfoDialog(
      key: ValueKey('activity-info-$id'),
      title: l10n.activityDetailsTitle,
      rows: [
        InfoRow(Symbols.list, summary),
        if (total != null)
          InfoRow(Symbols.schedule, l10n.activityDetailsTotalTime(total)),
        if (tps != null)
          InfoRow(
            Symbols.speed,
            l10n.activityDetailsAverageSpeed(
              formatTokensPerSecond(tps, dialogContext),
            ),
          ),
        InfoRow(Symbols.stacks, l10n.activityDetailsSteps(steps.length)),
        if (tokens != null) InfoRow(Symbols.token, l10n.msgInfoTokens(tokens)),
      ],
    );
  },
);

/// What the harness reported about a message, in a bounded dialog that
/// scrolls and closes with its button, the barrier or Escape.
Future<void> showMessageInfoDialog(
  BuildContext context,
  MessageContext message, {
  double? tokensPerSecond,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) => InfoDialog(
    key: ValueKey('message-info-${message.message.value}'),
    title: dialogContext.v2L10n.msgInfoMessageInfo,
    body: _MessageInfoRows(message: message, tokensPerSecond: tokensPerSecond),
  ),
);

/// One icon and selectable text line of an info dialog.
/// One fact of an [InfoDialog].
class InfoRow extends StatelessWidget {
  const InfoRow(this.icon, this.text, {super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: SelectableText(
            text,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ],
    ),
  );
}

/// The bounded, scrolling details dialog shared by messages, stretches and
/// models.
class InfoDialog extends StatelessWidget {
  const InfoDialog({
    super.key,
    required this.title,
    this.rows = const [],
    this.body,
  });

  final String title;
  final List<Widget> rows;
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final tokens = Theme.of(context).surfaceTokens;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: tokens.dialogRadius),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('message-info-close'),
                    icon: const Icon(Symbols.close),
                    tooltip: l10n.chatClose,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child:
                    body ??
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: rows,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageInfoRows extends StatelessWidget {
  const _MessageInfoRows({required this.message, this.tokensPerSecond});

  final MessageContext message;
  final double? tokensPerSecond;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final elapsed = formatMessageElapsed(message);
    final rawTps = tokensPerSecond ?? computeTurnTokensPerSecond([message]);
    final tps = rawTps != null && rawTps.isFinite && rawTps > 0 ? rawTps : null;
    final total = _tokenTotal(message.tokens);
    final rawCost = message.cost?.amount?.toStringAsFixed(6);
    final estimated = message.cost?.estimated == true;
    final cost = rawCost == null
        ? null
        : estimated
        ? '$rawCost (${l10n.contextUsageEstimated})'
        : rawCost;
    final rows = <Widget>[
      if (elapsed != null) InfoRow(Symbols.schedule, elapsed),
      if (tps != null)
        InfoRow(
          Symbols.speed,
          l10n.msgInfoTokensPerSecond(formatTokensPerSecond(tps, context)),
        ),
      if (message.modelId case final model?)
        InfoRow(Symbols.psychology, l10n.chatMessageModelMessageModelId(model)),
      if (message.modelProviderId case final provider?)
        InfoRow(
          Symbols.cloud,
          l10n.chatMessageProviderMessageProviderId(provider),
        ),
      if (total != null) InfoRow(Symbols.token, l10n.msgInfoTokens(total)),
      if (cost != null) InfoRow(Symbols.payments, l10n.msgInfoCost(cost)),
    ];
    // A v2 message is one model step: it starts, then ends with a reason.
    final steps = <Widget>[
      if (message.created != null)
        InfoRow(Symbols.play_arrow, l10n.chatMessageStepStarted(1)),
      if (message.finish case final finish? when total != null && cost != null)
        InfoRow(
          Symbols.check_circle_outline_rounded,
          l10n.chatMessageStepFinished(cost, finish, 1, total),
        ),
    ];
    if (rows.isNotEmpty && steps.isNotEmpty) {
      rows.add(const Divider(height: 16));
    }
    rows.addAll(steps);
    if (rows.isEmpty) {
      rows.add(InfoRow(Symbols.info, l10n.chatMessageMetadataAvailable));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }
}
