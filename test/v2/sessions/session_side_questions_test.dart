import 'dart:async';

import 'package:codewalk/features/sessions/session_builtin_commands.dart';
import 'package:codewalk/features/sessions/session_side_questions.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Port implements SessionSideQuestionPort {
  @override
  final Object scope = Object();

  final asked = <String>[];
  final pending = <Completer<SessionSideAnswer>>[];

  @override
  bool get canAsk => true;

  @override
  Future<SessionSideAnswer> ask(String question) {
    asked.add(question);
    final answer = Completer<SessionSideAnswer>();
    pending.add(answer);
    return answer.future;
  }
}

void main() {
  test('/btw keeps the words after its name (#617)', () {
    expect(
      parseSessionBuiltinCommand('/btw where is the config?'),
      SessionBuiltinCommand.btw,
    );
    expect(
      sessionBuiltinArguments('/btw  where is\nthe config? '),
      'where is\nthe config?',
    );
    expect(sessionBuiltinArguments('/btw'), '');
  });

  testWidgets('the panel asks, waits and shows each answer', (tester) async {
    final port = _Port();
    final log = SideQuestionLog.forTest();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SideQuestionsPanel(log: log, port: () => port),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('side-questions-field')),
      'Which file?',
    );
    await tester.tap(find.byKey(const ValueKey('side-questions-send')));
    await tester.pump();
    expect(port.asked, ['Which file?']);
    expect(find.text('Which file?'), findsOneWidget);
    port.pending.single.complete((
      outcome: SessionSideQuestionOutcome.answered,
      text: 'lib/a.dart',
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('lib/a.dart', findRichText: true), findsWidgets);
    await tester.enterText(
      find.byKey(const ValueKey('side-questions-field')),
      'And?',
    );
    await tester.tap(find.byKey(const ValueKey('side-questions-send')));
    await tester.pump();
    port.pending.last.complete((
      outcome: SessionSideQuestionOutcome.failed,
      text: null,
    ));
    await tester.pumpAndSettle();
    expect(find.text('No answer. Try again.'), findsOneWidget);
    // An empty answer is no answer too.
    await tester.enterText(
      find.byKey(const ValueKey('side-questions-field')),
      'Empty?',
    );
    await tester.tap(find.byKey(const ValueKey('side-questions-send')));
    await tester.pump();
    port.pending.last.complete((
      outcome: SessionSideQuestionOutcome.answered,
      text: '  ',
    ));
    await tester.pumpAndSettle();
    expect(find.text('No answer. Try again.'), findsNWidgets(2));
  });
}
