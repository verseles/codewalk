import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/permission_mode.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_unrestricted.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../quotas/provider_quota_widgets.dart';
import 'session_agent_color.dart';
import 'session_deepseek_window.dart';
import 'session_deepseek_window_label.dart';
import 'session_live_controller.dart';
import 'session_model_details.dart';
import 'session_model_options.dart';
import 'session_selection_host.dart';
import 'session_variant_menu.dart';

export 'session_variant_menu.dart' show sessionAutoVariantLabel;

/// The live session's model and agent (V2-054A). The label is the server's
/// selection, or a switch it accepted and has not reported yet; a missing
/// half is the server's default. A pick sends one switch, and the composer
/// holds this session's sends until it settles.
class SessionSelectionChip extends StatelessWidget {
  const SessionSelectionChip({super.key, required this.live, this.compact});

  final SessionSelectionHost live;

  /// Icon-only; by default below 600 dp of window width.
  final bool? compact;

  @override
  Widget build(BuildContext context) {
    if (!live.supportsSelection) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: live,
      builder: (context, _) {
        final l10n = context.v2L10n;
        final state = live.selectionState;
        final narrow = compact ?? MediaQuery.sizeOf(context).width < 600;
        final label = sessionSelectionLabel(state, l10n);
        final semantics = [
          l10n.liveSelection,
          if (state.selection != null) label,
          if (live.isChild) l10n.chatModelLockedSubConversation,
          ?sessionSelectionStatus(state, l10n),
        ].join(': ');
        final busy =
            state.phase == SessionSelectionPhase.pending || state.loading;
        final enabled = canShowSessionSelection(live);
        final attention =
            state.phase == SessionSelectionPhase.unconfirmed ||
            state.notice != SessionSelectionNotice.none;
        return Semantics(
          button: true,
          enabled: enabled,
          label: semantics,
          child: ActionChip(
            key: const ValueKey('live-selection'),
            tooltip: semantics,
            onPressed: enabled
                ? () => showSessionSelection(context, live)
                : null,
            avatar: busy
                ? const AppIndeterminateRing(size: 14, strokeWidth: 2)
                : Icon(
                    live.isChild
                        ? Symbols.lock_outline
                        : attention
                        ? Symbols.info
                        : Symbols.tune,
                  ),
            // On compact widths the AppBar has no room for the label; the
            // icon plus the tooltip and semantics carry it.
            label: narrow
                ? const SizedBox.shrink()
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
            visualDensity: VisualDensity.compact,
          ),
        );
      },
    );
  }

  /// Nothing can be picked when neither list can be read for a reason a
  /// retry would not change.
  static bool _openable(SessionSelectionState state) {
    bool closed(SessionSelectionUnavailable? reason) =>
        reason != null &&
        reason != SessionSelectionUnavailable.serviceUnavailable;
    return state.phase == SessionSelectionPhase.unconfirmed ||
        !closed(state.modelUnavailable) ||
        (state.hasStances && !closed(state.agentUnavailable));
  }
}

/// The persistent explanation for a selection still settling or unavailable.
String? sessionSelectionStatus(
  SessionSelectionState state,
  V2Localizations l10n,
) {
  if (state.phase == SessionSelectionPhase.pending) {
    return l10n.liveSelectionPending;
  }
  if (state.phase == SessionSelectionPhase.unconfirmed) {
    return l10n.liveSelectionUnconfirmed;
  }
  if (_notice(state.notice, l10n) case final notice?) return notice;
  // Taken by the server, not reported yet: the next pick waits for it.
  if (state.awaitingReport) return l10n.liveSelectionAwaitingReport;
  if (state.loading) return l10n.liveSelectionLoading;
  // A half that can still be picked is no reason to report; the pick
  // explains each half on its own.
  final model = state.modelUnavailable;
  if (model == null || (state.hasStances && state.agentUnavailable == null)) {
    return null;
  }
  return sessionSelectionReason(model, l10n);
}

/// `model#variant · agent`, by catalog label when the catalog names them.
String sessionSelectionLabel(
  SessionSelectionState state,
  V2Localizations l10n,
) {
  final selection = state.selection;
  // Before the session is read nothing is known, not even the default.
  if (selection == null) return l10n.liveSelection;
  final modelId = selection.modelId;
  final agentId = state.stance;
  final fallback = state.defaultModel;
  if (modelId == null && agentId == null && fallback == null) {
    return l10n.liveSelectionDefault;
  }
  final model = _offeredModel(state, selection);
  final agent = state.stances.where((a) => a.id == agentId).firstOrNull;
  // Without a model of its own the session runs on the one the server names.
  final modelText = modelId == null
      ? fallback ?? l10n.liveSelectionDefault
      : [_label(model?.label, modelId), ?selection.modelVariant].join('#');
  if (!state.hasStances) return modelText;
  final agentText = agentId == null
      ? l10n.liveSelectionDefault
      : agent == null
      ? agentId
      : _stanceLabel(agent, l10n);
  final additionalAgent = state.modes.isEmpty
      ? null
      : state.agents.where(state.selectsStance).firstOrNull;
  return [
    modelText,
    agentText,
    if (additionalAgent != null) _stanceLabel(additionalAgent, l10n),
  ].join(' · ');
}

String _stanceLabel(CatalogEntry entry, V2Localizations l10n) =>
    switch (entry.metadata?.value) {
      {'permissionPolicy': final String policy} => permissionPolicyLabel(
        policy,
        l10n,
      ),
      _ => null,
    } ??
    _label(entry.label, entry.id);

/// The name of a mode's `permissionPolicy`; null for one the app has none for.
String? permissionPolicyLabel(String policy, V2Localizations l10n) =>
    switch (policy) {
      'ask' => l10n.permissionPolicyAsk,
      'acceptEdits' => l10n.permissionPolicyAcceptEdits,
      'plan' => l10n.permissionPolicyPlan,
      'auto' => l10n.permissionPolicyAuto,
      _ => null,
    };

String sessionSelectionReason(
  SessionSelectionUnavailable reason,
  V2Localizations l10n,
) => switch (reason) {
  SessionSelectionUnavailable.locationUnknown =>
    l10n.liveSelectionLocationUnknown,
  SessionSelectionUnavailable.routeAbsent => l10n.liveSelectionRouteAbsent,
  SessionSelectionUnavailable.authenticationRequired =>
    l10n.liveSelectionAuthRequired,
  SessionSelectionUnavailable.serviceUnavailable =>
    l10n.liveSelectionServiceUnavailable,
  SessionSelectionUnavailable.catalogUnreadable => l10n.liveSelectionUnreadable,
  SessionSelectionUnavailable.emptyCatalog => l10n.liveSelectionEmpty,
};

String? _notice(SessionSelectionNotice notice, V2Localizations l10n) =>
    switch (notice) {
      SessionSelectionNotice.none => null,
      SessionSelectionNotice.refused => l10n.liveSelectionRefused,
      SessionSelectionNotice.notApplied => l10n.liveSelectionNotApplied,
      SessionSelectionNotice.changedElsewhere =>
        l10n.liveSelectionChangedElsewhere,
    };

String _label(String? label, String id) =>
    label == null || label.trim().isEmpty ? id : label;

/// A catalog entry's label, or its id when it has none.
String catalogLabel(String? label, String id) => _label(label, id);

/// The catalog model the session's selection names, when it is offered.
ModelEntry? offeredSessionModel(SessionSelectionState state) =>
    _offeredModel(state, state.selection);

ModelEntry? _offeredModel(SessionSelectionState state, Selection? selection) =>
    state.models
        .where(
          (m) =>
              m.id == selection?.modelId &&
              m.providerId == selection?.modelProviderId,
        )
        .firstOrNull;

/// Whether [showSessionSelection] can open for [live] now: the one rule of
/// every entry point. Besides a pick it offers the check of a change that the
/// server took and may never report, while nothing can be picked.
bool canShowSessionSelection(SessionSelectionHost live) {
  final state = live.selectionState;
  final checks =
      !live.isChild &&
      state.phase == SessionSelectionPhase.unconfirmed &&
      state.awaitingReport;
  return live.supportsSelection &&
      (live.canChangeSelection || checks) &&
      SessionSelectionChip._openable(state);
}

/// Opens the one pick of agent, model, variant and permissions (#485): a
/// bottom sheet on compact widths, a dialog otherwise. Every entry point (the
/// composer's chip, `/model`, `/agent`, error recovery) opens it. The lists
/// are read again on open, unless nothing can be picked: that change is only
/// checked when the user asks. A pick closes it and sends one switch. [clock]
/// times the DeepSeek price signal of its rows (#671), injectable in tests.
Future<void> showSessionSelection(
  BuildContext context,
  SessionSelectionHost live, {
  DateTime Function() clock = DateTime.now,
}) async {
  if (live.canChangeSelection) unawaited(live.refreshSelection());
  final compact = MediaQuery.sizeOf(context).width < 600;
  final pick = compact
      ? await showModalBottomSheet<_Pick>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (context) => Padding(
            // The search field keeps above the keyboard.
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: FractionallySizedBox(
              heightFactor: 0.8,
              child: _SelectionPanel(live: live, clock: clock, fill: true),
            ),
          ),
        )
      : await showDialog<_Pick>(
          context: context,
          builder: (context) => Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
              child: _SelectionPanel(live: live, clock: clock, autofocus: true),
            ),
          ),
        );
  if (pick == null || !context.mounted) return;
  // A pick the session can no longer take (its lease is not live, or a
  // switch it took still awaits the server's report) is said, never dropped
  // in silence (#431).
  if (!live.canChangeSelection) {
    showAppSnackBar(
      ScaffoldMessenger.maybeOf(context),
      context.v2L10n.liveSelectionNotApplied,
    );
    return;
  }
  await pick.apply(live);
  if (context.mounted) announceSessionSelection(context, live);
}

/// Tells the reader how a pick ended when it did not simply apply: refused,
/// not applied, changed elsewhere, or not confirmed yet.
void announceSessionSelection(BuildContext context, SessionSelectionHost live) {
  final l10n = context.v2L10n;
  final state = live.selectionState;
  final unconfirmed = state.phase == SessionSelectionPhase.unconfirmed;
  final message = unconfirmed
      ? l10n.liveSelectionUnconfirmed
      : switch (state.notice) {
          SessionSelectionNotice.refused ||
          SessionSelectionNotice.notApplied ||
          SessionSelectionNotice.changedElsewhere => _notice(
            state.notice,
            l10n,
          ),
          _ => null,
        };
  if (message == null) return;
  showAppSnackBar(
    ScaffoldMessenger.maybeOf(context),
    message,
    action: unconfirmed
        ? SnackBarAction(
            label: l10n.liveSelectionCheckAgain,
            onPressed: () => unawaited(live.refreshSelection()),
          )
        : null,
  );
}

/// One explicit switch: a model reference or an agent.
final class _Pick {
  const _Pick.model(ModelEntry this.model, this.variant) : agent = null;
  const _Pick.agent(CatalogEntry this.agent) : model = null, variant = null;

  final ModelEntry? model;
  final String? variant;
  final CatalogEntry? agent;

  Future<void> apply(SessionSelectionHost live) => switch (model) {
    final model? => live.selectModel(model, variant: variant),
    null => live.selectAgent(agent!),
  };
}

/// The pick (#485). Models come first: this server's favorites, then this
/// project's recent models, then the other models by provider, each listed
/// once and offered by the session's location, with its variants in a
/// compact menu on its row; a search lists them by relevance instead (#515). A fixed footer holds the
/// agents, each on its color, and this session's permission mode with the
/// count of requests waiting. A part the harness does not offer is not shown.
class _SelectionPanel extends StatefulWidget {
  const _SelectionPanel({
    required this.live,
    required this.clock,
    this.fill = false,
    this.autofocus = false,
  });

  final SessionSelectionHost live;
  final DateTime Function() clock;

  /// The panel takes its whole height (a sheet) instead of fitting its
  /// content (a dialog).
  final bool fill;
  final bool autofocus;

  @override
  State<_SelectionPanel> createState() => _SelectionPanelState();
}

class _SelectionPanelState extends State<_SelectionPanel> {
  final _search = TextEditingController();
  late final _shown = _SelectionShown(widget.live);

  /// The sheet's own messenger, so a favorite's toast shows above the sheet
  /// instead of under it, on the page (#516).
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// Models whose favorite is being saved; a second press waits for it.
  final _favoriting = <String>{};

  /// The last permission write failed. It is said beside the switch, since a
  /// snack bar would sit under the sheet (#485).
  bool _permissionFailed = false;

  @override
  void dispose() {
    _search.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // The switch shows the server's word as it is now. The read notifies the
    // controller, so it starts after this first build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.live.canRefreshUnrestricted) {
        unawaited(widget.live.refreshUnrestricted());
      }
    });
  }

  /// Writes the session's own rule where the server holds the state, or the
  /// local mode where it does not.
  Future<void> _setAutoApprove(bool value, {required bool server}) async {
    if (server) {
      setState(() => _permissionFailed = false);
      await (value
          ? widget.live.enableUnrestricted()
          : widget.live.disableUnrestricted());
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.v2L10n.livePermissionModeFailed;
    setState(() => _permissionFailed = false);
    final applied = await widget.live.setPermissionMode(
      value ? PermissionMode.allowAll : PermissionMode.ask,
    );
    if (mounted) {
      setState(() => _permissionFailed = !applied);
    } else if (!applied) {
      showAppSnackBar(messenger, failed);
    }
  }

  Future<void> _setUnrestricted(bool value) async {
    if (!value) {
      await widget.live.disableUnrestricted();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final l10n = context.v2L10n;
        return AlertDialog(
          title: Text(l10n.liveUnrestrictedConfirmTitle),
          content: Text(l10n.liveUnrestrictedConfirmBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.commonCancel),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.liveUnrestrictedConfirmAction),
            ),
          ],
        );
      },
    );
    if (mounted && confirmed == true) await widget.live.enableUnrestricted();
  }

  /// A long press on a compact row adds or removes a favorite (#516); the
  /// toast says so once the record saved it.
  Future<void> _toggleFavorite(
    ModelEntry model, {
    required bool favorite,
  }) async {
    final key = SessionLiveController.modelKey(model);
    if (!_favoriting.add(key)) return;
    final l10n = context.v2L10n;
    try {
      final saved = await widget.live.setFavoriteModel(
        model,
        favorite: !favorite,
      );
      if (!saved || !mounted) return;
      // Only the latest change is said, never a queue of them.
      _messenger.currentState?.clearSnackBars();
      showAppSnackBar(
        _messenger.currentState,
        favorite ? l10n.liveModelFavoriteRemoved : l10n.liveModelFavoriteAdded,
        duration: const Duration(seconds: 2),
      );
    } finally {
      _favoriting.remove(key);
    }
  }

  /// One timer updates every DeepSeek row (#671). Its builder always wraps the
  /// panel, so models arriving late never remount the search or the list.
  @override
  Widget build(BuildContext context) {
    final shown = ChatAppearance.showDeepSeekPricingWindowOf(context);
    return ListenableBuilder(
      listenable: _shown,
      builder: (context, _) => DeepSeekWindowBuilder(
        active:
            shown &&
            (widget.live.selectionState.models.any(isOfficialDeepSeekModel) ||
                isDeepSeekSelection(widget.live.selectionState)),
        clock: widget.clock,
        builder: (context, status) => _panel(shown ? status : null),
      ),
    );
  }

  Widget _panel(DeepSeekWindowStatus? deepSeek) => ListenableBuilder(
    listenable: Listenable.merge([_shown, _search]),
    builder: (context, _) {
      final live = widget.live;
      final l10n = context.v2L10n;
      final theme = Theme.of(context);
      final state = live.selectionState;
      final selection = state.selection;
      final enabled = live.canChangeSelection;
      final unconfirmed = state.phase == SessionSelectionPhase.unconfirmed;
      final notice = unconfirmed
          ? l10n.liveSelectionUnconfirmed
          : state.phase == SessionSelectionPhase.pending
          ? l10n.liveSelectionPending
          : _notice(state.notice, l10n);
      final agentId = state.stance;
      final offeredModel = _offeredModel(state, selection);
      // A current variant the offered model no longer lists stays visible.
      final currentVariant = selection?.modelVariant;
      final modelListed =
          offeredModel != null &&
          (currentVariant == null ||
              offeredModel.variants.contains(currentVariant));
      final favoriteKeys = live.favoriteModels.toSet();
      final options = modelPickOptions(
        models: state.models,
        keyOf: SessionLiveController.modelKey,
        favoriteKeys: live.favoriteModels,
        recentKeys: live.recentModels,
        providerNames: state.providers,
        query: _search.text,
        current: offeredModel,
      );
      final matches = options.matches;
      void pick(_Pick pick) => Navigator.of(context).pop(pick);
      // The session's own value needs no switch: picking it again closes the
      // pick and sends nothing (#431); only an explicit Auto clears a
      // variant.
      void pickModel(ModelEntry model, String? variant) =>
          identical(model, offeredModel) && variant == currentVariant
          ? Navigator.of(context).pop()
          : pick(_Pick.model(model, variant));
      void pickAgent(CatalogEntry agent) => state.selectsStance(agent)
          ? Navigator.of(context).pop()
          : pick(_Pick.agent(agent));
      Widget header(String text) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      );
      Widget unavailable(SessionSelectionUnavailable reason) => ListTile(
        leading: const Icon(Symbols.info),
        title: Text(sessionSelectionReason(reason, l10n)),
      );
      // The sheet (below 600 dp) has no room for the star: a long press
      // toggles the favorite and a bar on the start edge marks it (#516).
      final compact = widget.fill;
      Widget priceSignal(DeepSeekWindowStatus status, String key) => FittedBox(
        fit: BoxFit.scaleDown,
        child: DeepSeekWindowLabel.row(
          status: status,
          textKey: ValueKey('live-selection-deepseek-$key'),
          surface: compact
              ? theme.colorScheme.surfaceContainerLow
              : theme.colorScheme.surfaceContainerHigh,
          // The sheet's long press is the favorite's.
          longPressTooltip: !compact,
        ),
      );
      // The tile stretches its subtitle; the wrap keeps the signal's tooltip
      // to its own text.
      Widget? secondLine(Widget? text, Widget? pricing) => pricing == null
          ? text
          : Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [?text, pricing],
            );
      // The session's value stays visible when the list does not hold it;
      // only a list that was read says it is not offered.
      Widget current(String label, {required bool listed}) => ListTile(
        enabled: false,
        title: Text(label),
        subtitle: secondLine(
          listed ? Text(l10n.liveSelectionNotOffered) : null,
          // By the ids, as the chip does: the list has no entry for it.
          deepSeek != null && isDeepSeekSelection(state)
              ? priceSignal(deepSeek, 'current')
              : null,
        ),
        trailing: const Icon(Symbols.check),
      );
      Widget model(
        ModelEntry model, {
        String? section,
        bool namesProvider = false,
      }) {
        final key = SessionLiveController.modelKey(model);
        final selected = identical(model, offeredModel);
        final favorite = favoriteKeys.contains(key);
        // A tap on the row keeps the session's variant for its own model and
        // takes the one last used with any other model, else the server's
        // default (Auto) (#547).
        final remembered = live.lastVariant(key);
        final variant = selected
            ? currentVariant
            : model.variants.contains(remembered)
            ? remembered
            : null;
        final canFavorite = live.canFavoriteModels;
        final detailed = hasModelDetails(model);
        void details() => unawaited(
          showModelDetails(
            context,
            model,
            provider: state.providers[model.providerId] ?? model.providerId,
          ),
        );
        final detailsKey = ValueKey(
          'live-selection-details-${section ?? 'model'}-$key',
        );
        // Outside its provider's group a model names its provider.
        final provider = section == null && !namesProvider
            ? null
            : Text(
                state.providers[model.providerId] ?? model.providerId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              );
        // On the second line, so the model name keeps its room (#671).
        final pricing = deepSeek != null && isOfficialDeepSeekModel(model)
            ? priceSignal(deepSeek, '${section ?? 'model'}-$key')
            : null;
        final tile = ListTile(
          key: ValueKey(
            section == null
                ? 'live-selection-model-$key'
                : 'live-selection-$section-$key',
          ),
          enabled: enabled,
          selected: selected,
          // The details' button brings its own room at the end.
          contentPadding: compact && detailed
              ? const EdgeInsetsDirectional.only(start: 16, end: 4)
              : null,
          title: Text(
            _label(model.label, model.id),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: secondLine(provider, pricing),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (model.free)
                _FreeBadge(
                  label: l10n.liveModelFree,
                  compact:
                      MediaQuery.textScalerOf(context).scale(12) >= 16 &&
                      MediaQuery.sizeOf(context).width < 420 &&
                      (model.variants.isNotEmpty ||
                          variant != null ||
                          selected),
                ),
              if (model.variants.isNotEmpty || variant != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8),
                  child: SessionVariantMenu(
                    key: ValueKey(
                      'live-selection-variant-menu-${section ?? 'model'}-$key',
                    ),
                    modelKey: key,
                    variants: model.variants,
                    current: variant,
                    enabled: enabled,
                    onPicked: (picked) => pickModel(model, picked),
                  ),
                ),
              if (selected)
                const Padding(
                  padding: EdgeInsetsDirectional.only(start: 8),
                  child: Icon(Symbols.check),
                ),
              // Neither do the details (#693). In the sheet the row's long
              // press is the favorite's, so there it has no tooltip, and a
              // screen reader finds it among the row's actions.
              if (detailed && compact)
                ExcludeSemantics(
                  child: IconButton(
                    key: detailsKey,
                    iconSize: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                    icon: const Icon(Symbols.info),
                    onPressed: details,
                  ),
                )
              else if (detailed)
                IconButton(
                  key: detailsKey,
                  tooltip: l10n.modelDetails,
                  icon: const Icon(Symbols.info),
                  onPressed: details,
                ),
              // Starring never picks the model.
              if (!compact)
                IconButton(
                  key: ValueKey(
                    'live-selection-star-${section ?? 'model'}-$key',
                  ),
                  tooltip: favorite
                      ? l10n.liveModelFavoriteRemove
                      : l10n.liveModelFavoriteAdd,
                  isSelected: favorite,
                  icon: const Icon(Symbols.star_border),
                  // A Material Symbols glyph is outlined unless it is filled.
                  selectedIcon: const Icon(Symbols.star, fill: 1),
                  onPressed: live.canFavoriteModels
                      ? () => unawaited(
                          live.setFavoriteModel(model, favorite: !favorite),
                        )
                      : null,
                ),
            ],
          ),
          onTap: () => pickModel(model, variant),
        );
        if (!compact) return tile;
        // Favoriting depends on the record, not on whether the session can
        // switch now: the long press sits outside the row, which a locked
        // selection disables, as the dialog's star does.
        void toggle() => unawaited(_toggleFavorite(model, favorite: favorite));
        return Semantics(
          customSemanticsActions: canFavorite || detailed
              ? {
                  if (canFavorite)
                    CustomSemanticsAction(
                      label: favorite
                          ? l10n.liveModelFavoriteRemove
                          : l10n.liveModelFavoriteAdd,
                    ): toggle,
                  if (detailed)
                    CustomSemanticsAction(label: l10n.modelDetails): details,
                }
              : null,
          child: GestureDetector(
            onLongPress: canFavorite
                ? () {
                    Feedback.forLongPress(context);
                    toggle();
                  }
                : null,
            child: DecoratedBox(
              key: favorite
                  ? ValueKey(
                      'live-selection-favorite-${section ?? 'model'}-$key',
                    )
                  : null,
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: favorite
                    ? BorderDirectional(
                        start: BorderSide(
                          color: _favoriteMark(theme.colorScheme),
                          width: 4,
                        ),
                      )
                    : null,
              ),
              child: tile,
            ),
          ),
        );
      }

      Widget agents() => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (state.modes.isEmpty) ...[
              Text(l10n.liveSelectionAgent, style: theme.textTheme.labelMedium),
              const SizedBox(height: 4),
            ],
            if (state.agentUnavailable case final reason?
                when state.modes.isEmpty)
              Text(sessionSelectionReason(reason, l10n))
            else
              SingleChildScrollView(
                key: const ValueKey('live-selection-agents'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final agent in state.stances)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: ChoiceChip(
                          key: ValueKey('live-selection-agent-${agent.id}'),
                          showCheckmark: false,
                          avatar: CircleAvatar(
                            radius: 6,
                            backgroundColor: sessionAgentColor(
                              state.stances,
                              agent.id,
                            ),
                          ),
                          label: Text(_stanceLabel(agent, l10n)),
                          tooltip: agent.description,
                          selected: state.selectsStance(agent),
                          onSelected: enabled ? (_) => pickAgent(agent) : null,
                        ),
                      ),
                    if (agentId != null &&
                        !state.stances.any((a) => a.id == agentId))
                      ChoiceChip(
                        key: const ValueKey('live-selection-agent-current'),
                        showCheckmark: false,
                        label: Text(
                          !state.loading && state.agentUnavailable == null
                              ? '$agentId · ${l10n.liveSelectionNotOffered}'
                              : agentId,
                        ),
                        selected: true,
                        onSelected: null,
                      ),
                  ],
                ),
              ),
          ],
        ),
      );

      Widget permissions() {
        // The session's own allow-everything rule decides once the server
        // has said either way; until then, or where the harness has no
        // rules, the local default stands (ADR-059, amended for #494).
        final rules =
            live.unrestrictedControl ==
                    SessionUnrestrictedControl.autoApprove &&
                live.supportsUnrestricted
            ? live.unrestrictedState
            : null;
        final server = switch (rules?.phase) {
          SessionUnrestrictedPhase.on ||
          SessionUnrestrictedPhase.elsewhere ||
          SessionUnrestrictedPhase.conflict ||
          SessionUnrestrictedPhase.off => rules,
          _ => null,
        };
        final mode = live.permissionModeState.mode;
        final on = server != null
            ? server.inEffect
            : mode == PermissionMode.allowAll;
        final pending = live.pendingPermissions;
        final notice = switch (server?.notice) {
          SessionUnrestrictedNotice.refused => l10n.liveUnrestrictedRefused,
          SessionUnrestrictedNotice.unconfirmed =>
            l10n.liveUnrestrictedUnconfirmed,
          SessionUnrestrictedNotice.changedElsewhere =>
            l10n.liveUnrestrictedChangedElsewhere,
          _ => null,
        };
        final waiting = pending > 0
            ? l10n.liveSelectionPermissionsWaiting(pending)
            : null;
        final failure = [
          if (_permissionFailed) l10n.livePermissionModeFailed,
          ?notice,
        ].join(' · ');
        final busy = server != null ? server.busy : live.savingPermissionMode;
        final canToggle = server != null
            ? (on ? live.canDisableUnrestricted : live.canEnableUnrestricted)
            : mode != null && live.canChangePermissionMode;
        return SwitchListTile(
          key: const ValueKey('live-auto-approve'),
          // The switch itself says on or off; the title only names it (#518).
          title: Text(
            server == null && mode == null
                ? l10n.livePermissionModeUnavailable
                : l10n.livePermissionAutoApprove,
          ),
          // What went wrong is said in the error color; the requests waiting
          // keep the normal one beside it.
          subtitle: failure.isEmpty && waiting == null
              ? null
              : Text.rich(
                  TextSpan(
                    children: [
                      if (failure.isNotEmpty)
                        TextSpan(
                          text: failure,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      if (failure.isNotEmpty && waiting != null)
                        const TextSpan(text: ' · '),
                      ?waiting == null ? null : TextSpan(text: waiting),
                    ],
                  ),
                ),
          value: on,
          onChanged: busy || !canToggle
              ? null
              : (value) =>
                    unawaited(_setAutoApprove(value, server: server != null)),
        );
      }

      Widget unrestricted() {
        final rules = live.unrestrictedState;
        final notice = switch (rules.notice) {
          SessionUnrestrictedNotice.refused => l10n.liveUnrestrictedRefused,
          SessionUnrestrictedNotice.unconfirmed =>
            l10n.liveUnrestrictedUnconfirmed,
          _ => null,
        };
        final canToggle = rules.inEffect
            ? live.canDisableUnrestricted
            : live.canEnableUnrestricted;
        return SwitchListTile(
          key: const ValueKey('live-unrestricted'),
          title: Text(l10n.liveUnrestrictedTitle),
          subtitle: Text(
            [l10n.liveUnrestrictedWarning, ?notice].join('\n'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          value: rules.inEffect,
          onChanged: rules.busy || !canToggle
              ? null
              : (value) => unawaited(_setUnrestricted(value)),
        );
      }

      final saving = live.modelPreferences;
      // No title: the lists take its room (owner, beta.21). The sheet's drag
      // handle spaces its top; the dialog keeps a little room of its own.
      final rows = <Widget>[
        if (!widget.fill) const SizedBox(height: 8),
        if (state.loading || state.phase == SessionSelectionPhase.pending)
          const AppIndeterminateBar(),
        if (notice != null)
          ListTile(
            key: const ValueKey('live-selection-notice'),
            leading: const Icon(Symbols.info),
            title: Text(notice),
            trailing: unconfirmed
                ? TextButton(
                    onPressed: () => unawaited(live.refreshSelection()),
                    child: Text(l10n.liveSelectionCheckAgain),
                  )
                : null,
          ),
        if (state.modelUnavailable case final reason?)
          unavailable(reason)
        else ...[
          if (state.models.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 4),
              child: TextField(
                key: const ValueKey('live-selection-search'),
                controller: _search,
                autofocus: widget.autofocus,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Symbols.search),
                  hintText: l10n.liveModelSearch,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          if (saving != null &&
              (saving.unreadable || saving.hasPersistenceError))
            ListTile(
              key: const ValueKey('live-selection-preferences-unsaved'),
              leading: const Icon(Symbols.info),
              title: Text(l10n.liveModelPreferencesUnsaved),
            ),
          // While searching, the matches show once, best first, each naming
          // its provider.
          if (matches != null) ...[
            if (matches.isEmpty)
              ListTile(
                key: const ValueKey('live-selection-no-match'),
                title: Text(l10n.liveModelNoMatch),
              ),
            for (final entry in matches) model(entry, namesProvider: true),
          ],
          if (matches == null && options.favorites.isNotEmpty) ...[
            header(l10n.liveModelFavorites),
            for (final entry in options.favorites)
              model(entry, section: 'favorite'),
          ],
          if (matches == null && options.recents.isNotEmpty) ...[
            header(l10n.liveModelRecent),
            for (final entry in options.recents)
              model(entry, section: 'recent'),
          ],
          for (final (provider, models) in options.groups) ...[
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
              child: Text(
                state.providers[provider] ?? provider,
                style: theme.textTheme.labelMedium,
              ),
            ),
            if (live.quotaProfileId case final profileId?)
              ProviderQuotaGroupBar(
                profileId: profileId,
                modelProviderId: provider,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 2, 16, 0),
              ),
            for (final entry in models) model(entry),
          ],
        ],
        if (selection?.modelId case final modelId? when !modelListed)
          current(
            [modelId, ?currentVariant].join('#'),
            listed: !state.loading && state.modelUnavailable == null,
          ),
      ];
      // Picking the model and its variant comes first; the agent and the
      // permission mode stay in reach below the list, fixed when the pick
      // has room, or at the list's end on a short screen (keyboard open,
      // large text), where a fixed footer would not fit.
      final footer = [
        if (live.supportsSelection && state.hasStances) agents(),
        if (live.permissionModes != null) permissions(),
        if (live.unrestrictedControl ==
                SessionUnrestrictedControl.separateWithoutSandbox &&
            live.supportsUnrestricted)
          unrestricted(),
      ];
      // The title is gone (beta.21); the panel still names its route for a
      // screen reader.
      final semantics = Semantics(
        namesRoute: true,
        explicitChildNodes: true,
        label: l10n.liveSelection,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fixed = constraints.maxHeight >= 420;
              final list = ListView(
                key: const ValueKey('live-selection-list'),
                shrinkWrap: !widget.fill,
                padding: const EdgeInsets.only(bottom: 8),
                children: [
                  ...rows,
                  if (!fixed && footer.isNotEmpty) ...[
                    const Divider(height: 1),
                    ...footer,
                  ],
                ],
              );
              return Column(
                mainAxisSize: widget.fill ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  if (widget.fill)
                    Expanded(child: list)
                  else
                    Flexible(child: list),
                  if (fixed && footer.isNotEmpty) ...[
                    const Divider(height: 1),
                    ...footer,
                  ],
                ],
              );
            },
          ),
        ),
      );
      // One read of the server's quotas for as long as the picker is open,
      // whatever rows it shows.
      final panel = switch (live.quotaProfileId) {
        final profileId? => ProviderQuotaWatch(
          profileId: profileId,
          child: semantics,
        ),
        null => semantics,
      };
      if (!widget.fill) return panel;
      // The route already keeps the sheet above the keyboard; the sheet's
      // own insets pass through, so the Scaffold adds no bottom padding.
      final media = MediaQuery.of(context);
      return ScaffoldMessenger(
        key: _messenger,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          body: MediaQuery(data: media, child: panel),
        ),
      );
    },
  );
}

/// The favorite bar's color: yellow, darker on a light theme so it keeps its
/// contrast, and a step toward the theme's primary so it belongs to it.
Color _favoriteMark(ColorScheme scheme) => Color.lerp(
  scheme.brightness == Brightness.dark
      ? const Color(0xFFFFD54F)
      : const Color(0xFFC49000),
  scheme.primary,
  0.12,
)!;

/// Notifies only when something the pick shows changed, so live events that
/// touch none of it never rebuild its long list (#431).
final class _SelectionShown extends ChangeNotifier {
  _SelectionShown(this.live) : _last = _read(live) {
    live.addListener(_changed);
  }

  final SessionSelectionHost live;
  List<Object?> _last;

  void _changed() {
    final next = _read(live);
    if (_same(next, _last)) return;
    _last = next;
    notifyListeners();
  }

  @override
  void dispose() {
    live.removeListener(_changed);
    super.dispose();
  }

  static List<Object?> _read(SessionSelectionHost live) {
    final state = live.selectionState;
    final selection = state.selection;
    final preferences = live.modelPreferences;
    return [
      selection == null,
      selection?.modelId,
      selection?.modelProviderId,
      selection?.modelVariant,
      state.stance,
      state.models,
      state.stances,
      state.hasStances,
      state.defaultModel,
      state.providers,
      state.loading,
      state.modelUnavailable,
      state.agentUnavailable,
      state.phase,
      state.notice,
      state.awaitingReport,
      live.canChangeSelection,
      live.canFavoriteModels,
      live.favoriteModels.join('\n'),
      live.recentModels.join('\n'),
      preferences?.unreadable,
      preferences?.hasPersistenceError,
      live.pendingPermissions,
      live.permissionModeState.mode,
      live.savingPermissionMode,
      live.canChangePermissionMode,
      live.unrestrictedControl,
      live.supportsUnrestricted,
      live.unrestrictedState.phase,
      live.unrestrictedState.inEffect,
      live.unrestrictedState.busy,
      live.unrestrictedState.notice,
      live.canEnableUnrestricted,
      live.canDisableUnrestricted,
    ];
  }

  /// Lists and maps compare by identity: the catalog replaces them whole.
  static bool _same(List<Object?> a, List<Object?> b) {
    for (var i = 0; i < a.length; i++) {
      final (x, y) = (a[i], b[i]);
      if (x is List || x is Map ? !identical(x, y) : x != y) return false;
    }
    return true;
  }
}

/// Marks a model whose stated price is zero (#479, #584).
class _FreeBadge extends StatelessWidget {
  const _FreeBadge({required this.label, this.compact = false});

  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onTertiaryContainer;
    final pill = Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 7, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Symbols.money_off, size: 13, color: foreground),
          if (!compact) ...[
            const SizedBox(width: 3),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: foreground),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: compact ? Tooltip(message: label, child: pill) : pill,
    );
  }
}
