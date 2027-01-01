import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_surface_tokens.dart';
import '../../shared/widgets/usage_ring.dart';
import 'provider_quota_brand.dart';
import 'provider_quota_controller.dart';
import 'provider_quota_widgets.dart';
import 'quota_bar.dart';
import 'quota_ring_windows.dart';

/// Holds one controller lease for every pinned quota action in the workspace
/// toolbar (#764) and triggers at most one foreground refresh per expired reset.
///
/// While any quota action is pinned (even disabled or overflowed), holds a
/// non-`keepFresh` lease so detection runs; upgrades to `keepFresh: true` as
/// soon as any pinned percentage-capable service is enabled.
class ProviderQuotaLeaseDriver {
  ProviderQuotaLeaseDriver({
    required VoidCallback onResetPassed,
    DateTime Function()? now,
  }) : _onResetPassed = onResetPassed,
       _now = now ?? DateTime.now;

  final VoidCallback _onResetPassed;
  final DateTime Function() _now;
  ProviderQuotaController? _controller;
  ProviderQuotaLease? _lease;
  String? _profileId;
  String? _sessionKey;
  bool _keepFresh = false;
  bool _everyWindow = true;
  Timer? _resetTimer;
  DateTime? _scheduledAt;
  DateTime? _cooldownRetryAt;
  Set<QuotaProvider> _activePinned = const {};
  final Set<String> _refreshedResets = {};

  void sync({
    required ProviderQuotaController? controller,
    required String? profileId,
    required String? sessionKey,
    required Set<QuotaProvider> pinnedProviders,
    bool everyWindow = true,
  }) {
    _everyWindow = everyWindow;
    final supported =
        controller != null &&
        profileId != null &&
        controller.supports(profileId) &&
        pinnedProviders.isNotEmpty;
    if (!supported) {
      _resetAll();
      return;
    }

    final enabled = controller.enabled(profileId);
    final keepFresh = pinnedProviders.any(enabled.contains);
    final profileChanged =
        !identical(_controller, controller) || _profileId != profileId;
    final sessionChanged = !profileChanged && _sessionKey != sessionKey;

    if (profileChanged) {
      _resetAll();
      _controller = controller;
      _profileId = profileId;
      _sessionKey = sessionKey;
      _keepFresh = keepFresh;
      _lease = controller.watch(profileId, keepFresh: keepFresh);
    } else if (_keepFresh != keepFresh || _lease == null) {
      _lease?.close();
      _keepFresh = keepFresh;
      _lease = controller.watch(profileId, keepFresh: keepFresh);
    } else if (sessionChanged) {
      _sessionKey = sessionKey;
      controller.ensureFresh(profileId);
    }

    final activePinned = pinnedProviders.intersection(enabled);
    _activePinned = activePinned;
    _syncResetTimer(controller, profileId);
  }

  /// Re-evaluates expired resets after returning to the foreground without
  /// keeping a background retry timer armed (#764).
  void resync() {
    final ctrl = _controller;
    final pid = _profileId;
    if (ctrl != null && pid != null) {
      _syncResetTimer(ctrl, pid);
    }
  }

  void _syncResetTimer(ProviderQuotaController controller, String profileId) {
    final activePinned = _activePinned;
    final view = controller.view(profileId);
    if (view == null || activePinned.isEmpty) {
      _cancelTimer();
      return;
    }
    final now = _now();
    DateTime? earliestFuture;
    final expiredResets = <QuotaProvider, Set<String>>{};
    for (final provider in activePinned) {
      final report = view.reports[provider];
      if (report == null || report.status != ProviderQuotaStatus.ok) continue;
      final ownServiceOnly = quotaRingOwnServiceOnly(provider);
      // A reset matters for each window that the ring shows.
      final shown = _everyWindow
          ? selectQuotaRingWindows(
              report.windows,
              ownServiceOnly: ownServiceOnly,
            ).values
          : [
              ?selectTightestQuotaWindow(
                report.windows,
                ownServiceOnly: ownServiceOnly,
              ),
            ];
      for (final reset in shown.map((window) => window.resetsAt).nonNulls) {
        if (!reset.isAfter(now)) {
          final key = '${provider.name}:${reset.toIso8601String()}';
          if (!_refreshedResets.contains(key)) {
            (expiredResets[provider] ??= {}).add(key);
          }
        } else if (earliestFuture == null || reset.isBefore(earliestFuture)) {
          earliestFuture = reset;
        }
      }
    }
    if (expiredResets.isNotEmpty) {
      final outcome = controller.refreshExpiredResets(
        profileId,
        expiredResets,
        onDispatched: _refreshedResets.addAll,
      );
      switch (outcome) {
        case ResetRefreshOutcome.started || ResetRefreshOutcome.deferredIdle:
          _cooldownRetryAt = null;
        case ResetRefreshOutcome.deferredCooldown:
          DateTime? earliestRetryAfter;
          var allRetryAfter = true;
          for (final provider in expiredResets.keys) {
            final retry = view.reports[provider]?.retryAfter;
            if (retry == null || !retry.isAfter(now)) {
              allRetryAfter = false;
              break;
            }
            if (earliestRetryAfter == null ||
                retry.isBefore(earliestRetryAfter)) {
              earliestRetryAfter = retry;
            }
          }
          final minRetry = now.add(controller.minRefreshGap);
          final fallbackRetry =
              allRetryAfter &&
                  earliestRetryAfter != null &&
                  earliestRetryAfter.isAfter(minRetry)
              ? earliestRetryAfter
              : minRetry;
          final existing = _cooldownRetryAt;
          final retryAt =
              existing != null &&
                  existing.isAfter(now) &&
                  (!allRetryAfter || !existing.isBefore(fallbackRetry))
              ? existing
              : fallbackRetry;
          _cooldownRetryAt = retryAt;
          if (earliestFuture == null || retryAt.isBefore(earliestFuture)) {
            earliestFuture = retryAt;
          }
      }
    } else {
      _cooldownRetryAt = null;
    }
    if (earliestFuture == null) {
      _cancelTimer();
      return;
    }
    if (_scheduledAt == earliestFuture && _resetTimer != null) return;
    _cancelTimer();
    _scheduledAt = earliestFuture;
    final wait = earliestFuture.difference(now) + const Duration(seconds: 1);
    _resetTimer = Timer(wait, () {
      _resetTimer = null;
      _scheduledAt = null;
      _onResetPassed();
      final ctrl = _controller;
      final pid = _profileId;
      if (ctrl != null && pid != null) {
        _syncResetTimer(ctrl, pid);
      }
    });
  }

  void _cancelTimer() {
    _resetTimer?.cancel();
    _resetTimer = null;
    _scheduledAt = null;
  }

  void _resetAll() {
    _cancelTimer();
    _cooldownRetryAt = null;
    _lease?.close();
    _lease = null;
    _controller = null;
    _profileId = null;
    _sessionKey = null;
    _keepFresh = false;
    _activePinned = const {};
    _refreshedResets.clear();
  }

  void dispose() => _resetAll();
}

/// Compact circular toolbar ring for one quota service (#764).
///
/// Reuses [ProviderQuotaLogo] with fixed size (`scaleWithText: false`, ADR-068)
/// and opens the service's full quota panel (sheet `< 600 dp`, popover
/// `>= 600 dp`).
class ProviderQuotaRingButton extends StatefulWidget {
  const ProviderQuotaRingButton({
    super.key,
    required this.profileId,
    required this.provider,
    required this.compact,
    this.style,
    this.now,
  });

  final String profileId;
  final QuotaProvider provider;
  final bool compact;

  /// How the toolbar sizes its buttons, when not as the theme does.
  final ButtonStyle? style;
  final DateTime Function()? now;

  @override
  State<ProviderQuotaRingButton> createState() =>
      _ProviderQuotaRingButtonState();
}

class _ProviderQuotaRingButtonState extends State<ProviderQuotaRingButton> {
  final MenuController _menuController = MenuController();

  @override
  void didUpdateWidget(covariant ProviderQuotaRingButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId ||
        oldWidget.provider != widget.provider ||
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
    final controller = context.watch<ProviderQuotaController?>();
    final l10n = context.v2L10n;
    final locale = Localizations.localeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final provider = widget.provider;
    final brand = providerQuotaDescriptors[provider]!.brandName;
    final brandColor = providerQuotaColor(scheme, provider);
    final view = controller?.view(widget.profileId);
    final report = view?.reports[provider];
    final loading = view?.loading == true && report == null;
    final now = (widget.now ?? DateTime.now)();
    final remainingMode = quotaShowsRemaining(context);

    final windows =
        quotaRingShowsEveryWindow(context) &&
            report?.status == ProviderQuotaStatus.ok
        ? quotaRingWindows(scheme, provider, report!.windows)
        : const <QuotaRingWindow>[];

    final (
      double? fraction,
      Color ringColor,
      UsageRingState state,
      IconData? badge,
      Color? badgeColor,
      String tooltip,
    ) = windows.isNotEmpty
        ? _resolveEveryWindow(
            context: context,
            windows: windows,
            brand: brand,
            now: now,
            locale: locale,
          )
        : _resolveRing(
            context: context,
            report: report,
            loading: loading,
            brand: brand,
            brandColor: brandColor,
            remainingMode: remainingMode,
            now: now,
            locale: locale,
          );

    final ring = UsageRing(
      fraction: fraction,
      color: ringColor,
      arcs: [
        for (final (:window, :color) in windows)
          UsageRingArc(
            fraction:
                (remainingMode
                    ? 100 - window.usedPercent!
                    : window.usedPercent!) /
                100,
            color: color,
            stale: _resetPassed(window, now),
          ),
      ],
      strokeWidth: windows.isEmpty ? 1.5 : 2.5,
      state: state,
      busy: loading,
      busyLabel: l10n.providerQuotaRingPending(brand),
      badge: badge,
      badgeColor: badgeColor,
      center: ProviderQuotaLogo(
        provider,
        color: brandColor,
        size: 11,
        scaleWithText: false,
      ),
    );

    final useSheet = widget.compact || MediaQuery.sizeOf(context).width < 600;
    if (useSheet) {
      return IconButton(
        style: widget.style,
        tooltip: tooltip,
        onPressed: () => unawaited(
          showProviderQuotaSheet(context, widget.profileId, provider),
        ),
        icon: ring,
      );
    }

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
        buildProviderQuotaPopoverContent(
          context,
          profileId: widget.profileId,
          provider: provider,
          onDismiss: () {
            if (_menuController.isOpen) _menuController.close();
          },
        ),
      ],
      builder: (context, menu, _) => IconButton(
        style: widget.style,
        tooltip: tooltip,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: ring,
      ),
    );
  }

  static bool _resetPassed(ProviderQuotaWindow window, DateTime now) =>
      window.resetsAt?.isAfter(now) == false;

  /// The ring that shows each of [windows] (#781). The colors tell which
  /// window an arc is, so a badge tells that one is close to its limit.
  (double?, Color, UsageRingState, IconData?, Color?, String)
  _resolveEveryWindow({
    required BuildContext context,
    required List<QuotaRingWindow> windows,
    required String brand,
    required DateTime now,
    required Locale locale,
  }) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    final alone = windows.length == 1;
    String describe(ProviderQuotaWindow window) {
      final used = window.usedPercent!;
      final label = providerQuotaWindowLabel(window, l10n);
      final name = alone ? brand : label;
      final value = quotaPercentText(context, used, bare: true);
      if (_resetPassed(window, now)) {
        return l10n.providerQuotaRingResetPassed(name, value);
      }
      return [
        used > 100
            ? l10n.providerQuotaRingOverLimit(name, '${used.round()}')
            : alone
            ? l10n.providerQuotaRingValue(brand, value, label)
            : '$name: $value',
        if (window.resetsAt case final reset?)
          l10n.providerQuotaResetsAt(providerQuotaResetText(reset, locale)),
      ].join(' · ');
    }

    final shown = windows.map((entry) => entry.window);
    final (badge, badgeColor) = shown.any((w) => w.usedPercent! > 100)
        ? (Symbols.error_outline, scheme.error)
        : shown.any((w) => w.usedPercent! >= 85 && !_resetPassed(w, now))
        ? (Symbols.warning, scheme.error)
        : shown.any((w) => _resetPassed(w, now))
        ? (Symbols.schedule, scheme.onSurfaceVariant)
        : (null, null);
    return (
      null,
      scheme.onSurface,
      shown.every((w) => _resetPassed(w, now))
          ? UsageRingState.stale
          : UsageRingState.ok,
      badge,
      badgeColor,
      [if (!alone) brand, ...shown.map(describe)].join('\n'),
    );
  }

  (double?, Color, UsageRingState, IconData?, Color?, String) _resolveRing({
    required BuildContext context,
    required ProviderQuotaReport? report,
    required bool loading,
    required String brand,
    required Color brandColor,
    required bool remainingMode,
    required DateTime now,
    required Locale locale,
  }) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    if (report == null) {
      return (
        null,
        brandColor,
        UsageRingState.unknown,
        null,
        null,
        loading
            ? l10n.providerQuotaRingPending(brand)
            : l10n.providerQuotaRingNoLimit(brand),
      );
    }
    if (report.status != ProviderQuotaStatus.ok) {
      // Never draw lastOk numbers as a current ring arc (BEHAVIOR.md:134, #764).
      final status = providerQuotaStatusText(
        report.status,
        l10n,
        provider: widget.provider,
      );
      return (
        null,
        scheme.onSurface.withValues(alpha: 0.38),
        UsageRingState.error,
        Symbols.error_outline,
        scheme.error,
        '$brand: $status',
      );
    }
    final winner = selectTightestQuotaWindow(
      report.windows,
      ownServiceOnly: quotaRingOwnServiceOnly(widget.provider),
    );
    if (winner == null) {
      return (
        null,
        scheme.onSurface.withValues(alpha: 0.38),
        UsageRingState.unknown,
        null,
        null,
        l10n.providerQuotaRingNoLimit(brand),
      );
    }
    final used = winner.usedPercent!;
    final color = usageRiskColor(context, usedPercent: used, available: true);
    final fraction = (remainingMode ? 100 - used : used) / 100.0;
    final windowLabel = providerQuotaWindowLabel(winner, l10n);
    final valueText = quotaPercentText(context, used, bare: true);
    if (_resetPassed(winner, now)) {
      return (
        fraction,
        color,
        UsageRingState.stale,
        Symbols.schedule,
        scheme.onSurfaceVariant,
        l10n.providerQuotaRingResetPassed(brand, valueText),
      );
    }
    if (used > 100) {
      return (
        fraction,
        scheme.error,
        UsageRingState.ok,
        Symbols.error_outline,
        scheme.error,
        l10n.providerQuotaRingOverLimit(brand, '${used.round()}'),
      );
    }
    final resetSuffix = winner.resetsAt == null
        ? ''
        : ' · ${l10n.providerQuotaResetsAt(providerQuotaResetText(winner.resetsAt!, locale))}';
    return (
      fraction,
      color,
      UsageRingState.ok,
      null,
      null,
      '${l10n.providerQuotaRingValue(brand, valueText, windowLabel)}$resetSuffix',
    );
  }
}

/// Bounded scrollable popover body displaying one quota service's full details.
Widget buildProviderQuotaPopoverContent(
  BuildContext context, {
  required String profileId,
  required QuotaProvider provider,
  required VoidCallback onDismiss,
  bool keepFresh = true,
}) => ConstrainedBox(
  key: ValueKey('provider-quota-popover-${provider.name}'),
  constraints: const BoxConstraints(maxWidth: 360, maxHeight: 480),
  child: SingleChildScrollView(
    primary: false,
    padding: const EdgeInsets.all(14),
    child: ProviderQuotaSection(
      profileId: profileId,
      services: {provider},
      keepFresh: keepFresh,
      onLeave: onDismiss,
    ),
  ),
);

/// Compact modal bottom sheet displaying one quota service's full details.
Future<void> showProviderQuotaSheet(
  BuildContext context,
  String profileId,
  QuotaProvider provider,
) => showModalBottomSheet<void>(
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
        child: ProviderQuotaSection(
          key: ValueKey('provider-quota-sheet-${provider.name}'),
          profileId: profileId,
          services: {provider},
          onLeave: () => Navigator.of(sheetContext).pop(),
        ),
      ),
    ),
  ),
);
