import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/attention/attention.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import 'attention_detail.dart';
import 'attention_text.dart';

/// The most characters of what one tap allows or picks: a banner shows a
/// single line of about this length beside its buttons (#691).
const attentionOneTapLimit = 40;

/// The buttons of the notification of [item] (#691), and the text that has to
/// be all of its body when one tap decides on it.
///
/// Nobody allows what a banner may cut: a permission that is not whole, or is
/// longer than a line, has only Refuse. No button lasts beyond the request.
({List<AttentionAction> actions, String? body}) attentionActions(
  V2Localizations l,
  AttentionItem item,
) {
  const none = (actions: <AttentionAction>[], body: null);
  final request = item.request;
  if (request == null) return none;
  bool fits(String text) =>
      text.length <= attentionOneTapLimit &&
      attentionLine(text, attentionDetailLimit) == text;

  if (request.refusal != null) {
    final refuse = AttentionAction(
      AttentionActionKind.refuse,
      l.attentionActionRefuse,
    );
    final (:text, :whole) = approvalSummary(request);
    return request.oneTimeAllow != null && whole && fits(text)
        ? (
            actions: [
              AttentionAction(
                AttentionActionKind.allow,
                l.attentionActionAllow,
              ),
              refuse,
            ],
            body: text,
          )
        : (actions: [refuse], body: null);
  }

  final field = _onlyField(request);
  if (field == null) return none;
  final question = questionText(request, field);
  final labels = [for (final option in field.options) option.label];
  final all = [
    question,
    for (final option in field.options)
      [
        option.label,
        if (option.description case final said? when said.trim().isNotEmpty)
          said,
      ].join(': '),
  ].join(' · ');
  if (question.isEmpty ||
      all.contains(credentialRedaction) ||
      !readsAsWritten(all)) {
    return none;
  }
  if (field.acceptsCustom ||
      field.kind.known == FormFieldKind.string && field.options.isEmpty) {
    return attentionLine(all, attentionDetailLimit) == all
        ? (
            actions: [
              AttentionAction(
                AttentionActionKind.reply,
                l.attentionActionReply,
              ),
            ],
            body: all,
          )
        : none;
  }
  if (labels.length < 2 ||
      labels.length > 3 ||
      // A described option says more than its button does.
      field.options.any((o) => o.description?.trim().isNotEmpty ?? false) ||
      !fits(all)) {
    return none;
  }
  return (
    actions: [
      for (final (index, label) in labels.indexed)
        AttentionAction(AttentionActionKind.option, label, option: index),
    ],
    body: question,
  );
}

/// The one plain text or single-choice field of a question, or null when it
/// asks for more, or for anything a notification cannot answer.
FormField? _onlyField(InteractionRequest request) {
  if (!request.owner.isKnown ||
      request.owner is! SessionOwner ||
      _asksAboutMore(request) ||
      request.kind.known != InteractionKind.question &&
          request.kind.known != InteractionKind.form) {
    return null;
  }
  return switch (request.form?.fields) {
    [final field]
        when !field.hidden &&
            (field.kind.known == FormFieldKind.string ||
                field.kind.known == FormFieldKind.singleSelect) &&
            field.condition == null &&
            field.constraints == null =>
      field,
    _ => null,
  };
}

/// Whether a question comes with a call's arguments, or cut: the notification
/// shows only its words. A tool that is itself the question repeats them.
bool _asksAboutMore(InteractionRequest request) =>
    switch (request.subject?.value) {
      {'partial': true} => true,
      final Map<String, Object?> subject =>
        subject['input'] != null && subject['tool'] == null,
      _ => false,
    };

/// What the button of [response] answers to [request] as it is now, or null
/// when it no longer offers that.
InteractionResponse? attentionReply(
  InteractionRequest request,
  AttentionResponse response,
) {
  final action = response.action;
  if (action == AttentionActionKind.refuse.name) {
    final refusal = request.refusal;
    return refusal == null ? null : ApprovalResponse(refusal.id);
  }
  if (action == AttentionActionKind.allow.name) {
    final allow = request.oneTimeAllow;
    return allow == null || !approvalSummary(request).whole
        ? null
        : ApprovalResponse(allow.id);
  }
  final field = _onlyField(request);
  if (field == null) return null;
  final String value;
  if (action == AttentionActionKind.reply.name) {
    final typed = response.input?.trim() ?? '';
    if (typed.isEmpty) return null;
    // A label typed whole picks its option.
    value =
        field.options
            .where((option) => option.label == typed)
            .firstOrNull
            ?.value ??
        typed;
  } else {
    final picked = field.options.indexed
        .where(
          (entry) =>
              AttentionAction(
                AttentionActionKind.option,
                '',
                option: entry.$1,
              ).id ==
              action,
        )
        .firstOrNull;
    if (picked == null) return null;
    value = picked.$2.value;
  }
  final reply = FormResponse(
    FormAnswers({
      field.key: field.kind.known == FormFieldKind.singleSelect
          ? SingleSelectAnswer(value)
          : StringAnswer(value),
    }),
  );
  return request.validateResponse(reply).isEmpty ? reply : null;
}
