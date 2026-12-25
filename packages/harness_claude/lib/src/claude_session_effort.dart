import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_session_engine.dart';

/// The effort that also turns ultracode on: Claude Code works at `xhigh` with
/// it. No model lists it among its levels.
const claudeUltracode = 'ultracode';

/// Changes the effort of a run that is already working (#727).
extension ClaudeSessionEffort on ClaudeSessionEngine {
  /// Gives the live run the [effort] just chosen. It is owed from the start, so
  /// a run lost sight of meanwhile still gets it. One change at a time: the
  /// last choice is the last one applied.
  Future<void> settleEffort(SessionRef ref, ClaudeWatch watch, String? effort) {
    if (watch.run != null || watch.launching || watch.resyncing) {
      watch.effortOwed = true;
    }
    final done = watch.effortTurn.then((_) async {
      if (effort == null || watch.selection.effort != effort) return;
      final run = await attachedRunOrNull(ref, watch);
      if (run != null &&
          await _applyEffort(watch, run, effort) &&
          watch.selection.effort == effort &&
          identical(watch.run, run)) {
        watch.effortOwed = false;
      }
    });
    return watch.effortTurn = done.catchError((_) {});
  }

  /// Whether [run] works with [effort] from now on. Claude Code answers success
  /// to any value, so what it applied is read back.
  Future<bool> _applyEffort(
    ClaudeWatch watch,
    ClaudeRun run,
    String effort,
  ) async {
    final ultracode = effort == claudeUltracode;
    final level = ultracode ? 'xhigh' : effort;
    final set = await _ask(watch, run, 'apply_flag_settings', {
      'settings': {'effortLevel': level, 'ultracode': ultracode},
    });
    if (set?.success != true) return false;
    final told = await _ask(watch, run, 'get_settings', const {});
    if (told?.success != true) return false;
    final applied = object(told!.body['applied']);
    return applied['effort'] == level && applied['ultracode'] == ultracode;
  }

  Future<ControlAnswer?> _ask(
    ClaudeWatch watch,
    ClaudeRun run,
    String subtype,
    ClaudeJson params,
  ) async {
    final id = claudeNewId();
    final answer = Completer<ControlAnswer?>();
    watch.pendingControls[id] = answer;
    try {
      final sent = await writeWithRetry(run, controlLine(id, subtype, params));
      if (sent != ClaudeSendOutcome.written) return null;
      return await answer.future.timeout(controlAnswerTimeout);
    } on Object {
      return null;
    } finally {
      watch.pendingControls.remove(id);
    }
  }
}
