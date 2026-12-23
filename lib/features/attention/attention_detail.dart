import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/attention/attention.dart';
import '../../shared/voice/speakable_text.dart';

/// What [state], the open view of the session that asks or of one above it,
/// tells of [item]: the command or files and the reason of a permission, a
/// question, an error's message or the words of the last answer. Null when it
/// tells nothing more. The text may hold secrets: only [attentionNotice]
/// makes it fit to show.
String? attentionDetail(AttentionItem item, SessionState? state) {
  if (state == null) return null;
  final asked = item.request;
  return switch (item.kind) {
    AttentionKind.approval || AttentionKind.question => switch (state
        .interactions
        .where(
          (request) =>
              request.id == asked?.id &&
              request.owner is SessionOwner &&
              (request.owner as SessionOwner).session == item.asker,
        )
        .firstOrNull) {
      final request? => _request(request),
      null => null,
    },
    _ when state.ref != item.session => null,
    AttentionKind.failed => _error(state),
    AttentionKind.finished => _answer(state.timeline),
  };
}

String? _request(InteractionRequest request) {
  if (request.form case final form?) {
    final field = form.fields.where((field) => !field.hidden).firstOrNull;
    return field?.description ?? field?.title ?? request.title;
  }
  // A plan is read in the app; its request names only the tool.
  if (request.kind.known == InteractionKind.planApproval) return null;
  final subject = request.subject?.value;
  final (resources, reason) = subject is Map<String, Object?>
      ? (subject['resources'], subject['reason'])
      : (null, null);
  final what = [
    if (resources is List)
      for (final resource in resources)
        if (resource is String) resource,
  ].join(', ');
  return [
    what.isEmpty ? request.title : '${request.title}: $what',
    if (reason is String && reason.trim().isNotEmpty) reason,
  ].join(' · ');
}

String? _error(SessionState state) {
  final last = state.timeline.whereType<TurnOutcome>().lastOrNull;
  return (last?.error ?? state.execution?.lastOutcome?.error)?.rawMessage;
}

/// The last answer of the turn, as it is read aloud: without markers, code
/// or tables. Its secrets leave first, while the text is still whole.
String? _answer(List<TimelineItem> timeline) {
  for (final item in timeline.reversed) {
    if (item is UserInput) return null;
    if (item is AssistantText && item.text.trim().isNotEmpty) {
      return speakableText(redactCredentialText(item.text));
    }
  }
  return null;
}
