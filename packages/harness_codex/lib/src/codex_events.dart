import 'package:codewalk_core/codewalk_core.dart';

import 'codex_items.dart';
import 'codex_json.dart';
import 'codex_media.dart';
import 'codex_threads.dart';

/// Projects what the app-server says about one thread while it happens.
///
/// It remembers only what later notifications leave out: the running turn's
/// times and the model in use.
final class CodexEvents {
  CodexEvents({required this.session, required this.version, CodexMedia? media})
    : items = CodexItems(session: session, version: version, media: media);

  final SessionRef session;
  final String version;
  final CodexItems items;

  CodexTurn? _turn;
  String? _compaction;
  String? model;

  /// The turn that runs now; steering and stopping name it.
  String? get runningTurn => _turn?.completedAt == null ? _turn?.id : null;

  /// What a whole read says is running, or that nothing is.
  void adopt(Json? turn) {
    _turn = turn == null ? null : CodexTurn.of(turn, model: model);
    _compaction = jsonObjects(turn?['items'])
        .where((item) => item['completedAtMs'] == null && _compacts(item))
        .map((item) => jsonText(item['id']))
        .firstOrNull;
  }

  static bool _compacts(Json item) => item['type'] == 'contextCompaction';

  /// Whether the running turn is summing up what came before.
  bool get compacting => _compaction != null && runningTurn != null;

  List<SessionEvent> project(
    String method,
    Json params,
    SessionState current, {
    // One per event: two of one notification are still in order.
    required StreamPosition Function() next,
    required DateTime receivedAt,
    // On the server's clock, where message ids count their time too.
    DateTime? emittedAt,
  }) {
    final at = emittedAt ?? receivedAt;
    final source = items.source(method, durable: false);
    EventMeta meta() => EventMeta(
      owner: SessionOwner(session),
      position: next(),
      receivedAt: receivedAt,
      source: source,
    );
    ItemUpserted upsert(TimelineItem item) =>
        ItemUpserted(meta: meta(), item: item);
    ExecutionChanged execution(ExecutionKind kind) => ExecutionChanged(
      meta: meta(),
      state: ExecutionState(kind: OpenValue.known(kind)),
    );

    switch (method) {
      case 'thread/status/changed':
        final state = codexExecution(jsonObject(params['status']));
        return [
          if (state != null) ExecutionChanged(meta: meta(), state: state),
        ];
      case 'turn/started':
        final turn = jsonObject(params['turn']);
        if (turn == null) return const [];
        _turn = CodexTurn.of(turn, model: model);
        _compaction = null;
        return [execution(ExecutionKind.running)];
      case 'turn/completed':
        final turn = jsonObject(params['turn']);
        if (turn == null) return const [];
        final info = CodexTurn.of(turn, model: model);
        if (_turn?.id == info.id) {
          _turn = null;
          _compaction = null;
        }
        final outcome = items.outcome(turn);
        return [
          // The rows of the turn now know how long it took.
          for (final item in current.timeline)
            if (item is! UserInput && item.turnId?.value == info.id)
              upsert(_ended(item, info)),
          if (outcome != null) upsert(outcome),
          // A queued message may have started the next turn already.
          if (_turn == null) execution(ExecutionKind.idle),
        ];
      case 'item/started' || 'item/completed':
        final native = jsonObject(params['item']);
        if (native == null) return const [];
        if (_compacts(native)) {
          _compaction = method == 'item/started'
              ? jsonText(native['id'])
              : null;
        }
        final item = items.item(
          native,
          _turnOf(params),
          settled: method == 'item/completed',
        );
        return [if (item != null) upsert(item)];
      case 'item/agentMessage/delta' || 'item/plan/delta':
        return _delta(
          current,
          params,
          meta,
          DeltaField.text,
          (item) => AssistantText(
            meta: item,
            text: '',
            complete: false,
            prefixMissing: true,
          ),
        );
      case 'item/reasoning/summaryTextDelta' || 'item/reasoning/textDelta':
        return _delta(
          current,
          params,
          meta,
          DeltaField.reasoning,
          (item) => Reasoning(
            meta: item,
            text: '',
            complete: false,
            prefixMissing: true,
          ),
        );
      case 'item/reasoning/summaryPartAdded':
        final index = jsonInt(params['summaryIndex']) ?? 0;
        final id = _resident(current, params);
        return [
          if (index > 0 && id is Reasoning && !id.complete)
            ItemDelta(
              meta: meta(),
              itemId: id.id,
              field: const OpenValue.known(DeltaField.reasoning),
              text: '\n\n',
              generation: codexGeneration,
            ),
        ];
      case 'turn/plan/updated':
        return [
          PlanChanged(
            meta: meta(),
            plan: codexPlan(session, params, source: source, at: at),
          ),
        ];
      case 'thread/goal/updated':
        final goal = codexGoal(params['goal']);
        return [
          if (goal != null)
            GoalChanged(meta: meta(), observation: GoalObservation(goal)),
        ];
      case 'thread/goal/cleared':
        return [
          GoalChanged(meta: meta(), observation: const GoalObservation(null)),
        ];
      case 'thread/tokenUsage/updated':
        final usage = codexUsage(
          session,
          params['tokenUsage'],
          source: source,
          observedAt: at,
          modelId: model,
        );
        return [
          if (usage != null) UsageObserved(meta: meta(), observation: usage),
        ];
      case 'thread/settings/updated':
        final settings = jsonObject(params['threadSettings']);
        if (settings == null) return const [];
        model = jsonText(settings['model']) ?? model;
        return [
          SelectionChanged(meta: meta(), selection: codexSelection(settings)),
        ];
      case 'thread/name/updated':
        final info = current.info;
        if (info == null) return const [];
        return [
          SessionInfoChanged(
            meta: meta(),
            info: SessionInfo(
              ref: info.ref,
              title: safeText(
                sessionTitleText(jsonText(params['threadName']) ?? ''),
                200,
              ),
              ownership: info.ownership,
              project: info.project,
              lineage: info.lineage,
              metadata: info.metadata,
            ),
          ),
        ];
      case 'error':
        // The turn's own end carries a final error; a retry is only a wait.
        if (params['willRetry'] != true) return const [];
        return [
          ExecutionChanged(
            meta: meta(),
            state: ExecutionState(
              kind: const OpenValue.known(ExecutionKind.retrying),
              error: codexError(jsonObject(params['error'])),
            ),
          ),
        ];
      default:
        return const [];
    }
  }

  CodexTurn _turnOf(Json params) {
    final id = jsonText(params['turnId']) ?? _turn?.id ?? 'unknown';
    return id == _turn?.id ? _turn! : CodexTurn(id, model: model);
  }

  static TimelineItem? _resident(SessionState current, Json params) {
    final id = jsonText(params['itemId']);
    if (id == null) return null;
    final item = codexItemId(id);
    return current.timeline.where((row) => row.id == item).firstOrNull;
  }

  /// Text for an item the app saw start, or joined in the middle of: then
  /// what came before is missing until the item ends.
  List<SessionEvent> _delta(
    SessionState current,
    Json params,
    EventMeta Function() meta,
    DeltaField field,
    TimelineItem Function(ItemMeta meta) open,
  ) {
    final id = jsonText(params['itemId']);
    final text = params['delta'];
    if (id == null || text is! String || text.isEmpty) return const [];
    final resident = _resident(current, params);
    final done = switch (resident) {
      AssistantText(:final complete) || Reasoning(:final complete) => complete,
      null => false,
      _ => true,
    };
    if (done) return const [];
    final turn = _turnOf(params);
    return [
      if (resident == null)
        ItemUpserted(
          meta: meta(),
          item: open(
            ItemMeta(
              id: codexItemId(id),
              turnId: TurnId(turn.id),
              generation: codexGeneration,
              status: const OpenValue.known(ItemStatus.streaming),
              source: items.source(
                field == DeltaField.text ? 'agentMessage' : 'reasoning',
                id: id,
                durable: false,
              ),
              message: turn.context,
              anchor: turn.anchor,
            ),
          ),
        ),
      ItemDelta(
        meta: meta(),
        itemId: codexItemId(id),
        field: OpenValue.known(field),
        text: text,
        generation: codexGeneration,
      ),
    ];
  }

  /// [item] of a turn that is over: nothing in it is written any more.
  static TimelineItem _ended(TimelineItem item, CodexTurn turn) {
    final open = item.status.known == ItemStatus.streaming;
    final meta = item.meta
        .withMessage(turn.context)
        .withStatus(
          open ? const OpenValue.known(ItemStatus.interrupted) : item.status,
        );
    return switch (item) {
      AssistantText(complete: false) => AssistantText(
        meta: meta,
        text: item.text,
        complete: true,
        prefixMissing: item.prefixMissing,
      ),
      Reasoning(complete: false) => Reasoning(
        meta: meta,
        text: item.text,
        complete: true,
        prefixMissing: item.prefixMissing,
        started: item.started,
        completed: turn.completedAt,
      ),
      _ => item.withMeta(meta),
    };
  }
}
