import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'session_live_controller.dart';
import 'session_selection_chip.dart';
import 'session_selection_host.dart';
import 'session_variant_icon.dart';

/// The choice that leaves the variant to the server. It reads "Auto" in
/// every language, as the variant ids beside it are never translated (#517).
const sessionAutoVariantLabel = 'Auto';

const _autoMenuValue = '';

String? _normalizeVariant(String? current) =>
    current != null && current.trim().isNotEmpty ? current : null;

/// Ordered variant menu values: Auto first, then catalog [variants], then an
/// unlisted [current] variant so Auto can still clear it (#485).
List<String> sessionVariantValues(List<String> variants, String? current) {
  final normalized = _normalizeVariant(current);
  return [
    _autoMenuValue,
    ...variants,
    if (normalized != null && !variants.contains(normalized)) normalized,
  ];
}

/// Checked popup menu entries shared by the model picker row and the composer's
/// direct effort shortcut (#485, #526, #583).
List<PopupMenuEntry<String>> buildSessionVariantMenuItems({
  required String modelKey,
  required List<String> variants,
  required String? current,
  String keyPrefix = 'live-selection',
}) {
  final normalized = _normalizeVariant(current);
  final values = sessionVariantValues(variants, normalized);
  return [
    for (final value in values)
      CheckedPopupMenuItem<String>(
        key: ValueKey(
          value.isEmpty
              ? '$keyPrefix-auto-$modelKey'
              : '$keyPrefix-variant-$modelKey#$value',
        ),
        value: value,
        checked: (normalized ?? _autoMenuValue) == value,
        // A known effort level shows its icon before the name; Auto and
        // other variants keep the slot empty so the names align (#526).
        child: Row(
          children: [
            SizedBox.square(
              dimension: 20,
              child: switch (sessionVariantIcon(value)) {
                final icon? => Icon(icon, size: 20),
                null => null,
              },
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(value.isEmpty ? sessionAutoVariantLabel : value),
            ),
          ],
        ),
      ),
  ];
}

/// A model's variants in a compact menu on its picker row (#485): Auto, which
/// leaves the variant to the server, and each variant it lists; a chosen
/// variant it no longer lists stays, so Auto can still clear it.
class SessionVariantMenu extends StatelessWidget {
  const SessionVariantMenu({
    super.key,
    required this.modelKey,
    required this.variants,
    required this.current,
    required this.enabled,
    required this.onPicked,
  });

  final String modelKey;
  final List<String> variants;
  final String? current;
  final bool enabled;
  final void Function(String? variant) onPicked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final normalized = _normalizeVariant(current);
    return PopupMenuButton<String>(
      enabled: enabled,
      initialValue: normalized ?? _autoMenuValue,
      onSelected: (value) => onPicked(value.isEmpty ? null : value),
      itemBuilder: (context) => buildSessionVariantMenuItems(
        modelKey: modelKey,
        variants: variants,
        current: normalized,
      ),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(8, 2, 2, 2),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Text(
                normalized ?? sessionAutoVariantLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium,
              ),
            ),
            const Icon(Symbols.arrow_drop_down, size: 18),
          ],
        ),
      ),
    );
  }
}

bool _sameSelection(Selection? a, Selection? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return a.modelId == b.modelId &&
      a.modelProviderId == b.modelProviderId &&
      a.modelVariant == b.modelVariant &&
      a.agentId == b.agentId &&
      a.effort == b.effort &&
      a.permissionMode == b.permissionMode &&
      a.metadata == b.metadata;
}

/// Opens the effort-only popup anchored to the composer chip's effort segment
/// and applies the chosen variant through the host's existing selection fence
/// (#583).
///
/// Captures the selection fingerprint on open and listens for changes while the
/// popup is open; any competing change (even changing away and back) rejects a
/// late choice instead of mutating a newer selection or draft.
Future<void> openComposerEffortMenu(
  BuildContext context, {
  required SessionSelectionHost live,
  required ModelEntry model,
  required String currentVariant,
  required BuildContext anchorContext,
}) async {
  final overlayBox =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  final anchorBox = anchorContext.findRenderObject() as RenderBox?;
  if (overlayBox == null || anchorBox == null || !anchorBox.hasSize) return;

  final topLeft = anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox);
  final rect = topLeft & anchorBox.size;
  final position = RelativeRect.fromRect(rect, Offset.zero & overlayBox.size);

  final initial = live.selectionState;
  final initialSelection = initial.selection;
  final initialPhase = initial.phase;
  final initialAwaitingReport = initial.awaitingReport;
  final initialLoading = initial.loading;
  final initialCanChange = live.canChangeSelection;
  final initialIsChild = live.isChild;

  var invalidated = false;
  void watchHost() {
    final s = live.selectionState;
    final offered = offeredSessionModel(s);
    if (!_sameSelection(s.selection, initialSelection) ||
        s.phase != initialPhase ||
        s.awaitingReport != initialAwaitingReport ||
        s.loading != initialLoading ||
        live.canChangeSelection != initialCanChange ||
        live.isChild != initialIsChild ||
        offered == null ||
        offered.id != model.id ||
        offered.providerId != model.providerId) {
      invalidated = true;
    }
  }

  live.addListener(watchHost);
  String? result;
  try {
    result = await showMenu<String>(
      context: context,
      position: position,
      initialValue: currentVariant,
      items: buildSessionVariantMenuItems(
        modelKey: SessionLiveController.modelKey(model),
        variants: model.variants,
        current: currentVariant,
      ),
    );
  } finally {
    live.removeListener(watchHost);
  }

  if (result == null || !context.mounted) return;
  final picked = result.isEmpty ? null : result;
  if (picked == currentVariant) return;

  bool matchesExpected(SessionSelectionState s) {
    final offered = offeredSessionModel(s);
    return !s.loading &&
        s.phase != SessionSelectionPhase.pending &&
        !s.awaitingReport &&
        _sameSelection(s.selection, initialSelection) &&
        offered != null &&
        offered.id == model.id &&
        offered.providerId == model.providerId &&
        s.selection?.modelVariant == currentVariant &&
        (picked == null || offered.variants.contains(picked));
  }

  final latest = live.selectionState;
  final latestModel = offeredSessionModel(latest);
  final stillEligible =
      !invalidated &&
      !live.isChild &&
      live.canChangeSelection &&
      canShowSessionSelection(live) &&
      latestModel != null &&
      matchesExpected(latest);

  if (!stillEligible) {
    showAppSnackBar(
      ScaffoldMessenger.maybeOf(context),
      context.v2L10n.liveSelectionNotApplied,
    );
    return;
  }

  await live.selectModel(
    latestModel,
    variant: picked,
    onlyIf: matchesExpected,
    onNotApplied: () => scheduleMicrotask(() {
      if (!context.mounted) return;
      showAppSnackBar(
        ScaffoldMessenger.maybeOf(context),
        context.v2L10n.liveSelectionNotApplied,
      );
    }),
  );
  if (context.mounted) announceSessionSelection(context, live);
}
