import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_projection_json.dart';

/// The argument of an `execute` call that holds the whole command line.
const _commandKey = 'CommandLine';

String? _short(Object? value) => switch (nonempty(value)) {
  final text? => approvalText(text, limit: 400).text,
  null => null,
};

/// A canonical request and its original, type-preserving JSON-RPC ID.
/// The canonical ID also includes the run: agy reuses "1" on restart.
final class AntigravityInteraction {
  const AntigravityInteraction._(this.rpcId, this.request);

  final Object rpcId;
  final InteractionRequest request;

  static AntigravityInteraction? parse(
    Map<String, Object?> message, {
    required SessionRef session,
    required String runId,
  }) {
    final id = message['id'];
    if (id == null || (id is! int && nonempty(id) == null)) return null;
    final params = object(message['params']);
    if (params['sessionId'] != null &&
        params['sessionId'] != session.nativeId) {
      return null;
    }
    final owner = SessionOwner(session);
    final key = InteractionId('$runId:${id is int ? 'i' : 's'}:$id');
    switch (message['method']) {
      case 'session/request_permission':
        final tool = object(params['toolCall']);
        if (tool.isEmpty) return null;
        final choices = <ApprovalChoice>[];
        final seen = <String>{};
        for (final option in objects(params['options'])) {
          final value = nonempty(option['optionId']);
          if (value == null || !seen.add(value)) return null;
          final kind = option['kind'];
          if (kind != 'allow_once' && kind != 'reject_once') continue;
          choices.add(
            ApprovalChoice(
              id: value,
              label: safeText(nonempty(option['name']) ?? value, 200),
              allows: kind == 'allow_once',
              scope: const OpenValue.known(ApprovalScope.once),
              resolutionScope: const OpenValue.known(ResolutionScope.request),
            ),
          );
        }
        if (choices.isEmpty) return null;
        final raw = switch (tool['rawInput']) {
          null || Map(isEmpty: true) => tool['args'],
          final other => other,
        };
        final arguments = object(raw);
        final command = tool['kind'] == 'execute'
            ? nonempty(arguments[_commandKey])
            : null;
        final shownCommand = command == null ? null : approvalText(command);
        final input = approvalInput(
          command == null ? raw : ({...arguments}..remove(_commandKey)),
        );
        final name = nonempty(tool['name']);
        final places = switch (tool['locations']) {
          null => const <Object?>[],
          final List<Object?> list => list,
          final other => [other],
        };
        final paths = [
          for (final place in places) ?nonempty(object(place)['path']),
        ];
        final resources = approvalInput(paths);
        // A command's title is the command again, cut or not.
        final title = approvalText(
          (command == null ? null : name) ??
              nonempty(tool['title']) ??
              name ??
              'Antigravity',
          limit: 400,
        );
        return AntigravityInteraction._(
          id,
          InteractionRequest(
            id: key,
            owner: owner,
            kind: const OpenValue.known(InteractionKind.permission),
            title: title.text,
            choices: choices,
            subject: CanonicalValue({
              'tool': ?_short(name ?? tool['kind']),
              'toolUseId': ?_short(tool['toolCallId']),
              'command': ?shownCommand?.text,
              'input': ?input.value,
              if (paths.isNotEmpty) 'resources': resources.value,
              if (input.cut ||
                  title.cut ||
                  resources.cut ||
                  paths.length != places.length ||
                  (shownCommand?.cut ?? false))
                'partial': true,
            }),
            autoApprovable:
                tool['name'] != 'ask_question' && choices.any((c) => c.allows),
          ),
        );
      case 'elicitation/create':
        if (params['mode'] != 'form') return null;
        final form = _form(object(params['requestedSchema']));
        if (form == null) return null;
        return AntigravityInteraction._(
          id,
          InteractionRequest(
            id: key,
            owner: owner,
            // CodeWalk presents typed questions through its form cards.
            kind: const OpenValue.known(InteractionKind.form),
            title: safeText(nonempty(params['message']) ?? 'Antigravity', 400),
            subject: safeValue({'toolUseId': params['toolCallId']}),
            form: form,
            requiresInput: true,
          ),
        );
      default:
        return null;
    }
  }

  /// Result bodies only. Send via answer CAS with [rpcId] after checking
  /// that this request is still pending on this run.
  Map<String, Object?> answer(InteractionResponse response) {
    if (request.validateResponse(response).isNotEmpty) {
      throw ArgumentError('Answer does not match the offered options');
    }
    return switch (response) {
      ApprovalResponse(:final choiceId) => {
        'outcome': {'outcome': 'selected', 'optionId': choiceId},
      },
      FormResponse(:final answers) => {
        'action': 'accept',
        'content': answers.toJson(),
      },
    };
  }

  Map<String, Object?>? allowAll() {
    final choice = request.automaticChoice;
    return choice == null ? null : answer(ApprovalResponse(choice.id));
  }

  Map<String, Object?> cancel() => request.form == null
      ? {
          'outcome': {'outcome': 'cancelled'},
        }
      : {'action': 'cancel'};

  Map<String, Object?> decline() {
    if (request.form == null) {
      throw StateError('Select the offered rejection instead');
    }
    return {'action': 'decline'};
  }

  /// Decode the winning journal entry for interaction history.
  InteractionResponse? responseFromResult(Map<String, Object?> result) {
    final outcome = object(result['outcome']);
    final value = nonempty(outcome['optionId']);
    if (outcome['outcome'] == 'selected' && value != null) {
      final response = ApprovalResponse(value);
      return request.validateResponse(response).isEmpty ? response : null;
    }
    final form = request.form;
    if (form == null || result['action'] != 'accept') return null;
    final content = object(result['content']);
    final values = <String, FormAnswer>{};
    for (final field in form.fields) {
      final raw = content[field.key];
      if (raw is String) {
        values[field.key] = field.kind.known == FormFieldKind.string
            ? StringAnswer(safeText(raw, 4000))
            : SingleSelectAnswer(raw);
      } else if (raw is List && raw.every((e) => e is String)) {
        values[field.key] = MultiSelectAnswer(raw.cast<String>());
      }
    }
    final response = FormResponse(FormAnswers(values));
    return values.length == content.length &&
            request.validateResponse(response).isEmpty
        ? response
        : null;
  }
}

FormSpec? _form(Json schema) {
  if (schema['type'] != 'object') return null;
  final fields = <FormField>[];
  final required = schema['required'];
  final properties = object(schema['properties']);
  if (required != null &&
      (required is! List || !required.every(properties.containsKey))) {
    return null;
  }
  for (final property in properties.entries) {
    final spec = object(property.value);
    final kind = switch (spec['type']) {
      'array' => FormFieldKind.multiSelect,
      'string' when spec.containsKey('oneOf') => FormFieldKind.singleSelect,
      'string' when property.key.endsWith('_other') => FormFieldKind.string,
      _ => null,
    };
    if (kind == null) return null;
    final options = <FormOption>[];
    final seen = <String>{};
    final choices = kind == FormFieldKind.multiSelect
        ? object(spec['items'])['anyOf']
        : spec['oneOf'];
    for (final choice in objects(choices)) {
      final value = nonempty(choice['const']);
      if (value == null || !seen.add(value)) return null;
      options.add(
        FormOption(
          value: value,
          label: safeText(nonempty(choice['title']) ?? value, 400),
        ),
      );
    }
    if (kind != FormFieldKind.string && options.isEmpty) return null;
    final description = nonempty(spec['description']);
    fields.add(
      FormField(
        key: property.key,
        kind: OpenValue.known(kind),
        title: safeText(nonempty(spec['title']) ?? property.key, 400),
        description: description == null ? null : safeText(description, 4000),
        required: required is List && required.contains(property.key),
        options: options,
      ),
    );
  }
  return fields.isEmpty ? null : FormSpec(fields: fields);
}
