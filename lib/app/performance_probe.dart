import 'dart:async';

import 'package:flutter/scheduler.dart';

import '../shared/diagnostics/diagnostics_controller.dart';

/// Samples UI event-loop lag and slow frames only while diagnostics are
/// enabled and the app is in the foreground.
final class PerformanceProbe {
  PerformanceProbe({
    required DiagnosticsController diagnostics,
    this.openChannels,
    this.lagTick = const Duration(seconds: 1),
    this.lagThresholdMs = 200,
    this.slowFrameThresholdMs = 33,
    this.reportWindow = const Duration(seconds: 10),
  }) : _diagnostics = diagnostics {
    _diagnostics.addListener(_sync);
    _sync();
  }

  final DiagnosticsController _diagnostics;
  final int Function()? openChannels;
  final Duration lagTick;
  final int lagThresholdMs;
  final int slowFrameThresholdMs;
  final Duration reportWindow;

  Timer? _lagTimer;
  Stopwatch? _lagWatch;
  DateTime? _lastLagReport;
  DateTime? _windowStart;
  int _slowFrames = 0;
  int _maxFrameMs = 0;
  bool _foreground = true;
  bool _listeningFrames = false;
  bool _disposed = false;

  void setForeground(bool foreground) {
    if (_disposed || _foreground == foreground) return;
    _foreground = foreground;
    _sync();
  }

  void _sync() {
    final active = !_disposed && _foreground && _diagnostics.enabled;
    if (active) {
      _start();
    } else {
      _stop();
    }
  }

  void _start() {
    if (_lagTimer == null) {
      final watch = _lagWatch = Stopwatch()..start();
      final expectedMs = lagTick.inMilliseconds;
      _lagTimer = Timer.periodic(lagTick, (_) {
        if (_disposed || !_foreground || !_diagnostics.enabled) {
          _stop();
          return;
        }
        final driftMs = watch.elapsedMilliseconds - expectedMs;
        watch.reset();
        if (driftMs < lagThresholdMs) return;
        final now = DateTime.now().toUtc();
        if (_lastLagReport != null &&
            now.difference(_lastLagReport!) < reportWindow) {
          return;
        }
        _lastLagReport = now;
        _diagnostics.record(
          DiagnosticOperation.uiStall,
          DiagnosticOutcome.failure,
          severity: DiagnosticSeverity.warning,
          elapsedMs: driftMs,
          detail: DiagnosticDetail.eventLoopLag,
          count: openChannels?.call(),
        );
      });
    }
    if (!_listeningFrames) {
      _listeningFrames = true;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    }
  }

  void _stop() {
    _lagTimer?.cancel();
    _lagTimer = null;
    _lagWatch?.stop();
    _lagWatch = null;
    _lastLagReport = null;
    _windowStart = null;
    _slowFrames = 0;
    _maxFrameMs = 0;
    if (_listeningFrames) {
      _listeningFrames = false;
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
  }

  void _onTimings(List<FrameTiming> timings) {
    if (_disposed || !_foreground || !_diagnostics.enabled) {
      _stop();
      return;
    }
    final now = DateTime.now().toUtc();
    _windowStart ??= now;
    for (final timing in timings) {
      final spanMs = timing.totalSpan.inMilliseconds;
      if (spanMs >= slowFrameThresholdMs) {
        _slowFrames++;
        if (spanMs > _maxFrameMs) _maxFrameMs = spanMs;
      }
    }
    if (now.difference(_windowStart!) < reportWindow) return;
    final count = _slowFrames;
    final maxMs = _maxFrameMs;
    _windowStart = now;
    _slowFrames = 0;
    _maxFrameMs = 0;
    if (count == 0) return;
    _diagnostics.record(
      DiagnosticOperation.uiStall,
      DiagnosticOutcome.failure,
      severity: DiagnosticSeverity.warning,
      elapsedMs: maxMs,
      detail: DiagnosticDetail.slowFrames,
      count: count,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _diagnostics.removeListener(_sync);
    _stop();
  }
}
