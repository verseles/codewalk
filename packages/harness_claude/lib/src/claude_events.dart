import 'package:codewalk_core/codewalk_core.dart';

import 'claude_images.dart';
import 'claude_initialize.dart';
import 'claude_interactions.dart';
import 'claude_items.dart';
import 'claude_json.dart';
import 'claude_protocol.dart';
import 'claude_task_output.dart';
import 'claude_task_plan.dart';

/// Projects a single process's ordered stdout. For another process use a new
/// reducer, even when --resume keeps the same session. The caller owns the
/// observation positions and can reuse this reducer when following a log gap.
final class ClaudeEvents {
  /// Use a null [previousCostUsd] when attaching after a gap with no baseline.
  /// The first result then sets the baseline without emitting a cost delta.
  ClaudeEvents({
    required this.session,
    String? version,
    num? previousCostUsd = 0,
    this.rememberImage,
    PlanSnapshot? plan,
    this.resident,
  }) : _version = version,
       _cumulativeCost = count(previousCostUsd),
       _taskPlan = ClaudeTaskPlan(plan);

  final SessionRef session;
  final ClaudeRememberImage? rememberImage;

  /// What the conversation shows now, after which new messages go.
  final Iterable<TimelineItem>? Function()? resident;
  String? _version;
  num? _cumulativeCost;
  String? _activeCommand;
  bool _busy = false;
  final _seenFrames = <String>{};

  /// The files the background commands print to, by task (#730).
  final _outputs = <String, String>{};

  String? taskOutput(String id) => _outputs[id];

  /// Keeps what [before] was told: its files outlive a resync or a run.
  void followOutputs(ClaudeEvents? before) =>
      _outputs.addAll({...?before?._outputs, ..._outputs});

  void _noteOutput(String? id, Object? details, [String? told]) {
    if (id == null) return;
    if (claudeTaskOutputPath(id, details, told) case final path?) {
      _outputs[id] = path;
    }
  }

  /// The plan's limit that stops the turns until it renews.
  ({DateTime? until})? _limited;

  final _receipts = <String, ({String state, DeliveryState delivery})>{};
  final _inputs = <String, _StoredInput>{};
  final _replayedInputs = <String, _StoredInput>{};
  final _anchors = <(SessionRef, String), MessageAnchor>{};
  int _lastAnchor = -1;
  final _streams = <(SessionRef, String), _MessageStream>{};
  final _activeMessages = <SessionRef, String>{};
  final _tools = <String, _OwnedTool>{};
  final _plans = <String, String>{};
  final ClaudeTaskPlan _taskPlan;
  final _children = <String, SessionRef>{};
  final _work = <String, WorkItem>{};
  final _runIds = <String, String>{};
  final _background = <String>{};

  /// Whether something the conversation started is still running.
  bool get inBackground => _background.isNotEmpty;
  final _requests = <String, InteractionRequest>{};
  final _resolved = <String>{};

  /// Retain what queue receipts and replays need of the original prompt,
  /// whose frame carries only its UUID: its text and attachment references,
  /// never its raw image payloads.
  void rememberInput(UserMessage input) {
    _inputs.putIfAbsent(input.id, () => _storeInput(input));
  }

  _StoredInput _storeInput(UserMessage input) {
    final said = splitAttachmentNotes(input.text, input.id);
    return _StoredInput(
      text: said.text,
      attachments: List.unmodifiable([
        ...claudePromptImages(input, rememberImage),
        ...said.attachments,
      ]),
      writtenAt: input.writtenAt,
    );
  }

  List<SessionEvent> project(
    ClaudeFrame frame, {
    required StreamPosition Function() next,
    required DateTime receivedAt,
  }) {
    if (frame.sessionId case final id? when id != session.nativeId) {
      return const [];
    }
    final eventId = frame is UserMessage ? null : frame.uuid;
    if (eventId != null && !_seenFrames.add(eventId)) return const [];

    final initialize = frame is ControlAnswer
        ? ClaudeInitialize.fromAnswer(frame)
        : null;
    final version = frame is SystemInit ? frame.version : initialize?.version;
    _version = version ?? _version;
    final parent = frame.parentToolUseId;
    final owner = parent == null
        ? SessionOwner(session)
        : SessionOwner(
            _child(parent, taskId: frame.agentId),
            origin: _tools[parent]?.owner.session ?? session,
          );
    final source = SourceProvenance(
      harness: session.harnessRef,
      version: _version ?? 'unreported',
      nativeType: safeText(switch (frame) {
        SystemNotice(:final subtype) => 'system:$subtype',
        SystemInit() => 'system:init',
        SystemStatus() => 'system:status',
        StreamDelta(:final eventType) => 'stream_event:$eventType',
        _ => frame.type,
      }, 200),
      nativeEventId: frame.uuid,
    );
    final p = _Projection(owner, source, next, receivedAt, frame.writtenAt);
    final events = <SessionEvent>[];
    if (parent != null) _linkChild(parent, owner.session, p, events);
    switch (frame) {
      case SystemInit():
        break;
      case SystemStatus():
        events.add(_status(frame, p));
      case SystemNotice():
        _notice(frame, p, events);
      case StreamDelta():
        _stream(frame, p, events);
      case AssistantMessage():
        _assistant(frame, p, events);
      case UserMessage():
        _user(frame, p, events);
      case CommandLifecycle():
        _receipt(frame, p, events);
      case Result():
        _result(frame, p, events);
      case PermissionRequest():
        _open(frame, p, events);
      case RateLimitEvent():
        _limited = frame.rejected ? (until: frame.resetsAt) : null;
      case ControlCancel():
        _resolve(frame.requestId, p, events, cancelled: true);
      case ControlAnswer():
        _control(frame, initialize, p, events);
      case Unknown():
        events.add(p.unknown(frame.type, frame.raw));
    }
    return events;
  }

  SessionRef _child(String toolId, {String? taskId}) => _children.putIfAbsent(
    toolId,
    () => _childSession(taskId ?? 'tool:$toolId'),
  );

  SessionRef _childSession(String id) =>
      SessionRef(session.host, session.harness, id);

  void _linkChild(
    String toolId,
    SessionRef child,
    _Projection p,
    List<SessionEvent> events,
  ) {
    final entry = _tools[toolId];
    if (entry == null || entry.item.child == child) return;
    entry.item = claudeToolWithChild(entry.item, child);
    events.add(p.forOwner(entry.owner).upsert(entry.item));
  }

  MessageAnchor _anchor(_Projection p, String messageId) =>
      _anchors.putIfAbsent((
        p.owner.session,
        messageId,
      ), () => _nextAnchor(p, messageId));

  /// The place a message already has on the screen, or the one after them all:
  /// history places its messages by their byte in the transcript, and each run
  /// counts its own.
  MessageAnchor _nextAnchor(_Projection p, String messageId) {
    final shown = p.owner.session == session ? resident?.call() : null;
    if (shown != null) {
      for (final item in shown) {
        final anchor = item.meta.anchor;
        if (anchor == null) continue;
        if (anchor.message.value == messageId) return anchor;
        final at = int.tryParse(anchor.orderKey) ?? 0;
        if (at > _lastAnchor) _lastAnchor = at;
      }
    }
    return MessageAnchor(
      message: MessageRef(messageId),
      orderKey: '${++_lastAnchor}'.padLeft(16, '0'),
    );
  }

  ItemMeta _item(
    _Projection p,
    String id,
    ItemStatus status, {
    String? message,
    String? model,
    int? ordinal,
    String? turn,
  }) {
    final anchor = message == null ? null : _anchor(p, message);
    final turnId = turn ?? (p.owner.session == session ? _activeCommand : null);
    return ItemMeta(
      id: ItemId(id),
      generation: id,
      status: OpenValue.known(status),
      source: p.source,
      writtenAt: p.writtenAt,
      anchor: anchor,
      message: anchor == null
          ? null
          : MessageContext(message: anchor.message, modelId: model),
      ordinal: ordinal,
      turnId: turnId == null ? null : TurnId(turnId),
    );
  }

  ExecutionChanged _status(SystemStatus frame, _Projection p) {
    final kind = switch (frame.status) {
      'requesting' || 'compacting' || 'running' => ExecutionKind.running,
      'idle' => ExecutionKind.idle,
      null =>
        _waitingKind(p.owner) ??
            (_busy ? ExecutionKind.running : ExecutionKind.idle),
      _ => null,
    };
    if (p.owner.session == session && frame.status != null) {
      if (kind == ExecutionKind.running) _busy = true;
      if (kind == ExecutionKind.idle) _busy = false;
    }
    return ExecutionChanged(
      meta: p.meta(),
      state: ExecutionState(
        kind: kind == null
            ? OpenValue.unknown(frame.status!)
            : OpenValue.known(kind),
      ),
    );
  }

  void _stream(StreamDelta frame, _Projection p, List<SessionEvent> events) {
    final owner = p.owner.session;
    final id = frame.messageId ?? _activeMessages[owner];
    if (id == null || frame.kind == StreamEventKind.unknown) {
      events.add(p.unknown(frame.eventType, frame.raw));
      return;
    }
    final stream = _streams.putIfAbsent((owner, id), _MessageStream.new);
    final index = frame.blockIndex;
    switch (frame.kind) {
      case StreamEventKind.messageStart:
        _activeMessages[owner] = id;
        stream.model = nonempty(frame.message['model']);
      case StreamEventKind.blockStart:
        if (index == null) return;
        stream.lastIndex = index;
        final block = frame.block;
        final field = switch (block?.kind) {
          ClaudeBlockKind.text => DeltaField.text,
          ClaudeBlockKind.thinking => DeltaField.reasoning,
          _ => null,
        };
        if (field != null && !stream.completed.contains(index)) {
          final partial = _TextStream(field, block!.text, prefixMissing: false);
          stream.text[index] = partial;
          events.add(p.upsert(_partial(p, id, stream, index, partial)));
        }
      case StreamEventKind.blockDelta:
        if (index == null || stream.completed.contains(index)) return;
        stream.lastIndex = index;
        final field = switch (frame.deltaKind) {
          StreamDeltaKind.text => DeltaField.text,
          StreamDeltaKind.thinking => DeltaField.reasoning,
          _ => null,
        };
        if (field == null) {
          if (frame.deltaKind == StreamDeltaKind.unknown) {
            events.add(p.unknown('content_block_delta', frame.raw));
          }
          return;
        }
        final fragment = frame.fragment;
        if (fragment == null || fragment.isEmpty) return;
        if (!stream.text.containsKey(index)) {
          final partial = _TextStream(field, '', prefixMissing: true);
          stream.text[index] = partial;
          events.add(p.upsert(_partial(p, id, stream, index, partial)));
        }
        final partial = stream.text[index]!;
        partial.text.write(fragment);
        final itemId = claudeBlockId(id, index);
        events.add(
          ItemDelta(
            meta: p.meta(),
            itemId: ItemId(itemId),
            field: OpenValue.known(field),
            generation: itemId,
            text: fragment,
          ),
        );
      case StreamEventKind.blockStop:
        if (index != null) stream.lastIndex = index;
      case StreamEventKind.messageDelta:
        break;
      case StreamEventKind.messageStop:
        if (_activeMessages[owner] == id) _activeMessages.remove(owner);
      case StreamEventKind.unknown:
        break;
    }
  }

  TimelineItem _partial(
    _Projection p,
    String id,
    _MessageStream stream,
    int index,
    _TextStream text,
  ) => claudeText(
    _item(
      p,
      claudeBlockId(id, index),
      ItemStatus.streaming,
      message: id,
      model: stream.model,
      ordinal: index,
    ),
    text.field,
    text.text.toString(),
    prefixMissing: text.prefixMissing,
  );

  void _assistant(
    AssistantMessage frame,
    _Projection p,
    List<SessionEvent> events,
  ) {
    final stream = _streams.putIfAbsent((
      p.owner.session,
      frame.id,
    ), _MessageStream.new);
    final blocks = frame.blocks;
    // The CLI can emit a singleton assistant record for each completed block,
    // before its block_stop. The stream index is the authoritative ordinal.
    final start = blocks.length == 1 ? stream.lastIndex ?? stream.nextIndex : 0;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final index = start + i;
      if (!stream.completed.add(index)) continue;
      stream.text.remove(index);
      stream.nextIndex = index >= stream.nextIndex
          ? index + 1
          : stream.nextIndex;
      ItemMeta meta(String id, ItemStatus status) => _item(
        p,
        id,
        status,
        message: frame.id,
        model: frame.model,
        ordinal: index,
      );
      final id = claudeBlockId(frame.id, index);
      switch (block.kind) {
        case ClaudeBlockKind.text || ClaudeBlockKind.thinking:
          events.add(
            p.upsert(
              claudeText(
                meta(id, ItemStatus.completed),
                block.kind == ClaudeBlockKind.text
                    ? DeltaField.text
                    : DeltaField.reasoning,
                block.text,
                complete: true,
              ),
            ),
          );
        case ClaudeBlockKind.toolUse:
          final toolId = block.toolUseId;
          if (toolId == null) {
            events.add(
              p.upsert(_unknownBlock(meta(id, ItemStatus.completed), block)),
            );
            continue;
          }
          if (_tools.containsKey(toolId)) continue;
          if (block.toolName == 'ExitPlanMode') {
            if (nonempty(block.input['plan']) case final plan?) {
              _plans[toolId] = plan;
            }
          }
          var tool = claudeTool(
            meta('tool:$toolId', ItemStatus.streaming),
            block,
          );
          if (_children[toolId] case final child?) {
            tool = claudeToolWithChild(tool, child);
          }
          _tools[toolId] = _OwnedTool(p.owner, tool);
          events.add(p.upsert(tool));
        default:
          events.add(
            p.upsert(_unknownBlock(meta(id, ItemStatus.completed), block)),
          );
      }
    }
  }

  UnknownItem _unknownBlock(ItemMeta meta, ClaudeBlock block) => UnknownItem(
    meta: meta,
    rawType: safeText(block.type, 200),
    raw: safeValue(block.raw) ?? CanonicalValue(null),
  );

  void _user(UserMessage frame, _Projection p, List<SessionEvent> events) {
    final results = frame.blocks.where(
      (block) => block.kind == ClaudeBlockKind.toolResult,
    );
    for (final block in results) {
      final id = block.toolUseId;
      final owned = _tools[id];
      if (owned == null) {
        events.add(p.unknown('unpaired_tool_result', block.raw));
      } else if (owned.item.status.known == ItemStatus.streaming) {
        final details = results.length == 1 ? frame.toolUseResult : null;
        if (owned.item.kind.known == ToolKind.shell) {
          // A result with details tells it there; its words may be a
          // command's own.
          final told = object(details).containsKey('stdout')
              ? null
              : claudeOutputText(block.content);
          _noteOutput(
            nonempty(object(details)['backgroundTaskId']) ??
                (told == null
                    ? null
                    : _backgroundId.firstMatch(told)?.group(1)),
            details,
            told,
          );
        }
        final agentId = nonempty(object(details)['agentId']);
        if (id != null &&
            agentId != null &&
            owned.item.kind.known == ToolKind.subagent) {
          owned.item = claudeToolWithChild(
            owned.item,
            _child(id, taskId: agentId),
          );
        }
        owned.item = claudeToolResult(
          owned.item,
          block,
          details,
          remember: rememberImage,
        );
        events.add(p.forOwner(owned.owner).upsert(owned.item));
        if (!block.isError && owned.owner.session == session) {
          final plan = _taskPlan.observe(
            owned.item,
            claudeTaskResultPayload(owned.item, block, details),
            owned.owner,
          );
          if (plan != null) {
            events.add(
              PlanChanged(meta: p.forOwner(owned.owner).meta(), plan: plan),
            );
          }
        }
      }
    }
    if (results.isNotEmpty ||
        !frame.replay ||
        frame.synthetic ||
        (frame.localCommandOutput &&
            !_receipts.containsKey(frame.id) &&
            !_inputs.containsKey(frame.id))) {
      return;
    }
    if (_replayedInputs.containsKey(frame.id)) return;
    final remembered = _inputs[frame.id];
    final stored = remembered ?? _storeInput(frame);
    _replayedInputs[frame.id] = _StoredInput(
      text: stored.text,
      attachments: stored.attachments,
      writtenAt: frame.writtenAt,
    );
    events.add(
      p.upsert(
        _userItem(
          p,
          frame.id,
          stored.text,
          _receipts[frame.id]?.delivery ?? DeliveryState.delivered,
          confirmed: true,
          createdAt: frame.writtenAt,
          attachments: stored.attachments,
        ),
      ),
    );
  }

  UserInput _userItem(
    _Projection p,
    String id,
    String text,
    DeliveryState delivery, {
    required bool confirmed,
    DateTime? createdAt,
    List<AttachmentRef> attachments = const [],
  }) => UserInput(
    meta: _item(
      p,
      id,
      delivery == DeliveryState.cancelled
          ? ItemStatus.interrupted
          : confirmed
          ? ItemStatus.completed
          : ItemStatus.pending,
      message: id,
      turn: id,
    ),
    text: text,
    attachments: attachments,
    delivery: OpenValue.known(delivery),
    commandId: CommandId(id),
    confirmed: confirmed,
    createdAt: createdAt,
  );

  void _receipt(
    CommandLifecycle frame,
    _Projection p,
    List<SessionEvent> events,
  ) {
    final id = frame.commandUuid;
    final previous = _receipts[id];
    final delivery = switch (frame.state) {
      'queued' => DeliveryState.queued,
      'started' || 'completed' => DeliveryState.delivered,
      'cancelled'
          when previous?.state == 'started' ||
              _replayedInputs.containsKey(id) =>
        DeliveryState.delivered,
      'cancelled' => DeliveryState.cancelled,
      _ => null,
    };
    if (delivery == null) {
      events.add(p.unknown('command_lifecycle:${frame.state}', frame.raw));
      return;
    }
    if (previous?.state == frame.state ||
        previous?.delivery == DeliveryState.cancelled ||
        (previous?.delivery == DeliveryState.delivered &&
            delivery == DeliveryState.queued)) {
      return;
    }
    _receipts[id] = (state: frame.state, delivery: delivery);
    if (frame.state == 'started' &&
        previous?.delivery != DeliveryState.delivered) {
      _activeCommand = id;
      _busy = true;
      events.add(p.execution(ExecutionKind.running));
    }
    if ((frame.state == 'cancelled' || frame.state == 'completed') &&
        _activeCommand == id) {
      _activeCommand = null;
    }
    if (frame.idle == true && _busy) {
      _busy = false;
      events.add(p.execution(ExecutionKind.idle));
    }
    final replayed = _replayedInputs[id];
    final input = _inputs[id] ?? replayed;
    events.add(
      p.upsert(
        _userItem(
          p,
          id,
          input?.text ?? '',
          delivery,
          confirmed: replayed != null,
          createdAt: replayed?.writtenAt,
          attachments: input?.attachments ?? const [],
        ),
      ),
    );
    events.add(
      PendingInputChanged(
        meta: p.meta(),
        items: [
          for (final entry in _receipts.entries)
            if (entry.value.delivery == DeliveryState.queued)
              PendingInput(
                id: ItemId(entry.key),
                text: _inputs[entry.key]?.text ?? '',
                delivery: const OpenValue.known(Delivery.queue),
                commandId: CommandId(entry.key),
                anchor: _anchor(p, entry.key),
              ),
        ],
      ),
    );
  }

  void _result(Result frame, _Projection p, List<SessionEvent> events) {
    // A turn that ended waits for nothing: an answer that was refused leaves
    // no other trace.
    for (final id in [
      // A sub-agent at work in the background may still wait: an MCP server's
      // request does not say who called it.
      if (!inBackground)
        for (final MapEntry(:key, :value) in _requests.entries)
          if (value.owner == p.owner) key,
    ]) {
      _resolve(id, p, events, cancelled: true);
    }
    final kind = switch (frame.subtype) {
      'error_during_execution'
          when frame.terminalReason == null ||
              frame.terminalReason!.startsWith('aborted') =>
        OutcomeKind.interrupted,
      'success' when !frame.isError => OutcomeKind.succeeded,
      _ => OutcomeKind.failed,
    };
    final status = switch (kind) {
      OutcomeKind.interrupted => ItemStatus.interrupted,
      OutcomeKind.failed => ItemStatus.failed,
      OutcomeKind.succeeded => ItemStatus.completed,
    };
    // Told only when it changes: it holds for the next turns until it renews.
    final until = _limited?.until;
    if (kind == OutcomeKind.succeeded ||
        (until != null && !until.isAfter(p.writtenAt ?? p.receivedAt))) {
      _limited = null;
    }
    final limited = _limited;
    final error = kind == OutcomeKind.failed
        ? ErrorInfo(
            kind: OpenValue.known(
              limited == null ? ErrorKind.provider : ErrorKind.quota,
            ),
            retryAt: limited?.until,
            rawType: safeText(frame.subtype, 200),
            rawMessage: safeText(
              frame.errors.isNotEmpty
                  ? frame.errors.join('\n')
                  : frame.text ?? frame.subtype,
              4000,
            ),
          )
        : null;
    for (final entry in _streams.entries) {
      if (entry.key.$1 != p.owner.session) continue;
      final stream = entry.value;
      for (final text in stream.text.entries) {
        events.add(
          p.upsert(
            claudeText(
              _item(
                p,
                claudeBlockId(entry.key.$2, text.key),
                status,
                message: entry.key.$2,
                model: stream.model,
                ordinal: text.key,
              ),
              text.value.field,
              text.value.text.toString(),
              complete: true,
              prefixMissing: text.value.prefixMissing,
            ),
          ),
        );
      }
      stream.completed.addAll(stream.text.keys);
      stream.text.clear();
    }
    _activeMessages.remove(p.owner.session);
    final meta = p.meta();
    final id = frame.uuid ?? _activeCommand ?? meta.position.seq.toString();
    events.add(
      ItemUpserted(
        meta: meta,
        item: TurnOutcome(
          meta: _item(p, 'result:$id', status),
          kind: OpenValue.known(kind),
          reason: safeText(frame.stopReason ?? frame.subtype, 200),
          error: error,
        ),
      ),
    );
    final outcome = switch (kind) {
      OutcomeKind.succeeded => ExecutionOutcomeKind.succeeded,
      OutcomeKind.failed => ExecutionOutcomeKind.failed,
      OutcomeKind.interrupted => ExecutionOutcomeKind.interrupted,
    };
    if (p.owner.session == session) _busy = false;
    events.add(
      p.execution(
        ExecutionKind.idle,
        outcome: ExecutionOutcome(OpenValue.known(outcome), error: error),
      ),
    );
    num? delta;
    final total = frame.totalCostUsd;
    if (p.owner.session == session && total != null) {
      final previous = _cumulativeCost;
      _cumulativeCost = total;
      if (previous != null && total >= previous) delta = total - previous;
    }
    final tokens = claudeTokens(frame.usage);
    if (tokens != null || delta != null) {
      events.add(
        UsageObserved(
          meta: p.meta(),
          observation: UsageObservation(
            id: 'result:$id',
            owner: p.owner,
            scope: const OpenValue.known(UsageScope.turn),
            source: const OpenValue.known(UsageSource.native),
            observedAt: p.receivedAt,
            tokens: tokens,
            cost: delta == null
                ? null
                : Cost(amount: delta, currency: 'USD', estimated: true),
            provenance: p.source,
          ),
        ),
      );
    }
  }

  ExecutionKind? _waitingKind(SessionOwner owner) {
    final pending = _requests.values.where(
      (request) => request.owner.hasSameScope(owner),
    );
    if (pending.any((request) => request.form != null)) {
      return ExecutionKind.waitingForInput;
    }
    return pending.isEmpty ? null : ExecutionKind.waitingForApproval;
  }

  void _open(
    PermissionRequest frame,
    _Projection p,
    List<SessionEvent> events,
  ) {
    final id = frame.requestId;
    if (_requests.containsKey(id) || _resolved.contains(id)) return;
    // Its tool names the sub-agent; the request itself does when the tool was
    // not seen. Whatever its depth, it is answered in this conversation, so
    // the event is this conversation's and only the request is the sub-agent's.
    final asker =
        _tools[frame.toolUseId]?.owner.session ??
        switch (frame.agentId) {
          final id? => _childSession(id),
          null => session,
        };
    if (_tools[frame.toolUseId] case final tool?) {
      final told = claudeToolWithPlan(tool.item, frame.input);
      if (!identical(told, tool.item)) {
        tool.item = told;
        events.add(p.forOwner(tool.owner).upsert(told));
      }
    }
    p = p.forOwner(SessionOwner(session));
    final request = claudeInteraction(
      frame,
      asker == session ? p.owner : SessionOwner(asker, origin: session),
      plan: _plans[frame.toolUseId],
    );
    _requests[id] = request;
    events.add(InteractionOpened(meta: p.meta(), request: request));
    // While a sub-agent waits, the conversation itself may go on.
    if (_waitingKind(p.owner) case final kind? when asker == session) {
      events.add(p.execution(kind));
    }
  }

  void _resolve(
    String id,
    _Projection p,
    List<SessionEvent> events, {
    bool cancelled = false,
    ControlAnswer? answer,
  }) {
    if (!_resolved.add(id)) return;
    final request = _requests.remove(id);
    final owner = request?.owner;
    p = p.forOwner(SessionOwner(session));
    events.add(
      InteractionResolved(
        meta: p.meta(),
        resolution: InteractionResolution(
          id: InteractionId(id),
          owner: owner ?? p.owner,
          kind: OpenValue.known(
            cancelled
                ? InteractionResolutionKind.cancelled
                : InteractionResolutionKind.elsewhere,
          ),
          response: answer == null
              ? null
              : claudeResponse(answer, request?.form),
          resolvedAt: p.writtenAt,
        ),
      ),
    );
    if (request != null && owner == p.owner) {
      events.add(
        p.execution(
          _waitingKind(p.owner) ??
              (cancelled ? ExecutionKind.interrupting : ExecutionKind.running),
        ),
      );
    }
  }

  void _control(
    ControlAnswer answer,
    ClaudeInitialize? initialize,
    _Projection p,
    List<SessionEvent> events,
  ) {
    if (!answer.success) return;
    if (initialize != null) {
      _busy = switch (initialize.workInFlight['busy'] ??
          initialize.sessionState) {
        true || 'running' || 'busy' || 'requires_action' => true,
        false || 'idle' => false,
        _ => _busy,
      };
      for (final request in [
        ...initialize.pendingPermissions,
        ...initialize.pendingUserDialogs,
      ]) {
        _open(request, p, events);
      }
      return;
    }
    if (answer.answersRequest) {
      _resolve(answer.requestId, p, events, answer: answer);
      return;
    }
    final used = count(answer.body['totalTokens']);
    final limit = count(answer.body['maxTokens']);
    if (used != null && limit != null) {
      events.add(
        UsageObserved(
          meta: p.meta(),
          observation: UsageObservation(
            id: 'context:${answer.requestId}',
            owner: p.owner,
            scope: const OpenValue.known(UsageScope.session),
            source: const OpenValue.known(UsageSource.native),
            observedAt: p.receivedAt,
            context: ContextMeter(
              used: used,
              limit: limit,
              measurement: const OpenValue.known(ContextMeasurement.measured),
              modelId: nonempty(answer.body['model']),
            ),
            provenance: p.source,
          ),
        ),
      );
    }
  }

  void _notice(SystemNotice frame, _Projection p, List<SessionEvent> events) {
    final data = frame.data;
    switch (frame.subtype) {
      case 'compact_boundary' || 'notification':
        final compact = frame.subtype == 'compact_boundary';
        final trigger = switch (object(data['compact_metadata'])['trigger']) {
          'manual' => CompactionTrigger.requested,
          'auto' => CompactionTrigger.automatic,
          _ => null,
        };
        final meta = p.meta();
        final id = frame.uuid ?? meta.position.seq.toString();
        events.add(
          ItemUpserted(
            meta: meta,
            item: Notice(
              meta: _item(p, 'notice:$id', ItemStatus.completed),
              kind: OpenValue.known(
                compact ? NoticeKind.compaction : NoticeKind.system,
              ),
              text: compact ? '' : safeText(nonempty(data['text']) ?? '', 4000),
              compaction: !compact
                  ? null
                  : CompactionInfo(
                      trigger: trigger == null
                          ? null
                          : OpenValue.known(trigger),
                    ),
            ),
          ),
        );
      case 'api_retry':
        final retryAt = (p.writtenAt ?? p.receivedAt).add(
          Duration(
            milliseconds: (indexOf(data['retry_delay_ms']) ?? 0).clamp(
              0,
              86400000,
            ),
          ),
        );
        final type = nonempty(data['error']) ?? 'api_retry';
        final info = ErrorInfo(
          kind: OpenValue.known(switch (type) {
            'usage_limit' => ErrorKind.quota,
            'rate_limit' => ErrorKind.rateLimit,
            _ => ErrorKind.provider,
          }),
          rawType: safeText(type, 200),
          rawMessage: safeText(type, 200),
          retryAt: retryAt,
          retryable: true,
        );
        events.add(
          RetryScheduled(
            meta: p.meta(),
            attempt: indexOf(data['attempt']) ?? 0,
            at: retryAt,
            error: info,
          ),
        );
        events.add(
          ExecutionChanged(
            meta: p.meta(),
            state: ExecutionState(
              kind: const OpenValue.known(ExecutionKind.retrying),
              retryAt: retryAt,
              error: info,
            ),
          ),
        );
      case 'task_started' ||
          'task_updated' ||
          'task_notification' ||
          'task_progress':
        _noteOutput(nonempty(data['task_id']), data);
        _task(data, frame.subtype, p, events);
        events.add(
          WorkChanged(
            meta: p.meta(),
            items: _work.values.where((item) => item.parent == p.owner.session),
          ),
        );
      case 'background_tasks_changed':
        final remaining = <String>{};
        for (final task in objects(data['tasks'])) {
          if (nonempty(task['task_id']) case final id?) {
            remaining.add(id);
            _task(task, frame.subtype, p, events);
          }
        }
        for (final id in _background.difference(remaining)) {
          if (_work[id]?.status.known == WorkStatus.running) _work.remove(id);
        }
        _background
          ..clear()
          ..addAll(remaining);
        events.add(
          WorkChanged(
            meta: p.meta(),
            items: _work.values.where((item) => item.parent == p.owner.session),
          ),
        );
      default:
        events.add(p.unknown('system:${frame.subtype}', frame.raw));
    }
  }

  void _task(
    ClaudeJson data,
    String subtype,
    _Projection p,
    List<SessionEvent> events,
  ) {
    final id = nonempty(data['task_id']);
    if (id == null || data['ambient'] == true) return;
    final oldRun = _runIds[id];
    final run = nonempty(data['run_id']);
    if (oldRun != null && run != null && run.compareTo(oldRun) < 0) return;
    if (run != null) _runIds[id] = run;
    final previous = oldRun == null || run == null || run == oldRun
        ? _work[id]
        : null;
    final toolId = nonempty(data['tool_use_id']);
    final isAgent =
        data['task_type'] == 'local_agent' ||
        _tools[toolId]?.item.kind.known == ToolKind.subagent;
    final child = isAgent
        ? (toolId == null ? _childSession(id) : _child(toolId, taskId: id))
        : previous?.child;
    final patch = object(data['patch']);
    final status = switch (data['status'] ?? patch['status']) {
      'pending' || 'queued' => WorkStatus.queued,
      'running' => WorkStatus.running,
      'waiting' => WorkStatus.waiting,
      'completed' => WorkStatus.completed,
      'failed' => WorkStatus.failed,
      'stopped' || 'killed' || 'cancelled' => WorkStatus.cancelled,
      _ => previous?.status.known ?? WorkStatus.running,
    };
    final title =
        nonempty(data['description'] ?? patch['description']) ??
        nonempty(data['workflow_name']);
    final parent = p.owner.session;
    final origin = p.owner.origin ?? parent;
    final background =
        data['is_backgrounded'] == true ||
        subtype == 'background_tasks_changed' ||
        _background.contains(id) ||
        previous?.canStop == true;
    _work[id] = WorkItem(
      id: WorkId(id),
      owner: child == null ? p.owner : SessionOwner(child, origin: origin),
      status: OpenValue.known(status),
      completionScope: const OpenValue.known(CompletionScope.work),
      parent: parent,
      child: child,
      title: title == null ? previous?.title : safeText(title, 400),
      source: p.source,
      canStop: background && status == WorkStatus.running,
      kind: switch (data['task_type']) {
        'local_agent' || 'remote_agent' => WorkKind.agent,
        'local_bash' => WorkKind.command,
        'local_workflow' => WorkKind.workflow,
        String() => WorkKind.other,
        _ => previous?.kind ?? (isAgent ? WorkKind.agent : null),
      },
      tool: toolId == null ? previous?.tool : ItemId('tool:$toolId'),
      startedAt: subtype == 'task_started' ? p.writtenAt : previous?.startedAt,
      completedAt: switch (status) {
        WorkStatus.completed ||
        WorkStatus.failed ||
        WorkStatus.cancelled => previous?.completedAt ?? p.writtenAt,
        _ => null,
      },
    );
    if (child != null && toolId != null) _linkChild(toolId, child, p, events);
  }
}

final _backgroundId = RegExp(
  r'^Command running in background with ID: ([A-Za-z0-9_-]+)\.',
);

final class _StoredInput {
  const _StoredInput({
    required this.text,
    required this.attachments,
    this.writtenAt,
  });
  final String text;
  final List<AttachmentRef> attachments;
  final DateTime? writtenAt;
}

final class _MessageStream {
  int? lastIndex;
  int nextIndex = 0;
  String? model;
  final completed = <int>{};
  final text = <int, _TextStream>{};
}

final class _TextStream {
  _TextStream(this.field, String initial, {required this.prefixMissing})
    : text = StringBuffer(initial);
  final DeltaField field;
  final StringBuffer text;
  final bool prefixMissing;
}

final class _OwnedTool {
  _OwnedTool(this.owner, this.item);
  final SessionOwner owner;
  ToolCall item;
}

final class _Projection {
  const _Projection(
    this.owner,
    this.source,
    this.next,
    this.receivedAt,
    this.writtenAt,
  );

  final SessionOwner owner;
  final SourceProvenance source;
  final StreamPosition Function() next;
  final DateTime receivedAt;
  final DateTime? writtenAt;

  _Projection forOwner(SessionOwner owner) =>
      _Projection(owner, source, next, receivedAt, writtenAt);

  EventMeta meta() => EventMeta(
    owner: owner,
    position: next(),
    receivedAt: receivedAt,
    source: source,
  );
  ItemUpserted upsert(TimelineItem item) =>
      ItemUpserted(meta: meta(), item: item);
  UnknownEvent unknown(String type, Object? raw) => UnknownEvent(
    meta: meta(),
    rawType: safeText(type, 200),
    raw: safeValue(raw) ?? CanonicalValue(null),
  );
  ExecutionChanged execution(ExecutionKind kind, {ExecutionOutcome? outcome}) =>
      ExecutionChanged(
        meta: meta(),
        state: ExecutionState(
          kind: OpenValue.known(kind),
          lastOutcome: outcome,
        ),
      );
}
