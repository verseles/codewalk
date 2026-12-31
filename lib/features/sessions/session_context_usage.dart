import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_surface_tokens.dart';
import '../../shared/widgets/usage_ring.dart';
import '../quotas/provider_quota_controller.dart';
import '../quotas/provider_quota_widgets.dart';
import '../quotas/quota_bar.dart';
import 'session_live_controller.dart';
import 'session_subagent_capsule.dart' show subagentWork;

const _unknownDash = '—';

/// Resolves the ring accent color for [usagePercent] using theme tokens only.
Color contextUsageColor(
  BuildContext context, {
  required int? usagePercent,
  required bool available,
}) => usageRiskColor(context, usedPercent: usagePercent, available: available);

/// Formats a cache hit percentage keeping one decimal only between 99 and 100
/// (#696, #762).
String _formatCacheDecimal(num value, Locale locale) {
  try {
    return NumberFormat.decimalPattern(locale.toLanguageTag()).format(value);
  } on ArgumentError {
    return '$value';
  }
}

/// Formats a finite count using the active locale's grouping separator.
String formatUsageCount(num value, Locale locale) {
  final rounded = value.round();
  try {
    return NumberFormat.decimalPattern(locale.toLanguageTag()).format(rounded);
  } on ArgumentError {
    return NumberFormat.decimalPattern('en').format(rounded);
  }
}

/// Formats a canonical [Cost] without inventing currency symbols.
String formatUsageCost(Cost cost, Locale locale, V2Localizations l10n) {
  final amount = cost.amount;
  if (amount == null || !amount.isFinite) return _unknownDash;
  final value = amount.toDouble();
  final digits = value < 1 && value != 0 ? 4 : 2;
  String number;
  try {
    number = NumberFormat.decimalPatternDigits(
      locale: locale.toLanguageTag(),
      decimalDigits: digits,
    ).format(value);
  } on ArgumentError {
    number = value.toStringAsFixed(digits);
  }
  final currency = cost.currency;
  if (currency == null || currency.isEmpty) {
    return '$number (${l10n.contextUsageUnknownCurrency})';
  }
  if (currency == 'USD') return '\$$number';
  return '$currency $number';
}

/// Toolbar circular context-usage knob.
///
/// Opens an anchored popover on wide layouts (`>= 600 dp`) and a modal bottom
/// sheet on compact layouts (`< 600 dp`).
class ContextUsageButton extends StatefulWidget {
  const ContextUsageButton({
    super.key,
    required this.live,
    required this.compact,
    this.style,
  });

  final SessionLiveController live;
  final bool compact;

  /// How the toolbar sizes its buttons, when not as the theme does.
  final ButtonStyle? style;

  @override
  State<ContextUsageButton> createState() => _ContextUsageButtonState();
}

class _ContextUsageButtonState extends State<ContextUsageButton> {
  final MenuController _menuController = MenuController();

  @override
  void didUpdateWidget(covariant ContextUsageButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.live, widget.live) ||
        oldWidget.compact != widget.compact) {
      if (_menuController.isOpen) _menuController.close();
    }
  }

  @override
  void dispose() {
    if (_menuController.isOpen) _menuController.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    return ListenableBuilder(
      listenable: Listenable.merge([live, live.turn]),
      builder: (context, _) {
        final l10n = context.v2L10n;
        final view = live.usageView;
        final compacting = live.turn.compacting;
        final percent = view.usagePercent;
        final tooltip = compacting
            ? l10n.contextUsageCompacting
            : percent != null
            ? '${l10n.contextUsageTitle}: $percent%'
            : l10n.contextUsageUnavailable;
        final ring = _ContextUsageRing(
          usagePercent: percent,
          available: view.supportsContext && percent != null,
          compacting: compacting,
          compactingLabel: l10n.contextUsageCompacting,
        );

        final useSheet =
            widget.compact || MediaQuery.sizeOf(context).width < 600;
        if (useSheet) {
          return IconButton(
            style: widget.style,
            tooltip: tooltip,
            onPressed: () => unawaited(showContextUsageSheet(context, live)),
            icon: ring,
          );
        }

        final hostContext = context;
        return MenuAnchor(
          controller: _menuController,
          style: MenuStyle(
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: Theme.of(context).surfaceTokens.panelRadius,
              ),
            ),
          ),
          menuChildren: [
            buildUsagePopoverContent(
              live: live,
              hostContext: hostContext,
              onDismiss: () {
                if (_menuController.isOpen) _menuController.close();
              },
            ),
          ],
          builder: (context, controller, _) => IconButton(
            style: widget.style,
            tooltip: tooltip,
            onPressed: () {
              if (controller.isOpen) {
                controller.close();
              } else {
                controller.open();
              }
            },
            icon: ring,
          ),
        );
      },
    );
  }
}

/// Bounded wide popover body hosting [ContextUsagePanel], shared by the
/// Context ring, Cache ring, and wide-overflow Cache trigger (#762).
Widget buildUsagePopoverContent({
  required SessionLiveController live,
  required BuildContext hostContext,
  required VoidCallback onDismiss,
}) => ConstrainedBox(
  constraints: const BoxConstraints(maxWidth: 360),
  child: Padding(
    padding: const EdgeInsets.all(14),
    child: ContextUsagePanel(
      key: const ValueKey('context-usage-popover'),
      live: live,
      keepQuotasFresh: true,
      actionContext: hostContext,
      onDismiss: onDismiss,
    ),
  ),
);

/// Toolbar circular prompt-cache hit-rate ring (#762).
///
/// Uses an inverted color scale (full is good) and shows its share with the
/// percent sign, which the Context Usage ring's number does not have.
class CacheUsageButton extends StatefulWidget {
  const CacheUsageButton({
    super.key,
    required this.live,
    required this.compact,
    this.style,
  });

  final SessionLiveController live;
  final bool compact;

  /// How the toolbar sizes its buttons, when not as the theme does.
  final ButtonStyle? style;

  @override
  State<CacheUsageButton> createState() => _CacheUsageButtonState();
}

class _CacheUsageButtonState extends State<CacheUsageButton> {
  final MenuController _menuController = MenuController();

  /// As wide as the other toolbar buttons, with its wider ring.
  static const _padding = EdgeInsets.all(7);

  @override
  void didUpdateWidget(covariant CacheUsageButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.live, widget.live) ||
        oldWidget.compact != widget.compact) {
      if (_menuController.isOpen) _menuController.close();
    }
  }

  @override
  void dispose() {
    if (_menuController.isOpen) _menuController.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    return ListenableBuilder(
      listenable: live,
      builder: (context, _) {
        final l10n = context.v2L10n;
        final locale = Localizations.localeOf(context);
        final view = live.usageView;
        final percent = view.latestCachePercent;
        final available =
            view.supportsTokens && percent != null && !view.firstMeasurement;
        // Only a full hit reads 100%.
        final shown = !available
            ? null
            : percent >= 99
            ? percent.floor()
            : percent.round();
        final color = cacheHitColor(
          context,
          // As shown, so 95% is never yellow.
          hitPercent: shown,
          available: available,
        );
        final tooltip = available
            ? l10n.cacheUsageHitLabel(_formatCacheDecimal(percent, locale))
            : l10n.cacheUsageUnavailable;
        final ring = UsageRing(
          fraction: available ? percent / 100.0 : null,
          color: color,
          state: available ? UsageRingState.ok : UsageRingState.unknown,
          // Wider than the others: the sign tells it from the context's.
          size: 26,
          center: SizedBox(
            width: 21,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                shown == null ? _unknownDash : '$shown%',
                key: const ValueKey('cache-usage-percent'),
                textDirection: TextDirection.ltr,
                textScaler: TextScaler.noScaling,
                maxLines: 1,
                softWrap: false,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: Theme.of(context).colorScheme.onSurface,
                  height: 1,
                ),
              ),
            ),
          ),
        );

        final useSheet =
            widget.compact || MediaQuery.sizeOf(context).width < 600;
        if (useSheet) {
          return IconButton(
            style: widget.style,
            padding: _padding,
            tooltip: tooltip,
            onPressed: () => unawaited(showContextUsageSheet(context, live)),
            icon: ring,
          );
        }

        final hostContext = context;
        return MenuAnchor(
          controller: _menuController,
          style: MenuStyle(
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: Theme.of(context).surfaceTokens.panelRadius,
              ),
            ),
          ),
          menuChildren: [
            buildUsagePopoverContent(
              live: live,
              hostContext: hostContext,
              onDismiss: () {
                if (_menuController.isOpen) _menuController.close();
              },
            ),
          ],
          builder: (context, controller, _) => IconButton(
            style: widget.style,
            padding: _padding,
            tooltip: tooltip,
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            icon: ring,
          ),
        );
      },
    );
  }
}

/// Opens the context-usage details from the 3-dots overflow menu: a modal
/// bottom sheet on compact layouts, or a bounded dialog on wide layouts.
Future<void> showContextUsageFromOverflow(
  BuildContext context,
  SessionLiveController live, {
  required bool compact,
}) {
  final useSheet = compact || MediaQuery.sizeOf(context).width < 600;
  return useSheet
      ? showContextUsageSheet(context, live)
      : showContextUsageDialog(context, live);
}

/// Compact modal bottom sheet hosting [ContextUsagePanel].
Future<void> showContextUsageSheet(
  BuildContext context,
  SessionLiveController live,
) {
  final hostContext = context;
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
        ),
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: ContextUsagePanel(
            key: const ValueKey('context-usage-sheet'),
            live: live,
            actionContext: hostContext,
            onDismiss: () => Navigator.of(sheetContext).pop(),
          ),
        ),
      ),
    ),
  );
}

/// Wide overflow dialog hosting [ContextUsagePanel].
Future<void> showContextUsageDialog(
  BuildContext context,
  SessionLiveController live,
) {
  final hostContext = context;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final l10n = dialogContext.v2L10n;
      final tokens = Theme.of(dialogContext).surfaceTokens;
      return Dialog(
        key: const ValueKey('context-usage-dialog'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: tokens.dialogRadius),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 400,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.8,
          ),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: ContextUsagePanel(
              live: live,
              keepQuotasFresh: true,
              actionContext: hostContext,
              onDismiss: () => Navigator.of(dialogContext).pop(),
              trailingHeader: IconButton(
                key: const ValueKey('context-usage-dialog-close'),
                icon: const Icon(Symbols.close),
                tooltip: l10n.chatClose,
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Shared session context-usage details panel (grid, token breakdown,
/// compaction explanation, full-width Compact now row, and quota footer).
class ContextUsagePanel extends StatefulWidget {
  const ContextUsagePanel({
    super.key,
    required this.live,
    required this.actionContext,
    required this.onDismiss,
    this.trailingHeader,
    this.keepQuotasFresh = false,
  });

  final SessionLiveController live;
  final BuildContext actionContext;
  final VoidCallback onDismiss;
  final Widget? trailingHeader;

  /// Provider quotas are read again periodically while this panel stays
  /// open: true for the wide popover and dialog.
  final bool keepQuotasFresh;

  @override
  State<ContextUsagePanel> createState() => _ContextUsagePanelState();
}

class _ContextUsagePanelState extends State<ContextUsagePanel> {
  @override
  void initState() {
    super.initState();
    // Read once for each opening (#696), and only with a sub-agent to ask
    // about. A closed panel stops it.
    final live = widget.live;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || live.disposed || subagentWork(live.state).isEmpty) return;
      unawaited(live.refreshSubagentCost(wanted: () => mounted));
    });
  }

  @override
  Widget build(BuildContext context) {
    final ContextUsagePanel(
      :live,
      :actionContext,
      :onDismiss,
      :trailingHeader,
      :keepQuotasFresh,
    ) = widget;
    return ListenableBuilder(
      listenable: Listenable.merge([live, live.turn]),
      builder: (context, _) {
        final l10n = context.v2L10n;
        final locale = Localizations.localeOf(context);
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final textTheme = theme.textTheme;
        final view = live.usageView;
        final quotas = context.watch<ProviderQuotaController?>();
        final compacting = live.turn.compacting;
        final canCompact = !compacting && live.turn.canCompact;

        final usageText = view.usagePercent != null
            ? '${view.usagePercent}%'
            : _unknownDash;
        final tokensText = view.contextUsed != null
            ? formatUsageCount(view.contextUsed!, locale)
            : _unknownDash;
        final costText = view.cost?.amount != null
            ? formatUsageCost(view.cost!, locale, l10n)
            : _unknownDash;
        final limitText = view.contextLimit != null
            ? formatUsageCount(view.contextLimit!, locale)
            : _unknownDash;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.contextUsageTitle,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ?trailingHeader,
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    key: const ValueKey('context-usage-metric-usage'),
                    label: l10n.contextUsageUsage,
                    value: usageText,
                    subtitle: view.contextEstimated && view.usagePercent != null
                        ? l10n.contextUsageEstimated
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricTile(
                    key: const ValueKey('context-usage-metric-tokens'),
                    label: l10n.contextUsageTokens,
                    value: tokensText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    key: const ValueKey('context-usage-metric-cost'),
                    label: l10n.contextUsageCost,
                    value: costText,
                    subtitle:
                        view.cost?.estimated == true &&
                            view.cost?.amount != null
                        ? l10n.contextUsageEstimated
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricTile(
                    key: const ValueKey('context-usage-metric-limit'),
                    label: l10n.contextUsageLimit,
                    value: limitText,
                  ),
                ),
              ],
            ),
            if (live.subagentCost case final spent?
                when view.supportsCost && (spent.amount ?? 0) > 0) ...[
              const SizedBox(height: 10),
              _UsageRow(
                key: const ValueKey('context-usage-subagent-cost'),
                label: spent.partial
                    ? '${l10n.liveSubagentsTitle} (${l10n.contextUsagePartial})'
                    : l10n.liveSubagentsTitle,
                value: formatUsageCost(spent, locale, l10n),
              ),
            ],
            if (view.supportsTokens &&
                (view.latestCachePercent != null ||
                    view.sessionCachePercent != null)) ...[
              const SizedBox(height: 10),
              if (view.latestCachePercent case final latestCache?)
                _UsageRow(
                  key: const ValueKey('context-usage-cache-primary'),
                  label: l10n.contextUsageFromCache,
                  value: '${_formatCacheDecimal(latestCache, locale)}%',
                ),
              if (view.sessionCachePercent case final sessionCache?)
                _UsageRow(
                  key: const ValueKey('context-usage-cache-session'),
                  label: l10n.cacheUsageWholeConversation,
                  value: '${_formatCacheDecimal(sessionCache, locale)}%',
                ),
            ],
            if (view.supportsTokens && view.contextTokens != null) ...[
              const SizedBox(height: 10),
              _TokenBreakdownList(
                tokens: view.contextTokens!,
                locale: locale,
                l10n: l10n,
              ),
            ],
            const SizedBox(height: 10),
            Text(
              compacting
                  ? l10n.turnUnavailableCompacting
                  : l10n.contextUsageAutoCompactionNote,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (live.turn.port != null) ...[
              const SizedBox(height: 10),
              Divider(color: scheme.outlineVariant, height: 1),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: InkWell(
                  key: const ValueKey('context-usage-compact-now'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: canCompact
                      ? () {
                          onDismiss();
                          if (!live.disposed && actionContext.mounted) {
                            unawaited(
                              live.turn.compact(context: actionContext),
                            );
                          }
                        }
                      : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Symbols.compress,
                            size: 18,
                            color: canCompact
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              compacting
                                  ? l10n.contextUsageCompacting
                                  : l10n.contextUsageCompactNow,
                              style: textTheme.labelLarge?.copyWith(
                                color: canCompact
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
            Divider(color: scheme.outlineVariant, height: 1),
            const SizedBox(height: 8),
            // Native quota windows stay; a server that hands out its
            // provider logins (ADR-066) adds the services' own quotas.
            if (view.supportsQuota || quotas?.supports(live.profile.id) != true)
              _QuotaFooter(view: view, locale: locale, l10n: l10n),
            if (quotas?.supports(live.profile.id) == true) ...[
              if (view.supportsQuota) const SizedBox(height: 8),
              ProviderQuotaSection(
                profileId: live.profile.id,
                keepFresh: keepQuotasFresh,
                onLeave: onDismiss,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ContextUsageRing extends StatelessWidget {
  const _ContextUsageRing({
    required this.usagePercent,
    required this.available,
    required this.compacting,
    required this.compactingLabel,
  });

  final int? usagePercent;
  final bool available;
  final bool compacting;
  final String compactingLabel;

  @override
  Widget build(BuildContext context) {
    final percent = usagePercent;
    final color = contextUsageColor(
      context,
      usagePercent: percent,
      available: available,
    );
    final progress = percent == null ? 0.0 : (percent / 100).clamp(0.0, 1.0);
    final label = percent == null
        ? _unknownDash
        : percent > 999
        ? '999+'
        : '$percent';
    final fontSize = percent == null
        ? 9.5
        : percent > 999
        ? 7.5
        : percent >= 100
        ? 8.5
        : 9.5;
    final textColor = available && percent != null
        ? Theme.of(context).colorScheme.onSurface
        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.38);

    return UsageRing(
      fraction: percent == null ? null : progress,
      color: color,
      state: available && percent != null
          ? UsageRingState.ok
          : UsageRingState.unknown,
      busy: compacting,
      busyLabel: compactingLabel,
      center: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            color: textColor,
            height: 1,
          ),
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.subtitle,
  });

  final String label;
  final String value;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = theme.surfaceTokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.cardSurface,
        borderRadius: tokens.controlRadius,
        border: Border.all(color: tokens.separator),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TokenBreakdownList extends StatelessWidget {
  const _TokenBreakdownList({
    required this.tokens,
    required this.locale,
    required this.l10n,
  });

  final TokenBreakdown tokens;
  final Locale locale;
  final V2Localizations l10n;

  String _fmt(num? value) =>
      value == null ? _unknownDash : formatUsageCount(value, locale);

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      (l10n.contextUsageInput, _fmt(tokens.input)),
      (l10n.contextUsageOutput, _fmt(tokens.output)),
      (l10n.contextUsageReasoning, _fmt(tokens.reasoning)),
      (l10n.contextUsageCacheRead, _fmt(tokens.cacheRead)),
      (l10n.contextUsageCacheWrite, _fmt(tokens.cacheWrite)),
    ];
    return Column(
      key: const ValueKey('context-usage-breakdown'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (label, value) in rows)
          _UsageRow(label: label, value: value),
      ],
    );
  }
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(value, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _QuotaFooter extends StatelessWidget {
  const _QuotaFooter({
    required this.view,
    required this.locale,
    required this.l10n,
  });

  final SessionUsageView view;
  final Locale locale;
  final V2Localizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (!view.supportsQuota) {
      return Text(
        l10n.contextUsageQuotaNotExposed,
        key: const ValueKey('context-usage-quota-footer'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      );
    }
    if (view.quotas.isEmpty) {
      return Text(
        l10n.contextUsageQuotaNone,
        key: const ValueKey('context-usage-quota-footer'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      );
    }
    return Column(
      key: const ValueKey('context-usage-quota-footer'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final window in view.quotas)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    window.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                Text(
                  window.usedPercent == null
                      ? _unknownDash
                      : quotaPercentText(
                          context,
                          window.usedPercent!,
                          bare: true,
                        ),
                  // A plain number reads left to right in every language.
                  textDirection: quotaShowsRemaining(context)
                      ? null
                      : TextDirection.ltr,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
