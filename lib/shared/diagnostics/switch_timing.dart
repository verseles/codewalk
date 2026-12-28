import 'dart:async';

import 'diagnostics_controller.dart';

/// Default-off span recorder for session/project switches and app resumes.
/// Allocates no [Stopwatch] or metadata while [DiagnosticsController.enabled]
/// is false. When [defer] is true, notifications run in a microtask so widget
/// `build`/`didUpdateWidget`/`dispose` paths never trigger listeners inline.
final class SwitchTiming {
  SwitchTiming(
    this._diagnostics,
    this._operation, {
    this.openChannels,
    this.defer = false,
  });

  final DiagnosticsController? _diagnostics;
  final DiagnosticOperation _operation;
  final int Function()? openChannels;
  final bool defer;

  Stopwatch? _watch;
  int _generation = -1;
  DiagnosticDetail? _detail;

  bool get active => _watch != null;

  void start({DiagnosticDetail? detail}) {
    cancel();
    final diagnostics = _diagnostics;
    if (diagnostics == null || !diagnostics.enabled) return;
    _generation = diagnostics.generation;
    _detail = detail;
    _watch = Stopwatch()..start();
  }

  void complete({
    DiagnosticOutcome outcome = DiagnosticOutcome.success,
    DiagnosticSeverity severity = DiagnosticSeverity.info,
    DiagnosticDetail? detail,
  }) {
    final watch = _watch;
    if (watch == null) return;
    _watch = null;
    watch.stop();
    final diagnostics = _diagnostics;
    final generation = _generation;
    final elapsedMs = watch.elapsedMilliseconds;
    final resolvedDetail = detail ?? _detail;
    final count = openChannels?.call();
    if (diagnostics == null ||
        !diagnostics.enabled ||
        diagnostics.generation != generation) {
      return;
    }
    void emit() {
      if (!diagnostics.enabled || diagnostics.generation != generation) return;
      diagnostics.record(
        _operation,
        outcome,
        severity: severity,
        elapsedMs: elapsedMs,
        detail: resolvedDetail,
        count: count,
      );
    }

    if (defer) {
      scheduleMicrotask(emit);
    } else {
      emit();
    }
  }

  void cancel() {
    if (_watch == null) return;
    complete(outcome: DiagnosticOutcome.cancelled);
  }
}
