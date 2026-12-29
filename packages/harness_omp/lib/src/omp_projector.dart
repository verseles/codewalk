import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/projection_json.dart';

import 'omp_entries.dart';
import 'omp_interactions.dart';
import 'omp_items.dart';

/// What the prompts CodeWalk sends are named after their command.
const ompPromptPrefix = 'cw.p.';

/// What became of a prompt that was sent.
enum OmpPromptFate {
  /// omp put it in the conversation.
  delivered,

  /// omp refused it: the conversation does not have it.
  refused,

  /// A stop took it back before the agent read it.
  returned,
}

/// One conversation: its saved file and then the frames of its run, both
/// directions, in order. What the file and the frames both have gets the same
/// item id, so reading either again changes nothing.
final class OmpProjector {
  OmpProjector({
    required this.session,
    required this.runId,
    this.version = 'unreported',
    this.contextLimit,
  });

  final SessionRef session;
  final String runId, version;

  /// The size of the model's context, when known from the catalog.
  int? contextLimit;

  final _metas = <String, ItemMeta>{};
  final _calls = <String, ({String name, Object? input})>{};
  final _ended = <String>{};
  final _complete = <int>{};
  final _messages = <String, int>{};
  final _streams = <String, StringBuffer>{};
  final _spent = <String, (TokenBreakdown?, num?)>{};
  bool _partial = false;

  final _sent = <String, String>{};
  final _outstanding = <String>{};
  final _unseen = <String>[];
  final _finished = <String>{};
  final _fates = <CommandId, OmpPromptFate>{};
  bool _working = false;
  bool _interrupting = false;
  bool _outcomeShown = false;
  ExecutionOutcome? _last;

  final _pending = <String, OmpInteraction>{};
  final _pendingSelection =
      <
        String,
        ({String command, String? provider, String? modelId, String? level})
      >{};
  final _selectionReplies = <String, bool>{};
  final _answered = <String>{};
  String? _turn;
  Selection _selection = const Selection();
  bool _compacting = false;
  String? _movedTo;

  Map<String, OmpInteraction> get pending => Map.unmodifiable(_pending);
  Map<CommandId, OmpPromptFate> get fates => Map.unmodifiable(_fates);
  Selection get selection => _selection;
  bool get compacting => _compacting;

  /// Whether the run has nothing left to do, in the background neither.
  bool get settled => _outstanding.isEmpty && !_working && _pending.isEmpty;

  /// The session omp says it is on, when that is not [session].
  String? get movedTo => _movedTo;

  /// Rolls back a prompt registered before its transport write failed cleanly.
  void unsend(String id) {
    _sent.remove(id);
    _outstanding.remove(id);
    _unseen.remove(id);
  }

  // ---- the saved file

  List<TimelineItem> seed(OmpSessionFile file) {
    final out = _Out(this, _source('history'), null, DateTime.now());
    _partial = file.partial;
    for (final entry in file.entries) {
      _entry(out, entry);
    }
    _selection = _selected(file.model, file.thinkingLevel);
    // The run's own frames, read next, tell which of these still go on.
    for (final MapEntry(key: id, value: call) in _calls.entries) {
      if (_ended.contains(id)) continue;
      final meta = _metas['t:$id'];
      if (meta == null) continue;
      out.items[meta.id] = ompTool(
        meta,
        call.name,
        call.input,
        status: ItemStatus.interrupted,
      );
    }
    return List.unmodifiable(out.items.values);
  }

  /// Tokens, cost and context of the conversation so far.
  UsageObservation? usage(DateTime at) {
    if (_spent.isEmpty && _contextUsed == null) return null;
    // Keep any missing component null rather than folding absent fields to 0.
    num? sum(num? Function(TokenBreakdown) part) {
      if (_spent.isEmpty) return null;
      var total = 0.0;
      for (final spent in _spent.values) {
        final tokens = spent.$1;
        final value = tokens == null ? null : part(tokens);
        if (value == null || !value.isFinite) return null;
        total += value.toDouble();
      }
      return total.isFinite ? total : null;
    }

    final costs = _spent.values.map((s) => s.$2).nonNulls;
    return UsageObservation(
      id: 'session:${session.nativeId}',
      owner: SessionOwner(session),
      scope: const OpenValue.known(UsageScope.session),
      source: const OpenValue.known(UsageSource.native),
      observedAt: at,
      cumulative: true,
      partial: _partial,
      tokens: _spent.isEmpty
          ? null
          : TokenBreakdown(
              input: sum((t) => t.input),
              output: sum((t) => t.output),
              reasoning: sum((t) => t.reasoning),
              cacheRead: sum((t) => t.cacheRead),
              cacheWrite: sum((t) => t.cacheWrite),
            ),
      cost: costs.isEmpty
          ? null
          : Cost(
              amount: costs.reduce((a, b) => a + b),
              currency: 'USD',
              cumulative: true,
              partial: _partial,
            ),
      context: _contextUsed == null
          ? null
          : ContextMeter(
              used: _contextUsed,
              limit: contextLimit,
              measurement: const OpenValue.known(ContextMeasurement.measured),
              modelId: _selection.modelId,
              modelProviderId: _selection.modelProviderId,
            ),
      provenance: _source('usage'),
    );
  }

  int? _contextUsed;

  void _entry(_Out out, Json entry) {
    final message = object(entry['message']);
    switch (entry['type']) {
      case 'message':
        _message(out, message);
      case 'custom_message':
        if (entry['display'] != false) _custom(out, entry);
      case 'compaction':
        _compaction(out, entry);
      case 'branch_summary':
        final text = nonempty(entry['summary']);
        if (text != null) _notice(out, 'b:${ompTextKey(text)}', text);
      case 'model_usage':
        final id = nonempty(entry['id']);
        final usage = entry['usage'];
        if (id != null) _spent[id] = (ompTokens(usage), ompCost(usage));
    }
  }

  // ---- the frames of the run

  List<SessionEvent> project(
    Json frame, {
    bool sent = false,
    required StreamPosition Function() next,
    required DateTime receivedAt,
  }) {
    final type = nonempty(frame['type']) ?? 'unknown';
    final out = _Out(this, _source(type), next, receivedAt);
    final before = _state;
    if (sent) {
      _command(out, type, frame);
    } else {
      _frame(out, type, frame);
    }
    if (_state != before) out.execution(_state, _last);
    return out.events;
  }

  /// Drops a pending selection command whose transport write did not succeed.
  void cancelSelection(String id) {
    _pendingSelection.remove(id);
    _selectionReplies.remove(id);
  }

  /// Drains correlated `set_model` / `set_thinking_level` reply outcomes.
  Map<String, bool> drainSelectionReplies() {
    if (_selectionReplies.isEmpty) return const {};
    final out = Map<String, bool>.of(_selectionReplies);
    _selectionReplies.clear();
    return out;
  }

  /// Closes what waits for an answer, once the run is gone.
  List<SessionEvent> closed({
    required StreamPosition Function() next,
    required DateTime receivedAt,
  }) {
    final out = _Out(this, _source('exit'), next, receivedAt);
    final before = _state;
    for (final id in _pending.keys.toList()) {
      _resolve(out, id, null);
    }
    // Never mark un-echoed commands returned on a hard exit: only an explicit
    // native queue-return reply proves a prompt was not persisted or consumed.
    if (before != ExecutionKind.idle) {
      _last = const ExecutionOutcome(
        OpenValue.known(ExecutionOutcomeKind.interrupted),
      );
    }
    _outstanding.clear();
    _working = _interrupting = _compacting = false;
    for (final MapEntry(key: id, value: call) in _calls.entries) {
      if (!_ended.add(id)) continue;
      if (_metas['t:$id'] case final meta?) {
        out.upsert(
          ompTool(meta, call.name, call.input, status: ItemStatus.interrupted),
        );
      }
    }
    if (_state != before) out.execution(_state, _last);
    return out.events;
  }

  /// Current canonical execution state projected for this run.
  ExecutionKind get executionKind => _state;

  ExecutionKind get _state {
    if (_pending.isNotEmpty) {
      return _pending.values.any((i) => i.request.choices.isEmpty)
          ? ExecutionKind.waitingForInput
          : ExecutionKind.waitingForApproval;
    }
    if (settled) return ExecutionKind.idle;
    return _interrupting ? ExecutionKind.interrupting : ExecutionKind.running;
  }

  void _command(_Out out, String type, Json frame) {
    final id = nonempty(frame['id']);
    switch (type) {
      case 'prompt':
        if (id == null || _sent.containsKey(id)) return;
        _sent[id] = nonempty(frame['message']) ?? '';
        _outstanding.add(id);
        _unseen.add(id);
        _interrupting = _outcomeShown = false;
      case 'abort' || 'abort_and_restore_queue':
        _interrupting = !settled;
      case 'extension_ui_response':
        if (id != null) _resolve(out, id, frame);
      case 'set_model':
        if (id != null) {
          _pendingSelection[id] = (
            command: 'set_model',
            provider: nonempty(frame['provider']),
            modelId: nonempty(frame['modelId']),
            level: null,
          );
        }
      case 'set_thinking_level':
        if (id != null) {
          _pendingSelection[id] = (
            command: 'set_thinking_level',
            provider: null,
            modelId: null,
            level: nonempty(frame['level']),
          );
        }
    }
  }

  void _frame(_Out out, String type, Json frame) {
    switch (type) {
      case 'response':
        _response(out, frame);
      case 'agent_start':
        _working = true;
        _outcomeShown = false;
      case 'session_settled':
        // One that belongs to earlier work may come after the next prompt.
        if (_outstanding.isEmpty) _settle();
      case 'prompt_result':
        _promptResult(out, frame);
      case 'message_start':
        final message = object(frame['message']);
        final at = ompMillis(message['timestamp']);
        final id = nonempty(frame['messageId']);
        if (message['role'] == 'assistant' && at != null && id != null) {
          _messages[id] = at;
          _speaking = (at, message);
        }
      case 'message_update':
        _update(out, frame);
      case 'message_end':
        _message(out, object(frame['message']), live: true);
      case 'tool_execution_start':
        _tool(out, frame, frame['args'], ItemStatus.streaming);
      case 'tool_execution_update':
        _tool(
          out,
          frame,
          frame['args'],
          ItemStatus.streaming,
          object(frame['partialResult']),
        );
      case 'tool_execution_end':
        _toolEnd(out, frame, object(frame['result']));
      case 'extension_ui_request':
        _dialog(out, frame);
      case 'command_output':
        final text = nonempty(frame['text']);
        if (text == null) return;
        for (final id in _unseen.toList()) {
          if (_sent[id]!.startsWith('/')) _ranLocally(out, id);
        }
        _notice(out, 'n:$runId:${out.key}', text);
      case 'notice':
        final text = nonempty(frame['message']);
        if (text == null || frame['level'] == 'info') return;
        _notice(out, 'n:${ompTextKey(text)}', text);
      case 'manual_compaction_start' || 'auto_compaction_start':
        _compacting = true;
      case 'manual_compaction_end' || 'auto_compaction_end':
        _compacting = false;
        _compaction(
          out,
          object(frame['result']),
          trigger: type.startsWith('auto')
              ? CompactionTrigger.automatic
              : CompactionTrigger.requested,
        );
    }
  }

  void _settle() {
    _working = _interrupting = false;
  }

  void _response(_Out out, Json frame) {
    final id = nonempty(frame['id']);
    final failed = frame['success'] != true;
    final data = object(frame['data']);
    if (id != null && _sent.containsKey(id)) {
      if (_finished.contains(id)) return;
      if (failed) {
        _finished.add(id);
        _outstanding.remove(id);
        final error = ompError(nonempty(frame['error']));
        _last = ExecutionOutcome(
          const OpenValue.known(ExecutionOutcomeKind.failed),
          error: error,
        );
        if (_unseen.contains(id)) {
          _fate(id, OmpPromptFate.refused);
        } else {
          _outcome(out, 'o:$id', OutcomeKind.failed, error);
        }
      } else if (data['agentInvoked'] == false) {
        _finished.add(id);
        _outstanding.remove(id);
        _ranLocally(out, id);
      }
      return;
    }
    final pendingReq = id == null ? null : _pendingSelection.remove(id);
    if (id != null &&
        pendingReq != null &&
        (frame['command'] == null || frame['command'] == pendingReq.command)) {
      final req = pendingReq;
      if (failed) {
        _selectionReplies[id] = false;
        return;
      }
      _selectionReplies[id] = true;
      if (req.level != null || frame['command'] == 'set_thinking_level') {
        final level =
            nonempty(data['level'] ?? data['thinkingLevel']) ?? req.level;
        if (level != null) {
          _selection = Selection(
            modelProviderId: _selection.modelProviderId,
            modelId: _selection.modelId,
            effort: level,
            modelVariant: level,
          );
          final next = _selection;
          out.add((meta) => SelectionChanged(meta: meta, selection: next));
        }
      } else {
        final model = object(data['model'] ?? data);
        final provider = nonempty(model['provider']) ?? req.provider;
        final modelId =
            nonempty(model['id'] ?? model['modelId']) ?? req.modelId;
        if (provider != null && modelId != null) {
          _selection = Selection(
            modelProviderId: provider,
            modelId: modelId,
            effort: _selection.effort,
            modelVariant: _selection.modelVariant,
          );
          final next = _selection;
          out.add((meta) => SelectionChanged(meta: meta, selection: next));
        }
      }
      return;
    }
    if (failed) return;
    switch (frame['command']) {
      case 'abort_and_restore_queue':
        for (final kept in [
          ...objects(data['steering']),
          ...objects(data['followUp']),
        ]) {
          final id = _match(ompRestoredText(kept));
          if (id != null) _fate(id, OmpPromptFate.returned);
        }
      case 'get_state':
        _stateRead(out, data);
      case 'set_model':
        final model = object(data['model'] ?? data);
        final provider = nonempty(model['provider']);
        final modelId = nonempty(model['id'] ?? model['modelId']);
        if (provider != null && modelId != null) {
          _selection = Selection(
            modelProviderId: provider,
            modelId: modelId,
            effort: _selection.effort,
            modelVariant: _selection.modelVariant,
          );
          final next = _selection;
          out.add((meta) => SelectionChanged(meta: meta, selection: next));
        }
      case 'set_thinking_level':
        final level = nonempty(data['level'] ?? data['thinkingLevel']);
        if (level != null) {
          _selection = Selection(
            modelProviderId: _selection.modelProviderId,
            modelId: _selection.modelId,
            effort: level,
            modelVariant: level,
          );
          final next = _selection;
          out.add((meta) => SelectionChanged(meta: meta, selection: next));
        }
    }
  }

  void _stateRead(_Out out, Json data) {
    final id = nonempty(data['sessionId']);
    if (id != null) _movedTo = id == session.nativeId ? null : id;
    final model = object(data['model']);
    final provider = nonempty(model['provider']);
    final modelId = nonempty(model['id']);
    if (provider != null && modelId != null) {
      final level = nonempty(data['configuredThinkingLevel']);
      final next = _selected(
        '$provider/$modelId',
        level ?? nonempty(data['thinkingLevel']),
      );
      if (next.modelId != _selection.modelId ||
          next.modelProviderId != _selection.modelProviderId ||
          next.effort != _selection.effort) {
        _selection = next;
        out.add((meta) => SelectionChanged(meta: meta, selection: next));
      }
    }
    final context = object(data['contextUsage']);
    contextLimit = count(context['contextWindow']) ?? contextLimit;
    final used = count(context['tokens']);
    if (used != null) _contextUsed = used;
    out.usage();
  }

  static Selection _selected(String? model, String? level) {
    final cut = model?.indexOf('/') ?? -1;
    if (cut <= 0 || cut == model!.length - 1) return Selection(effort: level);
    return Selection(
      modelProviderId: model.substring(0, cut),
      modelId: model.substring(cut + 1),
      effort: level,
    );
  }

  // ---- prompts

  static CommandId? commandOf(String rpcId) =>
      rpcId.startsWith(ompPromptPrefix) && rpcId.length > ompPromptPrefix.length
      ? CommandId(rpcId.substring(ompPromptPrefix.length))
      : null;

  /// The unseen prompt that [text] is, the oldest first.
  String? _match(String text) =>
      _unseen.where((id) => _sent[id] == text).firstOrNull;

  void _fate(String id, OmpPromptFate fate) {
    _unseen.remove(id);
    if (commandOf(id) case final command?) {
      _fates.putIfAbsent(command, () => fate);
    }
  }

  void _promptResult(_Out out, Json frame) {
    final id = nonempty(frame['id']);
    final status = frame['status'];
    if (id != null && _finished.add(id)) {
      final failed = status == 'error';
      final failure = object(frame['error']);
      final error = failed
          ? ompError(
              nonempty(failure['message']),
              httpStatus: failure['httpStatus'],
              retryable: failure['retryable'] == true,
            )
          : null;
      _last = ExecutionOutcome(
        OpenValue.known(switch (status) {
          'completed' => ExecutionOutcomeKind.succeeded,
          'aborted' => ExecutionOutcomeKind.interrupted,
          'error' => ExecutionOutcomeKind.failed,
          _ => ExecutionOutcomeKind.unknown,
        }),
        error: error,
      );
      if (_unseen.contains(id)) {
        if (status == 'aborted') {
          _fate(id, OmpPromptFate.returned);
        } else if (failed) {
          _fate(id, OmpPromptFate.refused);
        } else {
          _ranLocally(out, id);
        }
      }
      if (failed && !_outcomeShown) {
        _outcome(out, 'o:$id', OutcomeKind.failed, error);
      }
    }
    _outstanding.remove(id);
    if (frame['sessionSettled'] == true && _outstanding.isEmpty) _settle();
  }

  /// A command omp ran by itself: it never enters omp's conversation, but the
  /// person wrote it and sees its answer.
  void _ranLocally(_Out out, String id) {
    if (!_unseen.contains(id)) return;
    _fate(id, OmpPromptFate.delivered);
    out.upsert(
      ompUser(
        _meta(out, 'u:$id', ItemStatus.completed),
        _sent[id],
        commandId: commandOf(id),
      ),
    );
  }

  // ---- messages

  (int, Json)? _speaking;

  void _message(_Out out, Json message, {bool live = false}) {
    final at = ompMillis(message['timestamp']);
    if (at == null) return;
    switch (message['role']) {
      case 'user':
        _user(out, at, message, live: live);
      case 'assistant':
        _assistant(out, at, message);
      case 'toolResult':
        _toolEnd(out, message, message);
      case 'custom':
        if (message['display'] != false) _custom(out, message);
    }
  }

  void _user(_Out out, int at, Json message, {required bool live}) {
    final key = 'u:$at';
    final known = _metas.containsKey(key);
    _turn = key;
    String? prompt;
    if (live && message['attribution'] != 'agent') {
      prompt = _match(ompText(message['content']));
      if (prompt != null) _fate(prompt, OmpPromptFate.delivered);
    }
    if (known && prompt == null) return;
    out.upsert(
      ompUser(
        _meta(out, key, ItemStatus.completed, message: {'timestamp': at}),
        message['content'],
        commandId: prompt == null ? null : commandOf(prompt),
      ),
    );
  }

  void _assistant(_Out out, int at, Json message) {
    final stop = nonempty(message['stopReason']);
    final status = switch (stop) {
      'aborted' => ItemStatus.interrupted,
      'error' => ItemStatus.failed,
      _ => ItemStatus.completed,
    };
    var calls = false;
    for (final (index, block) in objects(message['content']).indexed) {
      final key = 'a:$at:$index';
      _streams.remove(key);
      switch (block) {
        case {'type': 'text', 'text': final String text}:
          if (text.isEmpty && !_metas.containsKey(key)) continue;
          out.upsert(
            AssistantText(
              meta: _meta(out, key, status, message: message, fresh: true),
              text: text,
              complete: true,
            ),
          );
        case {'type': 'thinking', 'thinking': final String text}:
          if (text.trim().isEmpty && !_metas.containsKey(key)) continue;
          final started = ompTime(at);
          final took = count(block['duration']);
          out.upsert(
            Reasoning(
              meta: _meta(out, key, status, message: message, fresh: true),
              text: text,
              complete: true,
              started: took == null ? null : started,
              completed: took == null
                  ? null
                  : started?.add(Duration(milliseconds: took)),
            ),
          );
        case {
          'type': 'toolCall',
          'id': final String id,
          'name': final String name,
        }:
          calls = true;
          _call(out, id, name, block['arguments'], message);
      }
    }
    _complete.add(at);
    final usage = message['usage'];
    final tokens = ompTokens(usage);
    if (tokens != null) {
      _spent['$at'] = (tokens, ompCost(usage));
      _contextUsed =
          ((tokens.input ?? 0) +
                  (tokens.cacheRead ?? 0) +
                  (tokens.cacheWrite ?? 0))
              .toInt();
      out.usage();
    }
    final outcome = switch (stop) {
      'aborted' => OutcomeKind.interrupted,
      'error' => OutcomeKind.failed,
      'stop' || 'length' when !calls => OutcomeKind.succeeded,
      _ => null,
    };
    if (outcome == null) return;
    _outcome(
      out,
      'o:$at',
      outcome,
      outcome == OutcomeKind.failed
          ? ompError(
              nonempty(message['errorMessage']),
              httpStatus: message['errorStatus'],
            )
          : null,
      reason: stop,
      message: message,
    );
  }

  void _outcome(
    _Out out,
    String key,
    OutcomeKind kind,
    ErrorInfo? error, {
    String? reason,
    Json? message,
  }) {
    _outcomeShown = true;
    out.upsert(
      TurnOutcome(
        meta: _meta(out, key, switch (kind) {
          OutcomeKind.succeeded => ItemStatus.completed,
          OutcomeKind.failed => ItemStatus.failed,
          OutcomeKind.interrupted => ItemStatus.interrupted,
        }, message: message),
        kind: OpenValue.known(kind),
        error: error,
        reason: reason,
      ),
    );
  }

  /// A piece of a message still being written. Its first frame may already
  /// show text that the pieces repeat, so only the pieces count.
  void _update(_Out out, Json frame) {
    final at = _messages[frame['messageId']];
    if (at == null || _complete.contains(at)) return;
    final event = object(frame['assistantMessageEvent']);
    final index = count(event['contentIndex']);
    if (index == null) return;
    final kind = nonempty(event['type']) ?? '';
    final message = _speaking?.$1 == at ? _speaking!.$2 : null;
    if (kind == 'toolcall_end') {
      final call = object(event['toolCall']);
      final id = nonempty(call['id']), name = nonempty(call['name']);
      if (id != null && name != null) {
        _call(out, id, name, call['arguments'], message);
      }
      return;
    }
    final delta = event['delta'];
    if (delta is! String || delta.isEmpty) return;
    final reasoning = kind == 'thinking_delta';
    if (!reasoning && kind != 'text_delta') return;
    final key = 'a:$at:$index';
    final written = _streams[key];
    if (written != null) {
      written.write(delta);
      final meta = _metas[key]!;
      out.add(
        (event) => ItemDelta(
          meta: event,
          itemId: meta.id,
          generation: meta.generation,
          field: OpenValue.known(
            reasoning ? DeltaField.reasoning : DeltaField.text,
          ),
          text: delta,
        ),
      );
      return;
    }
    _streams[key] = StringBuffer(delta);
    final meta = _meta(out, key, ItemStatus.streaming, message: message);
    out.upsert(
      reasoning
          ? Reasoning(meta: meta, text: delta, complete: false)
          : AssistantText(meta: meta, text: delta, complete: false),
    );
  }

  // ---- tools

  void _call(_Out out, String id, String name, Object? input, Json? message) {
    _calls[id] = (name: name, input: input);
    if (_ended.contains(id) || _metas.containsKey('t:$id')) return;
    out.upsert(
      ompTool(
        _meta(out, 't:$id', ItemStatus.pending, message: message),
        name,
        input,
        status: ItemStatus.pending,
      ),
    );
  }

  void _tool(
    _Out out,
    Json frame,
    Object? input,
    ItemStatus status, [
    Json? result,
  ]) {
    final id = nonempty(frame['toolCallId']);
    // A call that went to the background still reports, after its end.
    if (id == null || _ended.contains(id)) return;
    final name = nonempty(frame['toolName']) ?? _calls[id]?.name ?? 'unknown';
    _calls[id] = (name: name, input: input ?? _calls[id]?.input);
    out.upsert(
      ompTool(
        _meta(out, 't:$id', status),
        name,
        _calls[id]!.input,
        status: status,
        result: result,
      ),
    );
  }

  void _toolEnd(_Out out, Json frame, Json result) {
    final id = nonempty(frame['toolCallId']);
    if (id == null) return;
    final name = nonempty(frame['toolName']) ?? _calls[id]?.name ?? 'unknown';
    // The frame of the end and the message after it say the same.
    if (!_ended.add(id)) return;
    final status = ompToolStatus(result, isError: frame['isError'] == true);
    out.upsert(
      ompTool(
        _meta(out, 't:$id', status),
        name,
        _calls[id]?.input,
        status: status,
        result: result,
      ),
    );
  }

  // ---- notices

  void _custom(_Out out, Json message) {
    final type = nonempty(message['customType']) ?? 'custom';
    final text = ompText(message['content']);
    if (text.trim().isEmpty) return;
    final key = 'c:$type:${ompTextKey(text)}';
    if (_metas.containsKey(key)) return;
    out.upsert(ompCustom(_meta(out, key, ItemStatus.completed), type, message));
  }

  void _notice(_Out out, String key, String text) {
    if (_metas.containsKey(key)) return;
    out.upsert(
      Notice(
        meta: _meta(out, key, ItemStatus.completed),
        kind: const OpenValue.known(NoticeKind.system),
        text: safeText(text, ompOutputLimit),
      ),
    );
  }

  void _compaction(_Out out, Json result, {CompactionTrigger? trigger}) {
    final text = nonempty(result['summary']);
    if (text == null) return;
    final key = 'k:${ompTextKey(text)}';
    if (_metas.containsKey(key)) return;
    out.upsert(
      Notice(
        meta: _meta(out, key, ItemStatus.completed),
        kind: const OpenValue.known(NoticeKind.compaction),
        text: safeText(text, ompOutputLimit),
        compaction: CompactionInfo(
          trigger: trigger == null ? null : OpenValue.known(trigger),
        ),
      ),
    );
    _contextUsed = count(result['tokensAfter']) ?? _contextUsed;
  }

  // ---- requests

  void _dialog(_Out out, Json frame) {
    if (ompClosedDialog(frame) case final target?) {
      _resolve(out, target, null);
      return;
    }
    final ask = OmpInteraction.parse(
      frame,
      session: session,
      runId: runId,
      call: (id) => _calls[id],
    );
    if (ask == null ||
        _pending.containsKey(ask.dialogId) ||
        _answered.contains(ask.dialogId)) {
      return;
    }
    _pending[ask.dialogId] = ask;
    out.add((meta) => InteractionOpened(meta: meta, request: ask.request));
  }

  /// [answer] is null when omp closed it.
  void _resolve(_Out out, String id, Json? answer) {
    final ask = _pending.remove(id);
    if (ask == null) return;
    _answered.add(id);
    final cancelled = answer == null || answer['cancelled'] == true;
    out.add(
      (meta) => InteractionResolved(
        meta: meta,
        resolution: InteractionResolution(
          id: ask.request.id,
          owner: ask.request.owner,
          kind: OpenValue.known(
            cancelled
                ? InteractionResolutionKind.cancelled
                : InteractionResolutionKind.elsewhere,
          ),
          resolvedAt: out.receivedAt,
          response: cancelled ? null : ask.responseOf(answer),
        ),
      ),
    );
  }

  // ---- identity

  SourceProvenance _source(String type) => SourceProvenance(
    harness: session.harnessRef,
    version: version,
    nativeType: safeText(type, 200),
  );

  /// The lasting identity of the item [key]: its place is where it was first
  /// seen. [fresh] renews what is known of its message.
  ItemMeta _meta(
    _Out out,
    String key,
    ItemStatus status, {
    Json? message,
    bool fresh = false,
  }) {
    final old = _metas[key];
    if (old != null) {
      final next = fresh ? old.withMessage(_context(key, message)) : old;
      return _metas[key] = next.withStatus(OpenValue.known(status));
    }
    final ordinal = _metas.length;
    final ref = MessageRef(key);
    return _metas[key] = ItemMeta(
      id: ItemId(key),
      generation: key,
      ordinal: ordinal,
      status: OpenValue.known(status),
      source: out.source,
      turnId: _turn == null ? null : TurnId(_turn!),
      anchor: MessageAnchor(
        message: ref,
        orderKey: ordinal.toString().padLeft(16, '0'),
      ),
      message: _context(key, message),
    );
  }

  static MessageContext _context(String key, Json? message) {
    final at = ompMillis(message?['timestamp']);
    final first = message?['ttft'];
    final tokens = ompTokens(message?['usage']);
    final cost = tokens == null ? null : ompCost(message?['usage']);
    return MessageContext(
      message: MessageRef(key),
      created: ompTime(at),
      firstToken: at == null || first is! num ? null : ompTime(at + first),
      completed: ompTime(message?['completedAt']),
      modelId: nonempty(message?['model']),
      modelProviderId: nonempty(message?['provider']),
      tokens: tokens,
      cost: cost == null ? null : Cost(amount: cost, currency: 'USD'),
      finish: nonempty(message?['stopReason']),
    );
  }
}

/// The text of a message that a stop took out of omp's queue.
String ompRestoredText(Json kept) => nonempty(kept['text']) ?? '';

/// Where one frame's events go, or the items of a file.
final class _Out {
  _Out(this.projector, this.source, this.next, this.receivedAt);

  final OmpProjector projector;
  final SourceProvenance source;

  /// Null while a file is read.
  final StreamPosition Function()? next;
  final DateTime receivedAt;
  final events = <SessionEvent>[];
  final items = <ItemId, TimelineItem>{};
  StreamPosition? _first;

  /// A name for this frame that reading the journal again repeats.
  String get key => '${(_first ??= next!()).seq}';

  void add(SessionEvent Function(EventMeta meta) build) {
    final next = this.next;
    if (next == null) return;
    final kept = _first;
    _first = null;
    events.add(
      build(
        EventMeta(
          owner: SessionOwner(projector.session),
          position: kept ?? next(),
          receivedAt: receivedAt,
          source: source,
        ),
      ),
    );
  }

  void upsert(TimelineItem item) {
    if (next == null) {
      items[item.id] = item;
    } else {
      add((meta) => ItemUpserted(meta: meta, item: item));
    }
  }

  void execution(ExecutionKind kind, ExecutionOutcome? last) => add(
    (meta) => ExecutionChanged(
      meta: meta,
      state: ExecutionState(
        kind: OpenValue.known(kind),
        lastOutcome: kind == ExecutionKind.idle ? last : null,
      ),
    ),
  );

  void usage() {
    if (next == null) return;
    final seen = projector.usage(receivedAt);
    if (seen != null) {
      add((meta) => UsageObserved(meta: meta, observation: seen));
    }
  }
}
