import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'app_server_client.dart';
import 'codex_events.dart';
import 'codex_interactions.dart';
import 'codex_items.dart';
import 'codex_json.dart';
import 'codex_link.dart';
import 'codex_media.dart';
import 'codex_threads.dart';

/// Something a session list shows changed.
enum CodexListChange {
  /// A thread came, went, ended a turn or was renamed.
  threads,

  /// A thread started or stopped working, or waits for the user.
  activity,
}

enum CodexWatchPhase {
  /// The server is not connected.
  offline,
  reading,
  live,

  /// The server has no such thread any more.
  missing,

  /// It answered the read with a refusal or with nothing.
  failed,
}

/// Follows the threads of one server: reads each watched one and keeps it
/// current from what the app-server says.
final class CodexSessions {
  CodexSessions({
    required this.link,
    required this.harness,
    int maxSessions = 64,
    this.pageTurns = 20,
    DateTime Function()? now,
  }) : store = SessionStore(maxSessions: maxSessions),
       _now = now ?? DateTime.now {
    _subscriptions
      ..add(link.messages.listen(_receive))
      ..add(link.changes.listen((_) => _linkChanged()));
  }

  final CodexLink link;
  final HarnessRef harness;
  final SessionStore store;

  /// Turns in one page of history.
  final int pageTurns;
  final DateTime Function() _now;

  final _subscriptions = <StreamSubscription<Object?>>[];
  final _watches = <SessionRef, _Watch>{};
  final _changed = StreamController<SessionRef>.broadcast(sync: true);
  final _lists = StreamController<CodexListChange>.broadcast(sync: true);
  final _dirty = <SessionRef>{};
  final _activity = <String, ExecutionKind>{};

  /// The last known settings of each thread, its mode among them, by what came
  /// last: a read, what the server told, or a change it accepted from here. A
  /// thread nobody wrote in can be read, but not what it is set to, so for it
  /// this outlives the connection.
  final _settings = <String, Json>{};

  /// The last turn seen to start in each thread, and whether it did at full
  /// access: a change of the settings reaches only the next one.
  final _started = <String, (String, bool?)>{};

  /// The last usage told of each thread. Codex tells it again only with the
  /// whole history, so a thread opened again shows this one, while the turn
  /// it speaks of is still the last.
  final _usage = <String, CodexMessage>{};

  /// The files of the messages seen here.
  final media = CodexMedia();
  SessionRef? _first;
  int _seq = 0;
  int _reads = 0;
  bool _closed = false;

  /// A watched session whose state or phase changed, at most once for all that
  /// arrived together.
  Stream<SessionRef> get changed => _changed.stream;
  Stream<CodexListChange> get listChanges => _lists.stream;

  String get version => link.assessment?.version ?? '0.0.0';

  CodexWatchPhase phase(SessionRef ref) =>
      _watches[ref]?.phase ?? CodexWatchPhase.offline;
  DateTime? syncedAt(SessionRef ref) => _watches[ref]?.syncedAt;

  Json? accessSettings(SessionRef ref) => _watches[ref]?.accessSettings;

  /// What an accepted [change] of the access left, until the server tells it.
  void noteAccess(SessionRef ref, Json change) {
    final watch = _watches[ref];
    if (watch == null) return;
    final profile = change['permissions'];
    watch.accessSettings = {
      ...{...?watch.accessSettings}..remove('sandbox'),
      'approvalPolicy': change['approvalPolicy'],
      'sandboxPolicy': change['sandboxPolicy'],
      'activePermissionProfile': profile == null ? null : {'id': profile},
    };
    _settings[ref.nativeId] = {
      ...{...?_settings[ref.nativeId]}..remove('sandbox'),
      ...?watch.accessSettings,
    };
  }

  /// The mode [ref] is in, as far as anything told it.
  String? mode(SessionRef ref) =>
      codexSelection(_settings[ref.nativeId] ?? const {}).modeId;

  /// What an accepted change of the model, effort or mode left. It counts from
  /// here on: the notification may come later, or never.
  void noteSettings(SessionRef ref, Json change) {
    final known = _settings[ref.nativeId] = {
      ...?_settings[ref.nativeId],
      ...change,
    };
    final watch = _watches[ref];
    if (watch == null) return;
    watch.events.model = jsonText(known['model']) ?? watch.events.model;
    apply(
      ref,
      (meta) => SelectionChanged(meta: meta, selection: codexSelection(known)),
    );
  }

  /// A change of the access has no known outcome.
  void forgetAccess(SessionRef ref) {
    if (_settings[ref.nativeId] case final known?) {
      _settings[ref.nativeId] = _withoutAccess(known);
    }
  }

  static Json _withoutAccess(Json settings) =>
      {...settings}..removeWhere((key, _) => _accessKeys.contains(key));

  static const _accessKeys = {
    'approvalPolicy',
    'sandboxPolicy',
    'sandbox',
    'activePermissionProfile',
  };

  /// An unwritten thread may be readable only through thread/read, which
  /// doesn't return the settings that came with thread/start.
  void rememberStartedSettings(SessionRef ref, Json answer) {
    _settings.putIfAbsent(
      ref.nativeId,
      () => {
        'model': answer['model'],
        'modelProvider': answer['modelProvider'],
        'reasoningEffort': answer['reasoningEffort'],
        'approvalPolicy': answer['approvalPolicy'],
        'sandbox': answer['sandbox'] ?? answer['sandboxPolicy'],
        'activePermissionProfile': answer['activePermissionProfile'],
        // Not in the answer: Codex starts every new thread in its Default.
        'collaborationMode':
            answer['collaborationMode'] ?? const {'mode': 'default'},
      },
    );
  }

  /// The turn that runs now, as far as a current read knows.
  String? runningTurn(SessionRef ref) => phase(ref) == CodexWatchPhase.live
      ? _watches[ref]?.events.runningTurn
      : null;

  /// Whether [turn] began at full access; null when nobody here saw it start.
  bool? startedFull(SessionRef ref, String turn) =>
      switch (_started[ref.nativeId]) {
        (final id, final full) when id == turn => full,
        _ => null,
      };

  void _noteStart(SessionRef ref, _Watch watch, Json params) {
    final turn = jsonText(jsonObject(params['turn'])?['id']);
    if (turn == null || _started[ref.nativeId]?.$1 == turn) return;
    _started[ref.nativeId] = (turn, codexFullAccess(watch.accessSettings));
  }

  bool compacting(SessionRef ref) =>
      phase(ref) == CodexWatchPhase.live &&
      (_watches[ref]?.events.compacting ?? false);

  /// What the server said of each thread since it connected.
  Map<String, ExecutionKind> get activity => Map.unmodifiable(_activity);

  /// Starts following [ref]; each call needs one [unwatch].
  void watch(SessionRef ref) {
    final known = _watches[ref];
    if (known != null) {
      known.holds++;
      return;
    }
    store.open(ref);
    final watch = _watches[ref] = _Watch(
      CodexEvents(session: ref, version: version, media: media),
      pageTurns,
    );
    if (link.client != null) unawaited(_hydrate(ref, watch));
  }

  void unwatch(SessionRef ref) {
    final watch = _watches[ref];
    if (watch == null || --watch.holds > 0) return;
    _watches.remove(ref);
    store.close(ref);
    final client = link.client;
    if (client == null) return;
    // Without a subscriber the daemon may let an idle thread go.
    unawaited(
      client
          .call('thread/unsubscribe', {'threadId': ref.nativeId})
          .then((_) {}, onError: (Object _) {}),
    );
  }

  /// The session to read first whenever several have to be.
  void prioritize(SessionRef? ref) => _first = ref;

  /// Reads [ref] again, whole.
  /// [replace] when turns may be gone: nothing read before is kept then.
  Future<void> refresh(SessionRef ref, {bool replace = false}) async {
    final watch = _watches[ref];
    if (watch == null) return;
    // Owed also when there is no connection to read on now.
    if (replace) watch.replace = true;
    if (link.client != null) await _hydrate(ref, watch);
  }

  /// The open request [id] of [ref], while this connection can answer it.
  CodexInteraction? interaction(SessionRef ref, InteractionId id) =>
      _watches[ref]?.requests[id]?.interaction;

  /// Sends [response], or a dismissal when it is null. False when the request
  /// is gone or cannot be answered that way; the server tells every client
  /// once it took an answer.
  bool answer(SessionRef ref, InteractionId id, InteractionResponse? response) {
    final open = _watches[ref]?.requests[id];
    final client = link.client;
    if (open == null || client == null || open.generation != link.generation) {
      return false;
    }
    final result = open.interaction.answer(response);
    if (result == null) return false;
    try {
      client.reply(open.source, result);
      return true;
    } on Object {
      return false;
    }
  }

  /// Applies what an action's own answer already tells, such as a goal that
  /// was set, at this point of the stream.
  void apply(SessionRef ref, SessionEvent Function(EventMeta meta) event) {
    final watch = _watches[ref];
    if (watch == null || _closed) return;
    _reduce(ref, event(_meta(ref, 'answer')));
    _mark(ref);
  }

  bool canLoadOlder(SessionRef ref) {
    final watch = _watches[ref];
    final state = store.peek(ref);
    return watch != null &&
        state != null &&
        watch.phase == CodexWatchPhase.live &&
        !watch.loadingOlder &&
        state.nextHistoryCursor != null &&
        state.timeline.length < state.limits.maxItems;
  }

  bool isLoadingOlder(SessionRef ref) => _watches[ref]?.loadingOlder ?? false;

  /// Puts the page before the oldest row in front of it. Throws the
  /// [CodexCallException] of a read that failed, which changes nothing.
  Future<void> loadOlder(SessionRef ref) async {
    if (!canLoadOlder(ref)) return;
    final watch = _watches[ref]!;
    final client = link.client;
    final cursor = store.peek(ref)?.nextHistoryCursor?.value;
    if (client == null || cursor == null) return;
    final read = watch.read;
    watch.loadingOlder = true;
    _mark(ref);
    try {
      final start = StreamPosition(
        id: 'codex',
        epoch: '${link.generation}',
        seq: BigInt.from(_seq),
      );
      final startedAt = _now();
      final page = await client.call('thread/turns/list', {
        'threadId': ref.nativeId,
        'cursor': cursor,
        'limit': watch.page,
        'sortDirection': 'desc',
        'itemsView': 'full',
      });
      if (_closed || watch.read != read || !identical(_watches[ref], watch)) {
        return;
      }
      final next = jsonText(page['nextCursor']);
      store.applySnapshot(
        ref,
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: '$read',
          timeline: SnapshotCollection(
            values: _turns(watch, page['data']),
            boundary: _boundary(ref, read, start, startedAt),
            complete: false,
          ),
          nextHistoryCursor: next == null ? null : HistoryCursor(next),
          hasMoreHistory: next != null,
        ),
      );
    } finally {
      watch.loadingOlder = false;
      _mark(ref);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _watches.clear();
    store.clear();
    await _changed.close();
    await _lists.close();
  }

  // --- the connection ------------------------------------------------------

  void _linkChanged() {
    if (_closed) return;
    if (link.phase == CodexLinkPhase.live) {
      _activity.clear();
      // Not the access: a change of it may have been cut off.
      _settings.updateAll((_, known) => _withoutAccess(known));
      final order = [
        ?_first,
        ..._watches.keys.where((ref) => ref != _first),
      ].where(_watches.containsKey);
      for (final ref in order) {
        unawaited(_hydrate(ref, _watches[ref]!));
      }
      _lists.add(CodexListChange.threads);
      return;
    }
    for (final MapEntry(key: ref, value: watch) in _watches.entries) {
      // A page full of images may be more than one message can carry, which
      // ends the connection: the next one asks for less.
      if (link.droppedTooLarge &&
          (watch.phase == CodexWatchPhase.reading || watch.loadingOlder)) {
        watch.page = (watch.page ~/ 4).clamp(1, pageTurns);
      }
      if (watch.phase != CodexWatchPhase.offline) {
        watch.phase = CodexWatchPhase.offline;
        watch.read = 0;
        watch.accessSettings = null;
        store.disconnected(ref);
      }
      _mark(ref);
    }
  }

  // --- reading a thread ----------------------------------------------------

  Future<void> _hydrate(
    SessionRef ref,
    _Watch watch, {
    bool replace = false,
  }) async {
    final client = link.client;
    if (client == null || _closed) return;
    final read = watch.read = ++_reads;
    // A read that takes the place of another owes what that one owed.
    if (replace) watch.replace = true;
    bool current() =>
        !_closed &&
        watch.read == read &&
        identical(link.client, client) &&
        identical(_watches[ref], watch);
    watch
      ..phase = CodexWatchPhase.reading
      ..buffer = [];
    final start = _next();
    final startedAt = _now();
    store.startHydration(ref, generation: '$read', readStart: start);
    _mark(ref);
    CodexAnswer answer;
    try {
      // The page comes inside the subscription's own answer: nothing falls
      // between the two.
      answer = await client.ask('thread/resume', {
        'threadId': ref.nativeId,
        'excludeTurns': true,
        'initialTurnsPage': {
          'limit': watch.page,
          'sortDirection': 'desc',
          'itemsView': 'full',
        },
      });
    } on CodexCallException catch (error) {
      if (!current()) return;
      // A thread nobody wrote in has nothing to resume. The connection that
      // created it follows it already.
      final fresh = error.failure == CodexCallFailure.refused
          ? await _readFresh(client, ref)
          : null;
      if (!current()) return;
      if (fresh != null) {
        _adopt(ref, watch, read, start, startedAt, fresh);
        return;
      }
      watch
        ..buffer = null
        ..phase = switch (error.failure) {
          CodexCallFailure.refused => CodexWatchPhase.missing,
          _ => CodexWatchPhase.failed,
        };
      _mark(ref);
      return;
    }
    if (!current()) return;
    _adopt(ref, watch, read, start, startedAt, answer);
  }

  /// Whether a turn shown here is missing where the newest page would have it:
  /// the thread went back while nobody listened. Ids follow time.
  bool _lostTurns(SessionRef ref, List<Json> page) {
    final ids = {for (final turn in page) ?jsonText(turn['id'])};
    if (ids.isEmpty) return false;
    final oldest = ids.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    return (store.peek(ref)?.timeline ?? const <TimelineItem>[]).any(
      (item) => switch (codexTurnOf(item)) {
        null || 'unknown' => false,
        final turn => turn.compareTo(oldest) > 0 && !ids.contains(turn),
      },
    );
  }

  Future<CodexAnswer?> _readFresh(
    CodexAppServerClient client,
    SessionRef ref,
  ) async {
    try {
      final answer = await client.ask('thread/read', {
        'threadId': ref.nativeId,
      });
      final thread = jsonObject(answer.result['thread']);
      if (thread == null || jsonText(thread['preview']) != null) return null;
      return (
        order: answer.order,
        result: <String, Object?>{
          'thread': thread,
          'model': thread['model'],
          'modelProvider': thread['modelProvider'],
          'reasoningEffort': thread['reasoningEffort'],
          ...?_settings[ref.nativeId],
        },
      );
    } on CodexCallException {
      return null;
    }
  }

  void _adopt(
    SessionRef ref,
    _Watch watch,
    int read,
    StreamPosition start,
    DateTime startedAt,
    CodexAnswer answer,
  ) {
    final result = answer.result;
    final thread = jsonObject(result['thread']) ?? const {};
    final page = jsonObject(result['initialTurnsPage']);
    final turns = jsonObjects(page?['data']).toList();
    final next = jsonText(page?['nextCursor']);
    _settings[ref.nativeId] = {
      for (final MapEntry(:key, :value) in result.entries)
        if (key != 'thread' && key != 'initialTurnsPage') key: value,
    };
    watch.events = CodexEvents(session: ref, version: version, media: media)
      ..model = jsonText(result['model'])
      ..adopt(
        turns.where((turn) => turn['status'] == 'inProgress').firstOrNull,
      );
    if (_lostTurns(ref, turns)) watch.replace = true;
    final boundary = _boundary(ref, read, start, startedAt);
    store.applySnapshot(
      ref,
      SessionSnapshot(
        ref: ref,
        hydrationGeneration: '$read',
        info: SnapshotValue(
          value: codexInfo(harness, thread, version: version, readAt: _now()),
          boundary: boundary,
        ),
        execution: switch (codexExecution(jsonObject(thread['status']))) {
          final state? => SnapshotValue(value: state, boundary: boundary),
          _ => null,
        },
        selection: SnapshotValue(
          value: codexSelection(result),
          boundary: boundary,
        ),
        timeline: SnapshotCollection(
          values: _turns(watch, turns),
          boundary: boundary,
          // What was paged in before stays in front, unless the thread itself
          // lost a part.
          complete: watch.replace || next == null,
        ),
        // The server asks again, on this connection, what still waits.
        interactions: SnapshotCollection(
          values: const <InteractionRequest>[],
          boundary: boundary,
        ),
        nextHistoryCursor: next == null ? null : HistoryCursor(next),
        hasMoreHistory: next != null,
      ),
    );
    watch
      ..replace = false
      ..requests.clear()
      ..accessSettings = {
        'approvalPolicy': result['approvalPolicy'],
        'sandboxPolicy': result['sandboxPolicy'] ?? result['sandbox'],
        'activePermissionProfile': result['activePermissionProfile'],
      }
      ..accepts = jsonObject(result['thread'])?['canAcceptDirectInput'] != false
      ..phase = CodexWatchPhase.live
      ..syncedAt = _now();
    if (_usage[ref.nativeId] case final usage?
        when usage.params['turnId'] == turns.firstOrNull?['id']) {
      _apply(ref, watch, usage);
    }
    final buffered = watch.buffer ?? const <CodexMessage>[];
    watch.buffer = null;
    for (final message in buffered) {
      // What came before the answer is already in it, but a request is asked
      // of each client apart.
      if (message.order > answer.order || message is CodexServerRequest) {
        _apply(ref, watch, message);
      }
    }
    _mark(ref);
    if (link.client case final client?) {
      unawaited(_readGoal(ref, client));
      unawaited(_readQueue(ref, client));
      unawaited(_readShells(ref, client));
    }
  }

  /// Whether the thread takes messages of the user; some sub-agents do not.
  bool acceptsInput(SessionRef ref) => _watches[ref]?.accepts ?? true;

  Future<void> refreshGoal(SessionRef ref) async {
    final client = link.client;
    if (client != null && _watches.containsKey(ref)) {
      await _readGoal(ref, client);
    }
  }

  Future<void> _readGoal(SessionRef ref, CodexAppServerClient client) async {
    final at = _seq;
    GoalObservation? found;
    try {
      final answer = await client.call('thread/goal/get', {
        'threadId': ref.nativeId,
      });
      found = GoalObservation(codexGoal(answer['goal']));
    } on CodexCallException catch (error) {
      if (error.failure != CodexCallFailure.unsupported) return;
    }
    // A notification meanwhile is newer than this answer.
    if (!_holds(ref, client) || (_watches[ref]!.goalSeq > at)) return;
    _reduce(ref, GoalChanged(meta: _meta(ref, 'goal'), observation: found));
    _mark(ref);
  }

  Future<void> _readQueue(SessionRef ref, CodexAppServerClient client) async {
    final watch = _watches[ref];
    if (watch == null) return;
    final read = ++watch.queueReads;
    try {
      final answer = await client.call('thread/queue/list', {
        'threadId': ref.nativeId,
      });
      if (!_holds(ref, client) || watch.queueReads != read) return;
      _reduce(
        ref,
        PendingInputChanged(
          meta: _meta(ref, 'queue'),
          items: codexQueue(answer['data']),
        ),
      );
      _mark(ref);
    } on CodexCallException {
      // Without a queue nothing waits in it.
    }
  }

  Future<void> refreshShells(SessionRef ref) async {
    if (link.client case final client?) await _readShells(ref, client);
  }

  /// The commands the thread left running. Codex lists them and tells the end
  /// of each, but not that one was left.
  Future<void> _readShells(SessionRef ref, CodexAppServerClient client) async {
    final watch = _watches[ref];
    if (watch == null) return;
    final read = ++watch.shellReads;
    try {
      final answer = await client.call('thread/backgroundTerminals/list', {
        'threadId': ref.nativeId,
      });
      final state = store.peek(ref);
      if (!_holds(ref, client) || watch.shellReads != read || state == null) {
        return;
      }
      final calls = {for (final item in state.timeline) item.id: item};
      _reduce(
        ref,
        ShellChanged(
          // The canonical name of a whole list, as opposed to one change.
          meta: _meta(ref, 'shell.list'),
          items: [
            for (final shell in jsonObjects(answer['data']))
              if (jsonText(shell['processId']) case final id?)
                ShellWork(
                  id: id,
                  owner: SessionOwner(ref),
                  command: safeText(jsonText(shell['command']) ?? '', 4096),
                  status: const OpenValue.known(ShellStatus.running),
                  startedAt: calls[codexItemId(jsonText(shell['itemId']) ?? id)]
                      ?.meta
                      .message
                      ?.created,
                ),
          ],
        ),
      );
      _mark(ref);
    } on CodexCallException {
      // A thread nobody wrote in, or a Codex without them, has none to show.
    }
  }

  bool _holds(SessionRef ref, CodexAppServerClient client) =>
      !_closed && identical(link.client, client) && _watches.containsKey(ref);

  /// Rows of a page that lists its newest turn first.
  List<TimelineItem> _turns(_Watch watch, Object? data) => [
    for (final turn in jsonObjects(data).toList().reversed)
      ...watch.events.items.turnItems(turn, model: watch.events.model),
  ];

  // --- what the server says by itself --------------------------------------

  void _receive(CodexMessage message) {
    if (_closed) return;
    final thread =
        jsonText(message.params['threadId']) ??
        jsonText(jsonObject(message.params['thread'])?['id']);
    switch (message.method) {
      case 'thread/status/changed' when thread != null:
        final kind = codexExecution(
          jsonObject(message.params['status']),
        )?.kind.known;
        if (kind != null) _activity[thread] = kind;
        _lists.add(CodexListChange.activity);
      case 'thread/settings/updated' when thread != null:
        if (jsonObject(message.params['threadSettings']) case final settings?) {
          _settings[thread] = settings;
        }
      case 'thread/tokenUsage/updated' when thread != null:
        _usage[thread] = message;
      case 'thread/started' ||
          'thread/name/updated' ||
          'thread/archived' ||
          'thread/unarchived' ||
          'thread/deleted' ||
          'turn/completed' ||
          'thread/readState/changed':
        _lists.add(CodexListChange.threads);
      // The first message puts a new thread on the list.
      case 'item/completed':
        if (jsonObject(message.params['item']) case {'type': 'userMessage'}) {
          _lists.add(CodexListChange.threads);
        }
    }
    if (thread == null) return;
    final ref = SessionRef(harness.host, harness.harness, thread);
    final watch = _watches[ref];
    if (watch == null) return;
    final buffer = watch.buffer;
    if (buffer != null) {
      switch (message.method) {
        case 'thread/reverted':
          watch.replace = true;
        // The answer on its way may already count these two.
        case 'thread/settings/updated':
          watch.accessSettings =
              jsonObject(message.params['threadSettings']) ??
              watch.accessSettings;
        case 'turn/started' when watch.accessSettings != null:
          _noteStart(ref, watch, message.params);
      }
      buffer.add(message);
      return;
    }
    if (watch.phase != CodexWatchPhase.live) return;
    _apply(ref, watch, message);
    _mark(ref);
  }

  void _apply(SessionRef ref, _Watch watch, CodexMessage message) {
    final params = message.params;
    if (message is CodexServerRequest) {
      final id = InteractionId('${link.generation}|${message.id}');
      final known = codexInteraction(
        message.method,
        params,
        id: id,
        session: ref,
        item: watch.edits[params['itemId']],
        directory: store.peek(ref)?.info?.project?.canonicalDirectory,
      );
      // Another client may know it: no answer at all is the right one.
      if (known == null || watch.requests.containsKey(id)) return;
      watch.requests[id] = (
        interaction: known,
        source: message,
        generation: link.generation,
      );
      _reduce(
        ref,
        InteractionOpened(
          meta: _meta(ref, message.method),
          request: known.request,
        ),
      );
      return;
    }
    switch (message.method) {
      case 'thread/settings/updated':
        if (jsonObject(params['threadSettings']) case final settings?) {
          // Again, for one that came while the thread was read.
          _settings[ref.nativeId] = settings;
          watch.accessSettings = settings;
        }
      case 'turn/started':
        _noteStart(ref, watch, params);
      case 'serverRequest/resolved':
        final id = InteractionId('${link.generation}|${params['requestId']}');
        if (watch.requests.remove(id) == null) return;
        _reduce(
          ref,
          InteractionResolved(
            meta: _meta(ref, message.method),
            resolution: InteractionResolution(
              id: id,
              owner: SessionOwner(ref),
              kind: OpenValue.unknown('answered'),
            ),
          ),
        );
        return;
      case 'thread/reverted':
        unawaited(_hydrate(ref, watch, replace: true));
        return;
      case 'thread/queue/changed':
        if (link.client case final client?) unawaited(_readQueue(ref, client));
        return;
      case 'thread/deleted':
        watch.phase = CodexWatchPhase.missing;
        return;
      case 'item/started' || 'item/completed':
        final item = jsonObject(params['item']);
        final id = item == null ? null : jsonText(item['id']);
        // An approval names the edit it is about, not its files.
        if (item != null && id != null && item['type'] == 'fileChange') {
          message.method == 'item/started'
              ? watch.edits[id] = item
              : watch.edits.remove(id);
        }
    }
    final ended =
        message.method == 'turn/completed' ||
        (message.method == 'item/completed' &&
            jsonObject(params['item'])?['processId'] != null);
    if (ended) unawaited(refreshShells(ref));
    if (message.method.startsWith('thread/goal/')) watch.goalSeq = _seq + 1;
    final state = store.peek(ref);
    if (state == null) return;
    for (final event in watch.events.project(
      message.method,
      params,
      state,
      next: _next,
      receivedAt: _now(),
      emittedAt: message is CodexNotification ? message.emittedAt : null,
    )) {
      _reduce(ref, event);
    }
  }

  void _reduce(SessionRef ref, SessionEvent event) {
    if (store.peek(ref) != null) store.apply(ref, event);
  }

  StreamPosition _next() => StreamPosition(
    id: 'codex',
    epoch: '${link.generation}',
    seq: BigInt.from(++_seq),
  );

  EventMeta _meta(SessionRef ref, String type) => EventMeta(
    owner: SessionOwner(ref),
    position: _next(),
    receivedAt: _now(),
    source: SourceProvenance(
      harness: harness,
      version: version,
      nativeType: type,
    ),
  );

  SnapshotBoundary _boundary(
    SessionRef ref,
    int read,
    StreamPosition start,
    DateTime startedAt,
  ) => SnapshotBoundary(
    owner: SessionOwner(ref),
    hydrationGeneration: '$read',
    readStart: start,
    readStartedAt: startedAt,
    source: SourceProvenance(
      harness: harness,
      version: version,
      nativeType: 'thread/resume',
    ),
    authority: const OpenValue.known(SnapshotAuthority.authoritative),
  );

  void _mark(SessionRef ref) {
    if (_closed) return;
    if (_dirty.isEmpty) Timer.run(_flush);
    _dirty.add(ref);
  }

  void _flush() {
    final refs = _dirty.toList();
    _dirty.clear();
    if (_closed) return;
    for (final ref in refs) {
      if (_watches.containsKey(ref)) _changed.add(ref);
    }
  }
}

final class _Watch {
  _Watch(this.events, this.page);

  /// Turns asked for at once.
  int page;

  /// The next answer is all there is: turns were cut.
  bool replace = false;
  CodexEvents events;
  CodexWatchPhase phase = CodexWatchPhase.offline;
  DateTime? syncedAt;
  Json? accessSettings;
  int holds = 1;

  /// The read whose result counts; a newer one, or a drop, outdates it.
  int read = 0;

  /// What arrived while a read was on its way.
  List<CodexMessage>? buffer;
  bool loadingOlder = false;
  bool accepts = true;
  int queueReads = 0;
  int shellReads = 0;
  int goalSeq = 0;
  final edits = <Object?, Json>{};
  final requests =
      <
        InteractionId,
        ({
          CodexInteraction interaction,
          CodexServerRequest source,
          int generation,
        })
      >{};
}
