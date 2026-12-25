import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_protocol.dart';

bool autoApprovable(PermissionRequest request) =>
    !request.requiresUserInteraction &&
    request.elicitation == null &&
    request.toolName != 'AskUserQuestion' &&
    request.toolName != 'ExitPlanMode';

const _titleLimit = 400;

final _ansi = RegExp('\\u001b\\[[0-9;?]*[ -/]*[@-~]');

/// What surely fits on one line of a title, on a phone too.
const _titleLine = 40;

InteractionRequest claudeInteraction(
  PermissionRequest request,
  DomainOwner owner, {
  String? plan,
}) {
  if (request.elicitation case final form?) {
    final message = approvalText(
      nonempty(request.request['message']) ?? '',
      limit: 4000,
    );
    final server = nonempty(request.request['mcp_server_name']);
    return InteractionRequest(
      id: InteractionId(request.requestId),
      owner: owner,
      kind: const OpenValue.known(InteractionKind.form),
      // The person sees which server asks before telling it anything.
      title: [
        if (server != null) approvalText(server, limit: 200).text,
        if (message.text.isNotEmpty) message.text,
      ].join(': '),
      subject: message.cut ? CanonicalValue({'partial': true}) : null,
      form: form,
      requiresInput: true,
    );
  }
  final kind = switch (request.toolName) {
    'AskUserQuestion' => InteractionKind.form,
    'ExitPlanMode' => InteractionKind.planApproval,
    _ => InteractionKind.permission,
  };
  final form = kind == InteractionKind.form ? _form(request.input) : null;
  final isPlan = kind == InteractionKind.planApproval;
  final described = nonempty(request.request['description']);
  final command = request.toolName == 'Bash'
      ? nonempty(request.input['command'])
      : null;
  final shownCommand = command == null ? null : approvalText(command);
  // Why it asks at all, but for the user's own rule or mode, and the path that
  // made it ask. The reason may come with a terminal's colors.
  final asked = request.request;
  final why = switch (nonempty(asked['decision_reason'])) {
    final reason?
        when !const {'rule', 'mode'}.contains(asked['decision_reason_type']) =>
      approvalText(reason.replaceAll(_ansi, '').trim(), limit: 2000),
    _ => null,
  };
  final blocked = switch (nonempty(asked['blocked_path'])) {
    final path? => approvalInput([path]),
    null => null,
  };
  final input = approvalInput({
    for (final MapEntry(:key, :value) in request.input.entries)
      if (!(isPlan && key == 'plan') &&
          !(command != null && key == 'command') &&
          // Bash's own words for the command, already whole in the title.
          !(command != null &&
              key == 'description' &&
              value == described &&
              described!.length <= _titleLine &&
              !described.contains('\n')))
        key: value,
  });
  // Claude Code keeps the plan in a file and adds its text to the request; the
  // message that asked may hold none. It is never repeated in the input.
  final shownPlan = switch (nonempty(request.input['plan']) ?? plan) {
    final text? when isPlan => approvalText(text),
    _ => null,
  };
  return InteractionRequest(
    id: InteractionId(request.requestId),
    owner: owner,
    kind: OpenValue.known(kind),
    title: approvalText(described ?? request.toolName, limit: _titleLimit).text,
    choices: form == null
        ? [
            ApprovalChoice(
              id: 'allow',
              label: 'Allow',
              allows: true,
              scope: const OpenValue.known(ApprovalScope.once),
              resolutionScope: const OpenValue.known(ResolutionScope.request),
            ),
            ApprovalChoice(
              id: 'deny',
              label: 'Deny',
              allows: false,
              acceptsNote: true,
              scope: const OpenValue.known(ApprovalScope.once),
              resolutionScope: const OpenValue.known(ResolutionScope.request),
            ),
          ]
        : const [],
    form: form,
    subject: CanonicalValue({
      'tool': approvalText(request.toolName, limit: _titleLimit).text,
      'toolUseId': ?request.toolUseId,
      'plan': ?shownPlan?.text,
      'command': ?shownCommand?.text,
      'input': input.value,
      'resources': ?blocked?.value,
      'reason': ?why?.text,
      if (input.cut ||
          (blocked?.cut ?? false) ||
          (why?.cut ?? false) ||
          (shownCommand?.cut ?? false) ||
          (shownPlan?.cut ?? false))
        'partial': true,
    }),
    requiresInput: form != null || request.requiresUserInteraction,
    autoApprovable: autoApprovable(request),
  );
}

FormSpec _form(ClaudeJson input) {
  final seen = <String>{};
  return FormSpec(
    fields: [
      for (final question in objects(input['questions']))
        if (nonempty(question['question']) case final text? when seen.add(text))
          FormField(
            key: text,
            kind: OpenValue.known(
              question['multiSelect'] == true
                  ? FormFieldKind.multiSelect
                  : FormFieldKind.singleSelect,
            ),
            title: safeText(nonempty(question['header']) ?? text, 400),
            description: safeText(text, 4000),
            required: true,
            // Claude Code's own clients always offer a typed answer, sent as
            // the text itself.
            acceptsCustom: true,
            options: _options(question['options']),
          ),
    ],
  );
}

List<FormOption> _options(Object? raw) {
  final seen = <String>{};
  return [
    for (final option in objects(raw))
      if (nonempty(option['label']) case final text? when seen.add(text))
        FormOption(
          value: text,
          label: safeText(text, 400),
          description: switch (nonempty(option['description'])) {
            final description? => safeText(description, 4000),
            null => null,
          },
        ),
  ];
}

InteractionResponse? claudeResponse(ControlAnswer frame, FormSpec? form) {
  switch (frame.body['action']) {
    case 'accept':
      final content = object(frame.body['content']);
      return FormResponse(
        FormAnswers({
          for (final field in form?.fields ?? const <FormField>[])
            field.key: ?_told(field, content[field.key]),
        }),
      );
    case 'decline' || 'cancel':
      return ApprovalResponse('deny');
  }
  switch (frame.body['behavior']) {
    case 'deny':
      final note = nonempty(frame.body['message']);
      return ApprovalResponse(
        'deny',
        note: note == null ? null : safeText(note, 4000),
      );
    case 'allow':
      final input = object(frame.body['updatedInput']);
      final answers = object(input['answers']);
      if (form == null && !input.containsKey('answers')) {
        return ApprovalResponse('allow');
      }
      final fields = (form ?? _form(input)).fields;
      return FormResponse(
        FormAnswers({
          for (final field in fields)
            field.key: ?_answer(field, answers[field.key]),
        }),
      );
    default:
      return null;
  }
}

/// What an MCP server was told for [field].
FormAnswer? _told(FormField field, Object? value) =>
    switch ((field.kind.known, value)) {
      (FormFieldKind.string, final String text) => StringAnswer(text),
      (FormFieldKind.singleSelect, final String one) => SingleSelectAnswer(one),
      (FormFieldKind.boolean, final bool on) => BooleanAnswer(on),
      (FormFieldKind.integer, final int number) => IntegerAnswer(number),
      (FormFieldKind.number, final num number) => NumberAnswer(number),
      (FormFieldKind.multiSelect, final List<Object?> some) =>
        MultiSelectAnswer(some.whereType<String>()),
      _ => null,
    };

FormAnswer? _answer(FormField field, Object? value) {
  if (field.kind.known != FormFieldKind.multiSelect) {
    return value is String ? SingleSelectAnswer(value) : null;
  }
  if (value is List<Object?>) {
    return MultiSelectAnswer(value.whereType<String>());
  }
  if (value is! String) return null;
  return MultiSelectAnswer(_joinedLabels(field, value));
}

/// The labels in an answer another client sent joined by commas. A typed
/// answer among them stays whole, with the commas of its own.
List<String> _joinedLabels(FormField field, String value) {
  final labels = [for (final option in field.options) option.value]
    ..sort((a, b) => b.length.compareTo(a.length));
  final first = <String>[];
  final last = <String>[];
  var rest = value.trim();
  while (rest.isNotEmpty) {
    if (labels.contains(rest)) {
      first.add(rest);
      break;
    }
    final head = labels
        .where(
          (label) => RegExp('^${RegExp.escape(label)}\\s*,').hasMatch(rest),
        )
        .firstOrNull;
    if (head != null) {
      first.add(head);
      rest = rest.substring(rest.indexOf(',', head.length) + 1).trim();
      continue;
    }
    final tail = labels
        .where(
          (label) => RegExp(',\\s*${RegExp.escape(label)}\$').hasMatch(rest),
        )
        .firstOrNull;
    if (tail == null) {
      first.add(rest);
      break;
    }
    last.insert(0, tail);
    rest = rest.substring(0, rest.length - tail.length).trimRight();
    rest = rest.substring(0, rest.length - 1).trimRight();
  }
  return [...first, ...last];
}
