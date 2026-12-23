import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'session_agent_color.dart';
import 'session_deepseek_window.dart';
import 'session_deepseek_window_label.dart';
import 'session_model_chip_label.dart';
import 'session_selection_chip.dart';
import 'session_selection_host.dart';
import 'session_variant_menu.dart';

/// The composer's one selection control (#484): the model and its variant on
/// the current agent's color, opening the one pick of agent, model, variant
/// and permissions (#485). When an explicit effort variant is active on an
/// offered model, tapping the effort segment opens the effort menu directly
/// (#583). A model of the official DeepSeek provider optionally shows its
/// `OFF-PEAK` / `PEAK 2x` status beside the pill (#576, #671). A
/// sub-conversation keeps its parent's choice, so its chip shows locked.
class SessionModelChip extends StatelessWidget {
  const SessionModelChip({
    super.key,
    required this.live,
    this.active = true,
    this.clock = DateTime.now,
  });

  final SessionSelectionHost live;

  /// Whether the composer row holding this chip is visible; when false, live
  /// timers (such as the DeepSeek window boundary timer) pause (#576).
  final bool active;

  /// Clock source for the DeepSeek pricing indicator, injectable in tests.
  final DateTime Function() clock;

  static double _measureWidth(
    BuildContext context,
    String text,
    TextStyle? style,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
      textDirection: Directionality.of(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: live,
    builder: (chipContext, _) {
      if (!live.supportsSelection) return const SizedBox.shrink();
      final l10n = chipContext.v2L10n;
      final theme = Theme.of(chipContext);
      final state = live.selectionState;
      final selection = state.selection;
      final model = offeredSessionModel(state);
      final effectiveModel = state.effectiveCatalogModel;
      final rawVariant = selection?.modelVariant;
      final variant = rawVariant != null && rawVariant.trim().isNotEmpty
          ? rawVariant
          : null;
      final busy =
          state.phase == SessionSelectionPhase.pending || state.loading;
      final attention =
          state.phase == SessionSelectionPhase.unconfirmed ||
          state.notice != SessionSelectionNotice.none;
      final opens = canShowSessionSelection(live) && !live.isChild;
      final canPickEffort =
          opens &&
          live.canChangeSelection &&
          model != null &&
          variant != null &&
          !state.loading &&
          state.phase != SessionSelectionPhase.pending &&
          !state.awaitingReport;

      // The chip shortens long model names; its tooltip and the screen
      // reader keep the full one (#524).
      final full = switch (selection?.modelId) {
        final modelId? => catalogLabel(model?.label, modelId),
        null =>
          selection == null
              ? l10n.chatChooseModel
              : state.defaultModel ?? l10n.liveSelectionDefault,
      };
      final shown = switch (selection?.modelId) {
        _? => modelChipLabel(full),
        null when selection != null && state.defaultModel != null =>
          defaultModelChipLabel(full),
        null => ModelChipLabel(full),
      };
      // Show one free mark for either a name-derived Free word (#524) or a
      // catalog-stated zero price (#584).
      final isFree = shown.free || (effectiveModel?.free ?? false);
      final catalogOnlyFree = isFree && !shown.free;

      final showDeepSeek =
          ChatAppearance.showDeepSeekPricingWindowOf(chipContext) &&
          state.phase == SessionSelectionPhase.idle &&
          !state.loading &&
          isDeepSeekSelection(state);

      // Without agents or modes no color means anything.
      final background = state.hasStances
          ? sessionAgentWash(
              sessionAgentColor(state.stances, state.stance),
              theme.colorScheme.surface,
            )
          : theme.colorScheme.surfaceContainerHigh;
      final foreground = sessionAgentForeground(background);
      final avatar = busy
          ? AppIndeterminateRing(size: 14, strokeWidth: 2, color: foreground)
          : live.isChild
          ? Icon(Symbols.lock_outline, size: 16, color: foreground)
          : attention
          ? Icon(Symbols.info, size: 16, color: foreground)
          : null;
      final baseStyle =
          (theme.textTheme.labelLarge ?? DefaultTextStyle.of(chipContext).style)
              .copyWith(color: foreground, fontWeight: FontWeight.w400);
      final modelStyle = baseStyle.copyWith(fontWeight: FontWeight.w600);
      final statusStyle = theme.textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      );

      final freeIcon = isFree
          ? Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: Icon(
                Symbols.money_off,
                key: const ValueKey('live-model-chip-free'),
                size: 16,
                color: foreground,
              ),
            )
          : null;

      void openPicker() =>
          unawaited(showSessionSelection(chipContext, live, clock: clock));

      Widget buildBody(
        BuildContext bodyContext,
        DeepSeekWindowStatus? deepSeekStatus,
      ) => LayoutBuilder(
        builder: (layoutContext, constraints) {
          final maxWidth = constraints.maxWidth;
          final statusWidth = deepSeekStatus == null
              ? 0.0
              : math.max(
                      _measureWidth(
                        layoutContext,
                        deepSeekOffPeakLabel,
                        statusStyle,
                      ),
                      _measureWidth(
                        layoutContext,
                        deepSeekPeakLabel,
                        statusStyle,
                      ),
                    ) +
                    8.0;
          final pickerChromeWidth =
              (avatar != null ? 8.0 + 16.0 + 6.0 : 12.0) +
              8.0 +
              (isFree ? 20.0 : 0.0);
          final minModelSegment = math.max(48.0, pickerChromeWidth + 16.0);
          const minEffortSegment = 40.0;
          final effortTextWidth = variant == null
              ? 0.0
              : math.min(
                  96.0,
                  _measureWidth(layoutContext, variant, baseStyle),
                );
          final idealEffortWidth = math.max(
            minEffortSegment,
            effortTextWidth + 20.0,
          );
          final minChipBudget = canPickEffort
              ? math.max(72.0, minModelSegment) + 1.0 + idealEffortWidth
              : math.max(84.0, minModelSegment);
          final showInlineStatus =
              deepSeekStatus != null &&
              (!maxWidth.isFinite || maxWidth - statusWidth >= minChipBudget);

          final description = [
            l10n.chatChooseModel,
            if (selection != null) sessionSelectionLabel(state, l10n),
            if (catalogOnlyFree) l10n.liveModelFree,
            if (live.isChild) l10n.chatModelLockedSubConversation,
            ?sessionSelectionStatus(state, l10n),
            if (deepSeekStatus != null && !showInlineStatus)
              deepSeekStatus.isPeak
                  ? l10n.composerDeepSeekPeakTooltip
                  : l10n.composerDeepSeekOffPeakTooltip,
          ].join(': ');

          final chipBudget = maxWidth.isFinite
              ? math.max(
                  0.0,
                  showInlineStatus ? maxWidth - statusWidth : maxWidth,
                )
              : double.infinity;
          // Keep the effort target separate whenever both a compact effort hit
          // target and an ellipsized model segment fit (#583).
          final splitEffort =
              canPickEffort &&
              (!chipBudget.isFinite ||
                  chipBudget >= minModelSegment + 1.0 + minEffortSegment);
          final maxEffortWidth = chipBudget.isFinite
              ? math.min(
                  116.0,
                  math.max(
                    minEffortSegment,
                    chipBudget - minModelSegment - 1.0,
                  ),
                )
              : 116.0;

          final pill = Material(
            key: const ValueKey('live-model-chip'),
            color: background,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: splitEffort
                ? IntrinsicHeight(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(
                          child: Tooltip(
                            excludeFromSemantics: true,
                            message: description,
                            child: InkWell(
                              key: const ValueKey('live-model-picker-trigger'),
                              onTap: openPicker,
                              child: Semantics(
                                label: description,
                                button: true,
                                enabled: true,
                                excludeSemantics: true,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: 34,
                                  ),
                                  child: Padding(
                                    padding: EdgeInsetsDirectional.fromSTEB(
                                      avatar != null ? 8 : 12,
                                      6,
                                      8,
                                      6,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (avatar != null) ...[
                                          avatar,
                                          const SizedBox(width: 6),
                                        ],
                                        ?freeIcon,
                                        Flexible(
                                          child: Text(
                                            shown.text,
                                            style: modelStyle,
                                            maxLines: 1,
                                            softWrap: false,
                                            overflow: TextOverflow.ellipsis,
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
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: SizedBox(
                            width: 1,
                            child: ColoredBox(
                              key: const ValueKey('live-model-split-divider'),
                              color: foreground.withValues(alpha: 0.24),
                            ),
                          ),
                        ),
                        Builder(
                          builder: (effortContext) {
                            final effortLabel = l10n.liveSelectionChangeEffort(
                              variant,
                            );
                            return Tooltip(
                              excludeFromSemantics: true,
                              message: effortLabel,
                              child: InkWell(
                                key: const ValueKey(
                                  'live-model-effort-trigger',
                                ),
                                onTap: () => unawaited(
                                  openComposerEffortMenu(
                                    chipContext,
                                    live: live,
                                    model: model,
                                    currentVariant: variant,
                                    anchorContext: effortContext,
                                  ),
                                ),
                                child: Semantics(
                                  label: effortLabel,
                                  button: true,
                                  enabled: true,
                                  excludeSemantics: true,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      minWidth: minEffortSegment,
                                      minHeight: 34,
                                      maxWidth: maxEffortWidth,
                                    ),
                                    child: Center(
                                      widthFactor: 1,
                                      child: Padding(
                                        padding:
                                            const EdgeInsetsDirectional.fromSTEB(
                                              8,
                                              6,
                                              12,
                                              6,
                                            ),
                                        child: Text(
                                          variant,
                                          style: baseStyle,
                                          maxLines: 1,
                                          softWrap: false,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  )
                : Tooltip(
                    excludeFromSemantics: true,
                    message: description,
                    child: InkWell(
                      key: const ValueKey('live-model-picker-trigger'),
                      onTap: opens ? openPicker : null,
                      child: Semantics(
                        label: description,
                        button: true,
                        enabled: opens,
                        excludeSemantics: true,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 34),
                          child: Padding(
                            padding: EdgeInsetsDirectional.fromSTEB(
                              avatar != null ? 8 : 12,
                              6,
                              12,
                              6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (avatar != null) ...[
                                  avatar,
                                  const SizedBox(width: 6),
                                ],
                                ?freeIcon,
                                Flexible(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: shown.text,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (variant != null && !canPickEffort)
                                          // Same color as the model, so it
                                          // keeps the contrast; the lighter
                                          // weight sets it apart. Only shown
                                          // inside the picker trigger when no
                                          // direct effort action exists (#583).
                                          TextSpan(text: ' $variant'),
                                      ],
                                    ),
                                    style: baseStyle,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          );

          if (!showInlineStatus) return pill;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: pill),
              const SizedBox(width: 6),
              DeepSeekWindowLabel(status: deepSeekStatus),
            ],
          );
        },
      );

      if (!showDeepSeek) return buildBody(chipContext, null);
      return DeepSeekWindowBuilder(
        active: active,
        clock: clock,
        builder: buildBody,
      );
    },
  );
}
