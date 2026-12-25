import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/composer_mentions.dart';
import '../../../shared/sessions/prompt_outbox.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../storage/payload_store.dart';
import '../../storage/storage_support.dart';
import 'claude_attachments.dart';

/// The local durable side of Claude's UUID-based prompt delivery. An admission
/// is not a delivery: only a matching input in the stream or history settles
/// the row. A cancellation fence always wins over retry.
final class ClaudeOutbox implements PromptOutbox {
  ClaudeOutbox({
    required this.sessions,
    required this.profile,
    required this.store,
    required this.canSend,
    required this.projectAvailable,
    required this.isCurrent,
    required this.queue,
    required this.now,
    this.onRowsChanged,
    this.blobs,
    this.attachments,
  });

  final ClaudeSessions sessions;
  final EndpointProfile profile;
  final PayloadStore store;
  final bool Function(SessionRef) canSend;
  final Future<bool> Function(SessionRef) projectAvailable;
  final bool Function() isCurrent;
  final KeySerialExecutor queue;
  final DateTime Function() now;
  final AttachmentBlobRepository? blobs;
  final ClaudeAttachments? attachments;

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
    displayText: prompt.displayText,
    attachments: prompt.attachments,
    mentions: prompt.mentions,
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
    if (draft.text.trim().isEmpty && draft.attachments.isEmpty) {
      return const OutboxSubmission.refused('emptyPrompt');
    }
    if (draft.attachments.isNotEmpty && attachments == null) {
      return const OutboxSubmission.refused('unsupportedAttachment');
    }
    if (sessions.liveRun(session) == null && !await projectAvailable(session)) {
      return const OutboxSubmission.refused('projectDirectoryUnavailable');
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
    var wireText = draft.text;
    String? displayText;
    var images = const <_StoredImage>[];
    if (draft.attachments.isNotEmpty) {
      final ClaudePreparedPrompt prepared;
      try {
        prepared = await attachments!.encode(
          draft,
          sessionId: session.nativeId,
        );
      } on ClaudePromptRefused catch (error) {
        return OutboxSubmission.refused(error.reason);
      } on Object {
        return const OutboxSubmission.refused('uploadFailed');
      }
      wireText = prepared.text;
      displayText = draft.text;
      images = [
        for (final image in prepared.images)
          _StoredImage(
            mediaType: image.mediaType,
            sha256: sha256.convert(base64.decode(image.base64Data)).toString(),
          ),
      ];
      if (images.isNotEmpty && blobs == null) {
        return const OutboxSubmission.refused('notPersisted');
      }
      if (wireText.trim().isEmpty && images.isEmpty) {
        return const OutboxSubmission.refused('emptyPrompt');
      }
      if (!canSend(session) || isCurrent?.call() == false) {
        return const OutboxSubmission.refused('cancelledBeforeSend');
      }
    }
    while (rows.length >= _maxEntries) {
      final old = rows.indexWhere((p) => p.terminal && !p.takenBack);
      if (old < 0) return const OutboxSubmission.refused('full');
      _unpin(rows.removeAt(old).id);
    }
    final at = now();
    final prompt = _Prompt(commandId, wireText, at, at)
      ..displayText = displayText
      ..images = images
      ..attachments = draft.attachments
      ..mentions = draft.mentions;
    if (images.isNotEmpty) {
      try {
        await blobs?.pin(_pinOwner(commandId), images.map((i) => i.sha256));
      } on Object {
        return const OutboxSubmission.refused('notPersisted');
      }
    }
    rows.add(prompt);
    try {
      if (!await _save(key, rows)) {
        _unpin(commandId);
        return const OutboxSubmission.refused('full');
      }
    } on Object {
      _unpin(commandId);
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

  static String _pinOwner(CommandId id) => 'claude-outbox:${id.value}';

  void _unpin(CommandId id) => blobs?.unpin(_pinOwner(id)).ignore();

  Future<void> _send(SessionRef ref, _Prompt prompt) async {
    try {
      final images = <ClaudeImage>[];
      for (final stored in prompt.images) {
        final bytes = await blobs?.readBytes(
          stored.sha256,
          maxBytes: ClaudeAttachments.maxBytes,
        );
        if (bytes == null) throw StateError('Missing outbox image');
        images.add(
          ClaudeImage(
            mediaType: stored.mediaType,
            base64Data: base64.encode(bytes),
          ),
        );
      }
      final receipt = await sessions.send(
        ref,
        prompt.id,
        text: prompt.text,
        images: images,
      );
      final kind = receipt.state.known;
      final reason = receipt.error?.rawType ?? receipt.reason;
      final firstAttempt =
          prompt.replays == 0 &&
          prompt.state != SubmissionKind.admitted &&
          prompt.state != SubmissionKind.uncertain;
      prompt
        ..state = switch (kind) {
          ReceiptState.accepted ||
          ReceiptState.duplicate => SubmissionKind.admitted,
          ReceiptState.rejected when reason != 'launchFailed' =>
            SubmissionKind.rejected,
          ReceiptState.unavailable
              // It was read: the prompt is not in it.
              when reason == 'conversationMoved' =>
            SubmissionKind.rejected,
          ReceiptState.unavailable
              when (reason == 'projectDirectoryUnavailable' ||
                      reason == 'conversationUnread') &&
                  firstAttempt =>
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
        if (saved) {
          _rowsChanged(session);
          _unpin(commandId);
        }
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
        (sessions.liveRun(session) == null &&
            !await projectAvailable(session))) {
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

final class _StoredImage {
  const _StoredImage({required this.mediaType, required this.sha256});
  final String mediaType;
  final String sha256;
}

final class _Prompt {
  _Prompt(this.id, this.text, this.created, this.updated);

  factory _Prompt.read(Map<String, Object?> json) {
    final rawAttachments = json['attachments'];
    final rawImages = json['images'];
    return _Prompt(
        CommandId(json['id']! as String),
        json['text']! as String,
        DateTime.parse(json['created']! as String),
        DateTime.parse(json['updated']! as String),
      )
      ..state = SubmissionKind.values.byName(json['state']! as String)
      ..reason = json['reason'] as String?
      ..replays = json['replays']! as int
      ..fence = CancellationFence.values.byName(json['fence']! as String)
      ..takenBack = json['takenBack'] == true
      ..displayText = json['displayText'] as String?
      ..mentions = decodeMentionRefs(json['mentions'])
      ..attachments = [
        for (final value in rawAttachments is List ? rawAttachments : const [])
          if (StagedAttachment.fromJson(value) case final staged?)
            staged.toAttachmentRef(),
      ]
      ..images = [
        for (final value in rawImages is List ? rawImages : const [])
          if (value is Map &&
              value['media_type'] is String &&
              value['sha256'] is String &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(value['sha256']! as String))
            _StoredImage(
              mediaType: value['media_type']! as String,
              sha256: value['sha256']! as String,
            ),
      ];
  }

  final CommandId id;
  final String text;
  final DateTime created;
  DateTime updated;
  SubmissionKind state = SubmissionKind.sending;
  String? reason;
  int replays = 0;
  CancellationFence fence = CancellationFence.none;
  bool takenBack = false;
  String? displayText;
  List<AttachmentRef> attachments = const [];
  List<MentionRef> mentions = const [];
  List<_StoredImage> images = const [];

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
    if (displayText != null) 'displayText': displayText,
    if (attachments.isNotEmpty)
      'attachments': [
        for (final file in attachments)
          ?StagedAttachment.fromAttachmentRef(file)?.toJson(),
      ],
    if (mentions.isNotEmpty) 'mentions': encodeMentionRefs(mentions),
    if (images.isNotEmpty)
      'images': [
        for (final image in images)
          {'media_type': image.mediaType, 'sha256': image.sha256},
      ],
    'created': created.toIso8601String(),
    'updated': updated.toIso8601String(),
    'state': state.name,
    'reason': reason,
    'replays': replays,
    'fence': fence.name,
    'takenBack': takenBack,
  };
}
