import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/prompt_outbox.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';

/// The local durable side of Claude's UUID-based prompt delivery. An admission
/// is not a delivery: only a matching input in the stream or history settles
/// the row. A cancellation fence always wins over retry.
final class ClaudeOutbox implements PromptOutbox {
  ClaudeOutbox({
    required this.sessions,
    required this.profile,
    required this.store,
    required this.canSend,
    required this.authorize,
    required this.isCurrent,
    required this.queue,
    required this.now,
    this.onRowsChanged,
  });

  final ClaudeSessions sessions;
  final EndpointProfile profile;
  final PayloadStore store;
  final bool Function(SessionRef) canSend;
  final Future<bool> Function(SessionRef) authorize;
  final bool Function() isCurrent;
  final KeySerialExecutor queue;
  final DateTime Function() now;

  /// Tells the lease holder that this session's rows changed, so a pending
  /// row can need a settle even when the stream stays quiet.
  final void Function(SessionRef session)? onRowsChanged;

  void _rowsChanged(SessionRef session) => onRowsChanged?.call(session);

  static const _maxEntries = 24;
  static const _maxChars = 1024 * 1024;

  String _key(SessionRef ref) =>
      'cw2.claudeOutbox.${sha256.convert(utf8.encode('${profile.bindingRevision}|${profile.endpoint}|${ref.storageKey}'))}';

  Future<T> _within<T>(SessionRef ref, Future<T> Function(String key) run) {
    final key = _key(ref);
    return queue.run(key, () => run(key));
  }

  Future<List<_Prompt>> _load(String key) async {
    try {
      final raw = await store.read(key);
      if (raw == null) return [];
      return [
        for (final row in jsonDecode(raw) as List<Object?>)
          _Prompt.read(row as Map<String, Object?>),
      ];
    } on Object {
      throw StateError('Saved prompts are unreadable.');
    }
  }

  Future<bool> _save(String key, List<_Prompt> prompts) async {
    final raw = jsonEncode(prompts.map((p) => p.json).toList());
    return raw.length <= _maxChars &&
        await store.write(key, raw) != PayloadWriteResult.refusedOversized;
  }

  OutboxEntry _entry(SessionRef ref, _Prompt prompt) => OutboxEntry(
    session: ref,
    commandId: prompt.id,
    messageId: prompt.uuid,
    text: prompt.text,
    delivery: Delivery.queue,
    state: prompt.state == SubmissionKind.sending
        ? SubmissionKind.uncertain
        : prompt.state,
    createdAt: prompt.created,
    updatedAt: prompt.updated,
    reason: prompt.reason,
    replays: prompt.replays,
    fence: prompt.fence,
    takenBack: prompt.takenBack,
    source: isCurrent() ? OutboxSource.current : OutboxSource.changed,
  );

  @override
  Future<OutboxSubmission> submit({
    required SessionRef session,
    required CommandId commandId,
    required PromptDraft draft,
    required Delivery delivery,
    bool Function()? isCurrent,
    Future<void>? cancellation,
  }) => _within(session, (key) async {
    if (session.harnessRef != sessions.harness || !canSend(session)) {
      return const OutboxSubmission.refused('unavailable');
    }
    if (draft.attachments.isNotEmpty) {
      return const OutboxSubmission.refused('unsupportedAttachment');
    }
    if (draft.text.trim().isEmpty) {
      return const OutboxSubmission.refused('emptyPrompt');
    }
    if (!await authorize(session)) {
      return const OutboxSubmission.refused('projectTrustRequired');
    }
    final List<_Prompt> rows;
    try {
      rows = await _load(key);
    } on Object {
      return const OutboxSubmission.refused('unreadable');
    }
    final existing = rows.where((p) => p.id == commandId).firstOrNull;
    if (existing != null) {
      return OutboxSubmission.recorded(_entry(session, existing), sent: false);
    }
    if (!canSend(session) || isCurrent?.call() == false) {
      return const OutboxSubmission.refused('cancelledBeforeSend');
    }
    while (rows.length >= _maxEntries) {
      final old = rows.indexWhere((p) => p.terminal && !p.takenBack);
      if (old < 0) return const OutboxSubmission.refused('full');
      rows.removeAt(old);
    }
    final at = now();
    final prompt = _Prompt(commandId, draft.text, at, at);
    rows.add(prompt);
    try {
      if (!await _save(key, rows)) {
        return const OutboxSubmission.refused('full');
      }
    } on Object {
      return const OutboxSubmission.refused('notPersisted');
    }
    if (isCurrent?.call() == false || !this.isCurrent()) {
      prompt
        ..state = SubmissionKind.cancelled
        ..fence = CancellationFence.cancelled;
      await _save(key, rows);
      _rowsChanged(session);
      return OutboxSubmission.recorded(_entry(session, prompt), sent: false);
    }
    final sent = canSend(session);
    if (sent) await _send(session, prompt);
    _observe(session, prompt);
    await _save(key, rows);
    _rowsChanged(session);
    return OutboxSubmission.recorded(_entry(session, prompt), sent: sent);
  });

  Future<void> _send(SessionRef ref, _Prompt prompt) async {
    try {
      final receipt = await sessions.send(ref, prompt.id, text: prompt.text);
      final kind = receipt.state.known;
      final reason = receipt.error?.rawType ?? receipt.reason;
      prompt
        ..state = switch (kind) {
          ReceiptState.accepted ||
          ReceiptState.duplicate => SubmissionKind.admitted,
          ReceiptState.rejected when reason != 'launchFailed' =>
            SubmissionKind.rejected,
          _ => SubmissionKind.uncertain,
        }
        ..reason = reason
        ..updated = now();
    } on Object {
      prompt
        ..state = SubmissionKind.uncertain
        ..updated = now();
    }
  }

  bool _observe(SessionRef ref, _Prompt prompt) {
    if (prompt.terminal) return false;
    final item = sessions.store.peek(ref)?.item(ItemId(prompt.uuid));
    if (item is! UserInput) return false;
    final observed = switch (item.delivery.known) {
      DeliveryState.delivered => SubmissionKind.delivered,
      DeliveryState.cancelled => SubmissionKind.cancelled,
      DeliveryState.queued || DeliveryState.accepted => SubmissionKind.admitted,
      _ => null,
    };
    if (observed == null || observed == prompt.state) return false;
    prompt
      ..state = observed
      ..reason = null
      ..updated = now();
    if (prompt.fence != CancellationFence.none && prompt.terminal) {
      prompt.fence = observed == SubmissionKind.cancelled
          ? CancellationFence.cancelled
          : CancellationFence.settled;
    }
    return true;
  }

  @override
  Future<List<OutboxEntry>> entries(SessionRef session) =>
      _within(session, (key) async {
        final rows = await _load(key);
        return [for (final row in rows) _entry(session, row)];
      });

  @override
  Future<bool> dismiss(SessionRef session, CommandId commandId) =>
      _within(session, (key) async {
        final rows = await _load(key);
        final row = rows.where((p) => p.id == commandId).firstOrNull;
        if (row == null) return false;
        rows.remove(row);
        final saved = await _save(key, rows);
        if (saved) _rowsChanged(session);
        return saved;
      });

  @override
  Future<OutboxReconciliation> reconcile(SessionRef session, CommandId id) =>
      _within(session, (key) async {
        final rows = await _load(key);
        final row = rows.where((p) => p.id == id).firstOrNull;
        if (row == null) return const OutboxReconciliation.refused('notFound');
        final (changed, replayed) = await _reconcile(session, row);
        if (changed) {
          await _save(key, rows);
          _rowsChanged(session);
        }
        return OutboxReconciliation.recorded(
          _entry(session, row),
          posts: replayed ? 1 : 0,
        );
      });

  Future<(bool, bool)> _reconcile(SessionRef session, _Prompt row) async {
    if (_observe(session, row)) return (true, false);
    if (!canSend(session) ||
        row.terminal ||
        row.fence != CancellationFence.none) {
      return (false, false);
    }
    // Even a successful write is unsettled until the CLI journals its UUID.
    // Back off between replays; the same UUID is safe across runs.
    final delay = Duration(seconds: 1 << row.replays.clamp(0, 5).toInt());
    final item = sessions.store.peek(session)?.item(ItemId(row.uuid));
    if ((item is UserInput && item.delivery.known == DeliveryState.queued) ||
        now().difference(row.updated) < delay ||
        !await authorize(session)) {
      return (false, false);
    }
    ++row.replays;
    await _send(session, row);
    _observe(session, row);
    return (true, true);
  }

  Future<({bool changed, bool pending, Duration? wait})> settleWithSchedule(
    SessionRef ref,
  ) => _within(ref, (key) async {
    final rows = await _load(key);
    var dirty = false;
    for (final row in rows) {
      final (changed, _) = await _reconcile(ref, row);
      dirty |= changed;
    }
    if (dirty) await _save(key, rows);
    var pending = false;
    Duration? wait;
    for (final row in rows) {
      if (row.terminal) continue;
      // A cancellation fence stops replays; an untaken-back row has no
      // event to wait for, so it must not keep a settle timer alive.
      if (row.fence != CancellationFence.none && !row.takenBack) continue;
      pending = true;
      final candidate = _waitFor(row);
      if (wait == null || candidate < wait) wait = candidate;
    }
    return (changed: dirty, pending: pending, wait: wait);
  });

  Future<bool> settle(SessionRef ref) async =>
      (await settleWithSchedule(ref)).changed;

  Duration _waitFor(_Prompt row) {
    if (row.fence != CancellationFence.none) return const Duration(seconds: 1);
    final delay = Duration(seconds: 1 << row.replays.clamp(0, 5));
    final remaining = delay - now().difference(row.updated);
    return remaining > const Duration(milliseconds: 10)
        ? remaining
        : const Duration(seconds: 1);
  }

  @override
  bool get cancelsPending => true;
  @override
  bool get steersPending => false;

  @override
  Future<OutboxMutation> cancel(
    SessionRef session,
    CommandId commandId, {
    bool takeBack = false,
  }) => _within(session, (key) async {
    final rows = await _load(key);
    final row = rows.where((p) => p.id == commandId).firstOrNull;
    if (row == null) return const OutboxMutation.refused('notFound');
    _observe(session, row);
    if (row.terminal) {
      await _save(key, rows);
      return OutboxMutation.recorded(_entry(session, row));
    }
    if (!canSend(session) || row.fence != CancellationFence.none) {
      return const OutboxMutation.refused('unavailable');
    }
    row
      ..fence = CancellationFence.uncertain
      ..takenBack = takeBack;
    if (!await _save(key, rows)) {
      return const OutboxMutation.refused('notPersisted');
    }
    _rowsChanged(session);
    if (canSend(session)) {
      await sessions.cancelQueued(session, mintCommandId(), ItemId(row.uuid));
      if (_observe(session, row)) await _save(key, rows);
    }
    return OutboxMutation.recorded(_entry(session, row));
  });

  @override
  Future<OutboxMutation> switchDelivery(
    SessionRef session,
    CommandId commandId,
    Delivery delivery,
  ) async => const OutboxMutation.refused('unavailable');
}

final class _Prompt {
  _Prompt(this.id, this.text, this.created, this.updated);

  factory _Prompt.read(Map<String, Object?> json) =>
      _Prompt(
          CommandId(json['id']! as String),
          json['text']! as String,
          DateTime.parse(json['created']! as String),
          DateTime.parse(json['updated']! as String),
        )
        ..state = SubmissionKind.values.byName(json['state']! as String)
        ..reason = json['reason'] as String?
        ..replays = json['replays']! as int
        ..fence = CancellationFence.values.byName(json['fence']! as String)
        ..takenBack = json['takenBack'] == true;

  final CommandId id;
  final String text;
  final DateTime created;
  DateTime updated;
  SubmissionKind state = SubmissionKind.sending;
  String? reason;
  int replays = 0;
  CancellationFence fence = CancellationFence.none;
  bool takenBack = false;

  String get uuid => claudeMessageUuid(id);
  bool get terminal => switch (state) {
    SubmissionKind.delivered ||
    SubmissionKind.settled ||
    SubmissionKind.cancelled ||
    SubmissionKind.rejected => true,
    _ => false,
  };

  Map<String, Object?> get json => {
    'id': id.value,
    'text': text,
    'created': created.toIso8601String(),
    'updated': updated.toIso8601String(),
    'state': state.name,
    'reason': reason,
    'replays': replays,
    'fence': fence.name,
    'takenBack': takenBack,
  };
}
