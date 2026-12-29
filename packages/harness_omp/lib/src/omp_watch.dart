import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/detached.dart';

import 'omp_models.dart';
import 'omp_projector.dart';
import 'omp_protocol.dart';
import 'omp_runs.dart';

enum OmpWatchPhase { offline, reading, live, failed }

/// What `OmpSessions` keeps of one watched session.
final class OmpWatch {
  OmpWatch(this.ref, this.directory, this.title);

  final SessionRef ref;
  String? directory;
  String? title;
  String? sourceSession;
  int holds = 1;
  bool owned = false;
  bool heldExternally = false;
  bool daemonUnavailable = false;
  bool disposed = false;
  bool ticking = false;
  bool polling = false;
  bool launching = false;
  bool approvalYolo = false;
  bool approvalDisabled = false;
  bool runApprovalYolo = false;
  bool runEverYolo = false;
  bool hasFile = false;
  bool hasExplicitSelection = false;
  String? lastEntryId;
  DateTime? lastPollAt;
  int retryCount = 0;
  DateTime? retryAt;
  final Set<String> recoveredDeadRuns = {};
  final Map<String, Completer<bool>> selectionWaiters = {};

  OmpWatchPhase phase = OmpWatchPhase.reading;
  DateTime? syncedAt;
  Selection selection = const Selection();
  Selection lastProjectedSelection = const Selection();
  OmpModels? catalog;
  OmpRunState? run;
  OmpProjector? projector;
  OmpFrameReader? reader;
  RunAttachment<String>? attachment;
  StreamSubscription<RunAttachmentEvent>? follow;
  int inOffset = 0;
  int outOffset = 0;
  Future<void> queue = Future.value();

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

  Future<T> serial<T>(Future<T> Function() body) {
    final result = queue.then((_) => body());
    queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  void cancelSelectionWaiters() {
    for (final waiter in selectionWaiters.values) {
      if (!waiter.isCompleted) waiter.complete(false);
    }
    selectionWaiters.clear();
  }

  Future<void> detach() async {
    cancelSelectionWaiters();
    final sub = follow;
    final current = attachment;
    follow = null;
    attachment = null;
    await sub?.cancel();
    await current?.close();
  }
}
