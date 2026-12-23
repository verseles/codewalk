import 'package:codewalk/features/attention/attention_text.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_ar.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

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
