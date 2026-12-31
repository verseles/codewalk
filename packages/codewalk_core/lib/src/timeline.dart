import 'attachments.dart';
import 'errors.dart';
import 'identity.dart';
import 'session.dart';
import 'usage.dart';
import 'values.dart';

enum ItemStatus { pending, streaming, completed, failed, interrupted }

/// Admission and input delivery are independent of execution completion.
enum DeliveryState {
  draft,
  submitting,
  accepted,
  queued,
  delivered,
  rejected,
  uncertain,
  cancelRequested,
  cancelSubmitting,
  cancelUncertain,
  cancelled,
}

/// Whether [item] represents an active user prompt that starts a new turn.
///
/// Draft, cancelled, and rejected prompts never clear a prior turn's plan.
bool isActivePlanUserInput(UserInput item) {
  if (item.confirmed) return true;
  final known = item.delivery.known;
  if (known == null) return false;
  return switch (known) {
    DeliveryState.draft ||
    DeliveryState.cancelled ||
    DeliveryState.rejected => false,
    DeliveryState.submitting ||
    DeliveryState.accepted ||
    DeliveryState.queued ||
    DeliveryState.delivered ||
    DeliveryState.uncertain ||
    DeliveryState.cancelRequested ||
    DeliveryState.cancelSubmitting ||
    DeliveryState.cancelUncertain => true,
  };
}

/// Returns the first active [UserInput] in [items] (ignoring items at or after
/// [stagedCut]) that supersedes a plan anchored at [planAnchor], either by
/// appearing after a non-user item carrying [planAnchor] in delivery order
/// (such as a promoted queued prompt) or by having an anchor ordered strictly
/// after [planAnchor].
UserInput? planSupersedingUserInput(
  Iterable<TimelineItem> items,
  MessageAnchor planAnchor, {
  MessageAnchor? stagedCut,
}) {
  var seenPlanMessage = false;
  for (final item in items) {
    final itemAnchor = item.meta.anchor;
    if (itemAnchor == null) continue;
    if (stagedCut != null && itemAnchor.compareTo(stagedCut) >= 0) continue;
    if (item is UserInput) {
      if (isActivePlanUserInput(item) &&
          (seenPlanMessage || itemAnchor.compareTo(planAnchor) > 0)) {
        return item;
      }
    } else if (itemAnchor == planAnchor) {
      seenPlanMessage = true;
    }
  }
  return null;
}

enum ToolKind {
  shell,
  read,
  edit,
  write,
  search,
  fetch,
  webSearch,
  mcp,
  subagent,
  question,
  skill,
  other,

  /// Structured task/plan read or write tool (hidden from ordinary timeline rows).
  plan,
}

enum NoticeKind {
  selectionChanged,
  continuation,
  compaction,
  system,
  workCompletion,

  /// An observed step interruption, not a terminal execution outcome.
  interruption,

  /// A harness skill activated in this session.
  skillActivated,
}

enum OutcomeKind { succeeded, failed, interrupted }

/// The lifecycle a harness reports for a shell command run in a session.
enum ShellStatus { running, exited, timeout, killed }

enum MentionKind { file, agent, skill, session, item }

/// Opaque reference to adapter-managed content, not an executable native path.
/// Payload loading and transport authorization remain outside the core.
final class OutputRef {
  OutputRef({
    required String id,
    this.mimeType,
    this.sizeBytes,
    this.truncated = false,
  }) : id = requireText(id, 'id') {
    if (mimeType != null) requireText(mimeType!, 'mimeType');
    if (sizeBytes != null && sizeBytes! < 0) {
      throw ArgumentError.value(sizeBytes, 'sizeBytes', 'Must be nonnegative');
    }
  }

  final String id;
  final String? mimeType;
  final int? sizeBytes;
  final bool truncated;

  @override
  bool operator ==(Object other) =>
      other is OutputRef &&
      other.id == id &&
      other.mimeType == mimeType &&
      other.sizeBytes == sizeBytes &&
      other.truncated == truncated;

  @override
  int get hashCode => Object.hash(id, mimeType, sizeBytes, truncated);
}

final class AttachmentRef {
  AttachmentRef({
    required String id,
    required String mimeType,
    required this.content,
    this.name,
    this.kind = const OpenValue.known(AttachmentKind.unknown),
    this.width,
    this.height,
    this.location,
    this.availability = const OpenValue.known(AttachmentAvailability.ready),
  }) : id = requireText(id, 'id'),
       mimeType = requireText(mimeType, 'mimeType') {
    requireAttachmentContentId(content.id);
    if (width != null && width! < 0) {
      throw ArgumentError.value(width, 'width', 'Must be nonnegative');
    }
    if (height != null && height! < 0) {
      throw ArgumentError.value(height, 'height', 'Must be nonnegative');
    }
  }

  final String id;
  final String mimeType;
  final OutputRef content;
  final String? name;
  final OpenValue<AttachmentKind> kind;
  final int? width;
  final int? height;
  final GeoPoint? location;
  final OpenValue<AttachmentAvailability> availability;

  @override
  bool operator ==(Object other) =>
      other is AttachmentRef &&
      other.id == id &&
      other.mimeType == mimeType &&
      other.content == content &&
      other.name == name &&
      other.kind == kind &&
      other.width == width &&
      other.height == height &&
      other.location == location &&
      other.availability == availability;

  @override
  int get hashCode => Object.hash(
    id,
    mimeType,
    content,
    name,
    kind,
    width,
    height,
    location,
    availability,
  );
}

/// The adapter resolves an opaque target; core does not rewrite it as a path.
final class MentionRef {
  MentionRef({
    required String id,
    required this.kind,
    required this.label,
    required String target,
    this.start,
    this.end,
  }) : id = requireText(id, 'id'),
       target = requireText(target, 'target') {
    if ((start == null) != (end == null)) {
      throw ArgumentError(
        'Mention start and end must both be set or both null',
      );
    }
    if (start != null && (start! < 0 || end! < start!)) {
      throw ArgumentError('Mention range must satisfy 0 <= start <= end');
    }
  }

  final String id;
  final OpenValue<MentionKind> kind;
  final String label;
  final String target;

  /// Optional UTF-16 code-unit range of the mention span in the draft text.
  final int? start;
  final int? end;

  MentionRef withRange(int? start, int? end) => MentionRef(
    id: id,
    kind: kind,
    label: label,
    target: target,
    start: start,
    end: end,
  );

  @override
  bool operator ==(Object other) =>
      other is MentionRef &&
      other.id == id &&
      other.kind == kind &&
      other.label == label &&
      other.target == target &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(id, kind, label, target, start, end);
}

/// Opaque, adapter-scoped identity of the harness message an item belongs to.
final class MessageRef {
  MessageRef(String value) : value = requireText(value, 'value');

  final String value;

  @override
  bool operator ==(Object other) => other is MessageRef && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Message identity and ordering supplied by the adapter, within one session.
/// Consumers compare anchors; the opaque key is never a native ID parser or
/// evidence that a local/pending input has been confirmed by the harness.
final class MessageAnchor implements Comparable<MessageAnchor> {
  MessageAnchor({required this.message, required String orderKey})
    : orderKey = requireText(orderKey, 'orderKey');

  final MessageRef message;
  final String orderKey;

  @override
  int compareTo(MessageAnchor other) => orderKey.compareTo(other.orderKey);

  @override
  bool operator ==(Object other) =>
      other is MessageAnchor &&
      other.message == message &&
      other.orderKey == orderKey;

  @override
  int get hashCode => Object.hash(message, orderKey);
}

/// What the harness reported about the message an item belongs to.
///
/// Every field but [message] is optional: an absent value is unknown, never
/// zero. Times are the harness's own, not local observation times.
final class MessageContext {
  const MessageContext({
    required this.message,
    this.created,
    this.firstToken,
    this.streamed,
    this.completed,
    this.modelId,
    this.modelProviderId,
    this.modelVariant,
    this.agentId,
    this.tokens,
    this.cost,
    this.finish,
  });

  final MessageRef message;
  final DateTime? created;

  /// When the model produced the first streamed token of this step, when reported.
  final DateTime? firstToken;

  /// When the model finished streaming its response body for this step, when reported.
  final DateTime? streamed;
  final DateTime? completed;
  final String? modelId;
  final String? modelProviderId;
  final String? modelVariant;
  final String? agentId;
  final TokenBreakdown? tokens;
  final Cost? cost;

  /// The harness's finish reason, as reported.
  final String? finish;

  /// This context with every value [other] knows taking precedence.
  MessageContext merge(MessageContext other) => MessageContext(
    message: message,
    created: other.created ?? created,
    firstToken: other.firstToken ?? firstToken,
    streamed: other.streamed ?? streamed,
    completed: other.completed ?? completed,
    modelId: other.modelId ?? modelId,
    modelProviderId: other.modelProviderId ?? modelProviderId,
    modelVariant: other.modelVariant ?? modelVariant,
    agentId: other.agentId ?? agentId,
    tokens: other.tokens ?? tokens,
    cost: other.cost ?? cost,
    finish: other.finish ?? finish,
  );
}

/// Stable identity and stream generation are assigned at the adapter boundary.
///
/// [ordinal] retains a source block's ordinal. Text and reasoning may both have
/// ordinal zero; their stable IDs must still be distinct. Core does not combine
/// those ordinal spaces or derive item identity from display order.
final class ItemMeta {
  ItemMeta({
    required this.id,
    required String generation,
    required this.status,
    required this.source,
    this.turnId,
    this.ordinal,
    this.message,
    this.anchor,
    this.writtenAt,
  }) : generation = requireText(generation, 'generation') {
    requireText(id.value, 'id');
    if (turnId != null) requireText(turnId!.value, 'turnId');
    if (ordinal != null && ordinal! < 0) {
      throw ArgumentError.value(ordinal, 'ordinal', 'Must be nonnegative');
    }
    if (anchor != null &&
        message != null &&
        anchor!.message != message!.message) {
      throw ArgumentError('Message context and anchor must agree');
    }
  }

  final ItemId id;
  final TurnId? turnId;
  final String generation;
  final OpenValue<ItemStatus> status;
  final SourceProvenance source;
  final int? ordinal;

  /// The harness message this item belongs to, when the harness reports one.
  final MessageContext? message;

  /// Stable identity/order, independent of assistant presentation metadata.
  final MessageAnchor? anchor;

  /// When this item itself was written, for a harness that dates its items;
  /// null when it dates only the whole [message], or nothing.
  final DateTime? writtenAt;

  /// This metadata with [status] replaced.
  ItemMeta withStatus(OpenValue<ItemStatus> status) => ItemMeta(
    id: id,
    generation: generation,
    status: status,
    source: source,
    turnId: turnId,
    ordinal: ordinal,
    message: message,
    anchor: anchor,
    writtenAt: writtenAt,
  );

  /// This metadata with [message] replaced.
  ItemMeta withMessage(MessageContext? message) => ItemMeta(
    id: id,
    generation: generation,
    status: status,
    source: source,
    turnId: turnId,
    ordinal: ordinal,
    message: message,
    anchor: anchor,
    writtenAt: writtenAt,
  );
}

sealed class TimelineItem {
  const TimelineItem({required this.meta});

  final ItemMeta meta;

  ItemId get id => meta.id;
  TurnId? get turnId => meta.turnId;
  String get generation => meta.generation;
  OpenValue<ItemStatus> get status => meta.status;
  SourceProvenance get source => meta.source;

  /// This item with [meta] replaced and every other field kept.
  TimelineItem withMeta(ItemMeta meta) => switch (this) {
    final UserInput item => UserInput(
      meta: meta,
      text: item.text,
      delivery: item.delivery,
      attachments: item.attachments,
      mentions: item.mentions,
      commandId: item.commandId,
      confirmed: item.confirmed,
      createdAt: item.createdAt,
      automatic: item.automatic,
    ),
    final AssistantText item => AssistantText(
      meta: meta,
      text: item.text,
      complete: item.complete,
      prefixMissing: item.prefixMissing,
    ),
    final Reasoning item => Reasoning(
      meta: meta,
      text: item.text,
      complete: item.complete,
      prefixMissing: item.prefixMissing,
      started: item.started,
      completed: item.completed,
    ),
    final ToolCall item => ToolCall(
      meta: meta,
      kind: item.kind,
      rawName: item.rawName,
      input: item.input,
      output: item.output,
      outputRef: item.outputRef,
      child: item.child,
      childEvidence: item.childEvidence,
      error: item.error,
      runFacts: item.runFacts,
      label: item.label,
      nested: item.nested,
      media: item.media,
      generatedMedia: item.generatedMedia,
      proposal: item.proposal,
    ),
    final ShellRun item => ShellRun(
      meta: meta,
      command: item.command,
      exitCode: item.exitCode,
      exitToken: item.exitToken,
      output: item.output,
      shellStatus: item.shellStatus,
      outputText: item.outputText,
      shellId: item.shellId,
      startedAt: item.startedAt,
      completedAt: item.completedAt,
    ),
    final Notice item => Notice(
      meta: meta,
      kind: item.kind,
      text: item.text,
      relatedSession: item.relatedSession,
      selection: item.selection,
      report: item.report,
      shellReport: item.shellReport,
      compaction: item.compaction,
      summary: item.summary,
      media: item.media,
    ),
    final TurnOutcome item => TurnOutcome(
      meta: meta,
      kind: item.kind,
      error: item.error,
      reason: item.reason,
    ),
    final UnknownItem item => UnknownItem(
      meta: meta,
      rawType: item.rawType,
      raw: item.raw,
      fallbackText: item.fallbackText,
    ),
  };
}

final class UserInput extends TimelineItem {
  UserInput({
    required super.meta,
    required this.text,
    required this.delivery,
    Iterable<AttachmentRef> attachments = const [],
    Iterable<MentionRef> mentions = const [],
    this.commandId,
    this.confirmed = false,
    this.createdAt,
    this.automatic = false,
  }) : attachments = immutableList(attachments),
       mentions = immutableList(mentions);

  final String text;
  final List<AttachmentRef> attachments;
  final List<MentionRef> mentions;
  final CommandId? commandId;
  final OpenValue<DeliveryState> delivery;

  /// A persisted harness user message, rather than a local or queued echo.
  /// It settles an admission or pending entry of the same id, and does not
  /// establish execution completion.
  final bool confirmed;

  /// When the harness recorded the message, on its own clock.
  final DateTime? createdAt;

  /// Sent by the harness itself in the user's place, such as a goal's first
  /// message: it holds only what the user attached, and is no prompt to edit,
  /// recall or undo to.
  final bool automatic;
}

final class AssistantText extends TimelineItem {
  const AssistantText({
    required super.meta,
    required this.text,
    required this.complete,
    this.prefixMissing = false,
  });

  final String text;
  final bool complete;

  /// A live stream resumed without an authoritative complete prefix.
  final bool prefixMissing;
}

/// Only reasoning exposed by the connected harness is represented.
final class Reasoning extends TimelineItem {
  const Reasoning({
    required super.meta,
    required this.text,
    required this.complete,
    this.prefixMissing = false,
    this.started,
    this.completed,
  });

  final String text;
  final bool complete;
  final bool prefixMissing;

  /// Part-scoped start and completion instants reported by the harness.
  /// Never derived from message-wide timings.
  final DateTime? started;
  final DateTime? completed;

  /// Elapsed thinking time when both part timestamps exist and are non-inverted.
  Duration? get duration {
    final s = started;
    final c = completed;
    if (s == null || c == null || c.isBefore(s)) return null;
    return c.difference(s);
  }
}

/// Harness-neutral runtime facts reported for a tool call, such as a shell
/// tool's exit outcome, timeout, interruption, background state, or opaque
/// shell identifier. Never carries host paths, working directories, or PIDs.
final class ToolRunFacts {
  ToolRunFacts({
    this.exitCode,
    this.exitToken,
    this.shellStatus,
    this.timedOut = false,
    this.interrupted = false,
    this.background = false,
    String? shellId,
  }) : shellId = shellId == null ? null : requireText(shellId, 'shellId');

  final int? exitCode;
  final String? exitToken;
  final OpenValue<ShellStatus>? shellStatus;
  final bool timedOut;
  final bool interrupted;
  final bool background;

  /// Opaque harness identifier linking this tool call to a live shell run.
  final String? shellId;

  bool get isEmpty =>
      exitCode == null &&
      exitToken == null &&
      shellStatus == null &&
      !timedOut &&
      !interrupted &&
      !background &&
      shellId == null;

  @override
  bool operator ==(Object other) =>
      other is ToolRunFacts &&
      other.exitCode == exitCode &&
      other.exitToken == exitToken &&
      other.shellStatus == shellStatus &&
      other.timedOut == timedOut &&
      other.interrupted == interrupted &&
      other.background == background &&
      other.shellId == shellId;

  @override
  int get hashCode => Object.hash(
    exitCode,
    exitToken,
    shellStatus,
    timedOut,
    interrupted,
    background,
    shellId,
  );
}

/// One call a script made while a [ToolCall] ran it.
final class NestedCall {
  NestedCall({
    required this.index,
    required String name,
    required this.status,
    this.input,
  }) : name = requireText(name, 'name');

  /// Its place among every call the script made, from zero.
  final int index;
  final String name;
  final ItemStatus status;

  /// Its arguments, bounded and redacted by the adapter; null when they are
  /// not known or were left out for their size.
  final CanonicalValue? input;

  @override
  bool operator ==(Object other) =>
      other is NestedCall &&
      other.index == index &&
      other.name == name &&
      other.status == status &&
      other.input == input;

  @override
  int get hashCode => Object.hash(index, name, status, input);
}

/// The calls a script made, in order. An adapter may leave some out of [calls]
/// for their number; [total] and [failed] count every one.
final class NestedCalls {
  NestedCalls({
    required Iterable<NestedCall> calls,
    required this.total,
    required this.failed,
    this.language,
  }) : calls = immutableList(calls);

  final List<NestedCall> calls;
  final int total;
  final int failed;

  /// The language the script is written in, as a code block names it.
  final String? language;

  @override
  bool operator ==(Object other) {
    if (other is! NestedCalls ||
        other.total != total ||
        other.failed != failed ||
        other.language != language ||
        other.calls.length != calls.length) {
      return false;
    }
    for (final (index, call) in calls.indexed) {
      if (other.calls[index] != call) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(total, failed, language, Object.hashAll(calls));
}

/// Whether a tool call's child session was observed or refused.
enum ToolChildEvidenceKind { observed, rejected }

/// The observation behind a [ToolCall.child], kept apart from the row's own
/// source: an ephemeral observation never claims the row's durability.
final class ToolChildEvidence {
  ToolChildEvidence({
    required this.kind,
    required this.origin,
    required String generation,
  }) : generation = requireText(generation, 'generation');

  final ToolChildEvidenceKind kind;
  final SourceProvenance origin;

  /// The item generation the observation belongs to.
  final String generation;
}

/// What the person made of a proposed plan.
enum PlanDecision { approved, refused }

/// A plan the agent wanted approved before it worked on it (#657), bounded
/// and redacted by the adapter.
final class ProposedPlan {
  const ProposedPlan(
    this.text, {
    this.partial = false,
    this.decision,
    this.note,
  });

  final String text;

  /// Whether [text] may not be the whole plan.
  final bool partial;

  /// Null while it waits, and when the turn ended without an answer.
  final PlanDecision? decision;

  /// What the person asked to change, when they told.
  final String? note;
}

final class ToolCall extends TimelineItem {
  const ToolCall({
    required super.meta,
    required this.kind,
    required this.rawName,
    this.input,
    this.output,
    this.outputRef,
    this.child,
    this.childEvidence,
    this.error,
    this.runFacts,
    this.label,
    this.nested,
    this.media = const [],
    this.generatedMedia = false,
    this.proposal,
  });

  final OpenValue<ToolKind> kind;
  final String rawName;

  /// A short name the harness reported for what the call acted on, such as
  /// the loaded skill's own name; bounded and redacted by the adapter.
  final String? label;

  /// Bounded, canonical values; the adapter does not retain wire DTOs here.
  final CanonicalValue? input;
  final CanonicalValue? output;
  final OutputRef? outputRef;

  /// The session this call runs. Without [childEvidence] it is unproven and
  /// must still be verified before it is opened.
  final SessionRef? child;

  /// Where [child] came from, or that an explicit child was refused.
  final ToolChildEvidence? childEvidence;
  final ErrorInfo? error;

  /// Optional harness-neutral execution facts (e.g., for shell tools).
  final ToolRunFacts? runFacts;

  /// The calls this one made on its own, when it ran a script that calls
  /// tools; null when the harness reported none.
  final NestedCalls? nested;

  /// The pictures the call returned (#695), read through the attachments of
  /// the session.
  final List<AttachmentRef> media;

  /// Whether [media] is what the call was asked to make, so it is an answer
  /// and not only a step of the work.
  final bool generatedMedia;

  /// The plan this call asked the person to approve; null for every other
  /// call, the ones that keep a task list included.
  final ProposedPlan? proposal;

  /// Whether [childEvidence] fits this call: an observation names a child of
  /// this call's harness and generation, and a refusal names none.
  bool get childEvidenceValid {
    final evidence = childEvidence;
    if (evidence == null) return true;
    if (evidence.generation != generation ||
        evidence.origin.harness != source.harness) {
      return false;
    }
    return switch (evidence.kind) {
      ToolChildEvidenceKind.observed =>
        child != null && child!.harnessRef == source.harness,
      ToolChildEvidenceKind.rejected => child == null,
    };
  }
}

final class ShellRun extends TimelineItem {
  const ShellRun({
    required super.meta,
    required this.command,
    this.exitCode,
    this.exitToken,
    this.output,
    this.shellStatus,
    this.outputText,
    this.shellId,
    this.startedAt,
    this.completedAt,
  });

  final String command;

  /// When the harness reported the shell process starting and ending, if it
  /// did; never a receipt time.
  final DateTime? startedAt;
  final DateTime? completedAt;

  /// A finite integral exit; null when none was reported or it was not one.
  final int? exitCode;

  /// A reported exit that is not a finite number, kept exactly: `Infinity`,
  /// `-Infinity` or `NaN`. Never coerced into [exitCode].
  final String? exitToken;

  /// The captured output's identity, size and completeness, when reported.
  final OutputRef? output;

  final OpenValue<ShellStatus>? shellStatus;

  /// Optional harness-neutral opaque shell process identifier for correlation
  /// with [ShellWork] observations.
  final String? shellId;

  /// A bounded, redacted prefix of the captured output; the adapter never
  /// stores more than its own bound here.
  final String? outputText;
}

/// What the harness identified as one reply from delegated work.
final class SubagentReport {
  const SubagentReport({this.agent, this.description, this.outcome});
  final String? agent;
  final String? description;
  final OutcomeKind? outcome;
}

/// What the harness identified as a completion report from a background shell.
final class ShellReport {
  ShellReport({
    this.command,
    this.outcome,
    this.exitCode,
    this.exitToken,
    this.timedOut = false,
    this.killed = false,
    this.truncated = false,
    String? shellId,
  }) : shellId = shellId == null ? null : requireText(shellId, 'shellId');

  final String? command;
  final OutcomeKind? outcome;
  final int? exitCode;
  final String? exitToken;
  final bool timedOut;
  final bool killed;
  final bool truncated;

  /// Opaque harness identifier linking this report to its shell run or tool.
  final String? shellId;

  @override
  bool operator ==(Object other) =>
      other is ShellReport &&
      other.command == command &&
      other.outcome == outcome &&
      other.exitCode == exitCode &&
      other.exitToken == exitToken &&
      other.timedOut == timedOut &&
      other.killed == killed &&
      other.truncated == truncated &&
      other.shellId == shellId;

  @override
  int get hashCode => Object.hash(
    command,
    outcome,
    exitCode,
    exitToken,
    timedOut,
    killed,
    truncated,
    shellId,
  );
}

/// Why a context compaction ran, when reported by the harness.
enum CompactionTrigger { automatic, requested }

/// Optional harness-neutral details for a [NoticeKind.compaction] notice.
final class CompactionInfo {
  const CompactionInfo({this.trigger, this.usage});

  /// Whether compaction was triggered automatically or requested by the user.
  final OpenValue<CompactionTrigger>? trigger;

  /// Token breakdown consumed by the compaction request itself, when reported.
  final TokenBreakdown? usage;
}

/// What a notice is about, when the harness says so and not only in the words
/// it wrote for the model.
enum NoticeTopic {
  /// The instructions the agent follows changed; [NoticeSummary.sources]
  /// says which.
  instructions,

  /// The harness went on with work a restart had stopped.
  resumed,

  /// A script left running in the background ended.
  script,

  /// Any other background job ended.
  job,
}

/// A notice in few words, for people (#753). [Notice.text] stays whole.
final class NoticeSummary {
  NoticeSummary({
    this.topic,
    this.label,
    this.outcome,
    List<String> sources = const [],
  }) : sources = List.unmodifiable(sources);

  /// Null when the harness gave only a [label].
  final NoticeTopic? topic;

  /// The harness's own short name for it: bounded, on one line and without
  /// credentials.
  final String? label;

  /// How the background work ended; null when it is not such work.
  final OutcomeKind? outcome;

  /// What changed, for [NoticeTopic.instructions], as bounded as [label].
  final List<String> sources;

  @override
  bool operator ==(Object other) {
    if (other is! NoticeSummary ||
        other.topic != topic ||
        other.label != label ||
        other.outcome != outcome ||
        other.sources.length != sources.length) {
      return false;
    }
    for (var i = 0; i < sources.length; i++) {
      if (other.sources[i] != sources[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(topic, label, outcome, Object.hashAll(sources));
}

/// A related child's notice belongs to this item's owner, not that child.
/// It does not establish the child's own execution outcome.
final class Notice extends TimelineItem {
  const Notice({
    required super.meta,
    required this.kind,
    required this.text,
    this.relatedSession,
    this.report,
    this.shellReport,
    this.selection,
    this.compaction,
    this.summary,
    this.media = const [],
  });

  final OpenValue<NoticeKind> kind;
  final String text;
  final SessionRef? relatedSession;
  final SubagentReport? report;
  final ShellReport? shellReport;

  /// For a [NoticeKind.selectionChanged] notice, what the session switched
  /// to at this point of the conversation (#426): the agent, or the model
  /// with its variant. Only the switched half is set; a harness that does
  /// not report switches never makes one.
  final Selection? selection;

  /// Optional trigger and token usage for a [NoticeKind.compaction] notice
  /// (#520). Null when omitted or unsupported by the harness.
  final CompactionInfo? compaction;

  /// What a [NoticeKind.system] or [NoticeKind.continuation] notice says, in
  /// few words (#753). Null when the harness reports only [text].
  final NoticeSummary? summary;

  /// The files that work told of here left on the server (#695).
  final List<AttachmentRef> media;
}

final class TurnOutcome extends TimelineItem {
  const TurnOutcome({
    required super.meta,
    required this.kind,
    this.error,
    this.reason,
  });

  final OpenValue<OutcomeKind> kind;
  final ErrorInfo? error;
  final String? reason;
}

/// A neutral, typed unknown; it must not become invented assistant text.
/// Raw content must already be bounded and sanitized by the adapter.
final class UnknownItem extends TimelineItem {
  const UnknownItem({
    required super.meta,
    required this.rawType,
    required this.raw,
    this.fallbackText,
  });

  final String rawType;
  final CanonicalValue raw;
  final String? fallbackText;
}
