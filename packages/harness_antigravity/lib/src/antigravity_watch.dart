import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_acp.dart';
import 'antigravity_events.dart';
import 'antigravity_history.dart';
import 'antigravity_models.dart';
import 'antigravity_runs.dart';

enum AntigravityWatchPhase { offline, reading, live, failed }

/// What `AntigravitySessions` keeps of one watched session.
final class AntigravityWatch {
  AntigravityWatch(this.ref, this.directory, this.title);
  final SessionRef ref;
  String? directory, title;
  int holds = 1;
  bool owned = false,
      heldExternally = false,
      scheduled = false,
      ticking = false,
      exchanging = false,
      launching = false,
      resumed = false;

  /// Whether [run] started without permission requests.
  bool skips = false;

  /// Stops and interrupts that were asked for and have not started yet.
  int urgent = 0;
  DateTime? heldStampedAt;
  int retryCount = 0;
  DateTime? retryAt;

  void resetRetry() {
    retryCount = 0;
    retryAt = null;
  }

  Duration deferRetry(DateTime now) {
    final delay = Duration(seconds: 1 << retryCount.clamp(0, 8));
    retryCount++;
    retryAt = now.add(delay);
    return delay;
  }

  AntigravityWatchPhase phase = AntigravityWatchPhase.reading;
  DateTime? syncedAt;
  Selection selection = const Selection();

  /// The server's copy of the selection, as last read or saved.
  String? saved;

  /// What was read of the run that confirmed [selection], until that is saved.
  AntigravityRunRead? unsaved;

  /// The calls of the last change, when its own trip was lost.
  Set<Object> lost = const {};

  /// Whether a read after the last change told what became of it.
  bool settled = false;
  AntigravityModels? catalog;
  AntigravityFeatures? features;
  List<CatalogEntry> commands = const [];
  AntigravityRun? run;

  /// The live run that is not [run], as it is idle and another program
  /// continued the conversation since. The next write replaces it.
  AntigravityRunState? stale;

  /// The last step of the conversation as the latest check saw it.
  int lastStep = 0;
  AntigravityEvents? events;
  AntigravityAttachment? attachment;
  AntigravityJournal? journal;
  AntigravityRunRead? get read => switch ((run, journal)) {
    (final run?, final journal?) => (runId: run.runId, inSize: journal.inSize),
    _ => null,
  };
  int historyLength = 0;
  Future<void> queue = Future.value();

  /// Calls without a reply. Kept while the session is read again, until that
  /// tells of the run's journal or its end.
  final controls = <Object, AcpRequest>{};
  bool get unanswered =>
      controls.values.any((call) => call.method == AcpMethod.setConfigOption);

  /// Keep a delayed tail notification from overtaking a local send, and
  /// finish one model/thinking/mode transaction before starting the next.
  Future<T> serial<T>(Future<T> Function() body) {
    final result = queue.then((_) => body());
    queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> detach() async {
    final a = attachment;
    attachment = null;
    await a?.close();
  }
}
