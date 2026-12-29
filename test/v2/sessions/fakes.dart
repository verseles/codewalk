import 'dart:async';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/sessions/sessions_controller.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_title.dart';
import 'package:codewalk_core/codewalk_core.dart';

import '../hosts/fakes.dart';

EndpointProfile profile(String id) => EndpointProfile(
  id: 'profile_$id',
  label: 'Server $id',
  endpoint: Uri.parse('http://127.0.0.1:4096/proxy/'),
);

class GatedProfiles extends MemoryProfiles implements PartialProfileRepository {
  @override
  bool partial = false;
  Completer<EndpointCredential?>? credentialGate;
  String? unreadable;
  @override
  Future<EndpointCredential?> readCredential(EndpointProfile profile) async {
    if (profile.id == unreadable) throw StateError('private credential error');
    return credentialGate == null
        ? super.readCredential(profile)
        : credentialGate!.future;
  }
}

// Cancellation deliberately does not settle the future: controllers must reject
// late success/error independently of what the transport manages to abort.
class CatalogTask implements SessionCatalogTask {
  final completion = Completer<Page<SessionSummary>>();
  bool cancelled = false;
  @override
  Future<Page<SessionSummary>> get result => completion.future;
  @override
  void cancel() => cancelled = true;
}

class CatalogRead<T> implements SessionCatalogRead<T> {
  final completion = Completer<T>();
  bool cancelled = false;
  @override
  Future<T> get result => completion.future;
  @override
  void cancel() => cancelled = true;
}

class ReadTask implements SessionReadTask {
  final completion = Completer<SessionSummary>();
  bool cancelled = false;
  @override
  Future<SessionSummary> get result => completion.future;
  @override
  void cancel() => cancelled = true;
}

class CatalogSource
    implements SessionCatalogSource, SessionCatalogSnapshotSource {
  CatalogSource(EndpointProfile profile)
    : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id));
  @override
  final HarnessRef harness;
  final tasks = <CatalogTask>[];
  final queries = <SessionQuery>[];
  final reads = <(SessionRef, ReadTask)>[];
  int closes = 0;

  /// The head rows of an earlier run, by directory (#452).
  Map<String?, List<SessionSummary>> kept = const {};
  @override
  Future<List<SessionSummary>?> keptHead(SessionQuery query) async =>
      kept[query.project?.canonicalDirectory];

  /// Answers a read of one project context at once with the rows of the
  /// whole-server answers in that directory, as a consistent server would.
  /// Tests that drive the context reads by hand turn it off.
  bool autoContexts = true;
  final contextQueries = <SessionQuery>[];
  List<SessionSummary> _served = const [];

  /// The rows of the whole-server answers so far.
  List<SessionSummary> get served => _served;

  /// Changes what the project reads answer, as another client would.
  void serve(List<SessionSummary> rows) => _served = rows;

  @override
  CatalogTask list(SessionQuery query) {
    if (autoContexts && query.project != null) {
      contextQueries.add(query);
      final directory = query.project!.canonicalDirectory;
      return CatalogTask()
        ..completion.complete(
          Page(
            items: [
              for (final row in _served)
                if (row.info.project?.canonicalDirectory == directory ||
                    (query.family?.checkouts.contains(
                          row.info.project?.canonicalDirectory,
                        ) ??
                        false))
                  row,
            ],
          ),
        );
    }
    queries.add(query);
    final task = CatalogTask();
    tasks.add(task);
    return task;
  }

  SessionSummary row(
    String id, {
    String? title,
    String? directory,
    String? upstream,
    OwnershipInfo? ownership,
    String? parent,
    SessionViewMarker? view,
    DateTime? archivedAt,
  }) => SessionSummary(
    info: SessionInfo(
      ref: SessionRef(harness.host, harness.harness, 'ses_$id'),
      lineage: SessionLineage(
        parent: parent == null
            ? null
            : SessionRef(harness.host, harness.harness, 'ses_$parent'),
      ),
      title: title ?? id,
      ownership:
          ownership ?? const OwnershipInfo.unknown(reason: 'not observed'),
      project: directory == null
          ? null
          : ProjectRef(harness.host, directory, upstreamProjectId: upstream),
    ),
    updatedAt: DateTime.utc(2026, 10, 12),
    view: view,
    archivedAt: archivedAt,
  );

  @override
  ReadTask read(SessionRef ref) {
    final task = ReadTask();
    reads.add((ref, task));
    return task;
  }

  /// What the activity reads answer, the directories they asked for and a
  /// gate that holds them.
  SessionActivity activityAnswer = const SessionActivity();
  Completer<void>? activityGate;

  /// What the shown location answers before the others, if they take longer.
  SessionActivity? activityShown;
  final activityRequests = <Set<String>>[];
  @override
  Future<SessionActivity> activity({
    Set<String> directories = const {},
    void Function(SessionActivity activity)? onShown,
  }) async {
    activityRequests.add(directories);
    if (activityShown case final shown?) onShown?.call(shown);
    await activityGate?.future;
    return SessionActivity(
      running: activityAnswer.running,
      // The locations the answer names, else every one asked for was read.
      directories: activityAnswer.directories.isEmpty
          ? directories
          : activityAnswer.directories,
      waiting: activityAnswer.waiting,
      parents: activityAnswer.parents,
      asks: activityAnswer.asks,
      ends: activityAnswer.ends,
    );
  }

  /// The directory reads, each held until a test settles it.
  final projectReads = <CatalogRead<List<ProjectInfo>>>[];
  final locationReads = <(String?, CatalogRead<ProjectRef>)>[];
  final listReads = <(String, String?, CatalogRead<List<FileEntry>>)>[];
  final findReads = <(String, String, CatalogRead<List<FileEntry>>)>[];
  @override
  CatalogRead<List<ProjectInfo>> projects() {
    final read = CatalogRead<List<ProjectInfo>>();
    projectReads.add(read);
    return read;
  }

  @override
  CatalogRead<ProjectRef> location({String? directory}) {
    final read = CatalogRead<ProjectRef>();
    locationReads.add((directory, read));
    return read;
  }

  @override
  CatalogRead<List<FileEntry>> listDirectory(String directory, {String? path}) {
    final read = CatalogRead<List<FileEntry>>();
    listReads.add((directory, path, read));
    return read;
  }

  @override
  CatalogRead<List<FileEntry>> findDirectories(String directory, String query) {
    final read = CatalogRead<List<FileEntry>>();
    findReads.add((directory, query, read));
    return read;
  }

  void respond(List<SessionSummary> rows, {String? next}) {
    final query = queries.last;
    if (query.project == null) {
      _served = [if (query.cursor != null) ..._served, ...rows];
    }
    tasks.last.completion.complete(Page(items: rows, nextCursor: next));
  }

  void fail(SessionCatalogFailure failure) =>
      tasks.last.completion.completeError(SessionCatalogException(failure));

  /// The defaults a draft reads; tests set them before the draft opens.
  DraftDefaults defaults = const DraftDefaults();

  /// When set, each defaults read waits in [heldDefaults] until the test
  /// answers it, in whichever order the test chooses.
  bool holdDefaults = false;
  final heldDefaults =
      <({String directory, Completer<DraftDefaults> answer})>[];

  @override
  Future<DraftDefaults> draftDefaults({required String directory}) {
    if (!holdDefaults) return Future.value(defaults);
    final answer = Completer<DraftDefaults>();
    heldDefaults.add((directory: directory, answer: answer));
    return answer.future;
  }

  @override
  void close() => closes++;
}

class CatalogRig {
  CatalogRig({
    DateTime Function()? now,
    Duration liveDebounce = Duration.zero,
    Duration liveMinInterval = Duration.zero,
    bool withFeed = true,
    this.actions,
  }) {
    hosts = HostsController(repository: repository, prober: FakeProber());
    sessions = SessionsController(
      hosts: hosts,
      sourceFactory: create,
      changesFactory: withFeed ? (_, _) => _openFeed() : null,
      actionFactory: actions == null ? null : (_, _) => actions!,
      now: now,
      liveDebounce: liveDebounce,
      liveMinInterval: liveMinInterval,
    );
  }

  /// The session actions of the next server selected.
  SessionActionSource? actions;
  final repository = GatedProfiles();
  late final HostsController hosts;
  late final SessionsController sessions;

  /// The defaults every source of this rig answers a draft with.
  DraftDefaults draftDefaults = const DraftDefaults();

  /// Whether every source of this rig holds its defaults reads for the test.
  bool holdDefaults = false;
  final sources = <CatalogSource>[];

  /// What each new source kept of an earlier run.
  Map<String?, List<SessionSummary>> Function(CatalogSource source)? kept;

  /// The endpoint's lifecycle feeds, one per acquisition; the tests drive
  /// the newest one by hand.
  final feeds = <LiveCatalogChanges>[];

  /// Holds the feed acquisition open, so a test can observe what happens
  /// while it is still opening.
  Completer<void>? feedGate;

  Future<SessionCatalogChanges> _openFeed() async {
    final gate = feedGate;
    if (gate != null) await gate.future;
    return createFeed();
  }

  LiveCatalogChanges get feed => feeds.last;

  LiveCatalogChanges createFeed() {
    final created = LiveCatalogChanges();
    feeds.add(created);
    return created;
  }

  CatalogSource create(EndpointProfile profile, EndpointCredential credential) {
    final source = CatalogSource(profile)
      ..defaults = draftDefaults
      ..holdDefaults = holdDefaults;
    if (kept case final rows?) source.kept = rows(source);
    sources.add(source);
    return source;
  }

  Future<void> save(String id) => repository.save(profile(id), 'fake-$id');
  void dispose() {
    sessions.dispose();
    hosts.dispose();
  }
}

/// The catalog feed of an endpoint, driven by hand.
class LiveCatalogChanges implements SessionCatalogChanges {
  final _controller = StreamController<SessionCatalogSignal>.broadcast();
  int closes = 0;

  @override
  Stream<SessionCatalogSignal> get signals => _controller.stream;

  void emit(SessionCatalogSignal signal) => _controller.add(signal);

  /// Ends the stream as the endpoint would, without the list closing it.
  Future<void> end() => _controller.close();

  @override
  void close() {
    closes++;
    unawaited(_controller.close());
  }
}

/// A scripted session action source for the widget tests.
///
/// It answers the platform's contract without a transport: the support, the
/// unread marker, the child count and the commands.
final class FakeActionSource implements SessionActionSource {
  FakeActionSource({
    this.endpointSupport = const SessionActionSupport(SessionActionReason.none),
    this.children = 0,
    Map<String, SessionViewState> viewStates = const {},
    Iterable<String> offers = SessionActionCapabilities.keys,
    this.titleSource,
    this.harness = const HarnessRef(
      HostId('host-a'),
      HarnessInstanceId('native-a'),
    ),
  }) : viewStates = {...viewStates},
       actionCapabilities = {
         for (final key in offers)
           key: Capability(
             support: const OpenValue.known(Support.native),
             verified: true,
           ),
       };

  /// What the harness has; every action by default.
  @override
  final Map<String, Capability> actionCapabilities;

  /// The endpoint's support for the actions.
  SessionActionSupport endpointSupport;

  /// The direct children of a row, or null when the count cannot be read.
  int? children;

  /// How many times the children were asked for.
  int counted = 0;

  /// The unread marker of a row, by its storage key.
  Map<String, SessionViewState> viewStates = {};

  /// The outcome of every command, by its name.
  final outcomes = <String, SessionActionOutcome>{};

  /// Holds the answer of a rename or a delete until the test completes it.
  Completer<void>? answerGate;

  /// How long the create waits before it answers.
  Duration createDelay = Duration.zero;

  /// The commands the tests received, in order.
  final calls = <String>[];

  /// The sessions the renames, deletes and forks named, in order.
  final targets = <SessionRef>[];

  /// The session a fork answers with.
  SessionRef? forked;

  /// The titles the renames carried.
  final titles = <String>[];

  /// The rows marked as viewed, with the idle transition each one carried.
  final viewed = <(String, DateTime?)>[];

  @override
  final HarnessRef harness;

  @override
  Future<SessionActionSupport> support() async => endpointSupport;

  @override
  SessionViewState viewState(SessionSummary row) =>
      viewStates[row.info.ref.storageKey] ?? SessionViewState.unknown;

  @override
  Future<int?> childCount(SessionSummary row) async {
    counted++;
    return children;
  }

  /// The directories the created sessions asked for.
  final created = <String>[];

  /// The titles the created sessions carried.
  final createdTitles = <String?>[];

  final createdSelections = <Selection?>[];

  /// The created session reference to return, if any.
  SessionRef? createdSessionRef;

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async {
    calls.add('create');
    created.add(directory);
    createdTitles.add(title);
    createdSelections.add(initialSelection);
    if (createDelay > Duration.zero) {
      await Future<void>.delayed(createDelay);
    }
    final outcome = outcomes['create'] ?? SessionActionOutcome.accepted;
    return SessionCreateResult(outcome, createdSessionRef);
  }

  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) async {
    calls.add('rename');
    targets.add(row.info.ref);
    titles.add(title);
    await answerGate?.future;
    return outcomes['rename'] ?? SessionActionOutcome.accepted;
  }

  @override
  Future<SessionActionOutcome> delete(SessionSummary row) async {
    calls.add('delete');
    targets.add(row.info.ref);
    await answerGate?.future;
    return outcomes['delete'] ?? SessionActionOutcome.accepted;
  }

  @override
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before}) async {
    calls.add(before == null ? 'fork' : 'fork:${before.value}');
    targets.add(row.info.ref);
    return SessionCreateResult(
      outcomes['fork'] ?? SessionActionOutcome.accepted,
      forked,
    );
  }

  /// Who moves conversations for this harness; nobody unless a test says so.
  @override
  SessionMoveSource? moveSource;

  /// Who writes titles for this harness; nobody unless a test says so.
  @override
  SessionTitleSource? titleSource;

  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async {
    calls.add('markViewed');
    viewed.add((row.info.ref.storageKey, row.view?.idleAt));
    return outcomes['markViewed'] ?? SessionActionOutcome.accepted;
  }

  @override
  void close() {}
}
