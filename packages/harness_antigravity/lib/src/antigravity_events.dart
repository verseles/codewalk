import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_interactions.dart';
import 'antigravity_items.dart';
import 'antigravity_models.dart';
import 'antigravity_projection_json.dart';

/// One ordered ACP conversation per run (or foreground history load).
/// Feed both directions: live user input and answers exist only in stdin.
final class AntigravityEvents {
  AntigravityEvents({
    required this.session,
    required this.runId,
    this.version = 'unreported',
    SessionInfo? info,
    AntigravityModels? catalog,
    int firstOrdinal = 0,
  }) : _info = info,
       _catalog = catalog,
       _ordinal = firstOrdinal {
    if (info != null && info.ref != session) {
      throw ArgumentError('Wrong session');
    }
  }

  final SessionRef session;
  final String runId;
  final String version;
  SessionInfo? _info;
  int _ordinal;
  AntigravityModels? _catalog;
  AntigravityModels? get catalog => _catalog;
  List<CatalogEntry>? _commands;
  List<CatalogEntry>? get reportedCommands => _commands;
  List<CatalogEntry> get commands => _commands ?? const [];
  final _pending = <Object, AntigravityInteraction>{};
  final _resolved = <Object>{};
  final _tools = <String, ToolCall>{};
  final _finished = <Object>{};
  Object? _active;
  bool _compacting = false;
  bool get compacting => _compacting;
  UserInput? _user;
  var _userText = StringBuffer();
  _Stream? _stream;

  Map<Object, AntigravityInteraction> get pending => Map.unmodifiable(_pending);
  Object? get activePromptId => _active;
  int get nextOrdinal => _ordinal;

  /// The selection after a change whose reply does not report it.
  void selected(Selection selection) => _catalog = _catalog?.select(selection);

  List<SessionEvent> project(
    Map<String, Object?> message, {
    bool sent = false,
    required StreamPosition Function() next,
    required DateTime receivedAt,
  }) {
    final params = object(message['params']);
    final update = object(params['update']);
    final result = object(message['result']);
    final sessionId = params['sessionId'] ?? result['sessionId'];
    if (sessionId != null && sessionId != session.nativeId) return const [];
    final method = nonempty(message['method']);
    final type = nonempty(update['sessionUpdate']) ?? method ?? 'response';
    final id = message['id'];
    final p = _Projection(
      SessionOwner(session),
      SourceProvenance(
        harness: session.harnessRef,
        version: version,
        nativeType: safeText(type, 200),
      ),
      next,
      receivedAt,
    );
    if (sent) {
      if (method == 'session/prompt' &&
          id != null &&
          id != _active &&
          !_finished.contains(id)) {
        // Steering moves the rest of the stream to this prompt. The old
        // response may arrive before any more chunks of the same message.
        if (_active != null) {
          _finished.add(_active!);
          // Even when agy keeps the messageId, subsequent text belongs
          // after the steering input, with the new turn ID.
          _flush(p);
        }
        _active = id;
        _user = null;
        final blocks = objects(params['prompt']).toList();
        _compacting =
            blocks.length == 1 && nonempty(blocks.single['text']) == '/compact';
        p.upsert(
          antigravityUser(_item(p, 'user', ItemStatus.completed), blocks),
        );
        p.execution(_waitingKind);
      } else if (method == 'session/cancel') {
        p.execution(ExecutionKind.interrupting);
      } else if (method == null && id != null) {
        _resolve(p, id, result);
      }
    } else if (method == 'session/update') {
      _update(p, type, update);
    } else if (method != null) {
      final interaction = AntigravityInteraction.parse(
        message,
        session: session,
        runId: runId,
      );
      if (interaction != null &&
          !_pending.containsKey(id) &&
          !_resolved.contains(id)) {
        _pending[interaction.rpcId] = interaction;
        p.events.add(
          InteractionOpened(meta: p.meta(), request: interaction.request),
        );
        p.execution(_waitingKind);
      }
    } else if (id != null && !_finished.contains(id)) {
      if (result.containsKey('stopReason') ||
          (message['error'] != null && id == _active)) {
        if (_active == null || id == _active) {
          _finish(p, id, result, object(message['error']));
        }
      } else {
        if (result.containsKey('sessionId')) {
          _flush(p);
          _user = null;
          _tools.clear();
        }
        if (result.containsKey('configOptions') ||
            result.containsKey('models')) {
          _config(p, result);
        }
      }
    }
    return p.events;
  }

  ItemMeta _item(
    _Projection p,
    String prefix,
    ItemStatus status, {
    String? toolId,
  }) {
    final ordinal = _ordinal++;
    final id = '$runId:$prefix:${toolId ?? ordinal}';
    final message = MessageRef(id);
    final selection = _catalog?.selection;
    return ItemMeta(
      id: ItemId(id),
      generation: id,
      ordinal: ordinal,
      status: OpenValue.known(status),
      source: p.source,
      turnId: _active == null ? null : TurnId('$_active'),
      anchor: MessageAnchor(
        message: message,
        orderKey: ordinal.toString().padLeft(16, '0'),
      ),
      message: MessageContext(
        message: message,
        modelId: selection?.modelId,
        modelProviderId: selection?.modelProviderId,
        modelVariant: selection?.effort,
      ),
    );
  }

  void _update(_Projection p, String type, Json update) {
    final content = object(update['content']);
    switch (type) {
      case 'user_message_chunk':
        _flush(p);
        final user = antigravityUser(
          _user?.meta ?? _item(p, 'user', ItemStatus.completed),
          [content],
          previous: _user,
          raw: _user == null ? _userText = StringBuffer() : _userText,
        );
        _user = user;
        p.upsert(user);
      case 'agent_message_chunk':
      case 'agent_thought_chunk':
        _user = null;
        final text = content['text'];
        if (text is! String || text.isEmpty) return;
        final field = type == 'agent_message_chunk'
            ? DeltaField.text
            : DeltaField.reasoning;
        final message = nonempty(update['messageId']);
        if (_stream?.field != field || _stream?.message != message) _flush(p);
        final stream = _stream;
        if (stream == null) {
          final start = _Stream(
            _item(p, field.name, ItemStatus.streaming),
            field,
            message,
            text,
          );
          _stream = start;
          p.upsert(start.item(ItemStatus.streaming));
        } else {
          stream.buffer.write(text);
          p.events.add(
            ItemDelta(
              meta: p.meta(),
              itemId: stream.meta.id,
              field: OpenValue.known(field),
              generation: stream.meta.generation,
              text: text,
            ),
          );
        }
      case 'tool_call':
      case 'tool_call_update':
        final id = nonempty(update['toolCallId']);
        if (id == null) return;
        _user = null;
        _flush(p);
        final previous = _tools[id];
        final tool = antigravityTool(
          previous?.meta ?? _item(p, 'tool', ItemStatus.pending, toolId: id),
          update,
          previous: previous,
        );
        _tools[id] = tool;
        p.upsert(tool);
      case 'usage_update':
        final used = count(update['used']);
        final size = count(update['size']);
        if (used == null && size == null) return;
        // turnUsage here is cumulative across tool steps. Only account
        // tokens once, on the prompt reply.
        p.usage(
          'context:$runId',
          context: ContextMeter(
            used: used,
            limit: size,
            measurement: const OpenValue.known(ContextMeasurement.measured),
            modelId: _catalog?.selection.modelId,
            modelProviderId: _catalog?.selection.modelProviderId,
          ),
        );
      case 'session_info_update':
        final title = nonempty(update['title']);
        if (title == null) return;
        final info = SessionInfo(
          ref: session,
          title: safeText(sessionTitleText(title), 1000),
          ownership:
              _info?.ownership ??
              const OwnershipInfo.unknown(reason: 'ACP reports no ownership'),
          project: _info?.project,
          metadata: _info?.metadata,
          lineage: _info?.lineage ?? const SessionLineage(),
        );
        _info = info;
        p.events.add(SessionInfoChanged(meta: p.meta(), info: info));
      case 'available_commands_update':
        _commands = List.unmodifiable([
          for (final command in objects(update['availableCommands']))
            if (nonempty(command['name']) case final name?)
              CatalogEntry(
                id: name,
                label: safeText(name, 200),
                kind: const OpenValue.known(CatalogKind.command),
                description: safeText(
                  nonempty(command['description']) ?? '',
                  2000,
                ),
              ),
        ]);
      case 'current_mode_update':
        _config(p, {
          'modes': {'currentModeId': update['currentModeId']},
        });
      case 'config_option_update':
        _config(p, update);
      default:
        p.events.add(
          UnknownEvent(
            meta: p.meta(),
            rawType: p.source.nativeType,
            raw: safeValue(update) ?? CanonicalValue(null),
          ),
        );
    }
  }

  void _config(_Projection p, Json result) {
    final catalog = AntigravityModels.fromResult(result, previous: _catalog);
    _catalog = catalog;
    p.events.add(
      SelectionChanged(meta: p.meta(), selection: catalog.selection),
    );
  }

  void _flush(_Projection p, [ItemStatus status = ItemStatus.completed]) {
    if (_stream case final stream?) p.upsert(stream.item(status));
    _stream = null;
  }

  ExecutionKind get _waitingKind {
    if (_pending.values.any((i) => i.request.form != null)) {
      return ExecutionKind.waitingForInput;
    }
    return _pending.isEmpty
        ? ExecutionKind.running
        : ExecutionKind.waitingForApproval;
  }

  void _resolve(_Projection p, Object id, Json? result) {
    final interaction = _pending.remove(id);
    if (interaction == null) return;
    _resolved.add(id);
    final cancelled =
        result == null ||
        result['action'] == 'cancel' ||
        object(result['outcome'])['outcome'] == 'cancelled';
    p.events.add(
      InteractionResolved(
        meta: p.meta(),
        resolution: InteractionResolution(
          id: interaction.request.id,
          owner: p.owner,
          kind: OpenValue.known(
            cancelled
                ? InteractionResolutionKind.cancelled
                : InteractionResolutionKind.elsewhere,
          ),
          resolvedAt: p.receivedAt,
          response: result == null
              ? null
              : interaction.responseFromResult(result),
        ),
      ),
    );
    if (result != null) p.execution(_waitingKind);
  }

  void _finish(_Projection p, Object id, Json result, Json error) {
    final reason = safeText(nonempty(result['stopReason']) ?? 'error', 200);
    final (status, outcome, execution) = switch (reason) {
      'end_turn' => (
        ItemStatus.completed,
        OutcomeKind.succeeded,
        ExecutionOutcomeKind.succeeded,
      ),
      'cancelled' => (
        ItemStatus.interrupted,
        OutcomeKind.interrupted,
        ExecutionOutcomeKind.interrupted,
      ),
      _ => (ItemStatus.failed, OutcomeKind.failed, ExecutionOutcomeKind.failed),
    };
    final failure = status != ItemStatus.failed
        ? null
        : ErrorInfo(
            kind: const OpenValue.known(ErrorKind.provider),
            rawType: reason,
            rawMessage: safeText(nonempty(error['message']) ?? reason, 4000),
          );
    _flush(p, status);
    for (final key in _pending.keys.toList()) {
      _resolve(p, key, null);
    }
    p.upsert(
      TurnOutcome(
        meta: _item(p, 'result', status),
        kind: OpenValue.known(outcome),
        reason: reason,
        error: failure,
      ),
    );
    final tokens = antigravityTokens(object(result['usage']));
    if (tokens != null) {
      p.usage('result:$runId:${id is int ? 'i' : 's'}:$id', tokens: tokens);
    }
    p.execution(
      ExecutionKind.idle,
      outcome: ExecutionOutcome(OpenValue.known(execution), error: failure),
    );
    _finished.add(id);
    _active = null;
    _compacting = false;
    _user = null;
    _tools.clear();
  }
}

final class _Stream {
  _Stream(this.meta, this.field, this.message, String text)
    : buffer = StringBuffer(text);
  final ItemMeta meta;
  final DeltaField field;
  final String? message;
  final StringBuffer buffer;

  TimelineItem item(ItemStatus status) {
    final updated = meta.withStatus(OpenValue.known(status));
    final complete = status != ItemStatus.streaming;
    return field == DeltaField.reasoning
        ? Reasoning(meta: updated, text: buffer.toString(), complete: complete)
        : AssistantText(
            meta: updated,
            text: buffer.toString(),
            complete: complete,
          );
  }
}

final class _Projection {
  _Projection(this.owner, this.source, this.next, this.receivedAt);

  final SessionOwner owner;
  final SourceProvenance source;
  final StreamPosition Function() next;
  final DateTime receivedAt;
  final events = <SessionEvent>[];

  EventMeta meta() => EventMeta(
    owner: owner,
    position: next(),
    receivedAt: receivedAt,
    source: source,
  );
  void upsert(TimelineItem item) =>
      events.add(ItemUpserted(meta: meta(), item: item));
  void execution(ExecutionKind kind, {ExecutionOutcome? outcome}) => events.add(
    ExecutionChanged(
      meta: meta(),
      state: ExecutionState(kind: OpenValue.known(kind), lastOutcome: outcome),
    ),
  );
  void usage(String id, {ContextMeter? context, TokenBreakdown? tokens}) =>
      events.add(
        UsageObserved(
          meta: meta(),
          observation: UsageObservation(
            id: id,
            owner: owner,
            source: const OpenValue.known(UsageSource.native),
            scope: OpenValue.known(
              context == null ? UsageScope.turn : UsageScope.session,
            ),
            observedAt: receivedAt,
            provenance: source,
            context: context,
            tokens: tokens,
          ),
        ),
      );
}
