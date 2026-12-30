import 'dart:async';
import 'package:codewalk_core/codewalk_core.dart';
import 'claude_cursor.dart';
import 'claude_events.dart';
import 'claude_initialize.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_scripts.dart';
import 'claude_session_support.dart';
import 'claude_session_unattended.dart';

final class ClaudeWatch {
  ClaudeWatch(this.ref, this.directory)
    : selection = const Selection(permissionMode: 'default');

  final SessionRef ref;
  String? directory;
  String? systemCwd;
  int holds = 1;
  ClaudeWatchPhase phase = ClaudeWatchPhase.reading;
  DateTime? syncedAt;
  int generation = 0;
  ClaudeInitialize? catalog;
  Selection selection;
  String? title;

  /// The newest known title: the transcript's or list's, a rename, or an
  /// external owner's name, shown over the watch's earlier title.
  String? listedTitle;
  int observation = 0;
  ClaudeExternalOwner? externalOwner;
  OwnershipInfo? ownership;
  bool readOnly = false;
  bool ownershipUnknown = false;
  ClaudeRun? run;
  int? runPid;
  ClaudeEvents? _events;
  ClaudeEvents get events => _events!;
  set events(ClaudeEvents next) => _events = next..followOutputs(_events);
  String? taskOutput(String id) => _events?.taskOutput(id);
  ClaudeAttachment? attachment;
  StreamSubscription<ClaudeAttachmentEvent>? eventsSub;
  int attachGeneration = 0;
  ClaudeCursor? cursor;
  int? catchupBoundary;
  bool attached = false;
  bool resyncRequested = false;
  bool resyncing = false;
  bool reattachPending = false;
  int reconnectToken = 0;
  bool loadingOlder = false;
  Future<void>? hydrateFuture;
  Timer? stopTimer;
  bool stopRequested = false;

  /// How many turns ended before the app's eyes.
  int turnsEnded = 0;
  bool resendInterruptAfterInit = false;
  bool resendInterruptUsed = false;
  int emissionsSinceStop = 0;
  int systemInitsSinceStop = 0;
  bool relaunchPending = false;

  /// The live run may not work with the chosen effort: a relaunch gives it.
  bool effortOwed = false;

  /// The last change of effort still being applied.
  Future<void> effortTurn = Future.value();
  bool keptRelaunch = false;
  final native = ClaudeNativeMode();

  /// The conversation or sub-agent that started this one, itself a sub-agent.
  SessionRef? parent;
  bool get isSubagent => !isClaudeUuid(ref.nativeId);
  bool diedNeedsResync = false;
  String? launchRefusal;
  Future<void>? pendingContextUsage;
  bool ownershipRefreshing = false;
  bool ownershipRefreshAgain = false;

  /// Owner reads claim [ownerEpoch] when they start; one older than the
  /// newest applied ([appliedOwnerEpoch]) leaves the state as it is.
  int ownerEpoch = 0;
  int appliedOwnerEpoch = 0;

  /// Bumped when a launch, an adoption or an end changes the run: listings
  /// begun before then predate it.
  int runEpoch = 0;

  /// The launch in progress, shared by concurrent sends.
  Future<ClaudeRun?>? launch;

  /// While the launch script runs, owner listings may show our new process as
  /// foreign or miss it: they are dropped, and the launch reads again.
  bool launching = false;
  bool ownerReadDropped = false;
  bool ownerSeenInLaunch = false;
  final requests = <String, PermissionRequest>{};
  final resolved = <String>{};

  /// Requests the app does not know, until they are refused.
  final refusals = <String>{};
  bool refusing = false;
  final pendingControls = <String, Completer<ControlAnswer?>>{};
  final pendingGoals = <String>{};
  final optimisticGoals = <String, SessionGoal>{};
  final seenGoals = <String, bool>{};
  bool goalRefreshWithheld = false;
}
