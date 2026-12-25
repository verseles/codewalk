import 'dart:async';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/attention_controller.dart';
import 'package:codewalk/features/attention/attention_responder.dart';
import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/platform/notifications/attention_answer_store.dart';
import 'package:codewalk/platform/sessions/session_mute_store.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/l10n/l10n_bridge.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_changes.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import '../sessions/fakes.dart';
import '../sessions/live_fakes.dart';
import '../storage/storage_fakes.dart';

/// The notifications of a system that tests stand in for.
final class FakeNoticePort implements AttentionNoticePort {
  FakeNoticePort({
    this.surface = AttentionSurface.desktop,
    this.state = AttentionPermission.granted,
  });

  @override
  AttentionSurface surface;
  AttentionPermission state;

  /// What the user answers when asked.
  AttentionPermission answer = AttentionPermission.granted;
  int asked = 0;
  int settingsOpened = 0;
  bool failShow = false;
  String? launch;
  AttentionResponse? launchResponse;
  Set<String>? kept;

  /// Holds the answer about [launch], as a slow system does.
  Completer<void>? launchGate;
  AttentionLabels? labels;

  /// What is on screen, by id, and everything ever shown.
  final onScreen = <String, AttentionNotice>{};
  final shown = <AttentionNotice>[];
  final _taps = StreamController<AttentionResponse>.broadcast(sync: true);

  void tap(AttentionNotice notice, {String? action, String? input}) =>
      _taps.add(
        attentionResponse(
          attentionPayload(notice),
          action: action,
          input: input,
        )!,
      );

  @override
  bool answers = false;
  bool isLocked = false;
  @override
  Future<bool> locked() async => isLocked;

  @override
  Future<void> prepare(AttentionLabels labels) async => this.labels = labels;
  @override
  Future<AttentionResponse?> launchTap({Set<String> keep = const {}}) async {
    kept = keep;
    await launchGate?.future;
    return launchResponse ??
        (launch == null ? null : AttentionResponse(launch!));
  }

  @override
  Stream<AttentionResponse> get taps => _taps.stream;
  @override
  Future<AttentionPermission> permission() async => state;
  @override
  Future<AttentionPermission> request() async {
    asked++;
    return state = answer;
  }

  @override
  Future<void> openSystemSettings() async => settingsOpened++;
  @override
  Future<void> show(AttentionNotice notice) async {
    if (failShow) throw StateError('no service');
    shown.add(notice);
    onScreen[notice.id] = notice;
  }

  @override
  Future<void> withdraw(String id) async => onScreen.remove(id);
  @override
  Future<void> withdrawAll() async => onScreen.clear();
  @override
  void dispose() => unawaited(_taps.close());
}

InteractionRequest askOf(
  SessionRef asker,
  String id, {
  SessionRef? origin,
  InteractionKind kind = InteractionKind.permission,
  String title = 'bash',
  Object? subject,
  FormSpec? form,
  List<ApprovalChoice> choices = const [],
}) => InteractionRequest(
  id: InteractionId(id),
  owner: SessionOwner(asker, origin: origin),
  kind: OpenValue.known(kind),
  title: title,
  subject: subject == null ? null : CanonicalValue(subject),
  form: form,
  choices: choices,
);

TurnOutcome outcomeOf(
  SessionRef session,
  String id, {
  OutcomeKind kind = OutcomeKind.succeeded,
  ErrorInfo? error,
}) => TurnOutcome(
  meta: liveMeta(session, id),
  kind: OpenValue.known(kind),
  error: error,
);

const running = ExecutionState(kind: OpenValue.known(ExecutionKind.running));
const idle = ExecutionState(kind: OpenValue.known(ExecutionKind.idle));

/// The controller over a list and open views that tests drive. Its clock is
/// the tester's.
final class AttentionRig {
  AttentionRig(this.tester, {FakeNoticePort? port, bool responds = false})
    : port = port ?? FakeNoticePort() {
    DateTime now() => tester.binding.clock.now().toUtc();
    catalog = CatalogRig(actions: actions, now: now);
    health = EndpointHealthController(hosts: catalog.hosts, now: now);
    tabs = SessionTabsController(
      catalog: catalog.sessions,
      store: SessionTabsStore(store: metadata),
      now: now,
    );
    preferences = AppPreferencesController(store: metadata);
    attention = AttentionController(
      port: this.port,
      mutes: SessionMuteStore(store: metadata),
      health: health,
      catalog: catalog.sessions,
      tabs: tabs,
      preferences: preferences,
      localizations: L10nBridge(),
      open: opened.add,
      responder: responds
          ? AttentionResponder(
              hosts: catalog.hosts,
              directory: directory,
              spent: AttentionAnswerStore(store: metadata),
              locked: this.port.locked,
              commandIds: () => const CommandId('cmd_1'),
            )
          : null,
      tell: told.add,
      now: now,
    );
  }

  static const work = '/work/a';
  final WidgetTester tester;
  final FakeNoticePort port;
  final backend = FakeMetadataBackend();
  late final metadata = V2MetadataStore(backend: backend);
  final actions = FakeActionSource();
  final opened = <String>[];
  final told = <String>[];
  final directory = LiveDirectory();
  late final CatalogRig catalog;
  late final EndpointHealthController health;
  late final SessionTabsController tabs;
  late final AppPreferencesController preferences;
  late final AttentionController attention;

  CatalogSource get source => catalog.sources.last;

  SessionSummary row(
    String id, {
    String? title,
    String? parent,
    int? idleMinute,
    SessionOutcome? outcome = SessionOutcome.succeeded,
    String directory = work,
  }) {
    final view = idleMinute == null
        ? null
        : SessionViewMarker(
            idleAt: DateTime.utc(2026).add(Duration(minutes: idleMinute)),
          );
    final row = source.row(
      id,
      title: title ?? 'Title of $id',
      directory: directory,
      parent: parent,
      view: view,
    );
    return SessionSummary(
      info: row.info,
      updatedAt: row.updatedAt,
      view: view,
      outcome: view == null ? null : outcome,
    );
  }

  /// Starts with [rows] read, the first answers known and the start's own
  /// grace over.
  Future<void> start(
    List<SessionSummary> Function(AttentionRig rig) rows, {
    SessionActivity activity = const SessionActivity(
      running: {},
      waiting: {},
      asks: {},
    ),
  }) async {
    await catalog.save('a');
    await catalog.save('b');
    await catalog.sessions.initialize();
    await preferences.initialize();
    await tabs.initialize();
    final selecting = catalog.sessions.selectProfile('profile_a');
    source.activityAnswer = activity;
    source.respond(rows(this));
    await selecting;
    catalog.sessions
      ..setOpenDirectories({work})
      ..setDirectory(work);
    health.start(foreground: true);
    // Later health checks stay pending: the test owns every observation.
    (catalog.hosts.prober as FakeProber).pendingResult =
        Completer<EndpointAssessment>().future;
    final launched = await attention.start();
    if (launched != null) opened.add(launched);
    await wait(8);
  }

  Future<void> wait([int seconds = 3]) async {
    for (var i = 0; i < seconds * 2; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  void unread(SessionSummary row, [SessionViewState? state]) =>
      actions.viewStates[row.info.ref.storageKey] =
          state ?? SessionViewState.unread;

  /// The server tells other rows.
  Future<void> rows(List<SessionSummary> rows) async {
    source.served
      ..clear()
      ..addAll(rows);
    catalog.feed.emit(const SessionCatalogChanged());
    await tester.pump(const Duration(milliseconds: 10));
  }

  /// The server tells other pending requests and running sessions.
  Future<void> activity({
    Set<SessionRef> running = const {},
    Map<SessionRef, List<SessionAsk>>? asks = const {},
    Set<String> directories = const {},
    Map<SessionRef, SessionRef> parents = const {},
    Map<SessionRef, SessionTurnEnd> ends = const {},
  }) async {
    source.activityAnswer = SessionActivity(
      running: running,
      waiting: {...?asks?.keys},
      asks: asks,
      directories: directories,
      parents: parents,
      ends: ends,
    );
    catalog.feed.emit(const SessionActivityChanged());
    await tester.pump(const Duration(milliseconds: 10));
  }

  /// Opens the view of [row], live and at rest.
  Future<LiveHandle> open(SessionSummary row, {EndpointProfile? on}) async {
    final live = tabs.live(
      row.info.ref,
      () => SessionLiveController(
        hosts: catalog.hosts,
        health: health,
        profile: on ?? profile('a'),
        summary: row,
        directory: directory,
      ),
    );
    final opening = live.start();
    final handle = directory.grant(row.info.ref);
    await opening;
    show(handle);
    // The tabs tell of a new view after the frame that shows it.
    tester.binding.scheduleFrame();
    await wait(1);
    return handle;
  }

  void show(
    LiveHandle handle, {
    List<TimelineItem> items = const [],
    ExecutionState execution = idle,
    List<InteractionRequest> asks = const [],
    List<WorkItem> work = const [],
    bool stale = false,
    SessionLivePhase phase = SessionLivePhase.live,
  }) => handle.emit(
    SessionLiveView(
      session: handle.session,
      phase: phase,
      stale: stale,
      lastSyncedAt: DateTime.utc(2026),
      state: liveState(
        handle.session,
        items: items,
        execution: execution,
        interactions: asks,
        work: work,
      ),
    ),
  );

  void dispose() {
    attention.dispose();
    tabs.dispose();
    preferences.dispose();
    health.dispose();
    catalog.dispose();
  }
}
