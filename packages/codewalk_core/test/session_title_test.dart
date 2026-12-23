import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('a renewal is due after the 1st, 3rd and 8th reply, once each', () {
    int? due(int turns, int at) =>
        SessionTitleMark(renews: true, turns: turns, renewedAt: at).due;
    expect(
      [for (var turns = 0; turns <= 12; turns++) due(turns, 0)],
      [null, 1, 1, 3, 3, 3, 3, 3, 8, 8, 8, null, null],
      reason: 'one renewal answers for the milestones before it',
    );
    expect(
      [for (var turns = 1; turns <= 12; turns++) due(turns, 1)],
      [null, null, 3, 3, 3, 3, 3, 8, 8, 8, null, null],
    );
    expect(
      [for (var turns = 3; turns <= 12; turns++) due(turns, 3)],
      [null, null, null, null, null, 8, 8, 8, null, null],
    );
    expect(due(8, 8), isNull);
    expect(due(9, 8), isNull);
  });

  test('a title somebody chose is never due, and says what it replaced', () {
    const mark = SessionTitleMark(
      renews: true,
      automatic: 'Sourdough',
      previous: 'Greeting',
      turns: 3,
      lastTurn: 'msg_3',
      renewedAt: 1,
    );
    expect(mark.open, isTrue);
    final closed = mark.closed(previous: 'Sourdough');
    expect(closed.open, isFalse);
    expect(closed.due, isNull);
    expect(closed.automatic, isNull);
    expect(closed.previous, 'Sourdough');
    expect(mark.closed().previous, 'Greeting');
    expect(const SessionTitleMark().open, isFalse);
  });

  test('a title is shown without the microphone and without credentials', () {
    expect(sessionTitleText('\u{1F399}\uFE0F Fix the login'), 'Fix the login');
    expect(sessionTitleText('\u{1F399} Fix the login'), 'Fix the login');
    expect(sessionTitleText('\u{1F399}\uFE0F\n\n# Fix'), '# Fix');
    expect(sessionTitleText('\u{1F399}\uFE0F'), isEmpty);
    expect(
      sessionTitleText('Record \u{1F399}\uFE0F audio'),
      'Record \u{1F399}\uFE0F audio',
    );
    final shown = sessionTitleText('\u{1F399} use password=hunter2-hunter2');
    expect(shown, isNot(contains('hunter2')));
    expect(shown, startsWith('use '));
  });

  test('SessionTitleCapabilities defines the canonical title keys', () {
    expect(SessionTitleCapabilities.keys, [
      'sessions.title.regenerate',
      'sessions.title.origin',
    ]);
  });
}
