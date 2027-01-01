import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../hosts/hosts_controller.dart';
import 'provider_quota_brand.dart';
import 'provider_quota_controller.dart';
import 'quota_bar.dart';
import 'quota_ring_windows.dart';

const _dash = '—';

/// The provider quotas of a server in the context-usage details (ADR-066):
/// one row per enabled service, with its windows, balances or state.
class ProviderQuotaSection extends StatefulWidget {
  const ProviderQuotaSection({
    super.key,
    required this.profileId,
    this.keepFresh = false,
    this.onLeave,
    this.services,
  });

  final String profileId;

  /// Closes the popover, sheet or dialog before Settings opens.
  final VoidCallback? onLeave;

  /// Reads again periodically while shown (wide popover and dialog).
  final bool keepFresh;

  /// Optional subset of services to show (used by single-service quota ring
  /// detail panels, #764), whose windows then carry the colors of the ring
  /// (#781). Null shows every enabled service.
  final Set<QuotaProvider>? services;

  @override
  State<ProviderQuotaSection> createState() => _ProviderQuotaSectionState();
}

class _ProviderQuotaSectionState extends State<ProviderQuotaSection> {
  ProviderQuotaLease? _lease;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watch();
  }

  @override
  void didUpdateWidget(covariant ProviderQuotaSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId ||
        oldWidget.keepFresh != widget.keepFresh) {
      _lease?.close();
      _lease = null;
      _watch();
    }
  }

  void _watch() {
    if (_lease != null) return;
    _lease = context.read<ProviderQuotaController?>()?.watch(
      widget.profileId,
      keepFresh: widget.keepFresh,
    );
  }

  @override
  void dispose() {
    _lease?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ProviderQuotaController?>();
    if (controller == null || !controller.supports(widget.profileId)) {
      return const SizedBox.shrink();
    }
    final l10n = context.v2L10n;
    final locale = Localizations.localeOf(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final enabled = controller.enabled(widget.profileId);
    final view = controller.view(widget.profileId);
    final loading = view?.loading ?? false;
    Widget body;
    final visibleServices = widget.services == null
        ? enabled
        : enabled.intersection(widget.services!);
    if (!controller.consentLoaded(widget.profileId)) {
      body = const SizedBox.shrink();
    } else if (visibleServices.isEmpty) {
      body = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(l10n.providerQuotaOff, style: muted),
          TextButton(
            key: const ValueKey('provider-quota-open-settings'),
            onPressed: () {
              final router = GoRouter.maybeOf(context);
              widget.onLeave?.call();
              unawaited(router?.push<void>('/settings?section=providerQuotas'));
            },
            child: Text(l10n.providerQuotaOpenSettings),
          ),
        ],
      );
    } else if (view?.availability case final availability?
        when availability != ProviderLoginAvailability.available) {
      body = Text(_serverText(availability, l10n), style: muted);
    } else if (view == null ||
        (view.fetchedAt == null && view.reports.isEmpty && !view.loading)) {
      body = Text(l10n.providerQuotaLoading, style: muted);
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final provider in QuotaProvider.values)
            if (visibleServices.contains(provider))
              _ProviderRow(
                key: ValueKey('provider-quota-row-${provider.name}'),
                provider: provider,
                report: view.reports[provider],
                lastOk: view.lastOk[provider],
                loading: view.loading,
                locale: locale,
                ringColors:
                    widget.services != null &&
                    quotaRingShowsEveryWindow(context),
              ),
          if (view.fetchedAt case final fetchedAt?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.providerQuotaUpdatedAt(_time(fetchedAt, locale)),
                style: muted,
              ),
            ),
        ],
      );
    }
    return Column(
      key: const ValueKey('provider-quota-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.providerQuotaTitle,
                style: theme.textTheme.labelLarge,
              ),
            ),
            if (visibleServices.isNotEmpty)
              loading
                  ? SizedBox.square(
                      dimension: 40,
                      child: Center(
                        child: AppIndeterminateRing(
                          size: 18,
                          strokeWidth: 1.5,
                          semanticsLabel: l10n.providerQuotaLoading,
                        ),
                      ),
                    )
                  : IconButton(
                      key: const ValueKey('provider-quota-refresh'),
                      tooltip: l10n.providerQuotaRefresh,
                      icon: const Icon(Symbols.refresh),
                      onPressed: () => controller.refresh(widget.profileId),
                    ),
          ],
        ),
        body,
      ],
    );
  }
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    super.key,
    required this.provider,
    required this.report,
    required this.lastOk,
    required this.loading,
    required this.locale,
    required this.ringColors,
  });

  final QuotaProvider provider;
  final ProviderQuotaReport? report;
  final ProviderQuotaReport? lastOk;

  /// Whether a read runs, perhaps this service's first.
  final bool loading;
  final Locale locale;

  /// Whether each window that the ring of the service shows has its color.
  final bool ringColors;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final descriptor = providerQuotaDescriptors[provider]!;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final brand = providerQuotaColor(theme.colorScheme, provider);
    final current = report;
    final ok = current?.status == ProviderQuotaStatus.ok;
    // A failed read shows the last numbers it had, dimmed, with their time.
    final shown = ok ? current : lastOk;
    final colors = Map<ProviderQuotaWindow, Color>.identity()
      ..addAll({
        if (ringColors && ok)
          for (final (:window, :color) in quotaRingWindows(
            theme.colorScheme,
            provider,
            current!.windows,
          ))
            window: color,
      });
    return _ReadFlash(
      readAt: ok ? current!.observedAt : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                ProviderQuotaLogo(provider, color: brand),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    descriptor.brandName,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: brand,
                    ),
                  ),
                ),
              ],
            ),
            if (loading && current == null && shown == null)
              Text(l10n.providerQuotaLoading, style: muted),
            if (current != null && !ok)
              Text(
                providerQuotaStatusText(
                  current.status,
                  l10n,
                  provider: provider,
                ),
                style: muted,
              ),
            if (shown != null) ...[
              if (!ok)
                Text(
                  l10n.providerQuotaLastRead(_time(shown.observedAt, locale)),
                  style: muted,
                ),
              if (shown.windows.isEmpty)
                Text(l10n.providerQuotaNoLimits, style: muted)
              else
                Opacity(
                  opacity: ok ? 1 : 0.5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final window in shown.windows)
                        _WindowLine(
                          window: window,
                          locale: locale,
                          ringColor: colors[window],
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A short wash behind [child] when [readAt] changes while it is on screen:
/// its numbers were just read, even when they came back equal (#661). Null
/// is a failure or no answer yet, which does not flash.
class _ReadFlash extends StatefulWidget {
  const _ReadFlash({required this.readAt, required this.child});
  final DateTime? readAt;
  final Widget child;

  @override
  State<_ReadFlash> createState() => _ReadFlashState();
}

class _ReadFlashState extends State<_ReadFlash>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 800),
    // With reduced motion the wash stands still as long, instead of being
    // cut to a flicker.
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void didUpdateWidget(covariant _ReadFlash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.readAt != null && widget.readAt != oldWidget.readAt) {
      unawaited(_fade.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ReadFlashPainter(
      _fade,
      color: Theme.of(context).colorScheme.onSurface,
      still: MediaQuery.disableAnimationsOf(context),
    ),
    child: widget.child,
  );
}

class _ReadFlashPainter extends CustomPainter {
  _ReadFlashPainter(this.fade, {required this.color, required this.still})
    : super(repaint: fade);
  final Animation<double> fade;
  final Color color;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    if (fade.value == 1) return;
    final strength = still ? 1 : 1 - fade.value;
    canvas.drawRRect(
      RRect.fromLTRBR(
        -6,
        0,
        size.width + 6,
        size.height,
        const Radius.circular(8),
      ),
      Paint()..color = color.withValues(alpha: 0.12 * strength),
    );
  }

  @override
  bool shouldRepaint(_ReadFlashPainter oldDelegate) =>
      color != oldDelegate.color || still != oldDelegate.still;
}

class _WindowLine extends StatelessWidget {
  const _WindowLine({
    required this.window,
    required this.locale,
    this.ringColor,
  });
  final ProviderQuotaWindow window;
  final Locale locale;

  /// The color of its arc in the ring, when it has one.
  final Color? ringColor;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final used = window.usedPercent;
    final label = providerQuotaWindowLabel(window, l10n);
    final details = [
      if (window.unlimited) l10n.providerQuotaUnlimited,
      if (!window.unlimited && used != null) quotaPercentText(context, used),
      if (!window.unlimited) ?providerQuotaAmountText(window, locale, l10n),
      if (window.resetsAt case final resetsAt?)
        l10n.providerQuotaResetsAt(_resetText(resetsAt, locale)),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (ringColor case final color?)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: Icon(Icons.circle, size: 8, color: color),
                ),
              Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
            ],
          ),
          if (used != null && !window.unlimited)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: QuotaBar(used: used, label: label),
            ),
          Text(
            details.isEmpty ? _dash : details.join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps a screen's interest in a server's quotas while mounted, so the
/// model picker reads them once even when no provider group is shown.
class ProviderQuotaWatch extends StatefulWidget {
  const ProviderQuotaWatch({
    super.key,
    required this.profileId,
    this.child = const SizedBox.shrink(),
  });
  final String profileId;

  /// Shown unchanged; the watch adds no layout.
  final Widget child;

  @override
  State<ProviderQuotaWatch> createState() => _ProviderQuotaWatchState();
}

class _ProviderQuotaWatchState extends State<ProviderQuotaWatch> {
  ProviderQuotaLease? _lease;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lease ??= context.read<ProviderQuotaController?>()?.watch(
      widget.profileId,
    );
  }

  @override
  void didUpdateWidget(covariant ProviderQuotaWatch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId) {
      _lease?.close();
      _lease = context.read<ProviderQuotaController?>()?.watch(
        widget.profileId,
      );
    }
  }

  @override
  void dispose() {
    _lease?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A short bar under a model-picker provider group: the tightest window of
/// the service backing that group, its balance, or its state.
class ProviderQuotaGroupBar extends StatefulWidget {
  const ProviderQuotaGroupBar({
    super.key,
    required this.profileId,
    required this.modelProviderId,
    this.padding = EdgeInsetsDirectional.zero,
  });

  final String profileId;
  final String modelProviderId;

  /// Applied only when there is something to show, so an empty bar leaves
  /// the list as it was.
  final EdgeInsetsGeometry padding;

  @override
  State<ProviderQuotaGroupBar> createState() => _ProviderQuotaGroupBarState();
}

class _ProviderQuotaGroupBarState extends State<ProviderQuotaGroupBar> {
  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ProviderQuotaController?>();
    final view = controller?.view(widget.profileId);
    if (controller == null || view == null) return const SizedBox.shrink();
    final enabled = controller.enabled(widget.profileId);
    ProviderQuotaReport? report;
    for (final candidate in view.reports.values) {
      if (enabled.contains(candidate.provider) &&
          candidate.modelProviderIds.contains(widget.modelProviderId)) {
        report = candidate;
        break;
      }
    }
    if (report == null) return const SizedBox.shrink();
    final l10n = context.v2L10n;
    final locale = Localizations.localeOf(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (report.status != ProviderQuotaStatus.ok) {
      return Padding(
        padding: widget.padding,
        child: Text(
          providerQuotaStatusText(
            report.status,
            l10n,
            provider: report.provider,
          ),
          key: const ValueKey('provider-quota-group-state'),
          style: muted,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }
    final source = report.accountSource.programName;
    final tightest = selectTightestQuotaWindow(
      report.windows,
      ownServiceOnly: false,
    );
    if (tightest == null) {
      final balance =
          report.windows
              .map((w) => providerQuotaAmountText(w, locale, l10n))
              .nonNulls
              .firstOrNull ??
          (report.windows.any((w) => w.unlimited)
              ? l10n.providerQuotaUnlimited
              : null);
      if (balance == null) return const SizedBox.shrink();
      return Padding(
        padding: widget.padding,
        child: Text(
          [balance, ?source].join(' · '),
          key: const ValueKey('provider-quota-group-balance'),
          style: muted,
        ),
      );
    }
    final used = tightest.usedPercent!;
    final label = providerQuotaWindowLabel(tightest, l10n);
    final bar = Row(
      key: const ValueKey('provider-quota-group-bar'),
      children: [
        Expanded(
          child: QuotaBar(used: used, label: label),
        ),
        const SizedBox(width: 8),
        // The longest window name fits on one line on a common phone; beyond
        // that the text wraps, so the bar keeps a few blocks.
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: min(280, MediaQuery.sizeOf(context).width - 104),
          ),
          child: Text(
            '${quotaPercentText(context, used, bare: true)} · $label',
            style: muted,
          ),
        ),
      ],
    );
    return Padding(
      padding: widget.padding,
      // The source has its own line, so a narrow row never cuts it off.
      child: source == null
          ? bar
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                bar,
                Text(source, style: muted),
              ],
            ),
    );
  }
}

/// Turns services on or off per server.
class ProviderQuotaSettingsPage extends StatefulWidget {
  const ProviderQuotaSettingsPage({super.key});

  @override
  State<ProviderQuotaSettingsPage> createState() =>
      _ProviderQuotaSettingsPageState();
}

class _ProviderQuotaSettingsPageState extends State<ProviderQuotaSettingsPage> {
  @override
  void initState() {
    super.initState();
    // Another tab may have changed a server's choices since they were read.
    scheduleMicrotask(() {
      if (!mounted) return;
      final controller = context.read<ProviderQuotaController?>();
      for (final profile in context.read<HostsController>().profiles) {
        unawaited(controller?.refreshConsent(profile.id));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final controller = context.watch<ProviderQuotaController?>();
    final hosts = context.watch<HostsController>();
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('provider_quota_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.providerQuotaSettingsIntro, style: muted),
            const SizedBox(height: 12),
            if (controller == null ||
                !hosts.profiles.any((p) => controller.supports(p.id)))
              Text(l10n.providerQuotaSettingsNoServers, style: muted),
            if (controller != null)
              for (final profile in hosts.profiles)
                if (controller.supports(profile.id))
                  Card(
                    key: ValueKey('provider-quota-server-${profile.id}'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              profile.label,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          for (final descriptor
                              in providerQuotaDescriptors.values)
                            _ProviderSwitch(
                              controller: controller,
                              profileId: profile.id,
                              descriptor: descriptor,
                            ),
                        ],
                      ),
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}

class _ProviderSwitch extends StatelessWidget {
  const _ProviderSwitch({
    required this.controller,
    required this.profileId,
    required this.descriptor,
  });

  final ProviderQuotaController controller;
  final String profileId;
  final ProviderQuotaDescriptor descriptor;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final on = controller.enabled(profileId).contains(descriptor.provider);
    final unavailable = kIsWeb && !descriptor.readableInBrowser;
    final theme = Theme.of(context);
    final changeable = controller.consentLoaded(profileId);
    final color = changeable
        ? providerQuotaColor(theme.colorScheme, descriptor.provider)
        : theme.disabledColor;
    return SwitchListTile(
      key: ValueKey(
        'provider-quota-switch-$profileId-${descriptor.provider.name}',
      ),
      secondary: ProviderQuotaLogo(descriptor.provider, color: color, size: 20),
      title: Text(descriptor.brandName, style: TextStyle(color: color)),
      subtitle: unavailable ? Text(l10n.providerQuotaBrowserUnavailable) : null,
      value: on,
      onChanged: changeable
          ? (value) => unawaited(_change(context, value))
          : null,
    );
  }

  Future<void> _change(BuildContext context, bool on) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    if (!await controller.setEnabled(profileId, descriptor.provider, on)) {
      showAppSnackBar(messenger, l10n.providerQuotaSaveFailed);
    }
  }
}

String _serverText(
  ProviderLoginAvailability availability,
  V2Localizations l10n,
) => switch (availability) {
  ProviderLoginAvailability.available => '',
  ProviderLoginAvailability.notOffered => l10n.providerQuotaNotOffered,
  ProviderLoginAvailability.unauthorized =>
    l10n.providerQuotaServerUnauthorized,
  ProviderLoginAvailability.unreachable => l10n.providerQuotaServerUnreachable,
  ProviderLoginAvailability.invalidAnswer => l10n.providerQuotaServerInvalid,
};

/// The text of [status]; for [provider]'s unofficial route, a sign that the
/// route moved or changed its answer says so.
String providerQuotaStatusText(
  ProviderQuotaStatus status,
  V2Localizations l10n, {
  QuotaProvider? provider,
}) {
  final text = _statusText(status, l10n);
  final unofficial =
      provider != null && !providerQuotaDescriptors[provider]!.official;
  return unofficial &&
          (status == ProviderQuotaStatus.endpointChanged ||
              status == ProviderQuotaStatus.unknownAnswer)
      ? l10n.providerQuotaUnofficialRoute(text)
      : text;
}

String _statusText(ProviderQuotaStatus status, V2Localizations l10n) =>
    switch (status) {
      ProviderQuotaStatus.ok => '',
      ProviderQuotaStatus.notConnected => l10n.providerQuotaNotConnected,
      ProviderQuotaStatus.unsupportedLogin =>
        l10n.providerQuotaUnsupportedLogin,
      ProviderQuotaStatus.ambiguousLogin => l10n.providerQuotaAmbiguousLogin,
      ProviderQuotaStatus.loginExpired => l10n.providerQuotaLoginExpired,
      ProviderQuotaStatus.accessDenied => l10n.providerQuotaAccessDenied,
      ProviderQuotaStatus.endpointChanged => l10n.providerQuotaEndpointChanged,
      ProviderQuotaStatus.unknownAnswer => l10n.providerQuotaUnknownAnswer,
      ProviderQuotaStatus.rateLimited => l10n.providerQuotaRateLimited,
      ProviderQuotaStatus.providerError => l10n.providerQuotaProviderError,
      ProviderQuotaStatus.network => l10n.providerQuotaNetwork,
      ProviderQuotaStatus.unavailableInBrowser =>
        l10n.providerQuotaBrowserUnavailable,
      ProviderQuotaStatus.failedInBrowser => l10n.providerQuotaFailedInBrowser,
      ProviderQuotaStatus.consentUnavailable =>
        l10n.providerQuotaConsentUnavailable,
    };

/// The name of a window: its length or period, and what it covers.
String providerQuotaWindowLabel(
  ProviderQuotaWindow window,
  V2Localizations l10n,
) {
  final scope = switch (window.scope) {
    null => null,
    'premium' => l10n.providerQuotaScopePremium,
    'chat' => l10n.providerQuotaScopeChat,
    'completions' => l10n.providerQuotaScopeCompletions,
    'credits' => l10n.providerQuotaWindowCredits,
    'key' => l10n.providerQuotaWindowKeyBudget,
    'spend' => l10n.providerQuotaWindowSpendLimit,
    final other => other,
  };
  final period = switch (window.kind) {
    QuotaWindowKind.rolling => switch (window.length) {
      null => l10n.providerQuotaWindowRolling,
      final length when length.inSeconds % 3600 == 0 =>
        l10n.providerQuotaWindowHours('${length.inHours}'),
      final length => l10n.providerQuotaWindowMinutes(
        '${max(1, (length.inSeconds / 60).round())}',
      ),
    },
    QuotaWindowKind.weekly => l10n.providerQuotaWindowWeekly,
    QuotaWindowKind.monthly =>
      scope == null ? l10n.providerQuotaWindowMonthly : null,
    QuotaWindowKind.balance =>
      scope == null ? l10n.providerQuotaWindowBalance : null,
  };
  return [?period, ?scope].join(' · ');
}

/// What is left, in its own unit; null when the window tells no amount.
String? providerQuotaAmountText(
  ProviderQuotaWindow window,
  Locale locale,
  V2Localizations l10n,
) {
  final remaining = window.remaining;
  if (remaining == null) return null;
  final limit = window.limit;
  final left = _amount(remaining, window.currency, locale);
  return limit == null || limit <= 0
      ? l10n.providerQuotaRemaining(left)
      : l10n.providerQuotaRemainingOf(
          left,
          _amount(limit, window.currency, locale),
        );
}

String _amount(num value, String? currency, Locale locale) {
  final tag = locale.toLanguageTag();
  try {
    if (currency != null) {
      return NumberFormat.simpleCurrency(
        locale: tag,
        name: currency,
      ).format(value);
    }
    return NumberFormat.decimalPatternDigits(
      locale: tag,
      decimalDigits: value == value.roundToDouble() ? 0 : 2,
    ).format(value);
  } on ArgumentError {
    return currency == null
        ? value.toString()
        : '$currency ${value.toStringAsFixed(2)}';
  }
}

String _time(DateTime value, Locale locale) {
  try {
    return DateFormat.Hm(locale.toLanguageTag()).format(value.toLocal());
  } on ArgumentError {
    return DateFormat.Hm('en').format(value.toLocal());
  }
}

/// A reset within a day shows its time; a later one its date and time.
String providerQuotaResetText(DateTime value, Locale locale) =>
    _resetText(value, locale);

String _resetText(DateTime value, Locale locale) {
  final local = value.toLocal();
  if (local.difference(DateTime.now()) < const Duration(hours: 24)) {
    return _time(value, locale);
  }
  try {
    return DateFormat.MMMd(locale.toLanguageTag()).add_Hm().format(local);
  } on ArgumentError {
    return DateFormat.MMMd('en').add_Hm().format(local);
  }
}
