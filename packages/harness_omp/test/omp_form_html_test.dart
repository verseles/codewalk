import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

void main() {
  final forms = [
    for (final r in recording('ask_form'))
      if (r.message case {'method': 'form', 'html': final String html}) html,
  ];

  test('sends every control of the recorded form, defaults included', () {
    final form = OmpForm.parse(forms[2])!;
    final defaults = {
      for (final f in form.spec.fields) f.key: ?f.defaultAnswer,
    };
    final sent = form.encode(
      FormAnswers({...defaults, 'title': const StringAnswer('demo')}),
    );
    expect(sent, {
      'features': ['auth'],
      'workers': 2,
      'title': 'demo',
      'notes': '',
      'region': 'eu',
    });
  });

  test('swipe cards and shared names have no faithful form', () {
    expect(OmpForm.parse(forms.last), isNull);
    expect(OmpForm.titleOf(forms.last), 'Which findings should I fix?');
    expect(
      OmpForm.parse('<form><input name="a"><input name="a"></form>'),
      isNull,
    );
  });
}
