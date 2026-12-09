import 'package:codewalk/features/sessions/session_quote.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('markdownQuote preserves logical lines and normalizes line endings', () {
    expect(markdownQuote('one\r\n\r\ntwo\n'), '> one\n>\n> two');
    expect(markdownQuote('  \n\r'), isEmpty);
  });

  test('quote insertion leaves the caret on the comment line', () {
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    expect(insertQuoteIntoDraft(draft, 'first\nsecond'), isTrue);
    expect(draft.text, '> first\n> second\n\n');
    expect(draft.selection.baseOffset, draft.text.length);
    expect(draft.selection.isCollapsed, isTrue);
  });

  test(
    'quote insertion separates existing text and preserves following text',
    () {
      final draft = TextEditingController(text: 'before\nafter')
        ..selection = const TextSelection.collapsed(offset: 7);
      addTearDown(draft.dispose);
      expect(insertQuoteIntoDraft(draft, 'quoted'), isTrue);
      expect(draft.text, 'before\n\n> quoted\n\n\nafter');
      expect(draft.selection.baseOffset, 18);
      expect(draft.text.substring(draft.selection.baseOffset), '\nafter');
    },
  );

  test('blank quote is a no-op', () {
    final draft = TextEditingController(text: 'unchanged');
    addTearDown(draft.dispose);
    expect(insertQuoteIntoDraft(draft, ' \n'), isFalse);
    expect(draft.text, 'unchanged');
  });
}
