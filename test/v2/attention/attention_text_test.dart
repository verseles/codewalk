import 'package:codewalk/features/attention/attention_detail.dart';
import 'package:codewalk/features/attention/attention_text.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_ar.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sessions/live_fakes.dart';
import 'attention_fakes.dart';

const _session = SessionRef(HostId('h'), HarnessInstanceId('h'), 'ses_one');
final _l = V2LocalizationsEn();

AttentionItem _item(
  AttentionKind kind, {
  String title = 'Fix the login',
  bool known = true,
}) => AttentionItem(
  id: 'id',
  kind: kind,
  session: _session,
  asker: _session,
  title: title,
  outcomeKnown: known,
);

void main() {
  test('each kind says what happened, under the conversation\'s title', () {
    String body(AttentionKind kind, {bool known = true}) =>
        attentionNotice(_l, _item(kind, known: known), target: _session).body;
    expect(body(AttentionKind.approval), 'Needs your approval');
    expect(body(AttentionKind.question), 'Has a question for you');
    expect(body(AttentionKind.failed), 'Stopped with an error');
    expect(body(AttentionKind.finished), 'Finished');
    // The server did not say how it ended.
    expect(body(AttentionKind.finished, known: false), 'Turn ended');
    final notice = attentionNotice(
      _l,
      _item(AttentionKind.finished),
      target: _session,
    );
    expect(notice.title, 'Fix the login');
    expect(notice.route, '/s/h/ses_one');
    final arabic = attentionNotice(
      V2LocalizationsAr(),
      _item(AttentionKind.approval, title: ' '),
      target: _session,
    );
    expect(arabic.title, V2LocalizationsAr().sessionExportUntitled);
    expect(arabic.body, V2LocalizationsAr().attentionNeedsApproval);
  });

  test('a key in a title is removed before the cut', () {
    const key = 'sk-ant-abcdefghijklmnopqrstuvwxyz0123456789';
    String title(String text) => attentionNotice(
      _l,
      _item(AttentionKind.finished, title: text),
      target: _session,
    ).title;
    expect(title('Use $key now'), 'Use [redacted] now');
    // One that crosses the limit leaves nothing of itself.
    final crossing = title('${'x ' * 55}$key');
    expect(crossing, isNot(contains('sk-')));
    expect(title('two\nlines'), 'two lines');
  });

  test('a detail follows, on one line, cut and without its secrets', () {
    String body(String detail) => attentionNotice(
      _l,
      _item(AttentionKind.approval),
      target: _session,
      detail: detail,
    ).body;
    expect(body('bash: git\n  push'), 'Needs your approval: bash: git push');
    expect(body('  '), 'Needs your approval');
    final long = body('word ' * 100);
    expect(long, hasLength('Needs your approval: '.length + 199 + 1));
    expect(long, endsWith('word…'));
    // Neither a key nor a private key that crosses the cut leaves a piece.
    const key = 'sk-ant-abcdefghijklmnopqrstuvwxyz0123456789';
    expect(body('${'a ' * 95}$key end'), isNot(contains('sk-')));
    const pem =
        '-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA7\nQmFzZTY0\n'
        '-----END RSA PRIVATE KEY-----';
    final block = body('${'b ' * 85}$pem');
    expect(block, isNot(contains('MII')));
    expect(block, isNot(contains('PRIVATE')));
    // A cut never halves a character.
    expect(body('${'c' * 199}😀😀'), endsWith('${'c' * 9}…'));
  });

  test('hidden content leaves only the app and the kind', () {
    for (final (kind, known, text) in [
      (AttentionKind.approval, true, 'A conversation needs your approval'),
      (AttentionKind.question, true, 'A conversation has a question for you'),
      (AttentionKind.failed, true, 'A conversation stopped with an error'),
      (AttentionKind.finished, true, 'A conversation finished'),
      (AttentionKind.finished, false, 'A conversation’s turn ended'),
    ]) {
      final notice = attentionNotice(
        _l,
        _item(kind, known: known),
        target: _session,
        detail: 'rm -rf /',
        hidden: true,
      );
      expect(notice.title, 'CodeWalk');
      expect(notice.body, text);
      expect(notice.route, '/s/h/ses_one', reason: 'a tap still opens it');
    }
  });

  group('what an open view adds', () {
    AttentionItem asked(InteractionRequest request) => AttentionItem(
      id: 'id',
      kind: attentionKindOf(request.kind.known),
      session: _session,
      asker: _session,
      request: request,
    );
    String? detail(InteractionRequest request) => attentionDetail(
      asked(request),
      liveState(_session, interactions: [request]),
    );

    test('a permission: its files or command and its reason', () {
      expect(detail(askOf(_session, 'a')), 'bash');
      expect(
        detail(
          askOf(
            _session,
            'a',
            subject: {
              'resources': ['git push', 'main.dart'],
              'reason': 'Publish it',
            },
          ),
        ),
        'bash: git push, main.dart · Publish it',
      );
      expect(
        detail(askOf(_session, 'a', kind: InteractionKind.planApproval)),
        isNull,
      );
      // One that is not in the view, as a list told it.
      expect(
        attentionDetail(asked(askOf(_session, 'b')), liveState(_session)),
        isNull,
      );
      expect(attentionDetail(asked(askOf(_session, 'b')), null), isNull);
    });

    test('a question: all the words of its first field', () {
      InteractionRequest form(FormField field) => askOf(
        _session,
        'a',
        kind: InteractionKind.form,
        title: 'Form',
        form: FormSpec(fields: [field]),
      );
      const kind = OpenValue.known(FormFieldKind.string);
      expect(
        detail(form(FormField(key: 'k', kind: kind, description: 'Which?'))),
        'Form · Which?',
      );
      expect(detail(form(FormField(key: 'k', kind: kind))), 'Form');
    });

    test('an end: the error, or the answer without its markup', () {
      final error = ErrorInfo(
        kind: const OpenValue.known(ErrorKind.unknown),
        rawType: 'x',
        rawMessage: 'Rate limited',
      );
      expect(
        attentionDetail(
          _item(AttentionKind.failed),
          liveState(
            _session,
            items: [
              outcomeOf(_session, 'a', kind: OutcomeKind.failed, error: error),
            ],
          ),
        ),
        'Rate limited',
      );
      AssistantText text(String id, String text) => AssistantText(
        meta: liveMeta(_session, id),
        text: text,
        complete: true,
      );
      expect(
        attentionDetail(
          _item(AttentionKind.finished),
          liveState(
            _session,
            items: [
              text('1', 'Older'),
              text('2', '**Done.** See [the file](a.dart).\n```\ncode\n```'),
              outcomeOf(_session, 'a'),
            ],
          ),
        ),
        'Done. See the file.',
      );
      expect(
        attentionDetail(_item(AttentionKind.finished), liveState(_session)),
        isNull,
      );
    });
  });

  test('a request of an unknown kind waits for an approval', () {
    expect(attentionKindOf(null), AttentionKind.approval);
    expect(
      attentionKindOf(InteractionKind.planApproval),
      AttentionKind.approval,
    );
    expect(
      attentionKindOf(InteractionKind.installationConsent),
      AttentionKind.approval,
    );
    expect(attentionKindOf(InteractionKind.form), AttentionKind.question);
    expect(attentionKindOf(InteractionKind.question), AttentionKind.question);
  });
}
