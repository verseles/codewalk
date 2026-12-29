import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

const _session = SessionRef(HostId('h'), HarnessInstanceId('i'), 's');

OmpInteraction? _parse(
  Map<String, Object?> frame, {
  ({String name, Object? input})? call,
}) => OmpInteraction.parse(
  {'type': 'extension_ui_request', 'id': 'd', ...frame},
  session: _session,
  runId: 'r',
  call: (_) => call,
);

void main() {
  const options = ['Approve', 'Approve bash for this session', 'Deny'];

  test('a recorded approval offers its exact labels, one of them alone', () {
    final frame = recording('approval')
        .map((r) => r.message)
        .whereType<Map<String, Object?>>()
        .firstWhere((m) => m['approval'] == true);
    final ask = OmpInteraction.parse(
      frame,
      session: _session,
      runId: 'r',
      call: (_) => (
        name: 'bash',
        input: {'command': 'echo recorded; echo second', 'timeout': 5},
      ),
    )!;
    expect(ask.request.title, 'bash');
    expect(ask.request.choices.map((c) => c.id), options);
    expect(ask.request.subject!.value, {
      'toolUseId': 'call_7_0',
      'tool': 'bash',
      'command': 'echo recorded; echo second',
      'input': {'timeout': 5},
    });
    expect(ask.allowOnce(), {'value': 'Approve'});
    expect(ask.answer(ApprovalResponse(options[1])), {'value': options[1]});
    expect(() => ask.answer(ApprovalResponse('approve')), throwsArgumentError);
    expect(ask.responseOf({'value': 'Deny'}), isA<ApprovalResponse>());
    expect(ask.responseOf(ask.dismiss()), isNull);
  });

  test('nothing but an exact approval is ever answered by itself', () {
    final others = [
      {'approval': true, 'options': options},
      {
        'approval': true,
        'toolCallId': 'c',
        'options': ['Approve and execute', 'Refine plan'],
      },
      {
        'approval': true,
        'toolCallId': 'c',
        'options': ['Approve', 'Approve everything', 'Deny'],
      },
      {'toolCallId': 'c', 'options': options},
    ];
    for (final frame in others) {
      final ask = _parse({'method': 'select', 'title': 'T', ...frame})!;
      expect(ask.allowOnce(), isNull, reason: '$frame');
      expect(ask.request.oneTimeAllow, isNull);
      expect(ask.unsupported, frame['approval'] == true);
    }
  });

  test('a call inside another one shows what omp tells, marked partial', () {
    final ask = _parse({
      'method': 'select',
      'title': 'Allow tool: write\nPath: note.txt',
      'options': ['Approve', 'Deny'],
      'approval': true,
      'toolCallId': 'inner',
      'parentToolCallId': 'outer',
    })!;
    expect(ask.request.title, 'write');
    expect(ask.request.subject!.value, {
      'toolUseId': 'outer',
      'tool': 'write',
      'input': 'Path: note.txt',
      'partial': true,
    });
  });

  test('plain dialogs become one field', () {
    Object? sent(Map<String, Object?> frame, FormAnswer answer) =>
        _parse(frame)!.answer(FormResponse(FormAnswers({'value': answer})));
    expect(
      sent({
        'method': 'select',
        'options': ['a', 'b'],
      }, const SingleSelectAnswer('b')),
      {'value': 'b'},
    );
    expect(sent({'method': 'confirm'}, const BooleanAnswer(true)), {
      'confirmed': true,
    });
    expect(sent({'method': 'input', 'secret': true}, const SecretAnswer('x')), {
      'value': 'x',
    });
    expect(_parse({'method': 'ask'})!.unsupported, isTrue);
    expect(
      _parse({
        'method': 'select',
        'options': ['a', 'a'],
      })!.unsupported,
      isTrue,
    );
    expect(_parse({'method': 'setWidget'}), isNull);
  });

  test('a form that breaks its own rules is not sent', () {
    final ask = _parse({
      'method': 'form',
      'html':
          '<form><p>Name it</p><input name="n" required minlength="3" '
          'pattern="[a-z]+"><input type="number" name="k" max="4">'
          '<input type="checkbox" name="ok" required></form>',
    })!;
    expect(ask.request.title, 'Name it');
    Object? send(String n, num k, {bool ok = true}) => ask.answer(
      FormResponse(
        FormAnswers({
          'n': StringAnswer(n),
          'k': NumberAnswer(k),
          'ok': BooleanAnswer(ok),
        }),
      ),
    );
    expect(send('abc', 4), {
      'data': {'n': 'abc', 'k': 4, 'ok': 'on'},
    });
    for (final bad in [
      () => send('   ', 1),
      () => send('ab', 1),
      () => send('abC', 1),
      () => send('abc', 5),
      () => send('abc', 1, ok: false),
    ]) {
      expect(bad, throwsArgumentError);
    }
  });

  test('a stop closes the dialog it names', () {
    expect(
      recording('approval_two')
          .map((r) => r.message)
          .whereType<Map<String, Object?>>()
          .map(ompClosedDialog)
          .nonNulls,
      contains('1606e4701a493373'),
    );
  });
}
