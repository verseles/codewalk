import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';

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
    return field == null ? request.title : questionText(request, field);
  }
  // A plan is read in the app; its request names only the tool.
  if (request.kind.known == InteractionKind.planApproval) return null;
  return approvalSummary(request).text;
}

/// All that is asked with [field]: harnesses put the question in its title,
/// its description or the request's own title, and a heading in another.
String questionText(InteractionRequest request, FormField field) {
  final tool = switch (request.subject?.value) {
    {'tool': final String tool} => tool,
    _ => null,
  };
  return {
    // The tool that asks is no part of the question.
    if (request.title != tool) request.title.trim(),
    ?field.title?.trim(),
    ?field.description?.trim(),
  }.where((part) => part.isNotEmpty).join(' · ');
}

/// What a permission asks, as one text: what it is, the command, what it
/// reaches, the other arguments and why. It is not [whole] when a part was
/// left out or hidden, or could read otherwise than it is.
({String text, bool whole}) approvalSummary(InteractionRequest request) {
  final subject = switch (request.subject?.value) {
    final Map<String, Object?> map => map,
    _ => const <String, Object?>{},
  };
  String? text(String key) => switch (subject[key]) {
    final String value when value.trim().isNotEmpty => value,
    _ => null,
  };
  String shown(Object? value) => value is String ? value : jsonEncode(value);
  final tool = text('tool');
  final input = subject['input'];
  final what = [
    if (tool != null && tool != request.title) tool,
    ?text('command'),
    if (subject['resources'] case final List<Object?> resources)
      for (final resource in resources) shown(resource),
    if (input is Map<String, Object?>)
      for (final MapEntry(:key, :value) in input.entries)
        '$key: ${shown(value)}'
    else if (input != null)
      shown(input),
  ].join(', ');
  final all = [
    what.isEmpty ? request.title : '${request.title}: $what',
    ?text('reason'),
  ].join(' · ');
  return (
    text: all,
    whole:
        // File names alone do not say what is done to them.
        (text('command') != null ||
            switch (input) {
              null => false,
              final Map<Object?, Object?> map => map.isNotEmpty,
              final List<Object?> list => list.isNotEmpty,
              final value => '$value'.trim().isNotEmpty,
            }) &&
        subject['partial'] != true &&
        !all.contains(credentialRedaction) &&
        readsAsWritten(all),
  );
}

/// Characters that hide, reorder or break what is read: controls, line and
/// paragraph separators, blank letters, and zero-width or bidirectional marks.
final _misread = RegExp(
  '[\\u0000-\\u001f\\u007f-\\u009f\\u00ad\\u034f\\u061c\\u115f\\u1160'
  '\\u180b-\\u180f\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u206f\\u2800\\u3164'
  '\\ufe00-\\ufe0f\\ufeff\\uffa0\\u{e0000}-\\u{e01ef}]',
  unicode: true,
);

bool readsAsWritten(String text) => !_misread.hasMatch(text);

/// Names what [request] showed, to find out whether it is still the same.
String attentionDigest(InteractionRequest request) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          request.id.value,
          approvalSummary(request).text,
          for (final field in request.form?.fields ?? const <FormField>[])
            [
              field.key,
              field.kind.known?.name,
              field.title,
              field.description,
              field.acceptsCustom,
              for (final option in field.options)
                [option.value, option.label, option.description],
            ],
        ]),
      ),
    )
    .toString();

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
