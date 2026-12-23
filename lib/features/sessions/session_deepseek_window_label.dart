import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_surface_tokens.dart';
import '../../shared/theme/contrast_color.dart';
import 'session_deepseek_window.dart';

/// Text color for [window] on [surface] (the composer's by default), ensured to
/// meet 4.5:1 contrast in both light and dark themes and across custom presets
/// (#576).
Color deepSeekWindowColor(
  BuildContext context,
  DeepSeekPricingWindow window, {
  Color? surface,
}) {
  final tokens = Theme.of(context).surfaceTokens;
  final base = window == DeepSeekPricingWindow.peak
      ? tokens.statusOffline
      : tokens.statusOnline;
  return ensureForegroundContrast(
    base,
    surface ?? tokens.composerSurface,
    minRatio: 4.5,
  );
}

/// Provides the current [DeepSeekWindowStatus] and arms a single one-shot timer
/// for the next UTC schedule transition only while [active], ticking, and in
/// the foreground (#576).
///
/// Cancels whenever hidden, backgrounded, or disposed, and recomputes from
/// [clock] on timer fire or resume so both inline labels and narrow tooltip
/// fallbacks stay current across schedule boundaries without duplicate timers.
class DeepSeekWindowBuilder extends StatefulWidget {
  const DeepSeekWindowBuilder({
    super.key,
    this.active = true,
    this.clock = DateTime.now,
    required this.builder,
  });

  final bool active;
  final DateTime Function() clock;
  final Widget Function(BuildContext context, DeepSeekWindowStatus status)
  builder;

  @override
  State<DeepSeekWindowBuilder> createState() => _DeepSeekWindowBuilderState();
}

class _DeepSeekWindowBuilderState extends State<DeepSeekWindowBuilder> {
  Timer? _timer;
  var _ticking = false;
  late DeepSeekWindowStatus _status;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _status = deepSeekWindowAt(widget.clock());
    _lifecycle = AppLifecycleListener(
      onStateChange: (_) {
        if (mounted) setState(_refresh);
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.valuesOf(context).enabled;
    _refresh();
  }

  @override
  void didUpdateWidget(DeepSeekWindowBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active || oldWidget.clock != widget.clock) {
      _refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    _timer?.cancel();
    _timer = null;
    final now = widget.clock();
    _status = deepSeekWindowAt(now);
    final foreground = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
      _ => true,
    };
    if (!widget.active || !_ticking || !foreground) return;
    final diff = _status.nextTransitionUtc.difference(now.toUtc());
    final delay = diff.isNegative
        ? const Duration(milliseconds: 50)
        : diff + const Duration(milliseconds: 50);
    _timer = Timer(delay, () {
      if (mounted) setState(_refresh);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _status);
}

/// Lightweight inline status (`OFF-PEAK` / `PEAK 2x`) beside a DeepSeek model
/// chip (#576), or on a model row of the picker (#671).
///
/// When [status] is supplied (e.g. from an ancestor [DeepSeekWindowBuilder]),
/// renders directly without creating a duplicate boundary timer; otherwise
/// subscribes via [DeepSeekWindowBuilder].
class DeepSeekWindowLabel extends StatelessWidget {
  const DeepSeekWindowLabel({
    super.key,
    this.active = true,
    this.clock = DateTime.now,
    this.status,
  }) : textKey = const ValueKey('composer-deepseek-pricing'),
       surface = null,
       inRow = false,
       longPressTooltip = true;

  /// On a picker row: heard as part of the row, and colored for [surface].
  /// The one ancestor [DeepSeekWindowBuilder] of the picker owns the timer.
  const DeepSeekWindowLabel.row({
    super.key,
    required DeepSeekWindowStatus this.status,
    required this.textKey,
    required Color this.surface,
    required this.longPressTooltip,
  }) : active = true,
       clock = DateTime.now,
       inRow = true;

  final bool active;
  final DateTime Function() clock;
  final DeepSeekWindowStatus? status;
  final Key textKey;
  final Color? surface;
  final bool inRow;

  /// Whether a touch long press shows the tooltip; off where the row itself
  /// takes the long press. A mouse hover shows it either way.
  final bool longPressTooltip;

  Widget _buildStatus(BuildContext context, DeepSeekWindowStatus current) {
    final l10n = context.v2L10n;
    final tooltip = current.isPeak
        ? l10n.composerDeepSeekPeakTooltip
        : l10n.composerDeepSeekOffPeakTooltip;
    final color = deepSeekWindowColor(
      context,
      current.window,
      surface: surface,
    );
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: color,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
    );
    return Semantics(
      container: !inRow,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        excludeFromSemantics: true,
        message: tooltip,
        triggerMode: longPressTooltip ? null : TooltipTriggerMode.manual,
        child: Text(
          current.label,
          key: textKey,
          maxLines: 1,
          softWrap: false,
          style: style,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = status;
    if (current != null) return _buildStatus(context, current);
    return DeepSeekWindowBuilder(
      active: active,
      clock: clock,
      builder: _buildStatus,
    );
  }
}
