import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/prompt_outbox.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import 'codex_attachments.dart';
import 'codex_servers.dart';

/// The prompts this device sent to one Codex server.
///
/// Codex does not recognize a message sent twice, so nothing here is ever
/// sent again by itself: a prompt whose answer was lost is looked for under
/// the id it was sent with, and one that never arrived is given back.
final class CodexOutbox implements PromptOutbox {
  CodexOutbox(
    this._server, {
    PayloadStore? payloads,
    Future<List<Json>> Function(SessionRef session, PromptDraft draft)? encode,
    DateTime Function()? now,
    this.settleDelay = const Duration(seconds: 2),
  }) : _payloads = payloads,
       _encode = encode ?? _textOnly,
       _now = now ?? DateTime.now;

  final CodexServer _server;
  final PayloadStore? _payloads;
  final Future<List<Json>> Function(SessionRef session, PromptDraft draft)
  _encode;
  final DateTime Function() _now;

  /// How long a request cut off by a lost connection may still be on its way
  /// inside the server.
  final Duration settleDelay;

  static const _maxEntries = 100;
  final _queue = KeySerialExecutor();
  List<_Record>? _records;

  String get _key => 'cw2.codexOutbox.${_server.profile.id}';

  static Future<List<Json>> _textOnly(SessionRef _, PromptDraft draft) async =>
      [
        {'type': 'text', 'text': draft.text},
      ];

  Future<T> _exclusive<T>(Future<T> Function() run) => _queue.run(_key, run);

  /// Throws a [StateError] when the saved prompts cannot be read; they are
  /// kept, and nothing is sent that could not be recorded beside them.
  Future<List<_Record>> _load() async {
    if (_records case final known?) return known;
    final raw = await _payloads?.read(_key);
    if (raw == null) return _records = [];
    try {
      final data = jsonDecode(raw);
      if (data case {'version': 1, 'entries': final List<Object?> entries}) {
        return _records = [
          for (final entry in entries)
            // Interrupted while it was being sent: nobody knows.
            _Record.read(_server, entry! as Json).settled(),
        ];
      }
    } on Object {
      // Below.
    }
    throw StateError('Saved prompts are unreadable; preserved.');
  }

  Future<bool> _save(List<_Record> records) async {
    final kept = records.length > _maxEntries
        ? records.sublist(records.length - _maxEntries)
        : records;
    final store = _payloads;
    if (store != null) {
      final written = await store.write(
        _key,
        jsonEncode({
          'version': 1,
          'entries': [for (final record in kept) record.write()],
        }),
      );
      if (written == PayloadWriteResult.refusedOversized) return false;
    }
    _records = kept;
    return true;
  }

  Future<OutboxEntry> _put(_Record record) async {
    final records = [...await _load()];
    final at = records.indexWhere((r) => r.id == record.id);
    at < 0 ? records.add(record) : records[at] = record;
    await _save(records);
    return record.entry;
  }

  Future<_Record?> _find(SessionRef session, CommandId id) async =>
      (await _load())
          .where((r) => r.id == id && r.session == session)
          .firstOrNull;

  // --- sending -------------------------------------------------------------

  @override
  Future<OutboxSubmission> submit({
    required SessionRef session,
    required CommandId commandId,
    required PromptDraft draft,
    required Delivery delivery,
    bool Function()? isCurrent,
    Future<void>? cancellation,
  }) async {
    final List<Json> input;
    final _Record record;
    try {
      if (await _exclusive(() => _find(session, commandId)) case final known?) {
        return OutboxSubmission.recorded(known.entry, sent: false);
      }
      input = await _encode(session, draft);
      record = _Record(
        session: session,
        id: commandId,
        text: draft.text,
        delivery: delivery,
        state: SubmissionKind.sending,
        createdAt: _now(),
        updatedAt: _now(),
        forwarded: draft.forwarded,
      );
      final stored = await _exclusive(() async {
        final records = [...await _load(), record];
        return _save(records);
      });
      if (!stored) return const OutboxSubmission.refused('storage');
    } on StateError {
      return const OutboxSubmission.refused('unreadable');
    } on CodexPromptRefused catch (error) {
      return OutboxSubmission.refused(error.reason);
    }
    if (!(isCurrent?.call() ?? true)) {
      await dismiss(session, commandId, force: true);
      return const OutboxSubmission.refused('cancelled');
    }
    final outcome = await _send(record, input);
    return OutboxSubmission.recorded(
      await _exclusive(() => _put(outcome)),
      sent: outcome.state != SubmissionKind.rejected,
    );
  }

  Future<_Record> _send(_Record record, List<Json> input) async {
    final sessions = _server.sessions;
    final session = record.session;
    final turn = sessions.runningTurn(session);
    final thread = {
      'threadId': session.nativeId,
      'clientUserMessageId': record.messageId,
      'input': input,
    };
    Future<Json> start() => _server.link.call('turn/start', thread);
    try {
      if (turn == null) {
        await start();
      } else if (record.delivery == Delivery.steer) {
        try {
          await _server.callOnTurn(session, turn, 'turn/steer', {
            ...thread,
            'expectedTurnId': turn,
          });
        } on CodexCallException catch (error) {
          if (error.failure != CodexCallFailure.refused) rethrow;
          // It ended meanwhile. A refusal took nothing, so the message starts
          // the next turn, once.
          if (sessions.runningTurn(session) == turn) rethrow;
          await start();
        }
      } else {
        await _server.link.call('thread/queue/add', thread);
      }
      return record.to(SubmissionKind.admitted, _now());
    } on CodexCallException catch (error) {
      return switch (error.failure) {
        CodexCallFailure.refused || CodexCallFailure.unsupported => record.to(
          SubmissionKind.rejected,
          _now(),
          reason: 'Refused',
        ),
        // Never sent.
        CodexCallFailure.disconnected => record.to(
          SubmissionKind.rejected,
          _now(),
          reason: 'Disconnected',
        ),
        CodexCallFailure.unanswered => record.to(
          SubmissionKind.uncertain,
          _now(),
          reason: 'timeout',
        ),
      };
    }
  }

  // --- what became of them -------------------------------------------------

  @override
  Future<List<OutboxEntry>> entries(SessionRef session) => _exclusive(() async {
    var records = await _load();
    final seen = _delivered(session);
    if (records.any((r) => r.session == session && _news(r, seen))) {
      records = [
        for (final record in records)
          record.session == session && _news(record, seen)
              ? record.to(SubmissionKind.delivered, _now())
              : record,
      ];
      await _save(records);
    }
    return [
      for (final record in records)
        if (record.session == session) record.entry,
    ];
  });

  static bool _news(_Record record, Set<String> seen) =>
      record.state != SubmissionKind.delivered &&
      record.state != SubmissionKind.cancelled &&
      seen.contains(record.messageId);

  Set<String> _delivered(SessionRef session) => {
    for (final item
        in _server.sessions.store.peek(session)?.timeline ??
            const <TimelineItem>[])
      if (item is UserInput) ?codexClientIdOf(item.id),
  };

  @override
  Future<bool> dismiss(
    SessionRef session,
    CommandId commandId, {
    bool force = false,
  }) => _exclusive(() async {
    final record = await _find(session, commandId);
    if (record == null) return true;
    if (record.state == SubmissionKind.sending && !force) return false;
    return _save([
      for (final other in await _load())
        if (other.id != commandId) other,
    ]);
  });

  @override
  Future<OutboxReconciliation> reconcile(
    SessionRef session,
    CommandId commandId,
  ) async {
    final _Record? record;
    try {
      record = await _exclusive(() => _find(session, commandId));
    } on StateError {
      return const OutboxReconciliation.refused('unreadable');
    }
    if (record == null) {
      return const OutboxReconciliation.refused('unknownCommand');
    }
    final open =
        record.state == SubmissionKind.uncertain ||
        (record.fence != CancellationFence.none &&
            record.state != SubmissionKind.cancelled &&
            record.state != SubmissionKind.delivered);
    if (!open) return OutboxReconciliation.recorded(record.entry, posts: 0);
    final found = await _look(record);
    return OutboxReconciliation.recorded(
      await _exclusive(() => _put(found)),
      posts: 0,
    );
  }

  /// Looks for [record] where Codex keeps a message: the conversation, and
  /// its queue.
  Future<_Record> _look(_Record record) async {
    final thread = record.session.nativeId;
    try {
      final link = _server.link;
      await link.ready();
      final since = _now().difference(record.updatedAt);
      if (!since.isNegative && since < settleDelay) {
        await Future<void>.delayed(settleDelay - since);
      }
      final queue = codexQueue(
        (await link.call('thread/queue/list', {'threadId': thread}))['data'],
      );
      if (queue.any((e) => codexClientIdOf(e.id) == record.messageId)) {
        return record.to(SubmissionKind.admitted, _now());
      }
      final items = CodexItems(
        session: record.session,
        version: _server.sessions.version,
      );
      String? cursor;
      for (var page = 0; page < 5; page++) {
        final answer = await link.call('thread/turns/list', {
          'threadId': thread,
          'limit': 20,
          'sortDirection': 'desc',
          'itemsView': 'full',
          'cursor': ?cursor,
        });
        final turns = jsonObjects(answer['data']).toList();
        for (final turn in turns) {
          for (final item in items.turnItems(turn)) {
            if (codexClientIdOf(item.id) == record.messageId) {
              return record.to(SubmissionKind.delivered, _now());
            }
          }
        }
        cursor = jsonText(answer['nextCursor']);
        // Nothing older than the prompt itself can hold it.
        final oldest = turns.isEmpty
            ? null
            : jsonSeconds(turns.last['startedAt']);
        if (cursor == null ||
            (oldest?.isBefore(
                  record.createdAt.subtract(const Duration(minutes: 5)),
                ) ??
                false)) {
          break;
        }
      }
      return record.fence == CancellationFence.none
          ? record.to(SubmissionKind.rejected, _now(), reason: 'NotDelivered')
          : record.to(SubmissionKind.cancelled, _now());
    } on CodexCallException {
      return record;
    }
  }

  // --- the queue -----------------------------------------------------------

  @override
  bool get steersPending => true;
  @override
  bool get cancelsPending => true;

  /// The queue's own id of [record], as the conversation shows it now.
  String? _queuedAs(_Record record) {
    for (final entry
        in _server.sessions.store.peek(record.session)?.pending ??
            const <PendingInput>[]) {
      if (codexClientIdOf(entry.id) == record.messageId) {
        return entry.id.value.split('|').last;
      }
    }
    return null;
  }

  Future<List<Json>?> _queuedInput(_Record record) async {
    try {
      final answer = await _server.link.call('thread/queue/list', {
        'threadId': record.session.nativeId,
      });
      return jsonObjects(answer['data'])
          .where((entry) => entry['clientUserMessageId'] == record.messageId)
          .map((entry) => jsonObjects(entry['input']).toList())
          .where((input) => input.isNotEmpty)
          .firstOrNull;
    } on CodexCallException {
      return null;
    }
  }

  Future<bool?> _unqueue(_Record record) async {
    final queued = _queuedAs(record);
    if (queued == null) return false;
    try {
      final answer = await _server.link.call('thread/queue/delete', {
        'threadId': record.session.nativeId,
        'queuedSubmissionId': queued,
      });
      return answer['deleted'] == true;
    } on CodexCallException catch (error) {
      return error.failure == CodexCallFailure.unanswered ? null : false;
    }
  }

  @override
  Future<OutboxMutation> cancel(
    SessionRef session,
    CommandId commandId, {
    bool takeBack = false,
  }) async {
    final record = await _exclusive(() => _find(session, commandId));
    if (record == null) return const OutboxMutation.refused('unknownCommand');
    if (record.state != SubmissionKind.admitted) {
      return const OutboxMutation.refused('notPending');
    }
    var fenced = record.fenced(takeBack: takeBack, at: _now());
    await _exclusive(() => _put(fenced));
    final gone = await _unqueue(fenced);
    if (gone ?? false) {
      fenced = fenced.to(SubmissionKind.cancelled, _now());
    } else {
      // It left the queue first, or the answer was lost: the server tells.
      fenced = await _look(fenced);
    }
    return OutboxMutation.recorded(await _exclusive(() => _put(fenced)));
  }

  @override
  Future<OutboxMutation> switchDelivery(
    SessionRef session,
    CommandId commandId,
    Delivery delivery,
  ) async {
    final record = await _exclusive(() => _find(session, commandId));
    if (record == null) return const OutboxMutation.refused('unknownCommand');
    if (record.state != SubmissionKind.admitted ||
        record.delivery == delivery) {
      return OutboxMutation.recorded(record.entry);
    }
    if (delivery != Delivery.steer) {
      return const OutboxMutation.refused('unsupported');
    }
    // Out of the queue first: only a message that left it can be sent as a
    // steer without arriving twice.
    // Its content is what the queue has, files and all.
    final input = await _queuedInput(record);
    final gone = await _unqueue(record);
    if (gone != true) {
      final found = await _look(record);
      return OutboxMutation.recorded(await _exclusive(() => _put(found)));
    }
    final next = await _send(
      record.as(delivery),
      input ??
          [
            {'type': 'text', 'text': record.text},
          ],
    );
    return OutboxMutation.recorded(await _exclusive(() => _put(next)));
  }
}

final class _Record {
  const _Record({
    required this.session,
    required this.id,
    required this.text,
    required this.delivery,
    required this.state,
    required this.createdAt,
    required this.updatedAt,
    this.reason,
    this.fence = CancellationFence.none,
    this.takenBack = false,
    this.forwarded = false,
  });

  factory _Record.read(CodexServer server, Json json) => _Record(
    session: server.ref(json['thread']! as String),
    id: CommandId(json['id']! as String),
    text: json['text']! as String,
    delivery: Delivery.values.byName(json['delivery']! as String),
    state: SubmissionKind.values.byName(json['state']! as String),
    createdAt: DateTime.parse(json['created']! as String),
    updatedAt: DateTime.parse(json['updated']! as String),
    reason: json['reason'] as String?,
    fence: CancellationFence.values.byName(json['fence']! as String),
    takenBack: json['takenBack'] == true,
    forwarded: json['forwarded'] == true,
  );

  Json write() => {
    'thread': session.nativeId,
    'id': id.value,
    'text': text,
    'delivery': delivery.name,
    'state': state.name,
    'created': createdAt.toUtc().toIso8601String(),
    'updated': updatedAt.toUtc().toIso8601String(),
    'reason': ?reason,
    'fence': fence.name,
    'takenBack': takenBack,
    'forwarded': forwarded,
  };

  final SessionRef session;
  final CommandId id;
  final String text;
  final Delivery delivery;
  final SubmissionKind state;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? reason;
  final CancellationFence fence;
  final bool takenBack;
  final bool forwarded;

  /// What Codex carries with the message, live and in history.
  String get messageId => id.value;

  _Record _copy({
    SubmissionKind? state,
    DateTime? at,
    String? reason,
    Delivery? delivery,
    CancellationFence? fence,
    bool? takenBack,
  }) => _Record(
    session: session,
    id: id,
    text: text,
    delivery: delivery ?? this.delivery,
    state: state ?? this.state,
    createdAt: createdAt,
    updatedAt: at ?? updatedAt,
    reason: reason,
    fence: fence ?? this.fence,
    takenBack: takenBack ?? this.takenBack,
    forwarded: forwarded,
  );

  _Record to(SubmissionKind state, DateTime at, {String? reason}) => _copy(
    state: state,
    at: at,
    reason: reason,
    fence: state == SubmissionKind.cancelled
        ? CancellationFence.cancelled
        : state == SubmissionKind.delivered && fence != CancellationFence.none
        ? CancellationFence.settled
        : null,
  );

  _Record as(Delivery delivery) => _copy(delivery: delivery);

  _Record fenced({required bool takeBack, required DateTime at}) => _copy(
    at: at,
    fence: CancellationFence.requested,
    takenBack: takeBack || takenBack,
  );

  _Record settled() => state == SubmissionKind.sending
      ? _copy(state: SubmissionKind.uncertain, reason: 'restarted')
      : this;

  OutboxEntry get entry => OutboxEntry(
    session: session,
    commandId: id,
    messageId: messageId,
    text: text,
    delivery: delivery,
    state: state,
    createdAt: createdAt,
    updatedAt: updatedAt,
    reason: reason,
    fence: fence,
    source: OutboxSource.current,
    takenBack: takenBack,
    forwarded: forwarded,
  );
}
