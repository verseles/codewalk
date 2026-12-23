import 'dart:convert';

import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

void main() {
  test('the request stays under what Codex takes, whatever the title', () {
    expect(codexTitlePrompt(''), isNot(contains('has now')));
    final long = codexTitlePrompt('標題\n' * 4000);
    expect(utf8.encode(long).length, lessThan(4000));
    expect(long, isNot(contains('\n')));
    expect(
      codexTitlePrompt('run with password=hunter2-hunter2'),
      isNot(contains('hunter2')),
    );
  });

  test('the answer is one clean line, or nothing', () {
    expect(codexTitleAnswer('Fix the login'), 'Fix the login');
    expect(codexTitleAnswer('\n\n"Fix the login"\nBecause…'), 'Fix the login');
    expect(codexTitleAnswer('**"Fix the login"**'), 'Fix the login');
    expect(codexTitleAnswer('“Fix  the login”'), 'Fix the login');
    expect(codexTitleAnswer('# Fix `login.dart`'), 'Fix `login.dart`');
    expect(codexTitleAnswer('"A" and "B"'), '"A" and "B"');
    expect(codexTitleAnswer('```\nFix the login\n```'), 'Fix the login');
    expect(codexTitleAnswer('\u{1F399}\uFE0F Fix'), 'Fix');
    expect(codexTitleAnswer('x' * 300), hasLength(100));
    expect(codexTitleAnswer(' \n \n'), isNull);
    expect(codexTitleAnswer(null), isNull);
  });

  test('a sub-agent names its parent in either place', () {
    const spawn = {
      'subAgent': {
        'thread_spawn': {'parent_thread_id': 'up', 'depth': 1},
      },
    };
    expect(codexParentThread({'parentThreadId': 'p', 'source': spawn}), 'p');
    expect(codexParentThread({'parentThreadId': null, 'source': spawn}), 'up');
    expect(codexParentThread({'source': 'vscode'}), isNull);
    expect(
      codexParentThread({
        'source': {'subAgent': 'review'},
      }),
      isNull,
    );
  });

  test('a thread named by a dictated message is shown without the mark', () {
    expect(
      codexTitle({'preview': '\u{1F399}\uFE0F Fix the login'}),
      'Fix the login',
    );
  });
}
