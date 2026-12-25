import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'codex_items.dart';
import 'codex_json.dart';

/// A server request the app can show and answer, with what each answer sends.
final class CodexInteraction {
  const CodexInteraction(this.request, this._answer, {this.subject = ''});

  final InteractionRequest request;

  /// What is asked, the same after a reconnect, when the server asks again
  /// under another id.
  final String subject;
  final Json? Function(InteractionResponse? response) _answer;

  /// The result to send for [response], or for a dismissal when it is null;
  /// null when the request cannot be answered that way.
  Json? answer(InteractionResponse? response) => _answer(response);

  CodexInteraction _about(String subject) =>
      CodexInteraction(request, _answer, subject: subject);
}

/// The canonical choice ids Codex's decisions are offered under.
abstract final class CodexDecision {
  static const accept = 'accept';
  static const session = 'acceptForSession';
  static const rule = 'acceptWithExecpolicyAmendment';
  static const decline = 'decline';
  static const cancel = 'cancel';
}

/// Reads [method]'s request as [id]; null for one this version of the app does
/// not know, which is left to the other clients and never answered.
CodexInteraction? codexInteraction(
  String method,
  Json params, {
  required InteractionId id,
  required SessionRef session,
  Json? item,
  String? directory,
}) =>
    (switch (method) {
      'item/commandExecution/requestApproval' => _approval(
        id,
        session,
        title: 'shell',
        command:
            codexWholeCommand(params) ??
            [
              for (final action in jsonObjects(params['commandActions']))
                ?jsonText(action['command']),
            ].join('\n'),
        resources: [
          // Where it runs, unless that is the conversation's own folder.
          if (jsonText(params['cwd']) case final cwd? when cwd != directory)
            'in: $cwd',
          ..._access(params['additionalPermissions']),
        ],
        // Without the line itself, only what Codex understood of it is left;
        // and text for a running program is not said to be in it.
        partial:
            codexWholeCommand(params) == null ||
            (params['kind'] ?? 'command') != 'command' ||
            params['networkApprovalContext'] != null ||
            _unread(params['additionalPermissions']),
        reason: jsonText(params['reason']),
        decisions: params['availableDecisions'] is List<Object?>
            ? jsonList(params['availableDecisions'])
            : null,
        // Text typed into a running program is not a command to wave through,
        // nor is one that reaches further than the others may.
        automatic:
            (params['kind'] ?? 'command') == 'command' &&
            params['additionalPermissions'] == null &&
            params['networkApprovalContext'] == null,
      ),
      'item/fileChange/requestApproval' => _approval(
        id,
        session,
        title: 'edit',
        resources: [
          for (final change in jsonObjects(item?['changes']))
            if (jsonText(change['path']) case final path?)
              switch (jsonObject(change['kind'])) {
                {'move_path': final String moved} => '$path → $moved',
                {'type': 'delete'} => 'delete: $path',
                {'type': 'add'} => 'add: $path',
                _ => path,
              },
          if (jsonText(params['grantRoot']) case final root?) 'write: $root',
        ],
        // The files come from the call; without it the request names none.
        partial:
            jsonList(item?['changes']).isEmpty ||
            jsonList(
              item?['changes'],
            ).any((change) => jsonText(jsonObject(change)?['path']) == null),
        reason: jsonText(params['reason']),
        automatic: params['grantRoot'] == null,
      ),
      'item/permissions/requestApproval' => _permissions(id, session, params),
      'item/tool/requestUserInput' => _questions(id, session, params),
      'mcpServer/elicitation/request' => _elicitation(id, session, params),
      _ => null,
    })?._about(
      [params['itemId'], params['approvalId'], params['turnId']].join('|'),
    );

CodexInteraction _approval(
  InteractionId id,
  SessionRef session, {
  required String title,
  required List<String> resources,
  required bool partial,
  required String? reason,
  required bool automatic,
  String command = '',
  List<Object?>? decisions,
}) {
  final raw = <String, Object?>{};
  final choices = <ApprovalChoice>[];
  void offer(Object? decision) {
    final name = switch (decision) {
      final String name => name,
      final Json body when body.length == 1 => body.keys.first,
      _ => null,
    };
    if (name == null || raw.containsKey(name)) return;
    final choice = _choice(name, decision);
    if (choice == null) return;
    raw[name] = decision;
    choices.add(choice);
  }

  for (final decision
      in decisions ??
          const [
            CodexDecision.accept,
            CodexDecision.session,
            CodexDecision.decline,
            CodexDecision.cancel,
          ]) {
    offer(decision);
  }
  // Codex always takes a plain refusal, and older ones list none.
  if (!choices.any((choice) => !choice.allows)) offer(CodexDecision.decline);
  return CodexInteraction(
    InteractionRequest(
      id: id,
      owner: SessionOwner(session),
      kind: const OpenValue.known(InteractionKind.permission),
      title: title,
      subject: _subject(
        command: command,
        resources: resources,
        reason: reason,
        partial: partial,
      ),
      choices: choices,
      autoApprovable: automatic && raw.containsKey(CodexDecision.accept),
    ),
    (response) => switch (response) {
      ApprovalResponse(:final choiceId) when raw.containsKey(choiceId) => {
        'decision': raw[choiceId],
      },
      _ => null,
    },
  );
}

CanonicalValue _subject({
  String command = '',
  required List<String> resources,
  required String? reason,
  required bool partial,
}) {
  final line = approvalText(command);
  final reached = approvalInput(resources);
  final why = reason == null ? null : approvalText(reason, limit: 2000);
  return CanonicalValue({
    if (command.isNotEmpty) 'command': line.text,
    'resources': reached.value,
    'reason': ?why?.text,
    if (partial || line.cut || reached.cut || (why?.cut ?? false))
      'partial': true,
  });
}

ApprovalChoice? _choice(String name, Object? decision) {
  ApprovalChoice choice({
    required bool allows,
    ApprovalScope scope = ApprovalScope.once,
    ResolutionScope resolves = ResolutionScope.request,
    CanonicalValue? preview,
  }) => ApprovalChoice(
    id: name,
    label: name,
    allows: allows,
    scope: OpenValue.known(scope),
    resolutionScope: OpenValue.known(resolves),
    scopePreview: preview,
  );
  switch (name) {
    case CodexDecision.accept:
      return choice(allows: true);
    case CodexDecision.session:
      return choice(
        allows: true,
        scope: ApprovalScope.session,
        resolves: ResolutionScope.session,
      );
    case CodexDecision.rule:
      final words = jsonList(
        jsonObject(jsonObject(decision)?[name])?['execpolicy_amendment'],
      ).whereType<String>().toList();
      if (words.isEmpty) return null;
      final pattern = '${words.join(' ')} …';
      // A lasting permission is never offered unseen.
      if (redactApprovalText(pattern) != pattern) return null;
      return choice(
        allows: true,
        scope: ApprovalScope.persistentRule,
        resolves: ResolutionScope.project,
        preview: CanonicalValue({
          'patterns': [pattern],
        }),
      );
    case CodexDecision.decline:
      return choice(allows: false);
    // It also ends the turn.
    case CodexDecision.cancel:
      return choice(allows: false, resolves: ResolutionScope.session);
    default:
      return null;
  }
}

/// What a request wants to reach beyond the sandbox.
List<String> _access(Object? permissions) {
  final asked = jsonObject(permissions);
  final files = jsonObject(asked?['fileSystem']);
  return {
    for (final key in const ['write', 'read'])
      for (final path in jsonList(files?[key]).whereType<String>())
        '$key: $path',
    // The newer list repeats those paths, and alone names the rest, such as
    // the whole disk or a pattern.
    for (final entry in jsonObjects(files?['entries']))
      '${entry['access']}: ${switch (entry['path']) {
        {'path': final String path} => path,
        {'pattern': final String pattern} => pattern,
        {'value': final Object? place} => jsonEncode(place),
        final other => jsonEncode(other),
      }}',
    if (jsonObject(asked?['network'])?['enabled'] == true) 'network',
  }.toList();
}

/// Whether [permissions] ask for something [_access] does not list, or in a
/// shape it does not read.
bool _unread(Object? permissions) {
  bool strange(Object? value, Map<String, bool Function(Object?)> known) =>
      value != null &&
      (value is! Json ||
          value.entries.any(
            (entry) =>
                entry.value != null &&
                !(known[entry.key]?.call(entry.value) ?? false),
          ));
  bool paths(Object? value) =>
      value is List<Object?> && value.every((path) => path is String);
  return strange(permissions, {
    'fileSystem': (files) => !strange(files, {
      'write': paths,
      'read': paths,
      'entries': (value) =>
          value is List<Object?> &&
          value.every(
            (entry) =>
                entry is Json &&
                entry['access'] is String &&
                entry['path'] is Json,
          ),
      'globScanMaxDepth': (depth) => depth is num,
    }),
    'network': (network) => !strange(network, {'enabled': (on) => on is bool}),
  });
}

/// Wider access than the sandbox gives, for the turn or for the session.
/// Never granted on the user's behalf.
CodexInteraction _permissions(
  InteractionId id,
  SessionRef session,
  Json params,
) {
  final asked = jsonObject(params['permissions']) ?? const {};
  return CodexInteraction(
    InteractionRequest(
      id: id,
      owner: SessionOwner(session),
      kind: const OpenValue.known(InteractionKind.permission),
      title: 'permissions',
      subject: _subject(
        resources: _access(asked),
        reason: jsonText(params['reason']),
        partial: _unread(asked),
      ),
      choices: [
        ?_choice(CodexDecision.accept, null),
        ?_choice(CodexDecision.session, null),
        ?_choice(CodexDecision.decline, null),
      ],
    ),
    (response) => switch (response) {
      ApprovalResponse(:final choiceId) => switch (choiceId) {
        CodexDecision.accept => {'permissions': asked, 'scope': 'turn'},
        CodexDecision.session => {'permissions': asked, 'scope': 'session'},
        CodexDecision.decline => {
          'permissions': <String, Object?>{},
          'scope': 'turn',
        },
        _ => null,
      },
      _ => null,
    },
  );
}

CodexInteraction? _questions(
  InteractionId id,
  SessionRef session,
  Json params,
) {
  final fields = <FormField>[];
  for (final question in jsonObjects(params['questions'])) {
    final key = jsonText(question['id']);
    if (key == null || fields.any((field) => field.key == key)) return null;
    final seen = <String>{};
    final options = [
      for (final option in jsonObjects(question['options']))
        if (jsonText(option['label']) case final label? when seen.add(label))
          FormOption(
            value: label,
            label: safeText(label, 500),
            description: switch (jsonText(option['description'])) {
              final text? => safeText(text, 2000),
              _ => null,
            },
          ),
    ];
    fields.add(
      FormField(
        key: key,
        kind: OpenValue.known(
          question['isSecret'] == true
              ? FormFieldKind.secret
              : options.isEmpty
              ? FormFieldKind.string
              : FormFieldKind.singleSelect,
        ),
        title: safeText(jsonText(question['question']) ?? '', 4000),
        description: switch (jsonText(question['header'])) {
          final header? => safeText(header, 500),
          _ => null,
        },
        required: true,
        acceptsCustom: options.isNotEmpty && question['isOther'] == true,
        options: question['isSecret'] == true ? const [] : options,
      ),
    );
  }
  if (fields.isEmpty) return null;
  return CodexInteraction(
    InteractionRequest(
      id: id,
      owner: SessionOwner(session),
      kind: const OpenValue.known(InteractionKind.question),
      title: fields.first.description ?? '',
      form: FormSpec(fields: fields),
      requiresInput: true,
    ),
    (response) => switch (response) {
      FormResponse(:final answers) => {
        'answers': {
          for (final field in fields)
            if (_words(answers[field.key]) case final words?)
              field.key: {'answers': words},
        },
      },
      // Dismissed: the agent goes on without an answer.
      null => {'answers': <String, Object?>{}},
      _ => null,
    },
  );
}

/// A form or a link an MCP server asks for, in the part of JSON Schema that
/// MCP allows: flat objects of simple values.
CodexInteraction? _elicitation(
  InteractionId id,
  SessionRef session,
  Json params,
) {
  final fields = <FormField>[];
  switch (params['mode']) {
    case 'url':
      final url = Uri.tryParse(jsonText(params['url']) ?? '');
      if (url == null || !{'http', 'https'}.contains(url.scheme)) return null;
      fields.add(
        FormField(
          key: 'url',
          kind: const OpenValue.known(FormFieldKind.externalLink),
          externalUrl: url.toString(),
        ),
      );
    case 'form' || 'openai/form' || 'openaiForm':
      final schema = jsonObject(params['requestedSchema']);
      final required = jsonList(schema?['required']);
      for (final MapEntry(:key, :value)
          in (jsonObject(schema?['properties']) ?? const {}).entries) {
        final field = _schemaField(key, value, required.contains(key));
        if (field == null) return null;
        fields.add(field);
      }
    default:
      return null;
  }
  final message = approvalText(jsonText(params['message']) ?? '', limit: 4000);
  if (fields.isEmpty && message.text.isEmpty) return null;
  // An MCP tool waiting for approval arrives as a form without fields, with
  // the call's arguments beside it.
  final meta = jsonObject(params['_meta']);
  final arguments = meta?['codex_approval_kind'] == 'mcp_tool_call'
      ? jsonObject(meta?['tool_params'])
      : null;
  final input = arguments == null ? null : approvalInput(arguments);
  return CodexInteraction(
    InteractionRequest(
      id: id,
      owner: SessionOwner(session),
      kind: const OpenValue.known(InteractionKind.form),
      title: message.text,
      subject: input == null && !message.cut
          ? null
          : CanonicalValue({
              'input': ?input?.value,
              if (message.cut || (input?.cut ?? false)) 'partial': true,
            }),
      form: FormSpec(fields: fields),
      requiresInput: true,
    ),
    (response) => switch (response) {
      FormResponse(:final answers) => {
        'action': 'accept',
        'content': {
          for (final field in fields)
            if (field.kind.known != FormFieldKind.externalLink)
              field.key: ?answers[field.key]?.toJson(),
        },
      },
      null => {'action': 'decline'},
      _ => null,
    },
  );
}

FormField? _schemaField(String key, Object? value, bool required) {
  final schema = jsonObject(value);
  if (schema == null) return null;
  final choices = jsonList(schema['enum']).whereType<String>().toList();
  final titled = <String, String>{
    for (final one in [
      ...jsonObjects(schema['oneOf']),
      ...jsonObjects(jsonObject(schema['items'])?['anyOf']),
    ])
      if (one case {'const': final String word} when word.isNotEmpty)
        word: jsonText(one['title']) ?? word,
  };
  final many = jsonList(
    jsonObject(schema['items'])?['enum'],
  ).whereType<String>().toList();
  final Map<String, String> options = titled.isNotEmpty
      ? titled
      : {for (final value in choices.isEmpty ? many : choices) value: value};
  final kind = switch (schema['type']) {
    'array' when options.isNotEmpty => FormFieldKind.multiSelect,
    'string' || null when options.isNotEmpty => FormFieldKind.singleSelect,
    'string' => FormFieldKind.string,
    'number' => FormFieldKind.number,
    'integer' => FormFieldKind.integer,
    'boolean' => FormFieldKind.boolean,
    _ => null,
  };
  if (kind == null) return null;
  return FormField(
    key: key,
    kind: OpenValue.known(kind),
    title: safeText(jsonText(schema['title']) ?? key, 500),
    description: switch (jsonText(schema['description'])) {
      final text? => safeText(text, 2000),
      _ => null,
    },
    required: required,
    options: [
      for (final MapEntry(:key, :value) in options.entries)
        FormOption(value: key, label: safeText(value, 500)),
    ],
  );
}

List<String>? _words(FormAnswer? answer) => switch (answer) {
  null => null,
  StringAnswer(:final value) ||
  SingleSelectAnswer(:final value) ||
  SecretAnswer(:final value) => [value],
  MultiSelectAnswer(:final values) => values,
  final other => ['${other.toJson()}'],
};
