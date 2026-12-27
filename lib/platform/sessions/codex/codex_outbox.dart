import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/composer_mentions.dart';
import '../../../shared/sessions/prompt_outbox.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import 'codex_attachments.dart';
import 'codex_servers.dart';
import 'codex_unrestricted.dart';

/// The prompts this device sent to one Codex server.
///
/// Codex does not recognize a message sent twice, so nothing here is ever
/// sent again by itself: a prompt whose answer was lost is looked for under
/// the id it was sent with, and one that never arrived is given back.
final class CodexOutbox implements PromptOutbox {
  CodexOutbox(
    this._server, {
    required this.access,
    PayloadStore? payloads,
    this.blobs,
    Future<List<Json>> Function(SessionRef session, PromptDraft draft)? encode,
    DateTime Function()? now,
    this.onSettled,
    this.settleDelay = const Duration(seconds: 2),
  }) : _payloads = payloads,
       _encode = encode ?? _textOnly,
       _now = now ?? DateTime.now;

  final CodexServer _server;
  final PayloadStore? _payloads;

  /// Where the files of a prompt stay until it is settled.
  final AttachmentBlobRepository? blobs;
  final Future<List<Json>> Function(SessionRef session, PromptDraft draft)
  _encode;
  final DateTime Function() _now;

  /// How long a request cut off by a lost connection may still be on its way
  /// inside the server.
  final Duration settleDelay;

  static const _maxEntries = 50;

  /// One request may carry megabytes of images over a phone's uplink.
  static const _uploadTimeout = Duration(minutes: 5);

  /// What is saved under one key is one list, whoever opened it: the outbox of
  /// a conversation opened again goes on with that of one still sending.
  static final _ledgers = Expando<Map<String, _Ledger>>();
  late final _ledger = switch (_payloads) {
    final store? => (_ledgers[store] ??= {}).putIfAbsent(_key, _Ledger.new),
    _ => _Ledger(),
  };
  List<_Record>? get _records => _ledger.records;
  set _records(List<_Record>? records) => _ledger.records = records;

  /// Called when nothing of the user is under way any more.
  final void Function()? onSettled;

  /// What may be sent, and the way there for all that makes a thread act.
  final CodexUnrestricted access;
  int _working = 0;
  bool get busy => _working > 0;

  Future<T> _work<T>(Future<T> Function() run, {SessionRef? sendsTo}) async {
    _working++;
    try {
      return await (sendsTo == null ? run() : access.following(sendsTo, run));
    } finally {
      if (--_working == 0) onSettled?.call();
    }
  }

  String get _key => 'cw2.codexOutbox.${_server.profile.id}';

  static Future<List<Json>> _textOnly(SessionRef _, PromptDraft draft) async =>
      [
        {'type': 'text', 'text': draft.text},
      ];

  Future<T> _exclusive<T>(Future<T> Function() run) =>
      _ledger.queue.run(_key, run);

  /// Throws a [StateError] when the saved prompts cannot be read; they are
  /// kept, and nothing is sent that could not be recorded beside them.
  Future<List<_Record>> _load() async {
    if (_records case final known?) return known;
    final raw = await _payloads?.read(_key);
    try {
      if (raw == null) {
        // A store that cannot be read answers null as well.
        if (await _payloads?.contains(_key) ?? false) {
          throw const FormatException('Unread.');
        }
        return _records = [];
      }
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

  /// Keeps what is open; settled prompts make room, the oldest first.
  Future<bool> _save(List<_Record> records, {CommandId? writing}) async {
    final kept = [...records];
    bool drop() {
      for (final least in [(_Record r) => r.isOver, (_Record r) => r.isTaken]) {
        // Never the one being written now.
        final at = kept.indexWhere((r) => r.id != writing && least(r));
        if (at >= 0) {
          kept.removeAt(at);
          return true;
        }
      }
      return false;
    }

    while (kept.length > _maxEntries && drop()) {}
    if (kept.length > _maxEntries) return false;
    final store = _payloads;
    while (store != null) {
      final written = await store.write(
        _key,
        jsonEncode({
          'version': 1,
          'entries': [for (final record in kept) record.write()],
        }),
      );
      if (written != PayloadWriteResult.refusedOversized) break;
      if (!drop()) return false;
    }
    final ids = {for (final record in kept) record.id};
    for (final record in _records ?? const <_Record>[]) {
      if (!ids.contains(record.id)) _unpin(record.id);
    }
    _records = kept;
    return true;
  }

  static String _pinOwner(CommandId id) => 'codex-outbox:${id.value}';

  void _unpin(CommandId id) => blobs?.unpin(_pinOwner(id)).ignore();

  static final _digest = RegExp(r'^local:([0-9a-f]{64})$');

  Future<bool> _pin(_Record record) async {
    final digests = [
      for (final file in record.attachments)
        ?_digest.firstMatch(file.content.id)?.group(1),
    ];
    if (digests.isEmpty) return true;
    try {
      await blobs?.pin(_pinOwner(record.id), digests);
      return true;
    } on Object {
      return false;
    }
  }

  /// False when it could not be kept; what is kept stays as it was.
  Future<bool> _store(_Record record) async {
    final records = [...await _load()];
    final at = records.indexWhere((r) => r.id == record.id);
    at < 0 ? records.add(record) : records[at] = record;
    return _save(records, writing: record.id);
  }

  Future<OutboxEntry> _put(_Record record) async {
    // What became of it is true, kept or not: this run remembers it.
    if (!await _store(record)) {
      _records = [
        for (final known in await _load())
          known.id == record.id ? record : known,
      ];
    }
    return _entry(record);
  }

  /// The server a prompt was written for, as it was saved then.
  String get _origin =>
      '${_server.profile.endpoint}#${_server.profile.bindingRevision}';

  OutboxEntry _entry(_Record record) => record.entry(
    record.origin == _origin ? OutboxSource.current : OutboxSource.changed,
  );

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
  }) => _work(
    () => _submit(
      session: session,
      commandId: commandId,
      draft: draft,
      delivery: delivery,
      isCurrent: isCurrent,
    ),
    sendsTo: session,
  );

  Future<OutboxSubmission> _submit({
    required SessionRef session,
    required CommandId commandId,
    required PromptDraft draft,
    required Delivery delivery,
    bool Function()? isCurrent,
  }) async {
    final List<Json> input;
    final _Record record;
    try {
      if (await _exclusive(() => _find(session, commandId)) case final known?) {
        return OutboxSubmission.recorded(_entry(known), sent: false);
      }
      input = await _encode(session, draft);
      await access.settle(session);
      record = _Record(
        session: session,
        id: commandId,
        text: draft.text,
        attachments: draft.attachments,
        mentions: draft.mentions,
        origin: _origin,
        delivery: delivery,
        state: SubmissionKind.sending,
        createdAt: _now(),
        updatedAt: _now(),
        forwarded: draft.forwarded,
      );
      final pinned = await _pin(record);
      // Looked for again: the same prompt may have come twice meanwhile.
      final (known, stored) = await _exclusive(() async {
        final known = await _find(session, commandId);
        return (known, known == null && pinned && await _store(record));
      });
      if (known != null) {
        return OutboxSubmission.recorded(_entry(known), sent: false);
      }
      if (!stored) {
        _unpin(commandId);
        return const OutboxSubmission.refused('notPersisted');
      }
    } on StateError {
      _unpin(commandId);
      return const OutboxSubmission.refused('unreadable');
    } on CodexPromptRefused catch (error) {
      return OutboxSubmission.refused(error.reason);
    }
    if (!(isCurrent?.call() ?? true)) {
      await dismiss(session, commandId, force: true);
      return const OutboxSubmission.refused('cancelledBeforeSend');
    }
    final _Record outcome;
    try {
      outcome = await _send(record, input);
    } on CodexUnsettled {
      await dismiss(session, commandId, force: true);
      return const OutboxSubmission.refused('permissionsUnsettled');
    }
    return OutboxSubmission.recorded(
      await _exclusive(() => _put(outcome)),
      sent: outcome.state != SubmissionKind.rejected,
    );
  }

  /// Throws [CodexUnsettled] when it may not go; then it is nowhere.
  Future<_Record> _send(_Record record, List<Json> input) async {
    final sessions = _server.sessions;
    final session = record.session;
    final turn = sessions.runningTurn(session);
    final thread = {
      'threadId': session.nativeId,
      'clientUserMessageId': record.messageId,
      'input': input,
    };
    final timeout = input.any((part) => part['type'] == 'image')
        ? _uploadTimeout
        : null;
    Future<Json> start() =>
        access.act(session, 'turn/start', thread, timeout: timeout);
    try {
      if (turn == null) {
        await start();
      } else if (record.delivery == Delivery.steer) {
        try {
          await _server.callOnTurn(
            session,
            turn,
            'turn/steer',
            () => access.act(
              session,
              'turn/steer',
              {...thread, 'expectedTurnId': turn},
              turn: turn,
              timeout: timeout,
            ),
          );
        } on CodexCallException catch (error) {
          if (error.failure != CodexCallFailure.refused) rethrow;
          // It ended meanwhile. A refusal took nothing, so the message starts
          // the next turn, once.
          if (sessions.runningTurn(session) == turn) rethrow;
          await start();
        }
      } else {
        await access.act(session, 'thread/queue/add', thread, timeout: timeout);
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
        if (record.session == session) _entry(record),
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
    final _Record? record;
    try {
      record = await _find(session, commandId);
    } on StateError {
      return false;
    }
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
  ) => _work(() => _reconcile(session, commandId));

  Future<OutboxReconciliation> _reconcile(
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
    if (!open) {
      return OutboxReconciliation.recorded(_entry(record), posts: 0);
    }
    if (record.origin != _origin) {
      return const OutboxReconciliation.refused('sourceChanged');
    }
    final found = await _look(record);
    return OutboxReconciliation.recorded(
      await _exclusive(() => _put(found)),
      posts: 0,
    );
  }

  /// Looks for [record] where Codex keeps a message: the conversation, and
  /// its queue. Unchanged when what was seen proves nothing.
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
        return record.as(Delivery.queue).to(SubmissionKind.admitted, _now());
      }
      final items = CodexItems(
        session: record.session,
        version: _server.sessions.version,
      );
      String? cursor;
      var whole = false;
      var running = false;
      // Small pages: one may hold images of many megabytes.
      for (var page = 0; page < 40; page++) {
        final answer = await link.call('thread/turns/list', {
          'threadId': thread,
          'limit': 5,
          'sortDirection': 'desc',
          'itemsView': 'full',
          'cursor': ?cursor,
        });
        final turns = jsonObjects(answer['data']).toList();
        // A turn takes in a message said during it only between two steps.
        if (page == 0 && turns.firstOrNull?['status'] == 'inProgress') {
          running = true;
        }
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
          whole = true;
          break;
        }
      }
      if (!whole || running) return record;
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

  /// [record] as the server's queue has it, files and all; null when it is
  /// not there.
  Future<Json?> _queued(_Record record) async {
    final answer = await _server.link.call('thread/queue/list', {
      'threadId': record.session.nativeId,
    });
    return jsonObjects(answer['data'])
        .where((entry) => entry['clientUserMessageId'] == record.messageId)
        .firstOrNull;
  }

  /// Null when nobody answered whether it is out.
  Future<bool?> _unqueue(_Record record, Json queued) async {
    try {
      final answer = await _server.link.call('thread/queue/delete', {
        'threadId': record.session.nativeId,
        'queuedSubmissionId': queued['id'],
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
  }) => _work(() => _cancel(session, commandId, takeBack));

  Future<OutboxMutation> _cancel(
    SessionRef session,
    CommandId commandId,
    bool takeBack,
  ) async {
    // Nothing is taken out of the queue that could not be given back.
    final fenced = await _change(
      session,
      commandId,
      (record) => record.fenced(takeBack: takeBack, at: _now()),
      again: true,
    );
    if (fenced.refusal case final refusal?) {
      return OutboxMutation.refused(refusal);
    }
    var record = fenced.record!;
    var gone = false;
    try {
      final queued = await _queued(record);
      gone = queued != null && (await _unqueue(record, queued) ?? false);
    } on CodexCallException {
      // Below: the server tells.
    }
    // Else it left the queue first, or an answer was lost.
    record = gone
        ? record.to(SubmissionKind.cancelled, _now())
        : await _look(record);
    return OutboxMutation.recorded(await _exclusive(() => _put(record)));
  }

  @override
  Future<OutboxMutation> switchDelivery(
    SessionRef session,
    CommandId commandId,
    Delivery delivery,
  ) => _work(() => _switch(session, commandId, delivery), sendsTo: session);

  Future<OutboxMutation> _switch(
    SessionRef session,
    CommandId commandId,
    Delivery delivery,
  ) async {
    final _Record? record;
    try {
      record = await _exclusive(() => _find(session, commandId));
    } on StateError {
      return const OutboxMutation.refused('unreadable');
    }
    if (record == null) return const OutboxMutation.refused('unknownCommand');
    if (record.state != SubmissionKind.admitted ||
        record.delivery == delivery) {
      return OutboxMutation.recorded(_entry(record));
    }
    if (delivery != Delivery.steer) {
      return const OutboxMutation.refused('unsupported');
    }
    if (record.origin != _origin) {
      return const OutboxMutation.refused('sourceChanged');
    }
    await access.settle(session);
    final Json? queued;
    try {
      queued = await _queued(record);
    } on CodexCallException {
      return OutboxMutation.recorded(_entry(record));
    }
    final input = jsonObjects(queued?['input']).toList();
    if (queued == null || input.isEmpty) {
      final found = await _look(record);
      final kept = await _change(session, commandId, (_) => found);
      return kept.record == null
          ? OutboxMutation.refused(kept.refusal!)
          : OutboxMutation.recorded(_entry(found));
    }
    // It would only come back, so it stays where it is.
    if (!access.joinable(session)) {
      return OutboxMutation.recorded(_entry(record));
    }
    // Out of the queue first: only a message that left it can be sent as a
    // steer without arriving twice. Cut off in between, it is looked for.
    final moving = await _change(
      session,
      commandId,
      (record) => record.as(delivery).to(SubmissionKind.sending, _now()),
    );
    if (moving.refusal case final refusal?) {
      return OutboxMutation.refused(refusal);
    }
    final out = await _unqueue(record, queued);
    final next = switch (out) {
      true => await _afterQueue(moving.record!, record, input),
      false => await _look(record),
      // Perhaps nobody has it now, so it is not waiting any more.
      null => await _look(
        moving.record!.to(SubmissionKind.uncertain, _now(), reason: 'timeout'),
      ),
    };
    return OutboxMutation.recorded(await _exclusive(() => _put(next)));
  }

  /// Sends [moving], just taken out of the queue. When it may not go, it is
  /// sent once more as the [queued] one it was. One that certainly went nowhere
  /// stays here whole, as not sent, until the user discards it.
  Future<_Record> _afterQueue(
    _Record moving,
    _Record queued,
    List<Json> input,
  ) async {
    try {
      try {
        return await _send(moving, input);
      } on CodexUnsettled {
        await access.settle(queued.session);
        return await _send(queued, input);
      }
    } on CodexUnsettled {
      return queued.to(
        SubmissionKind.rejected,
        _now(),
        reason: 'permissionsUnsettled',
      );
    }
  }

  /// Changes a prompt the server has, as it is at that moment, and saves it;
  /// or says why not. One being cancelled stays so; with [again], it may be
  /// cancelled once more.
  Future<({_Record? record, String? refusal})> _change(
    SessionRef session,
    CommandId id,
    _Record Function(_Record record) change, {
    bool again = false,
  }) => _exclusive(() async {
    ({_Record? record, String? refusal}) no(String refusal) =>
        (record: null, refusal: refusal);
    try {
      final record = await _find(session, id);
      if (record == null) return no('unknownCommand');
      if (record.state != SubmissionKind.admitted ||
          (!again && !record.isTaken)) {
        return no('notPending');
      }
      if (record.origin != _origin) return no('sourceChanged');
      final next = change(record);
      return await _store(next)
          ? (record: next, refusal: null)
          : no('notPersisted');
    } on StateError {
      return no('unreadable');
    }
  });
}

/// The saved prompts of one server.
final class _Ledger {
  final queue = KeySerialExecutor();
  List<_Record>? records;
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
    required this.origin,
    this.attachments = const [],
    this.mentions = const [],
    this.reason,
    this.fence = CancellationFence.none,
    this.takenBack = false,
    this.forwarded = false,
  });

  factory _Record.read(CodexServer server, Json json) => _Record(
    session: server.ref(json['thread']! as String),
    id: CommandId(json['id']! as String),
    text: json['text']! as String,
    origin: json['origin'] as String? ?? '',
    attachments: [
      for (final file in jsonList(json['attachments']))
        ?StagedAttachment.fromJson(file)?.toAttachmentRef(),
    ],
    mentions: decodeMentionRefs(json['mentions']),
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
    'origin': origin,
    if (attachments.isNotEmpty)
      'attachments': [
        for (final file in attachments)
          ?StagedAttachment.fromAttachmentRef(file)?.toJson(),
      ],
    if (mentions.isNotEmpty) 'mentions': encodeMentionRefs(mentions),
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

  /// The server it was written for.
  final String origin;
  final List<AttachmentRef> attachments;
  final List<MentionRef> mentions;
  final Delivery delivery;
  final SubmissionKind state;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? reason;
  final CancellationFence fence;
  final bool takenBack;
  final bool forwarded;

  /// Nothing more can be asked of it.
  bool get isOver =>
      state == SubmissionKind.delivered ||
      (state == SubmissionKind.cancelled && !takenBack);

  /// The server has it, and nobody asked for it back.
  bool get isTaken =>
      state == SubmissionKind.admitted && fence == CancellationFence.none;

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
    origin: origin,
    attachments: attachments,
    mentions: mentions,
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

  OutboxEntry entry(OutboxSource source) => OutboxEntry(
    session: session,
    commandId: id,
    messageId: messageId,
    text: text,
    attachments: attachments,
    mentions: mentions,
    delivery: delivery,
    state: state,
    createdAt: createdAt,
    updatedAt: updatedAt,
    reason: reason,
    fence: fence,
    source: source,
    takenBack: takenBack,
    forwarded: forwarded,
  );
}
