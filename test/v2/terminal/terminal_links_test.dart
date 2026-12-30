import 'package:codewalk/features/terminal/terminal_interaction.dart';
import 'package:codewalk/features/terminal/terminal_links.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

void main() {
  group('links (#773)', () {
    test('one that wraps is whole from any of its rows', () {
      final t = Terminal()..resize(20, 6);
      t.write('see https://example.com/a/long/path?q=1.\r\nend');
      const url = 'https://example.com/a/long/path?q=1';
      expect(terminalLinkAt(t.buffer, const CellOffset(5, 0)), url);
      expect(terminalLinkAt(t.buffer, const CellOffset(3, 1)), url);
      expect(terminalLinkAt(t.buffer, const CellOffset(0, 0)), isNull);
      expect(terminalLinkAt(t.buffer, const CellOffset(0, 5)), isNull);
    });

    test('the sentence around it stays out, brackets of its own stay in', () {
      final t = Terminal();
      t.write('(http://a.dev/x) http://b.dev/y_(z), "http://c.dev"\r\n');
      expect(terminalLinks(t.buffer), [
        'http://c.dev',
        'http://b.dev/y_(z)',
        'http://a.dev/x',
      ]);
    });

    test('marks of its own at the end stay, those around it do not', () {
      final t = Terminal();
      t.write('http://a.dev/t_ *http://b.dev* _http://c.dev_\r\n');
      expect(terminalLinks(t.buffer), [
        'http://c.dev',
        'http://b.dev',
        'http://a.dev/t_',
      ]);
    });

    test('between quotes all of it stays', () {
      final t = Terminal()..write('"http://a.dev/?q=done!" http://b.dev!');
      expect(terminalLinks(t.buffer), [
        'http://b.dev',
        'http://a.dev/?q=done!',
      ]);
    });

    test('wide characters before it do not move it', () {
      final t = Terminal()..write('漢字 http://a.dev');
      expect(terminalLinkAt(t.buffer, const CellOffset(5, 0)), 'http://a.dev');
      expect(terminalLinkAt(t.buffer, const CellOffset(3, 0)), isNull);
    });
  });

  test('what is pasted cannot act as a key or end the paste', () {
    final sent = <String>[];
    final t = Terminal(onOutput: sent.add);
    t.paste('a\r\nb\n\x1b[201~c\x03\td');
    t.write('\x1b[?2004h');
    t.paste('x\x1b[201~y');
    expect(sent, ['a\rb\r[201~c    d', '\x1b[200~x[201~y\x1b[201~']);
  });

  test('the shell keeps its keys', () {
    bool taken(
      TargetPlatform platform,
      LogicalKeyboardKey key, {
      bool shift = false,
      bool meta = false,
    }) => terminalShortcuts(platform).keys.whereType<SingleActivator>().any(
      (a) =>
          a.trigger == key &&
          a.shift == shift &&
          a.meta == meta &&
          a.control == !meta,
    );
    const c = LogicalKeyboardKey.keyC, v = LogicalKeyboardKey.keyV;
    const linux = TargetPlatform.linux, windows = TargetPlatform.windows;
    for (final platform in [linux, windows, TargetPlatform.macOS]) {
      expect(taken(platform, c), isFalse);
      expect(taken(platform, LogicalKeyboardKey.keyA), isFalse);
    }
    expect(taken(linux, v), isFalse);
    expect(taken(windows, v), isTrue);
    expect(taken(linux, c, shift: true), isTrue);
    expect(taken(linux, v, shift: true), isTrue);
    expect(taken(TargetPlatform.macOS, c, meta: true), isTrue);
    expect(taken(TargetPlatform.macOS, v, meta: true), isTrue);
  });
}
