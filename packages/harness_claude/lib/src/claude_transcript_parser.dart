import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_images.dart';
import 'claude_items.dart';
import 'claude_json.dart';
import 'claude_protocol.dart';
import 'claude_task_plan.dart';

/// Entries per history page unless the caller asks for another size.
const claudeHistoryPageEntries = 50;

/// Transcripts at or below this size are read in one call; larger ones are
/// read backwards in bounded chunks.
const claudeTranscriptWholeReadLimit = 2 * 1024 * 1024;

/// One transcript line that is a JSON object with a `uuid`.
final class ClaudeTranscriptEntry {
  const ClaudeTranscriptEntry({
    required this.offset,
    required this.json,
    required this.uuid,
  });

  /// Byte offset of the line's first byte in the transcript file.
  final int offset;
  final ClaudeJson json;
  final String uuid;

  String get type => nonempty(json['type']) ?? 'unknown';
  String? get parentUuid => nonempty(json['parentUuid']);
  String? get subtype => nonempty(json['subtype']);
  DateTime? get timestamp {
    final iso = nonempty(json['timestamp']);
    return iso == null ? null : DateTime.tryParse(iso);
  }
}

final class ClaudeTranscriptParse {
  const ClaudeTranscriptParse({
    required this.entries,
    required this.skippedLines,
  });

  final List<ClaudeTranscriptEntry> entries;

  /// Lines that were not JSON objects, such as a truncated last line.
  final int skippedLines;
}

/// Parses transcript bytes into the entries that carry a `uuid`, counting
/// invalid lines instead of throwing.
ClaudeTranscriptParse parseClaudeTranscriptLines(
  List<int> bytes, {
  int baseOffset = 0,
}) {
  final entries = <ClaudeTranscriptEntry>[];
  var skipped = 0;
  var start = 0;
  while (start < bytes.length) {
    var end = start;
    while (end < bytes.length && bytes[end] != 0x0a) {
      end++;
    }
    final offset = baseOffset + start;
    final lineBytes = bytes.sublist(start, end);
    start = end < bytes.length ? end + 1 : end;
    if (lineBytes.isEmpty) continue;
    final text = utf8.decode(lineBytes, allowMalformed: true).trim();
    if (text.isEmpty) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      skipped++;
      continue;
    }
    if (decoded is! ClaudeJson) {
      skipped++;
      continue;
    }
    final uuid = nonempty(decoded['uuid']);
    if (uuid == null) continue;
    entries.add(
      ClaudeTranscriptEntry(offset: offset, json: decoded, uuid: uuid),
    );
  }
  return ClaudeTranscriptParse(entries: entries, skippedLines: skipped);
}

/// The parent a transcript entry links to in the conversation chain: its
/// `parentUuid`, or a compact boundary's `logicalParentUuid`.
String? claudeTranscriptChainParent(ClaudeTranscriptEntry entry) {
  final parent = entry.parentUuid;
  if (parent != null) return parent;
  if (entry.type == 'system' && entry.subtype == 'compact_boundary') {
    // History keeps the conversation the compaction summarized; the live
    // log still holds it and the SDK's chain is only the post-compaction
    // segment because it shows the summary message instead of a notice.
    return nonempty(entry.json['logicalParentUuid']);
  }
  return null;
}

/// Rebuilds the main conversation chain from the newest leaf by `parentUuid`,
/// as the Agent SDK does, including its recovery of parallel tool calls and
/// results left off the branch.
List<ClaudeTranscriptEntry> buildClaudeTranscriptChain(
  List<ClaudeTranscriptEntry> entries,
) {
  if (entries.isEmpty) return const [];
  final byUuid = <String, ClaudeTranscriptEntry>{};
  final entryIndex = <String, int>{};
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    byUuid[entry.uuid] = entry;
    entryIndex[entry.uuid] = i;
  }
  final ordered = byUuid.values.toList();
  final parentUuids = <String>{};
  for (final entry in entries) {
    final parent = entry.parentUuid;
    if (parent != null) parentUuids.add(parent);
  }
  final terminals = entries
      .where((entry) => !parentUuids.contains(entry.uuid))
      .toList();
  final leaves = <ClaudeTranscriptEntry>[];
  for (final terminal in terminals) {
    var current = terminal;
    final seen = <String>{};
    while (true) {
      if (!seen.add(current.uuid)) break;
      if (current.type == 'user' || current.type == 'assistant') {
        leaves.add(current);
        break;
      }
      final parent = claudeTranscriptChainParent(current);
      if (parent == null) break;
      final next = byUuid[parent];
      if (next == null) break;
      current = next;
    }
  }
  if (leaves.isEmpty) return const [];
  final mainLeaves = leaves
      .where(
        (leaf) =>
            leaf.json['isSidechain'] != true &&
            nonempty(leaf.json['teamName']) == null &&
            leaf.json['isMeta'] != true,
      )
      .toList();
  ClaudeTranscriptEntry pickBest(List<ClaudeTranscriptEntry> candidates) {
    var best = candidates.first;
    var bestIndex = entryIndex[best.uuid] ?? -1;
    for (final candidate in candidates.skip(1)) {
      final index = entryIndex[candidate.uuid] ?? -1;
      if (index > bestIndex) {
        best = candidate;
        bestIndex = index;
      }
    }
    return best;
  }

  final leaf = mainLeaves.isNotEmpty ? pickBest(mainLeaves) : pickBest(leaves);
  final chain = <ClaudeTranscriptEntry>[];
  final chainSeen = <String>{};
  ClaudeTranscriptEntry? current = leaf;
  while (current != null) {
    if (!chainSeen.add(current.uuid)) break;
    chain.add(current);
    final parent = claudeTranscriptChainParent(current);
    current = parent == null ? null : byUuid[parent];
  }
  final reversed = chain.reversed.toList();
  return _recoverOrphanedParallelToolResults(
    ordered,
    byUuid,
    reversed,
    chainSeen,
  );
}

String? _assistantMessageId(ClaudeTranscriptEntry entry) {
  if (entry.type != 'assistant') return null;
  final message = object(entry.json['message']);
  return nonempty(message['id']);
}

List<String> _contentBlockIds(
  ClaudeTranscriptEntry entry,
  String blockType,
  String idField,
) {
  final message = object(entry.json['message']);
  final content = message['content'];
  if (content is! List<Object?>) return const [];
  final ids = <String>[];
  for (final block in content) {
    if (block is ClaudeJson && block['type'] == blockType) {
      final id = block[idField];
      if (id is String) ids.add(id);
    }
  }
  return ids;
}

bool _isToolResultEntry(ClaudeTranscriptEntry entry) {
  if (entry.type != 'user') return false;
  final parent = entry.parentUuid;
  if (parent == null) return false;
  final message = object(entry.json['message']);
  final content = message['content'];
  if (content is! List<Object?>) return false;
  return content.any(
    (block) => block is ClaudeJson && block['type'] == 'tool_result',
  );
}

bool _sameWriter(ClaudeTranscriptEntry a, ClaudeTranscriptEntry b) {
  final aSide = a.json['isSidechain'] == true;
  final bSide = b.json['isSidechain'] == true;
  return aSide == bSide && a.json['agentId'] == b.json['agentId'];
}

String _timestampKey(ClaudeTranscriptEntry entry) =>
    entry.json['timestamp'] is String ? entry.json['timestamp']! as String : '';

List<ClaudeTranscriptEntry> _recoverOrphanedParallelToolResults(
  List<ClaudeTranscriptEntry> ordered,
  Map<String, ClaudeTranscriptEntry> byUuid,
  List<ClaudeTranscriptEntry> chain,
  Set<String> seen,
) {
  final orderedIndex = <String, int>{
    for (var i = 0; i < ordered.length; i++) ordered[i].uuid: i,
  };
  final chainAssistants = chain
      .where((entry) => entry.type == 'assistant')
      .toList();
  if (chainAssistants.isEmpty) return chain;
  final anchorByMessageId = <String, ClaudeTranscriptEntry>{};
  for (final entry in chainAssistants) {
    final id = _assistantMessageId(entry);
    if (id != null) anchorByMessageId[id] = entry;
  }
  if (anchorByMessageId.isEmpty) return chain;

  final siblingsByMessageId = <String, List<ClaudeTranscriptEntry>>{};
  final callOwner = <String, ClaudeTranscriptEntry?>{};
  final resultEntries = <ClaudeTranscriptEntry>[];
  for (final entry in ordered) {
    final messageId = _assistantMessageId(entry);
    if (messageId != null) {
      siblingsByMessageId.putIfAbsent(messageId, () => []).add(entry);
      for (final callId in _contentBlockIds(entry, 'tool_use', 'id')) {
        if (!callOwner.containsKey(callId)) {
          callOwner[callId] = entry;
          continue;
        }
        final owner = callOwner[callId];
        final sameResponse =
            owner != null && _assistantMessageId(owner) == messageId;
        callOwner[callId] = sameResponse ? entry : null;
      }
    } else if (_isToolResultEntry(entry)) {
      resultEntries.add(entry);
    }
  }

  final resultsByAssistant = <String, List<ClaudeTranscriptEntry>>{};
  void indexResult(ClaudeTranscriptEntry result, String key) =>
      resultsByAssistant.putIfAbsent(key, () => []).add(result);
  for (final result in resultEntries) {
    final parent = result.parentUuid;
    if (parent != null) indexResult(result, parent);
    final source = result.json['sourceToolAssistantUUID'];
    if (source is String && byUuid[source] != null) {
      if (_sameWriter(result, byUuid[source]!)) indexResult(result, source);
    }
    for (final callId in _contentBlockIds(
      result,
      'tool_result',
      'tool_use_id',
    )) {
      final owner = callOwner[callId];
      if (owner != null && _sameWriter(result, owner)) {
        indexResult(result, owner.uuid);
      }
    }
  }

  Set<String>? answeredOnChain;
  Map<String, int>? filePosition;
  final processed = <String>{};
  final inserts = <String, List<ClaudeTranscriptEntry>>{};
  for (final assistant in chainAssistants) {
    final messageId = _assistantMessageId(assistant);
    if (messageId == null || !processed.add(messageId)) continue;
    final group = siblingsByMessageId[messageId] ?? [assistant];
    final memberUuids = {for (final member in group) member.uuid};
    final orphanedSiblings = group
        .where((member) => !seen.contains(member.uuid))
        .toList();
    final orphanedResults = <ClaudeTranscriptEntry>[];
    final strays = <ClaudeTranscriptEntry>[];
    final collected = <String>{};
    for (final member in group) {
      for (final result in resultsByAssistant[member.uuid] ?? const []) {
        if (seen.contains(result.uuid) || !collected.add(result.uuid)) {
          continue;
        }
        if (result.parentUuid != null &&
            memberUuids.contains(result.parentUuid)) {
          orphanedResults.add(result);
        } else {
          strays.add(result);
        }
      }
    }
    if (strays.isNotEmpty) {
      if (answeredOnChain == null || filePosition == null) {
        answeredOnChain = {
          for (final entry in chain)
            ..._contentBlockIds(entry, 'tool_result', 'tool_use_id'),
        };
        filePosition = orderedIndex;
      }
      final answered = {...answeredOnChain};
      for (final result in orphanedResults) {
        answered.addAll(_contentBlockIds(result, 'tool_result', 'tool_use_id'));
      }
      final positions = filePosition;
      strays.sort(
        (a, b) => (positions[a.uuid] ?? 0).compareTo(positions[b.uuid] ?? 0),
      );
      for (final result in strays) {
        final callIds = _contentBlockIds(result, 'tool_result', 'tool_use_id');
        var answersOpenCall = false;
        for (final callId in callIds) {
          final owner = callOwner[callId];
          if (!answered.contains(callId) &&
              owner != null &&
              memberUuids.contains(owner.uuid)) {
            answersOpenCall = true;
            break;
          }
        }
        if (!answersOpenCall) continue;
        answered.addAll(callIds);
        orphanedResults.add(result);
      }
    }
    if (orphanedSiblings.isEmpty && orphanedResults.isEmpty) continue;
    int byTimestamp(ClaudeTranscriptEntry a, ClaudeTranscriptEntry b) {
      final byTime = _timestampKey(a).compareTo(_timestampKey(b));
      if (byTime != 0) return byTime;
      return (orderedIndex[a.uuid] ?? 0).compareTo(orderedIndex[b.uuid] ?? 0);
    }

    orphanedSiblings.sort(byTimestamp);
    orphanedResults.sort(byTimestamp);
    final recovered = [...orphanedSiblings, ...orphanedResults];
    for (final entry in recovered) {
      seen.add(entry.uuid);
    }
    inserts[anchorByMessageId[messageId]!.uuid] = recovered;
  }
  if (inserts.isEmpty) return chain;
  final resultChain = <ClaudeTranscriptEntry>[];
  for (final entry in chain) {
    resultChain.add(entry);
    final inserted = inserts[entry.uuid];
    if (inserted != null) resultChain.addAll(inserted);
  }
  return resultChain;
}

/// One timeline item produced by a transcript entry, at that entry's byte
/// offset in the file.
final class ClaudeHistoryRecord {
  const ClaudeHistoryRecord(this.offset, this.item);

  final int offset;
  final TimelineItem item;
}

/// Maps the chain to canonical items with the ids the live reducer uses.
///
/// When [selectedOffsets] is given only entries at those offsets contribute
/// items; tool results complete their calls wherever the call appears.
List<ClaudeHistoryRecord> claudeTranscriptHistoryRecords(
  List<ClaudeTranscriptEntry> chain, {
  required HarnessRef harness,
  required String version,
  Set<int>? selectedOffsets,
  ClaudeRememberImage? rememberImage,
  SessionOwner? planOwner,
  void Function(PlanSnapshot plan)? onPlan,
}) {
  final taskPlan = planOwner == null ? null : ClaudeTaskPlan();
  final results = <String, ({ClaudeBlock block, Object? details})>{};
  for (final entry in chain) {
    if (entry.type != 'user') continue;
    final frame = _frame(entry);
    if (frame is! UserMessage) continue;
    final blocks = frame.blocks
        .where((block) => block.kind == ClaudeBlockKind.toolResult)
        .toList();
    if (blocks.isEmpty) continue;
    final details = blocks.length == 1 ? _toolUseResult(entry, frame) : null;
    for (final block in blocks) {
      final toolId = block.toolUseId;
      if (toolId != null) {
        results.putIfAbsent(toolId, () => (block: block, details: details));
      }
    }
  }

  final frames = <int, ClaudeFrame?>{};
  ClaudeFrame? frameFor(ClaudeTranscriptEntry entry) {
    if (frames.containsKey(entry.offset)) return frames[entry.offset];
    final frame = _frame(entry);
    frames[entry.offset] = frame;
    return frame;
  }

  final promptByOffset =
      <int, ({String text, List<AttachmentRef> attachments})?>{};
  final turns = <int, String?>{};
  String? currentTurn;
  for (final entry in chain) {
    if (entry.type == 'user') {
      final frame = frameFor(entry);
      final prompt = frame is UserMessage
          ? _prompt(entry, frame, rememberImage)
          : null;
      promptByOffset[entry.offset] = prompt;
      if (prompt != null) currentTurn = entry.uuid;
    }
    turns[entry.offset] = currentTurn;
  }

  final anchors = <String, MessageAnchor>{};
  final resolvedVersion = version.isEmpty ? 'unreported' : version;

  SourceProvenance source(ClaudeTranscriptEntry entry, String nativeType) =>
      SourceProvenance(
        harness: harness,
        version: nonempty(entry.json['version']) ?? resolvedVersion,
        nativeType: safeText(nativeType, 200),
        nativeEventId: entry.uuid,
        durability: const OpenValue.known(Durability.durable),
      );

  ItemMeta meta(
    ClaudeTranscriptEntry entry, {
    required String id,
    required ItemStatus status,
    required String nativeType,
    String? message,
    String? model,
    int? ordinal,
    String? turn,
  }) {
    final anchor = message == null
        ? null
        : anchors.putIfAbsent(
            message,
            () => MessageAnchor(
              message: MessageRef(message),
              // Its byte, the same whatever page it is read with.
              orderKey: entry.offset.toString().padLeft(16, '0'),
            ),
          );
    return ItemMeta(
      id: ItemId(id),
      generation: id,
      status: OpenValue.known(status),
      source: source(entry, nativeType),
      turnId: turn == null ? null : TurnId(turn),
      ordinal: ordinal,
      writtenAt: entry.timestamp,
      anchor: anchor,
      message: anchor == null
          ? null
          : MessageContext(message: anchor.message, modelId: model),
    );
  }

  bool wanted(int offset) =>
      selectedOffsets == null || selectedOffsets.contains(offset);

  final records = <ClaudeHistoryRecord>[];
  final seenToolIds = <String>{};
  for (final entry in chain) {
    final offset = entry.offset;
    final turn = turns[offset];
    final nativeType = switch (entry.type) {
      'system' => 'system:${entry.subtype ?? 'unknown'}',
      _ => entry.type,
    };
    if (entry.type == 'attachment' || entry.type == 'progress') continue;
    if (entry.type == 'user') {
      final frame = frameFor(entry);
      if (frame is! UserMessage) continue;
      final prompt = promptByOffset[offset];
      if (prompt != null) {
        if (wanted(offset)) {
          final anchorMessage = entry.uuid;
          final itemMeta = meta(
            entry,
            id: entry.uuid,
            status: ItemStatus.completed,
            nativeType: nativeType,
            message: anchorMessage,
            turn: entry.uuid,
          );
          records.add(
            ClaudeHistoryRecord(
              offset,
              UserInput(
                meta: itemMeta,
                text: prompt.text,
                attachments: prompt.attachments,
                delivery: const OpenValue.known(DeliveryState.delivered),
                commandId: CommandId(entry.uuid),
                confirmed: true,
                createdAt: entry.timestamp,
              ),
            ),
          );
        }
        continue;
      }
      continue;
    }
    if (entry.type == 'assistant') {
      final frame = frameFor(entry);
      if (frame is! AssistantMessage) continue;
      final messageId = frame.id;
      final model = frame.model;
      final blocks = frame.blocks;
      final base = indexOf(entry.json['apiBlockIndex']) ?? 0;
      for (var i = 0; i < blocks.length; i++) {
        final block = blocks[i];
        final index = blocks.length == 1 ? base : base + i;
        final blockId = claudeBlockId(messageId, index);
        switch (block.kind) {
          case ClaudeBlockKind.text || ClaudeBlockKind.thinking:
            if (wanted(offset)) {
              records.add(
                ClaudeHistoryRecord(
                  offset,
                  claudeText(
                    meta(
                      entry,
                      id: blockId,
                      status: ItemStatus.completed,
                      nativeType: nativeType,
                      message: messageId,
                      model: model,
                      ordinal: index,
                      turn: turn,
                    ),
                    block.kind == ClaudeBlockKind.text
                        ? DeltaField.text
                        : DeltaField.reasoning,
                    block.text,
                    complete: true,
                  ),
                ),
              );
            }
          case ClaudeBlockKind.toolUse:
            final toolId = block.toolUseId;
            final blockMeta = meta(
              entry,
              id: toolId == null ? blockId : 'tool:$toolId',
              status: ItemStatus.streaming,
              nativeType: nativeType,
              message: messageId,
              model: model,
              ordinal: index,
              turn: turn,
            );
            if (toolId == null) {
              if (wanted(offset)) {
                records.add(
                  ClaudeHistoryRecord(
                    offset,
                    _unknownBlock(
                      meta(
                        entry,
                        id: blockId,
                        status: ItemStatus.completed,
                        nativeType: nativeType,
                        message: messageId,
                        model: model,
                        ordinal: index,
                        turn: turn,
                      ),
                      block,
                    ),
                  ),
                );
              }
              continue;
            }
            if (!seenToolIds.add(toolId)) continue;
            var tool = claudeTool(blockMeta, block);
            final result = results[toolId];
            final agentId = nonempty(object(result?.details)['agentId']);
            if (agentId != null && tool.kind.known == ToolKind.subagent) {
              tool = claudeToolWithChild(
                tool,
                SessionRef(harness.host, harness.harness, agentId),
              );
            }
            if (result != null) {
              tool = claudeToolResult(
                tool,
                result.block,
                result.details,
                remember: wanted(offset) ? rememberImage : null,
              );
              if (taskPlan != null && !result.block.isError) {
                final plan = taskPlan.observe(
                  tool,
                  claudeTaskResultPayload(tool, result.block, result.details),
                  planOwner!,
                );
                if (plan != null) onPlan?.call(plan);
              }
            }
            if (wanted(offset)) {
              records.add(ClaudeHistoryRecord(offset, tool));
            }
          default:
            if (wanted(offset)) {
              records.add(
                ClaudeHistoryRecord(
                  offset,
                  _unknownBlock(
                    meta(
                      entry,
                      id: blockId,
                      status: ItemStatus.completed,
                      nativeType: nativeType,
                      message: messageId,
                      model: model,
                      ordinal: index,
                      turn: turn,
                    ),
                    block,
                  ),
                ),
              );
            }
        }
      }
      continue;
    }
    if (entry.type == 'system') {
      final frame = frameFor(entry);
      if (frame is SystemNotice && frame.subtype == 'compact_boundary') {
        if (wanted(offset)) {
          final data = frame.data;
          final details = object(data['compact_metadata']).isNotEmpty
              ? object(data['compact_metadata'])
              : object(data['compactMetadata']);
          final trigger = switch (details['trigger']) {
            'manual' => CompactionTrigger.requested,
            'auto' => CompactionTrigger.automatic,
            _ => null,
          };
          final id = 'notice:${entry.uuid}';
          records.add(
            ClaudeHistoryRecord(
              offset,
              Notice(
                meta: meta(
                  entry,
                  id: id,
                  status: ItemStatus.completed,
                  nativeType: nativeType,
                  turn: turn,
                ),
                kind: const OpenValue.known(NoticeKind.compaction),
                text: '',
                compaction: CompactionInfo(
                  trigger: trigger == null ? null : OpenValue.known(trigger),
                ),
              ),
            ),
          );
        }
        continue;
      }
      if (frame is SystemInit || frame is SystemStatus) continue;
      if (wanted(offset)) {
        final id = 'entry:${entry.uuid}';
        records.add(
          ClaudeHistoryRecord(
            offset,
            UnknownItem(
              meta: meta(
                entry,
                id: id,
                status: ItemStatus.completed,
                nativeType: nativeType,
                turn: turn,
              ),
              rawType: safeText(nativeType, 200),
              raw: safeValue(entry.json) ?? CanonicalValue(null),
            ),
          ),
        );
      }
      continue;
    }
    if (wanted(offset)) {
      final id = 'entry:${entry.uuid}';
      records.add(
        ClaudeHistoryRecord(
          offset,
          UnknownItem(
            meta: meta(
              entry,
              id: id,
              status: ItemStatus.completed,
              nativeType: nativeType,
              turn: turn,
            ),
            rawType: safeText(entry.type, 200),
            raw: safeValue(entry.json) ?? CanonicalValue(null),
          ),
        ),
      );
    }
  }
  return records;
}

UnknownItem _unknownBlock(ItemMeta meta, ClaudeBlock block) => UnknownItem(
  meta: meta,
  rawType: safeText(block.type, 200),
  raw: safeValue(block.raw) ?? CanonicalValue(null),
);

Object? _toolUseResult(ClaudeTranscriptEntry entry, UserMessage frame) =>
    entry.json['toolUseResult'] ?? frame.toolUseResult;

ClaudeFrame? _frame(ClaudeTranscriptEntry entry) {
  try {
    return ClaudeFrame.parse(jsonEncode(entry.json));
  } on Object {
    return null;
  }
}

final _commandName = RegExp(r'<command-name>(.*?)</command-name>');
final _commandArgs = RegExp(r'<command-args>(.*?)</command-args>');

/// What Claude Code writes as the user's when a turn is interrupted; the live
/// stream drops it too.
const _interruptionLines = {
  '[Request interrupted by user]',
  '[Request interrupted by user for tool use]',
};

({String text, List<AttachmentRef> attachments})? _prompt(
  ClaudeTranscriptEntry entry,
  UserMessage frame,
  ClaudeRememberImage? rememberImage,
) {
  final json = entry.json;
  if (json['isMeta'] == true || json['isCompactSummary'] == true) return null;
  if (frame.synthetic || frame.localCommandOutput) return null;
  if (json['interruptedByCancel'] == true ||
      _interruptionLines.contains(frame.text.trim())) {
    return null;
  }
  if (frame.blocks.any((block) => block.kind == ClaudeBlockKind.toolResult)) {
    return null;
  }
  var text = frame.text;
  final trimmed = text.trimLeft();
  if (trimmed.startsWith('<task-notification>')) return null;
  final command = _commandName.firstMatch(text);
  if (command != null) {
    final name = command.group(1)!.trim();
    final args = _commandArgs.firstMatch(text)?.group(1)?.trim() ?? '';
    text = args.isEmpty ? name : '$name $args';
  }
  final said = splitAttachmentNotes(text, frame.id);
  text = said.text;
  final attachments = [
    ...claudePromptImages(frame, rememberImage),
    ...said.attachments,
  ];
  if (text.trim().isEmpty && attachments.isEmpty) return null;
  return (text: text, attachments: attachments);
}
