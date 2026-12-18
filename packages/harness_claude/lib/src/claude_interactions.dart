import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_protocol.dart';

bool autoApprovable(PermissionRequest request) =>
    !request.requiresUserInteraction &&
    request.toolName != 'AskUserQuestion' &&
    request.toolName != 'ExitPlanMode';

InteractionRequest claudeInteraction(
  PermissionRequest request,
  DomainOwner owner, {
  String? plan,
}) {
  final kind = switch (request.toolName) {
    'AskUserQuestion' => InteractionKind.form,
    'ExitPlanMode' => InteractionKind.planApproval,
    _ => InteractionKind.permission,
  };
  final form = kind == InteractionKind.form ? _form(request.input) : null;
  return InteractionRequest(
    id: InteractionId(request.requestId),
    owner: owner,
    kind: OpenValue.known(kind),
    title: safeText(
      nonempty(request.request['description']) ?? request.toolName,
      400,
    ),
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
    subject: safeValue({
      'tool': request.toolName,
      'toolUseId': ?request.toolUseId,
      'input': request.input,
      'plan': ?plan,
    }, limit: 64 * 1024),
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

FormAnswer? _answer(FormField field, Object? value) {
  if (field.kind.known != FormFieldKind.multiSelect) {
    return value is String ? SingleSelectAnswer(value) : null;
  }
  if (value is List<Object?>) {
    return MultiSelectAnswer(value.whereType<String>());
  }
  if (value is! String) return null;
  if (field.options.any((option) => option.value == value)) {
    return MultiSelectAnswer([value]);
  }
  return MultiSelectAnswer(value.split(',').map((label) => label.trim()));
}
