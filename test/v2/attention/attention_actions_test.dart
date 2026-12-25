import 'package:codewalk/features/attention/attention_actions.dart';
import 'package:codewalk/features/attention/attention_detail.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _session = SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_one');
final _l = V2LocalizationsEn();

ApprovalChoice _choice(
  String id, {
  required bool allows,
  ApprovalScope scope = ApprovalScope.once,
}) => ApprovalChoice(
  id: id,
  label: id,
  allows: allows,
  scope: OpenValue.known(scope),
  resolutionScope: const OpenValue.known(ResolutionScope.request),
);

InteractionRequest _permission(
  Object subject, {
  String title = 'shell',
  InteractionKind kind = InteractionKind.permission,
}) => InteractionRequest(
  id: const InteractionId('per_1'),
  owner: const SessionOwner(_session),
  kind: OpenValue.known(kind),
  title: title,
  subject: CanonicalValue(subject),
  choices: [
    _choice('once', allows: true),
    _choice('always', allows: true, scope: ApprovalScope.persistentProject),
    _choice('reject', allows: false),
  ],
);

InteractionRequest _question(List<FormField> fields, {String title = ''}) =>
    InteractionRequest(
      id: const InteractionId('q_1'),
      owner: const SessionOwner(_session),
      kind: const OpenValue.known(InteractionKind.question),
      title: title,
      form: FormSpec(fields: fields),
    );

FormField _field({
  FormFieldKind kind = FormFieldKind.singleSelect,
  String title = 'Which one?',
  String? description,
  String? said,
  List<String> options = const [],
  bool custom = false,
  bool hidden = false,
}) => FormField(
  key: 'a',
  kind: OpenValue.known(kind),
  title: title,
  description: description,
  acceptsCustom: custom,
  hidden: hidden,
  options: [
    for (final o in options)
      FormOption(value: 'v_$o', label: o, description: said),
  ],
);

void main() {
  ({List<String> ids, String? body}) read(InteractionRequest? request) {
    final (:actions, :body) = attentionActions(
      _l,
      AttentionItem(
        id: 'id',
        kind: AttentionKind.approval,
        session: _session,
        asker: _session,
        request: request,
      ),
    );
    return (ids: [for (final action in actions) action.id], body: body);
  }

  test('one tap allows only what a banner shows whole', () {
    final short = read(_permission({'command': 'git push'}));
    expect(short.ids, ['allow', 'refuse']);
    expect(short.body, 'shell: git push');
    // 40 characters fit, 41 do not.
    expect(read(_permission({'command': 'x' * 33})).ids, ['allow', 'refuse']);
    final long = read(_permission({'command': 'x' * 34}));
    expect(long.ids, ['refuse']);
    expect(long.body, isNull);
    for (final subject in [
      {'command': 'git push', 'partial': true},
      {'command': 'a\nrm b'},
      {'command': 'a \u202e b'},
      {'command': 'a\u200bb'},
      {'command': 'a  b'},
      {'command': 'login $credentialRedaction'},
      {'command': 'ls', 'reason': 'because it is needed for the next step'},
      {
        'resources': ['a'],
        'input': {'mode': 'overwrite everything that is there'},
      },
      {
        'resources': ['a.dart'],
      },
      {
        'resources': ['a.dart'],
        'input': <String, Object?>{},
      },
      {'tool': 'Edit', 'input': <String, Object?>{}},
      const <String, Object?>{},
    ]) {
      expect(read(_permission(subject)).ids, ['refuse'], reason: '$subject');
    }
  });

  test('all that is asked is in the words, whatever the harness', () {
    final (:text, :whole) = approvalSummary(
      _permission({
        'tool': 'Bash',
        'command': 'make',
        'resources': ['/a'],
        'input': {'timeout': 5},
        'reason': 'Build',
      }, title: 'Build it'),
    );
    expect(text, 'Build it: Bash, make, /a, timeout: 5 · Build');
    expect(whole, isTrue);
  });

  test('a plan, a failure and a wait without its request have none', () {
    expect(read(null).ids, isEmpty);
    expect(
      read(
        _permission({'command': 'ls'}, kind: InteractionKind.planApproval),
      ).ids,
      isEmpty,
    );
  });

  test('a question is typed, or picked from two or three short options', () {
    final closed = read(
      _question([
        _field(options: ['Yes', 'No']),
      ]),
    );
    expect(closed.ids, ['option0', 'option1']);
    expect(closed.body, 'Which one?');
    expect(
      read(
        _question([
          _field(options: ['Yes', 'No'], custom: true),
        ]),
      ).ids,
      ['reply'],
    );
    expect(read(_question([_field(kind: FormFieldKind.string)])).ids, [
      'reply',
    ]);
    for (final fields in [
      [
        _field(options: ['A']),
      ],
      [
        _field(options: ['A', 'B', 'C', 'D']),
      ],
      [
        _field(options: ['A long first option', 'A long second option']),
      ],
      [
        _field(options: ['A', 'B'], hidden: true),
      ],
      [
        _field(kind: FormFieldKind.multiSelect, options: ['A', 'B']),
      ],
      [_field(kind: FormFieldKind.string, title: '')],
      [_field(kind: FormFieldKind.string, title: credentialRedaction)],
      [_field(kind: FormFieldKind.secret)],
      [_field(kind: FormFieldKind.boolean)],
      [_field(kind: FormFieldKind.string, title: 'x' * 201)],
      [
        _field(kind: FormFieldKind.string),
        FormField(key: 'b', kind: const OpenValue.known(FormFieldKind.string)),
      ],
    ]) {
      expect(read(_question(fields)).ids, isEmpty);
    }
  });

  test('no part of a question is left out', () {
    // Codex has the question in the title and a heading in the description.
    final codex = read(
      _question([
        _field(title: 'Drop it all?', description: 'DB', options: ['Y', 'N']),
      ], title: 'DB'),
    );
    expect(codex.ids, hasLength(2));
    expect(codex.body, 'DB · Drop it all?');
    expect(
      read(
        _question([
          _field(
            title: 'Drop the production tables now?',
            description: 'Database',
            options: ['Yes', 'No'],
          ),
        ]),
      ).ids,
      isEmpty,
    );
    // A form's message is the request's own title.
    final typed = read(
      _question([
        _field(title: 'Name', kind: FormFieldKind.string),
      ], title: 'Which table goes?'),
    );
    expect(typed.ids, ['reply']);
    expect(typed.body, 'Which table goes? · Name');
    // What an option means shows with it, or it is no button.
    final said = [
      _field(options: ['A', 'B'], said: 'x'),
      _field(options: ['A', 'B'], said: 'x', custom: true),
    ];
    expect(read(_question([said.first])).ids, isEmpty);
    expect(read(_question([said.last])).body, 'Which one? · A: x · B: x');
    for (final odd in ['\u202e', '\u3164', '\u{e0041}', '\u2800']) {
      expect(read(_permission({'command': 'a$odd'})).ids, ['refuse']);
      expect(
        read(
          _question([
            _field(options: ['A$odd', 'B']),
          ]),
        ).ids,
        isEmpty,
      );
    }
  });

  test('several ways to allow once are for the app', () {
    final asked = _permission({'command': 'ls'});
    final two = InteractionRequest(
      id: asked.id,
      owner: asked.owner,
      kind: asked.kind,
      title: asked.title,
      subject: asked.subject,
      autoApprovable: true,
      choices: [_choice('once2', allows: true), ...asked.choices],
    );
    expect(read(two).ids, ['refuse']);
    expect(two.automaticChoice?.id, 'once2');
  });

  test('the digest changes with what is asked, not with the choices', () {
    final one = attentionDigest(_permission({'command': 'ls'}));
    expect(attentionDigest(_permission({'command': 'ls'})), one);
    expect(attentionDigest(_permission({'command': 'ls -a'})), isNot(one));
    final asked = attentionDigest(
      _question([
        _field(options: ['Yes', 'No']),
      ]),
    );
    expect(
      attentionDigest(
        _question([
          _field(options: ['No', 'Yes']),
        ]),
      ),
      isNot(asked),
    );
  });
}
