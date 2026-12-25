import 'dart:async';

import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../features/attention/attention_detail.dart';
import '../features/attention/attention_lineage.dart';
import '../features/attention/attention_responder.dart';
import '../features/attention/attention_text.dart';
import '../features/attention/attention_tracker.dart';
import '../features/hosts/endpoint_health_controller.dart';
import '../features/sessions/session_live_controller.dart';
import '../features/sessions/session_subagent_capsule.dart';
import '../features/sessions/session_tabs_controller.dart';
import '../features/sessions/sessions_controller.dart';
import '../platform/sessions/session_mute_store.dart';
import '../shared/attention/attention.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/sessions/session_actions.dart';
import '../shared/sessions/session_live_source.dart';
import '../shared/sessions/session_visibility.dart';
import 'app_preferences_controller.dart';

/// Turns what the open views and the lists of the selected server tell into
/// system notifications (#309, ADR-076). It exists only where a notification
/// can show, listens to what is already read and asks the server for nothing
/// but the parent of an unknown sub-agent.
final class AttentionController extends ChangeNotifier {
  AttentionController({
    required this.port,
    required this.mutes,
    required this.health,
    required this.catalog,
    required this.tabs,
    required this.preferences,
    required this.localizations,
    required this.open,
    this.responder,
    this.tell,
    this.pushed,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _taps = port.taps.listen(_tapped);
    health.addListener(_changed);
    catalog.addListener(_changed);
    tabs.addListener(_changed);
    preferences.addListener(_changed);
    mutes.addListener(_mutesChanged);
    catalog.hosts.addListener(_forgetRemoved);
  }

  final AttentionNoticePort port;

  /// The conversations silenced on this device (#701).
  final SessionMuteStore mutes;
  final EndpointHealthController health;
  final SessionsController catalog;
  final SessionTabsController tabs;
  final AppPreferencesController preferences;
  final L10nBridge localizations;

  /// Opens the route of a tapped notification.
  final void Function(String route) open;

  /// Sends what a button says (#691); without one there are no buttons.
  final AttentionResponder? responder;

  /// Says in the app how a button that opened it ended.
  final void Function(String message)? tell;

  /// The notifications a server pushed that are still up (#688).
  final Future<Set<String>> Function()? pushed;
  final DateTime Function() _now;

  /// The shortest time between two passes.
  static const _interval = Duration(milliseconds: 250);

  /// How long the start waits for the notification that opened the app.
  static const _launchWait = Duration(seconds: 2);

  final _tracker = AttentionTracker();
  late final _lineage = AttentionLineage(
    known: _info,
    read: catalog.read,
    changed: _changed,
    now: _now,
  );
  late final StreamSubscription<AttentionResponse> _taps;
  final _observed = <SessionLiveController>{};

  /// The views that were live once, and the ended turns last read of each.
  final _lived = Expando<bool>();
  final _outcomes = Expando<(List<TimelineItem>, List<AttentionOutcome>)>();
  Future<void> _queue = Future.value();
  Timer? _pass;
  Timer? _due;
  DateTime? _lastPass;

  /// When a sub-agent held in this pass is read again.
  DateTime? _retryAt;
  String? _profile;
  SessionRef? _shown;
  AppLifecycleState? _lifecycle;
  AttentionPermission? _permission;
  String? _prepared;
  Future<void>? _asking;
  bool _hidden = false;
  bool _started = false;
  bool _disposed = false;

  /// What waits for the user or ended, by id, shown or not.
  Map<String, AttentionItem> get pending => _tracker.items;

  /// The permission to notify; null until it was read.
  AttentionPermission? get permission => switch (_permission) {
    // Refused once, only the system's settings allow it.
    AttentionPermission.askable when preferences.attentionAsked =>
      AttentionPermission.denied,
    final permission => permission,
  };

  /// Whether notifications can show here at all, allowed or not.
  bool get available => permission != AttentionPermission.unavailable;

  /// Gets the system ready and returns the route of the notification that
  /// opened the app, if one did. Its failure leaves only the notifications
  /// out.
  Future<String?> start() async {
    if (_started || _disposed) return null;
    _started = true;
    _hidden = preferences.attentionHideContent;
    unawaited(mutes.initialize());
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    final launch = _launch().then<AttentionResponse?>(
      (tap) => tap,
      onError: (_) => null,
    );
    var waited = true;
    unawaited(
      launch.then((tap) {
        // A slow system still opens what was tapped.
        if (!waited && tap != null) _tapped(tap);
        if (waited && tap?.action != null) {
          unawaited(_respond(tap!, launched: true));
        }
        return refreshPermission();
      }),
    );
    return switch (port.surface) {
      AttentionSurface.android || AttentionSurface.macOS =>
        launch
            .timeout(
              _launchWait,
              onTimeout: () {
                waited = false;
                return null;
              },
            )
            .then((tap) => tap?.route),
      // Elsewhere none tells that it opened the app: nothing is waited for.
      _ => null,
    };
  }

  Future<AttentionResponse?> _launch() async {
    await _prepare();
    var keep = const <String>{};
    try {
      keep = await pushed?.call() ?? keep;
    } on Object {
      // They leave with the ones of an earlier run.
    }
    return port.launchTap(keep: keep);
  }

  Future<void> _prepare() async {
    final l = localizations.current;
    if (_prepared == l.localeName) return;
    _prepared = l.localeName;
    await port.prepare(attentionLabels(l));
  }

  void lifecycle(AppLifecycleState state) {
    if (_disposed) return;
    final returned = !_attended;
    _lifecycle = state;
    // The system's settings may have changed meanwhile.
    if (returned && _attended && _started) unawaited(refreshPermission());
    _changed();
  }

  void locationChanged(String location) {
    if (_disposed) return;
    final parts = Uri.tryParse(location)?.pathSegments;
    _shown = parts != null && parts.length == 3 && parts.first == 's'
        ? SessionRef(HostId(parts[1]), HarnessInstanceId(parts[1]), parts[2])
        : null;
    _changed();
  }

  bool get _attended => appAttended(_lifecycle);

  Future<void> refreshPermission() async {
    try {
      _setPermission(await port.permission());
    } on Object {
      _setPermission(AttentionPermission.unavailable);
    }
  }

  /// Asks the system, or the browser from a tap; one question at a time.
  Future<void> requestPermission() =>
      _asking ??= _request().whenComplete(() => _asking = null);

  Future<void> _request() async {
    if (_disposed) return;
    try {
      final permission = await port.request();
      if (_disposed) return;
      preferences.setAttentionAsked();
      _setPermission(permission);
    } on Object {
      // Nobody was asked, so it can be asked again.
    }
  }

  Future<void> openSystemSettings() => _guard(port.openSystemSettings);

  void _setPermission(AttentionPermission permission) {
    if (_disposed || permission == _permission) return;
    _permission = permission;
    notifyListeners();
    _changed();
  }

  void _tapped(AttentionResponse tap) {
    if (_disposed) return;
    if (tap.action != AttentionActionKind.refuse.name) open(tap.route);
    if (tap.action != null) unawaited(_respond(tap));
  }

  /// One that [launched] the app was removed by the start.
  Future<void> _respond(AttentionResponse tap, {bool launched = false}) async {
    final responder = this.responder;
    if (responder == null || _disposed) return;
    final answer = await responder.respond(tap);
    if (_disposed || answer == AttentionAnswer.repeated) return;
    final done =
        answer == AttentionAnswer.sent || answer == AttentionAnswer.settled;
    if (done) {
      _tracker.dismiss(tap.id);
      unawaited(_guard(() => port.withdraw(tap.id)));
    }
    if (answer == AttentionAnswer.sent) return;
    final l = localizations.current;
    if (!done) {
      if (launched) _tracker.adopt(tap.id);
      // Its buttons are spent, so it stays without them, unless the request
      // was settled or read meanwhile.
      unawaited(
        _guard(() async {
          if (_disposed || !launched && !_tracker.isRaised(tap.id)) return;
          await port.show(
            AttentionNotice(
              id: tap.id,
              kind: AttentionKind.approval,
              title: 'CodeWalk',
              body: answer == AttentionAnswer.unconfirmed
                  ? l.attentionAnswerUnconfirmed
                  : l.attentionAnswerOpen,
              route: tap.route,
              sound: false,
            ),
          );
        }),
      );
    }
    // A refusal does not open the app, so nobody is in it to be told.
    if (tap.action == AttentionActionKind.refuse.name) return;
    final typed = tap.input?.trim() ?? '';
    var copied = false;
    if (typed.isNotEmpty && answer != AttentionAnswer.unconfirmed) {
      try {
        await Clipboard.setData(ClipboardData(text: typed));
        copied = true;
      } on Object {
        // The message below then says only that it was not sent.
      }
      if (_disposed) return;
    }
    tell?.call(
      copied
          ? l.attentionAnswerCopied
          : switch (answer) {
              AttentionAnswer.settled => l.attentionAnswerSettled,
              AttentionAnswer.changed => l.attentionAnswerChanged,
              AttentionAnswer.unconfirmed => l.attentionAnswerUnconfirmed,
              _ => l.attentionAnswerFailed,
            },
    );
  }

  static final _random = Random.secure();

  /// What the buttons of [item]'s notification are about, where it can have
  /// any.
  AttentionAskRef? _ask(AttentionItem item) {
    final request = item.request;
    return request == null || responder == null || !port.answers
        ? null
        : AttentionAskRef(
            asker: item.asker,
            request: request.id.value,
            digest: attentionDigest(request),
            nonce: [
              for (var i = 0; i < 4; i++)
                _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
            ].join(),
            unsent: localizations.current.attentionAnswerOpen,
          );
  }

  /// Passes run after the change that asks for them and at most a few times
  /// a second: a view changes with every word of an answer.
  void _changed() {
    if (_disposed || !_started || _pass != null) return;
    final last = _lastPass;
    final wait = last == null
        ? Duration.zero
        : _interval - _now().difference(last);
    _pass = Timer(
      wait.isNegative || wait > _interval ? Duration.zero : wait,
      () {
        _pass = null;
        _lastPass = _now();
        _evaluate();
      },
    );
  }

  void _evaluate() {
    if (_disposed) return;
    final profile = catalog.selectedProfile?.id;
    if (profile != _profile) {
      if (_profile != null) unawaited(_guard(port.withdrawAll));
      _profile = profile;
      _tracker.reset();
      _lineage.reset();
      _listed.clear();
    }
    if (_hidden != preferences.attentionHideContent) {
      _hidden = preferences.attentionHideContent;
      if (_hidden) {
        // What is on screen shows content still.
        _tracker.dismissShown();
        unawaited(_guard(port.withdrawAll));
      }
    }
    _follow();
    if (profile == null) return;
    unawaited(_guard(_prepare));
    _retryAt = null;
    // Learned before any request is placed.
    catalog.attentionActivity?.activity.parents.forEach(_lineage.learn);
    final views = [
      for (final live in _observed)
        if (live.session.host.value == profile) ?_view(live),
    ];
    final now = _now().toUtc();
    final resumed = _attended ? health.resumedAt : null;
    final step = _tracker.advance(
      now,
      views: views,
      list: _list(),
      open: _open,
      aside: {
        for (final live in _observed)
          if (live.canRetry) live,
      },
      quiet: _quiet,
      hold: _hold,
      gone: _gone,
      resumed: resumed != null && now.isBefore(resumed.add(liveResumeGrace))
          ? resumed
          : null,
    );
    for (final id in step.withdraw) {
      unawaited(_guard(() => port.withdraw(id)));
    }
    for (final item in step.raise) {
      unawaited(_show(item));
    }
    if (_attended && views.any((view) => view.root && view.working)) {
      _askOnce();
    }
    _due?.cancel();
    final due = [?step.nextDue, ?_retryAt];
    _due = due.isEmpty
        ? null
        : Timer(
            due.reduce((a, b) => a.isBefore(b) ? a : b).difference(now),
            _changed,
          );
  }

  void _follow() {
    final warm = tabs.warmViews.where((live) => !live.disposed).toSet();
    for (final live in _observed.difference(warm)) {
      live.removeListener(_changed);
    }
    for (final live in warm.difference(_observed)) {
      live.addListener(_changed);
    }
    _observed
      ..clear()
      ..addAll(warm);
  }

  /// The projects watched: the open ones and the one the list reads.
  Set<String> get _open => {?catalog.directory, ...catalog.openDirectories};

  SessionInfo? _info(SessionRef ref) {
    final live = _observed.where((live) => live.session == ref).firstOrNull;
    return live?.state?.info ??
        live?.summary.info ??
        catalog.knownRow(ref)?.info;
  }

  String _title(SessionRef ref) => _lineage.info(ref)?.title ?? '';

  /// Whether [ref] is known to be a sub-agent, which follows its conversation.
  bool isSubagent(SessionRef ref) =>
      _lineage.parent(ref) != null ||
      (catalog.attentionActivity?.activity.parents.containsKey(ref) ?? false);

  /// The conversation of a session that asks, and whether it is sure. One
  /// whose parent cannot be read may be a sub-agent of a muted conversation.
  ({SessionRef root, bool resolved}) _rootOf(SessionRef asker) {
    final (:root, :resolved, :retry) = _lineage.root(asker);
    if (retry == null || !mutes.mutesOn(asker.host)) {
      return (root: root, resolved: resolved);
    }
    if (_retryAt == null || retry.isBefore(_retryAt!)) _retryAt = retry;
    return (root: root, resolved: false);
  }

  AttentionView? _view(SessionLiveController live) {
    final view = live.view;
    final state = view?.state;
    final current =
        live.phase == SessionLivePhase.live &&
        !live.opening &&
        view != null &&
        !view.stale &&
        state != null;
    // One that failed leaves its conversation to the list.
    if (live.canRetry) return null;
    if (current) _lived[live] = true;
    if (_lived[live] != true) return null;
    final session = live.session;
    final info = _info(session);
    final parent = info?.lineage.parent ?? live.summary.info.lineage.parent;
    if (parent != null) _lineage.learn(session, parent);
    final directory = catalog.families.homeOf(
      info?.project?.canonicalDirectory,
    );
    if (!current) {
      return AttentionView(
        identity: live,
        session: session,
        current: false,
        root: parent == null,
      );
    }
    final asks = <AttentionAsk>[];
    final children = {for (final work in state.work) ?work.child}
      ..remove(session);
    final direct = {...children};
    for (final request in state.interactions) {
      final owner = request.owner;
      if (owner is! SessionOwner) continue;
      final asker = owner.session;
      if (asker != session) {
        children.add(asker);
        // One further down (#679) has another parent.
        if (direct.contains(asker)) _lineage.learn(asker, session);
      }
      final (:root, :resolved) = _rootOf(session);
      asks.add(
        AttentionAsk(
          asker: asker,
          session: root,
          kind: attentionKindOf(request.kind.known),
          request: request,
          title: _title(root),
          directory: directory,
          settled: !live.replying(
            request.id,
            owner: asker == session ? null : asker,
          ),
          resolved: resolved,
        ),
      );
    }
    return AttentionView(
      identity: live,
      session: session,
      current: true,
      root: parent == null,
      title: info?.title ?? '',
      directory: directory,
      asks: asks,
      children: children,
      outcomes: _outcomesOf(live, state.timeline),
      working: switch (state.execution?.kind.known) {
        ExecutionKind.running ||
        ExecutionKind.retrying ||
        ExecutionKind.interrupting ||
        ExecutionKind.waitingForApproval ||
        ExecutionKind.waitingForInput => true,
        _ => false,
      },
    );
  }

  /// Read again only when the timeline changed.
  List<AttentionOutcome> _outcomesOf(
    SessionLiveController live,
    List<TimelineItem> timeline,
  ) {
    if (_outcomes[live] case (
      final read,
      final outcomes,
    ) when identical(read, timeline)) {
      return outcomes;
    }
    final outcomes = [
      for (final item in timeline)
        if (item is TurnOutcome)
          (
            id: item.id.value,
            kind: switch (item.kind.known) {
              OutcomeKind.interrupted => null,
              OutcomeKind.failed => AttentionKind.failed,
              _ => AttentionKind.finished,
            },
            known: item.kind.known != null,
          ),
    ];
    _outcomes[live] = (timeline, outcomes);
    return outcomes;
  }

  AttentionList? _list() {
    final read = catalog.attentionActivity;
    if (read == null) return null;
    final (:activity, :settled) = read;
    final open = _open;
    final rowsRead = {
      for (final directory in open)
        if (catalog.contextRead(directory)) directory,
    };
    List<AttentionAsk>? asks;
    if (activity.asks case final pending?) {
      asks = [];
      pending.forEach((asker, list) {
        final (:root, :resolved) = _rootOf(asker);
        final project = (_lineage.info(asker) ?? _lineage.info(root))
            ?.project
            ?.canonicalDirectory;
        for (final ask in list) {
          final directory = catalog.families.homeOf(ask.directory ?? project);
          // The server may tell of a project that is not open here.
          if (directory != null && !open.contains(directory)) continue;
          asks!.add(
            AttentionAsk(
              asker: asker,
              session: root,
              kind: attentionKindOf(ask.kind),
              request: ask.request,
              title: _title(root),
              directory: directory,
              scope: ask.directory,
              resolved: resolved,
            ),
          );
        }
      });
    }
    final rows = [
      for (final directory in rowsRead)
        for (final row
            in catalog.contextRows(directory) ?? const <SessionSummary>[])
          if (isPrimarySummary(row) && row.archivedAt == null)
            AttentionRow(
              session: row.info.ref,
              directory: directory,
              title: row.info.title,
              idleAt: activity.ends[row.info.ref]?.at ?? row.view?.idleAt,
              unread: switch (catalog.viewState(row)) {
                _ when activity.ends.containsKey(row.info.ref) => true,
                SessionViewState.unread => true,
                SessionViewState.read => false,
                SessionViewState.unknown => null,
              },
              outcome: activity.ends[row.info.ref]?.outcome ?? row.outcome,
              running: activity.running?.contains(row.info.ref),
            ),
    ];
    _listed.addAll([for (final row in rows) row.session]);
    return AttentionList(
      settled: settled,
      rowsRead: rowsRead,
      rows: rows,
      // A worktree's own list settles what waits there (#699).
      asksRead: {
        for (final directory in activity.directories)
          if (open.contains(catalog.families.homeOf(directory))) directory,
      },
      asks: asks,
    );
  }

  /// Whether [item] is handled without a notification: turned off, muted,
  /// deleted, not allowed, or in front of the user.
  bool _quiet(AttentionItem item) {
    if (preferences.attentionMode(item.kind) == AttentionMode.off ||
        _deleted.contains(item.session) ||
        mutes.isMuted(item.session)) {
      return true;
    }
    if (permission != null &&
        permission != AttentionPermission.granted &&
        permission != AttentionPermission.askable) {
      return true;
    }
    final shown = _shown;
    return _attended && shown != null && _answers(shown, item);
  }

  /// Whether the page of [session] answers [item]: that of the one that asks,
  /// of its parent, or of a conversation further above whose open view shows
  /// the request (#679).
  bool _answers(SessionRef session, AttentionItem item) =>
      session == item.asker ||
      session == _lineage.parent(item.asker) ||
      _observed.any(
        (live) =>
            live.session == session &&
            !live.canRetry &&
            (live.state?.interactions ?? const <InteractionRequest>[]).any(
              (request) => switch (request.owner) {
                SessionOwner(session: final asker) => asker == item.asker,
                _ => false,
              },
            ),
      );

  /// Whether [item] waits: for the permission and the mutes to be known, for
  /// somebody who can answer the question about the permission, and a finished
  /// turn for the sub-agents its conversation still runs.
  bool _hold(AttentionItem item) {
    if (_permission == null || !mutes.loaded) return true;
    if (permission == AttentionPermission.askable && !_attended) return true;
    if (item.kind != AttentionKind.finished) return false;
    final live = _observed
        .where((live) => live.session == item.session && !live.canRetry)
        .firstOrNull;
    final state = live?.state;
    if (state != null &&
        subagentWork(
          state,
        ).any((work) => subagentIsActive(subagentStatus(work, state)))) {
      return true;
    }
    final running = catalog.attentionActivity?.activity.running;
    if (running == null) return false;
    var held = false;
    for (final ref in running) {
      if (ref == item.session) continue;
      final (:root, :resolved, retry: _) = _lineage.root(ref);
      if (!resolved || root == item.session) held = true;
    }
    return held;
  }

  bool _gone(AttentionItem item) {
    if (tabs.deleted(item.session)) return true;
    final directory = item.directory;
    // Rows are pages: only a whole list tells that one left it.
    return directory != null &&
        catalog.attentionActivity != null &&
        catalog.contextRead(directory) &&
        catalog.contextComplete(directory) &&
        _listed.contains(item.session) &&
        catalog.findSession(item.session) == null;
  }

  bool isMuted(SessionRef session) => mutes.isMuted(session);

  /// Whether the conversation that [item] is about is in front (#688).
  bool shows(AttentionItem item) {
    final shown = _shown;
    return _attended &&
        shown != null &&
        (shown == item.session || _answers(shown, item));
  }

  /// Whether a push of [at] tells what [item] told here already. A request has
  /// an id of its own; the end of a turn has its conversation's, so one that
  /// came after it was shown is another.
  bool told(AttentionItem item, DateTime at) {
    if (!_tracker.isRaised(item.id)) return false;
    final shown = _shownAt[item.id];
    return _asks(item) || shown != null && !at.isAfter(shown.add(_clockSkew));
  }

  static const _clockSkew = Duration(seconds: 5);

  /// A push showed the notification [id].
  void pushShown(String id) => _pushedAt[id] = _now();

  static const _sameEnd = Duration(minutes: 1);
  final _shownAt = <String, DateTime>{};
  final _pushedAt = <String, DateTime>{};

  static bool _asks(AttentionItem item) =>
      item.kind == AttentionKind.approval ||
      item.kind == AttentionKind.question;

  bool _recent(DateTime? at) =>
      at != null && _now().difference(at).abs() < _sameEnd;

  /// Whether a push alerted the user of [item] already.
  Future<bool> _pushed(AttentionItem item) async {
    // Once: the end of the next turn has the same id.
    if (_recent(_pushedAt.remove(item.id))) return true;
    try {
      return _asks(item) &&
          (await pushed?.call() ?? const {}).contains(item.id);
    } on Object {
      return false;
    }
  }

  /// Silences every notification of [session] and its sub-agents, or lets it
  /// notify again without repeating anything; false when it was not saved.
  Future<bool> setMuted(SessionRef session, {required bool muted}) =>
      mutes.set(session, muted: muted);

  /// The server accepted the deletion of [session]: what it told leaves now,
  /// not only once a list is read without it.
  Future<void> forget(SessionRef session) async {
    _deleted.add(session);
    _changed();
    await mutes.forget(session);
  }

  void _mutesChanged() {
    if (_disposed) return;
    notifyListeners();
    _forgetRemoved();
    _changed();
  }

  /// A server that was removed takes its choices along; a changed address
  /// keeps them.
  void _forgetRemoved() {
    final hosts = catalog.hosts;
    if (_disposed || !hosts.complete) return;
    unawaited(
      mutes.retain({for (final profile in hosts.profiles) HostId(profile.id)}),
    );
  }

  final _deleted = <SessionRef>{};

  /// The conversations seen in a list.
  final _listed = <SessionRef>{};

  void _askOnce() {
    if (_asking != null ||
        _permission != AttentionPermission.askable ||
        preferences.attentionAsked ||
        AttentionKind.values.every(
          (kind) => preferences.attentionMode(kind) == AttentionMode.off,
        )) {
      return;
    }
    unawaited(requestPermission());
  }

  Future<void> _show(AttentionItem item) async {
    if (permission == AttentionPermission.askable) {
      // The first one comes with the question.
      await requestPermission();
    }
    await _guard(() async {
      // Read first: the item may be settled meanwhile.
      final pushed = await _pushed(item);
      if (permission != AttentionPermission.granted ||
          !_tracker.isRaised(item.id)) {
        return;
      }
      final notice = attentionNotice(
        localizations.current,
        item,
        target: _target(item),
        detail: preferences.attentionHideContent ? null : _detail(item),
        hidden: preferences.attentionHideContent,
        ask: _ask(item),
        sound: preferences.attentionMode(item.kind) == AttentionMode.sound,
        alerted: pushed,
      );
      try {
        // Before it is up, for a push that comes at the same time.
        _shownAt[item.id] = _now();
        await port.show(notice);
      } on Object {
        _shownAt.remove(item.id);
        // The service may be gone: Settings says so, a return asks again.
        unawaited(refreshPermission());
      }
    });
  }

  /// The conversation, where its own requests and its direct sub-agents' are
  /// answered, and a deeper one's that it is known to show; otherwise the page
  /// of the one that asks, which always does.
  SessionRef _target(AttentionItem item) =>
      _answers(item.session, item) ? item.session : item.asker;

  /// What the open view of [item] shows of it; a conversation that is not
  /// open tells only its title.
  String? _detail(AttentionItem item) {
    for (final live in _observed) {
      if (live.canRetry || !_answers(live.session, item)) continue;
      if (attentionDetail(item, live.state) case final detail?) return detail;
    }
    return null;
  }

  /// Runs [action] after the ones before it; a system that refuses one
  /// loses only that one.
  Future<void> _guard(Future<void> Function() action) =>
      _queue = _queue.then((_) async {
        if (_disposed) return;
        try {
          await action();
        } on Object {
          // Nothing of it is logged: an error may carry the text.
        }
      });

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pass?.cancel();
    _due?.cancel();
    unawaited(_taps.cancel());
    _lineage.reset();
    health.removeListener(_changed);
    catalog.removeListener(_changed);
    tabs.removeListener(_changed);
    preferences.removeListener(_changed);
    catalog.hosts.removeListener(_forgetRemoved);
    mutes
      ..removeListener(_mutesChanged)
      ..dispose();
    for (final live in _observed) {
      live.removeListener(_changed);
    }
    _observed.clear();
    port.dispose();
    super.dispose();
  }
}
