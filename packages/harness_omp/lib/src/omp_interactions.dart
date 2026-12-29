import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/projection_json.dart';

import 'omp_form_html.dart';

/// The choices of an exact tool approval, or null for any other set of options.
/// Only the first one, which allows a single call, is ever automatic.
List<ApprovalChoice>? ompApprovalChoices(Object? options) {
  if (options is! List || options.length < 2 || options.length > 3) return null;
  if (options.first != 'Approve' || options.last != 'Deny') return null;
  final session = options.length == 3 ? options[1] : null;
  if (options.length == 3 &&
      (session is! String ||
          !RegExp(r'^Approve .+ for this session$').hasMatch(session))) {
    return null;
  }
  ApprovalChoice choice(String label, {bool allows = true, bool once = true}) =>
      ApprovalChoice(
        id: label,
        label: label,
        allows: allows,
        scope: OpenValue.known(
          once ? ApprovalScope.once : ApprovalScope.session,
        ),
        resolutionScope: OpenValue.known(
          once ? ResolutionScope.request : ResolutionScope.session,
        ),
      );
  return [
    choice('Approve'),
    if (session is String) choice(session, once: false),
    choice('Deny', allows: false),
  ];
}

/// The dialog that omp closed by itself with [frame], if it did.
String? ompClosedDialog(Json frame) =>
    frame['type'] == 'extension_ui_request' && frame['method'] == 'cancel'
    ? nonempty(frame['targetId'])
    : null;

const _field = 'value';

/// A dialog of omp as a canonical request, and what answers it.
final class OmpInteraction {
  const OmpInteraction._(this.dialogId, this.request, this._method, this._form);

  final String dialogId;
  final InteractionRequest request;
  final String _method;
  final OmpForm? _form;

  /// Whether CodeWalk has no faithful way to show it: only [dismiss] is left.
  bool get unsupported => request.choices.isEmpty && request.form == null;

  /// The dialog of [frame], or null when it asks for nothing. [call] finds the
  /// name and arguments of a tool call seen before.
  static OmpInteraction? parse(
    Json frame, {
    required SessionRef session,
    required String runId,
    ({String name, Object? input})? Function(String toolCallId)? call,
  }) {
    final id = nonempty(frame['id']), method = nonempty(frame['method']);
    if (frame['type'] != 'extension_ui_request' || id == null) return null;
    if (!const {
      'select',
      'confirm',
      'input',
      'editor',
      'ask',
      'form',
    }.contains(method)) {
      return null;
    }
    final title = nonempty(frame['title']);
    final toolCallId = nonempty(frame['toolCallId']);
    final parent = nonempty(frame['parentToolCallId']);

    OmpInteraction made(
      InteractionKind kind, {
      String? shown,
      List<ApprovalChoice> choices = const [],
      FormSpec? form,
      OmpForm? html,
      Json subject = const {},
    }) => OmpInteraction._(
      id,
      InteractionRequest(
        id: InteractionId('$runId:$id'),
        owner: SessionOwner(session),
        kind: OpenValue.known(kind),
        title: approvalText(shown ?? title ?? 'Oh My Pi', limit: 400).text,
        choices: choices,
        form: form,
        subject: CanonicalValue({
          'toolUseId': ?(parent ?? toolCallId),
          ...subject,
        }),
        requiresInput: kind != InteractionKind.permission,
        autoApprovable: kind == InteractionKind.permission,
      ),
      method!,
      html,
    );

    if (frame['approval'] == true) {
      final choices = method == 'select' && toolCallId != null
          ? ompApprovalChoices(frame['options'])
          : null;
      if (choices == null) {
        return made(InteractionKind.form);
      }
      final (:shown, :subject) = _tool(title ?? '', call?.call(toolCallId!));
      return made(
        InteractionKind.permission,
        shown: shown,
        choices: choices,
        subject: subject,
      );
    }

    if (method == 'form') {
      final source = nonempty(frame['html']) ?? '';
      final form = OmpForm.parse(source);
      return made(
        InteractionKind.form,
        shown: nonempty(form?.title) ?? OmpForm.titleOf(source),
        form: form?.spec,
        html: form,
      );
    }
    final field = _single(method!, frame);
    return made(
      InteractionKind.form,
      form: field == null ? null : FormSpec(fields: [field]),
    );
  }

  static ({String shown, Json subject}) _tool(
    String title,
    ({String name, Object? input})? call,
  ) {
    final lines = title.split('\n');
    final told = RegExp(r'^Allow tool: (.+)$').firstMatch(lines.first)?[1];
    if (call == null) {
      // A call made inside another one: omp only describes it, perhaps cut.
      final text = approvalText(lines.skip(1).join('\n').trim()).text;
      return (
        shown: told ?? lines.first,
        subject: {'tool': ?told, 'input': ?nonempty(text), 'partial': true},
      );
    }
    final arguments = object(call.input);
    final command = nonempty(arguments['command']);
    final shownCommand = command == null ? null : approvalText(command);
    final input = approvalInput(
      command == null ? call.input : ({...arguments}..remove('command')),
    );
    final value = input.value;
    return (
      shown: call.name,
      subject: {
        'tool': approvalText(call.name, limit: 400).text,
        'command': ?shownCommand?.text,
        if (value is! Map || value.isNotEmpty) 'input': ?value,
        if (input.cut || (shownCommand?.cut ?? false)) 'partial': true,
      },
    );
  }

  static FormField? _single(String method, Json frame) {
    switch (method) {
      case 'select':
        final options = frame['options'];
        if (options is! List ||
            options.isEmpty ||
            options.length > 200 ||
            options.any((o) => o is! String || o.isEmpty) ||
            options.toSet().length != options.length) {
          return null;
        }
        final details = objects(frame['optionDetails']).toList();
        final aligned = details.length == options.length;
        return FormField(
          key: _field,
          kind: const OpenValue.known(FormFieldKind.singleSelect),
          title: '',
          required: true,
          options: [
            for (final (i, option) in options.cast<String>().indexed)
              FormOption(
                value: option,
                label: safeText(option, 400),
                description: switch (aligned
                    ? nonempty(details[i]['description'])
                    : null) {
                  final text? => safeText(text, 4000),
                  null => null,
                },
              ),
          ],
        );
      case 'confirm':
        return FormField(
          key: _field,
          kind: const OpenValue.known(FormFieldKind.boolean),
          title: safeText(nonempty(frame['message']) ?? '', 4000),
          defaultAnswer: const BooleanAnswer(false),
        );
      case 'input' || 'editor':
        final secret = frame['secret'] == true;
        final prefill = nonempty(frame['prefill']);
        final placeholder = nonempty(frame['placeholder']);
        return FormField(
          key: _field,
          kind: OpenValue.known(
            secret ? FormFieldKind.secret : FormFieldKind.string,
          ),
          title: '',
          description: placeholder == null ? null : safeText(placeholder, 400),
          defaultAnswer: prefill == null
              ? null
              : secret
              ? SecretAnswer(prefill)
              : StringAnswer(prefill),
        );
      default:
        return null;
    }
  }

  /// The members that answer the dialog. Only for a [response] to what was
  /// offered: omp checks nothing before it uses the answer.
  Json answer(InteractionResponse response) {
    if (request.validateResponse(response).isNotEmpty) {
      throw ArgumentError('Answer does not match the offered options');
    }
    switch (response) {
      case ApprovalResponse(:final choiceId):
        return {'value': choiceId};
      case FormResponse(:final answers):
        for (final field in request.form!.fields) {
          if (brokenFormRule(field, answers[field.key]) != null) {
            throw ArgumentError('Answer breaks a rule of the form');
          }
        }
        if (_form case final form?) return {'data': form.encode(answers)};
        final value = answers[_field]?.toJson();
        return _method == 'confirm'
            ? {'confirmed': value == true}
            : {'value': value ?? ''};
    }
  }

  /// What Allow all answers, or null when a person must.
  Json? allowOnce() => switch (request.automaticChoice) {
    final choice? => answer(ApprovalResponse(choice.id)),
    null => null,
  };

  /// Closes the dialog. For a form of the agent, omp also ends the turn.
  Json dismiss() => const {'cancelled': true};

  /// The choice that an [answer] in the journal made, for the history.
  InteractionResponse? responseOf(Json answer) {
    final value = nonempty(answer['value']);
    if (value == null || request.choices.isEmpty) return null;
    final response = ApprovalResponse(value);
    return request.validateResponse(response).isEmpty ? response : null;
  }
}
