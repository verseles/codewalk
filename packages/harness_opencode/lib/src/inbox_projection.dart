import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'attachment_projection.dart';
import 'goal_projection.dart';
import 'item_ids.dart';
import 'notice_text.dart';
import 'version_policy.dart';

enum OpenCodeInboxProjectionFailure {
  malformed,
  unsupportedVersion,
  limitExceeded,
  itemKindMismatch,
  unsupportedValue,
}

/// Contains a finite category, never native content or identifiers.
final class OpenCodeInboxProjectionException implements Exception {
  const OpenCodeInboxProjectionException(this.failure);

  final OpenCodeInboxProjectionFailure failure;

  @override
  String toString() => 'OpenCodeInboxProjectionException(${failure.name})';
}

const _idLimit = 4096;
const _textLimit = 256 * 1024;
const _contextLimit = 1024;
const _safeInteger = 9007199254740991;
const _enqueued = 'session.inbox.enqueued';
const _delivered = 'session.inbox.delivered';
const _cancelled = 'session.inbox.cancelled';
const _deliveryChanged = 'session.inbox.delivery.changed';
const _types = {_enqueued, _delivered, _cancelled, _deliveryChanged};
const _itemTypes = {'user', 'synthetic', 'compaction', 'move'};

/// Projects the four 2.0.22 inbox events without owning a stream or clock.
///
/// Returns an unmodifiable list to reduce in order against the latest
/// [current] state: item upserts first, then a level-set
/// [PendingInputChanged] only when the pending collection changes. Unrelated
/// types, foreign sessions and inbox IDs unknown to [current] return an empty
/// list; nothing is invented from an ID-only frame.
///
/// Following the composer model, a `steer` user prompt becomes a timeline
/// [UserInput] at admission, while queued prompts stay pending until
/// delivered (or switched to steer). A synthetic continuation is a [Notice]
/// from its admission and never pending input (#491). Native history orders
/// user rows by delivery and never contains cancelled input, so this keeps the
/// live order and contents equal to history without moving or deleting rows.
/// Item IDs equal the history projection's IDs. Compaction and move control
/// items are validated and not projected.
///
/// A recognized subagent report retains its display fields. Other metadata,
/// attachment data, names, URIs and move targets stay out of the timeline.
List<SessionEvent> projectOpenCodeInboxEvent(
  Object? value,
  SessionState current, {
  required String sourceVersion,
  required StreamPosition position,
  required DateTime receivedAt,
  OpenCodeInlineMediaSink? onInlineMedia,
}) {
  final stripped = extractOpenCodeInlineMedia(value, onMedia: onInlineMedia);
  final frame = _object(stripped);
  final type = frame['type'];
  if (type is! String) _fail(OpenCodeInboxProjectionFailure.malformed);
  if (!_types.contains(type)) return const [];
  final data = _object(frame['data']);
  final sessionId = _id(data['sessionID'], 'ses');
  final ref = current.ref;
  if (sessionId != ref.nativeId) return const [];
  if (!OpenCodeCompatibility.supportsV2(sourceVersion)) {
    _fail(OpenCodeInboxProjectionFailure.unsupportedVersion);
  }
  for (final part in [
    ref.host.value,
    ref.harness.value,
    ref.nativeId,
    position.id,
    position.epoch,
  ]) {
    _text(part, cap: _idLimit, nonempty: true);
  }
  final nativeId = _id(frame['id'], 'evt_');
  final created = frame['created'];
  if (created is! num || !created.isFinite) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  final durable = _object(frame['durable']);
  if (_id(durable['aggregateID'], 'ses') != sessionId) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  if (_integer(durable['version']) != 1) {
    _fail(OpenCodeInboxProjectionFailure.unsupportedVersion);
  }
  final aggregateSeq = BigInt.from(_integer(durable['seq']));
  final inboxId = _id(data['inboxID'], 'msg_');

  String? itemType;
  String? delivery;
  var text = '';
  var attachments = const <AttachmentRef>[];
  Map<String, Object?>? context;
  var goal = false;
  if (type == _enqueued) {
    final item = _inboxItem(
      _object(data['item']),
      inboxId: inboxId,
      onInlineMedia: onInlineMedia,
    );
    itemType = item.type;
    delivery = item.delivery;
    text = item.text;
    attachments = item.attachments;
    context = item.context;
    goal = item.goal;
  } else if (type == _deliveryChanged) {
    delivery = _delivery(data['delivery']);
  }

  ItemId itemId(String kind, Object discriminator) =>
      ItemId(jsonEncode([ref.storageKey, inboxId, kind, discriminator]));
  final userId = itemId('user', 0);
  final noticeId = itemId('notice', 0);
  final contextId = itemId('unknown', ['context', 'user-context-manifest', 0]);
  TimelineItem? resident(ItemId id) {
    for (final item in current.timeline) {
      if (item.id == id) return item;
    }
    return null;
  }

  final user = resident(userId);
  final notice = resident(noticeId);
  final contextItem = resident(contextId);
  if ((user != null && user is! UserInput) ||
      (notice != null && notice is! Notice) ||
      (contextItem != null && contextItem is! UnknownItem)) {
    _fail(OpenCodeInboxProjectionFailure.itemKindMismatch);
  }
  final residentUser = user as UserInput?;
  PendingInput? pendingEntry;
  for (final entry in current.pending) {
    if (entry.id == userId) pendingEntry = entry;
  }

  final source = SourceProvenance(
    harness: ref.harnessRef,
    version: sourceVersion,
    nativeType: type,
    nativeEventId: nativeId,
    aggregateId: sessionId,
    aggregateSeq: aggregateSeq,
    durability: const OpenValue.known(Durability.durable),
    extra: CanonicalValue({
      'nativeCreated': created,
      'nativeDurableVersion': 1,
      'nativeInboxId': inboxId,
      'inboxItemType': ?itemType,
      'nativeDelivery': ?delivery,
      if (context != null) 'contextNotProjected': true,
    }),
  );
  final eventMeta = EventMeta(
    owner: SessionOwner(ref),
    position: position,
    receivedAt: receivedAt,
    source: source,
  );
  String liveGeneration() => jsonEncode([
    'live',
    ref.storageKey,
    inboxId,
    nativeId,
    position.id,
    position.epoch,
  ]);
  ItemMeta meta(ItemId id, String generation, ItemStatus status) => ItemMeta(
    anchor: openCodeMessageAnchor(inboxId),
    id: id,
    generation: generation,
    status: OpenValue.known(status),
    source: source,
  );
  UserInput userInput(
    String text,
    DeliveryState state, {
    String? generation,
    List<AttachmentRef> attachments = const [],
    UserInput? from,
  }) => UserInput(
    meta: meta(
      userId,
      generation ?? liveGeneration(),
      state == DeliveryState.accepted || state == DeliveryState.queued
          ? ItemStatus.pending
          : ItemStatus.completed,
    ),
    text: text,
    attachments: attachments,
    delivery: OpenValue.known(state),
    confirmed: state == DeliveryState.delivered,
    // The user's message enters the conversation when it is delivered.
    createdAt: state == DeliveryState.delivered && from?.automatic != true
        ? openCodeInstant(created) ?? from?.createdAt
        : from?.createdAt ?? openCodeInstant(created),
    automatic: from?.automatic ?? goal,
  );
  // Only live admissions are open. History rows (delivery unknown) and
  // delivered input are settled and never regress; a cancelled row is
  // replaced by a same-ID re-admission.
  final open = {DeliveryState.accepted, DeliveryState.queued};
  final residentOpen =
      residentUser != null && open.contains(residentUser.delivery.known);
  final residentCancelled =
      residentUser?.delivery.known == DeliveryState.cancelled;
  // A prompt that left the inbox unseen (#611) is settled by a late report,
  // and never opened again.
  final residentUnsettled =
      residentOpen || residentUser?.delivery.known == DeliveryState.uncertain;

  final items = <TimelineItem>[];
  var pending = List<PendingInput>.of(current.pending);
  void removePending() =>
      pending.removeWhere((e) => e.id == userId || e.id == noticeId);
  void putPending(ItemId id, String text, String mode) {
    final entry = PendingInput(
      anchor: openCodeMessageAnchor(inboxId),
      id: id,
      text: text,
      delivery: OpenValue.known(
        mode == 'steer' ? Delivery.steer : Delivery.queue,
      ),
    );
    final at = pending.indexWhere((e) => e.id == id);
    if (at < 0) {
      pending.add(entry);
    } else {
      pending[at] = entry;
    }
  }

  DeliveryState admitted(String mode) =>
      mode == 'steer' ? DeliveryState.accepted : DeliveryState.queued;

  // A synthetic row is a reminder OpenCode adds for the model (the Plan mode
  // notes when the agent switches): a light notice in the timeline from its
  // admission, never input waiting to be sent (#491).
  switch (type) {
    case _enqueued:
      if (itemType == 'compaction' || itemType == 'move') return const [];
      // The goal plugin's instructions to the model are no row (#641).
      if (itemType == 'synthetic' && goal) return const [];
      if (itemType == 'synthetic') {
        // A cancelled reminder admitted again under its ID starts over; a
        // pending or delivered one never regresses.
        if (notice == null || notice.status.known == ItemStatus.interrupted) {
          items.add(
            openCodeSyntheticNotice(
              meta(noticeId, liveGeneration(), ItemStatus.pending),
              ref,
              text,
              _object(_object(data['item'])['payload']),
            ),
          );
        }
        removePending();
      } else if (residentUser != null && !residentOpen && !residentCancelled) {
        // A replayed admission never regresses settled input.
        removePending();
      } else {
        // Only its row keeps what a goal's first message is, and its files.
        if (delivery == 'steer' || goal || residentOpen || residentCancelled) {
          items.add(
            userInput(text, admitted(delivery!), attachments: attachments),
          );
          if (context != null) {
            items.add(
              UnknownItem(
                meta: ItemMeta(
                  id: contextId,
                  anchor: openCodeMessageAnchor(inboxId),
                  generation: liveGeneration(),
                  status: OpenValue<ItemStatus>.unknown('completionUnverified'),
                  source: source,
                ),
                rawType: 'user-context-manifest',
                raw: CanonicalValue(context),
              ),
            );
          }
        }
        putPending(userId, text, delivery!);
      }
    case _deliveryChanged:
      if (pendingEntry == null) return const [];
      putPending(pendingEntry.id, pendingEntry.text, delivery!);
      if (pendingEntry.id == userId) {
        if (residentOpen) {
          if (residentUser.delivery.known != admitted(delivery)) {
            items.add(
              userInput(
                residentUser.text,
                admitted(delivery),
                generation: residentUser.generation,
                attachments: residentUser.attachments,
                from: residentUser,
              ),
            );
          }
        } else if (residentUser == null && delivery == 'steer') {
          items.add(userInput(pendingEntry.text, DeliveryState.accepted));
        }
      }
    case _delivered:
      if (notice is Notice && notice.status.known == ItemStatus.pending) {
        items.add(
          notice.withMeta(
            meta(noticeId, notice.generation, ItemStatus.completed),
          ),
        );
      } else if (residentUnsettled && residentUser != null) {
        items.add(
          userInput(
            residentUser.text,
            DeliveryState.delivered,
            generation: residentUser.generation,
            attachments: residentUser.attachments,
            from: residentUser,
          ),
        );
      } else if (residentUser == null && notice == null) {
        if (pendingEntry == null) return const [];
        items.add(userInput(pendingEntry.text, DeliveryState.delivered));
      }
      removePending();
    case _cancelled:
      if (notice is Notice && notice.status.known == ItemStatus.pending) {
        items.add(
          notice.withMeta(
            meta(noticeId, notice.generation, ItemStatus.interrupted),
          ),
        );
      } else if (residentUnsettled && residentUser != null) {
        items.add(
          userInput(
            residentUser.text,
            DeliveryState.cancelled,
            generation: residentUser.generation,
            attachments: residentUser.attachments,
            from: residentUser,
          ),
        );
      }
      removePending();
  }

  final events = <SessionEvent>[
    for (final item in items) ItemUpserted(meta: eventMeta, item: item),
    if (!_samePending(pending, current.pending))
      PendingInputChanged(meta: eventMeta, items: pending),
  ];
  return List.unmodifiable(events);
}

/// One validated inbox item; shared by the live enqueue and the inbox read.
({
  String type,
  String delivery,
  String text,
  String wireText,
  List<AttachmentRef> attachments,
  Map<String, Object?>? context,
  bool goal,
})
_inboxItem(
  Map<String, Object?> item, {
  required String inboxId,
  OpenCodeInlineMediaSink? onInlineMedia,
}) {
  final type = _text(item['type'], cap: _idLimit);
  if (!_itemTypes.contains(type)) {
    _fail(OpenCodeInboxProjectionFailure.unsupportedValue);
  }
  final delivery = _delivery(item['delivery']);
  final payload = _object(item['payload']);
  var text = '';
  var wireText = '';
  var attachments = const <AttachmentRef>[];
  Map<String, Object?>? context;
  final goal = openCodeIsGoalMessage(payload['metadata']);
  switch (type) {
    case 'user':
      wireText = _text(payload['text'], cap: _textLimit);
      // Enforce existing per-list limits before projection.
      for (final key in const ['files', 'agents', 'skills']) {
        if (!payload.containsKey(key)) continue;
        final entries = payload[key];
        if (entries is! List<Object?>) {
          _fail(OpenCodeInboxProjectionFailure.malformed);
        }
        if (entries.length > _contextLimit) {
          _fail(OpenCodeInboxProjectionFailure.limitExceeded);
        }
      }
      try {
        final projected = projectOpenCodeUserAttachments(
          messageId: inboxId,
          rawText: wireText,
          rawFiles: payload.containsKey('files') ? payload['files'] : null,
          rawMetadata: payload['metadata'],
          rawAgents: payload.containsKey('agents') ? payload['agents'] : null,
          rawSkills: payload.containsKey('skills') ? payload['skills'] : null,
          onInlineMedia: onInlineMedia,
        );
        text = goal ? '' : projected.displayText;
        attachments = projected.attachments;
        context = projected.unprojectedManifest;
      } on OpenCodeAttachmentLimitException {
        _fail(OpenCodeInboxProjectionFailure.limitExceeded);
      } on FormatException {
        _fail(OpenCodeInboxProjectionFailure.malformed);
      }
    case 'synthetic':
      wireText = _text(payload['text'], cap: _textLimit);
      text = wireText;
    case 'move':
      // Validated as declared, then discarded: the target is not projected.
      _object(payload['location']);
      _text(payload['projectID'], cap: _idLimit);
      if (payload.containsKey('subpath')) {
        _text(payload['subpath'], cap: _idLimit);
      }
  }
  return (
    type: type,
    delivery: delivery,
    text: text,
    wireText: wireText,
    attachments: attachments,
    context: context,
    goal: goal,
  );
}

/// One row of `GET /api/session/{id}/inbox` for hydration, with the live
/// producer's identities and admission rules: a steer user prompt is an
/// admitted [UserInput] (plus its attachments and any unprojected context
/// marker) and pending; queued prompts are pending only; a synthetic
/// continuation is a pending [Notice], never pending input (#491); compaction
/// and move rows are validated and yield nothing.
({PendingInput? pending, List<TimelineItem> items, String? wireText})
openCodeInboxRow(
  Object? value,
  SessionRef ref, {
  required String sourceVersion,
  required String generation,
  OpenCodeInlineMediaSink? onInlineMedia,
}) {
  final row = _object(value);
  final inboxId = _id(row['id'], 'msg_');
  if (_id(row['sessionID'], 'ses') != ref.nativeId) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  final created = _object(row['time'])['created'];
  if (created is! num || !created.isFinite) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  final item = _inboxItem(row, inboxId: inboxId, onInlineMedia: onInlineMedia);
  if (item.type == 'compaction' ||
      item.type == 'move' ||
      (item.type == 'synthetic' && item.goal)) {
    return (pending: null, items: const [], wireText: null);
  }
  ItemId itemId(String kind, Object discriminator) =>
      ItemId(jsonEncode([ref.storageKey, inboxId, kind, discriminator]));
  final source = SourceProvenance(
    harness: ref.harnessRef,
    version: sourceVersion,
    nativeType: 'session.inbox.list',
    extra: CanonicalValue({
      'nativeInboxId': inboxId,
      'inboxItemType': item.type,
      'nativeDelivery': item.delivery,
      if (item.context != null) 'contextNotProjected': true,
    }),
  );
  final steer = item.delivery == 'steer';
  final id = itemId(item.type == 'user' ? 'user' : 'notice', 0);
  if (item.type == 'synthetic') {
    return (
      pending: null,
      wireText: item.wireText,
      items: [
        openCodeSyntheticNotice(
          ItemMeta(
            anchor: openCodeMessageAnchor(inboxId),
            id: id,
            generation: generation,
            status: const OpenValue.known(ItemStatus.pending),
            source: source,
          ),
          ref,
          item.text,
          _object(row['payload']),
        ),
      ],
    );
  }
  final pending = PendingInput(
    anchor: openCodeMessageAnchor(inboxId),
    id: id,
    text: item.text,
    delivery: OpenValue.known(steer ? Delivery.steer : Delivery.queue),
  );
  if (item.type != 'user' || (!steer && !item.goal)) {
    return (pending: pending, items: const [], wireText: item.wireText);
  }
  return (
    pending: pending,
    wireText: item.wireText,
    items: [
      UserInput(
        meta: ItemMeta(
          anchor: openCodeMessageAnchor(inboxId),
          id: id,
          generation: generation,
          status: const OpenValue.known(ItemStatus.pending),
          source: source,
        ),
        text: item.text,
        attachments: item.attachments,
        delivery: OpenValue.known(
          steer ? DeliveryState.accepted : DeliveryState.queued,
        ),
        createdAt: openCodeInstant(created),
        automatic: item.goal,
      ),
      if (item.context != null)
        UnknownItem(
          meta: ItemMeta(
            anchor: openCodeMessageAnchor(inboxId),
            id: itemId('unknown', ['context', 'user-context-manifest', 0]),
            generation: generation,
            status: OpenValue<ItemStatus>.unknown('completionUnverified'),
            source: source,
          ),
          rawType: 'user-context-manifest',
          raw: CanonicalValue(item.context!),
        ),
    ],
  );
}

bool _samePending(List<PendingInput> a, List<PendingInput> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i]) &&
        (a[i].id != b[i].id ||
            a[i].text != b[i].text ||
            a[i].delivery.value != b[i].delivery.value ||
            a[i].commandId != b[i].commandId ||
            a[i].anchor != b[i].anchor)) {
      return false;
    }
  }
  return true;
}

String _delivery(Object? value) {
  final result = _text(value, cap: _idLimit);
  if (result != 'steer' && result != 'queue') {
    _fail(OpenCodeInboxProjectionFailure.unsupportedValue);
  }
  return result;
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  return value;
}

int _integer(Object? value) {
  if (value is! num ||
      !value.isFinite ||
      value < 0 ||
      value > _safeInteger ||
      value != value.truncate()) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  return value.toInt();
}

String _id(Object? value, String prefix) {
  final result = _text(value, cap: _idLimit, nonempty: true);
  if (!result.startsWith(prefix)) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  return result;
}

String _text(Object? value, {required int cap, bool nonempty = false}) {
  if (value is! String || (nonempty && value.isEmpty)) {
    _fail(OpenCodeInboxProjectionFailure.malformed);
  }
  _bytes(value, cap);
  return value;
}

void _bytes(String value, int cap) {
  if (value.length > cap) {
    _fail(OpenCodeInboxProjectionFailure.limitExceeded);
  }
  var bytes = 0;
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (++i >= value.length) {
        _fail(OpenCodeInboxProjectionFailure.malformed);
      }
      final low = value.codeUnitAt(i);
      if (low < 0xdc00 || low > 0xdfff) {
        _fail(OpenCodeInboxProjectionFailure.malformed);
      }
      bytes += 4;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      _fail(OpenCodeInboxProjectionFailure.malformed);
    } else {
      bytes += unit < 0x80 ? 1 : (unit < 0x800 ? 2 : 3);
    }
    if (bytes > cap) _fail(OpenCodeInboxProjectionFailure.limitExceeded);
  }
}

Never _fail(OpenCodeInboxProjectionFailure failure) =>
    throw OpenCodeInboxProjectionException(failure);
