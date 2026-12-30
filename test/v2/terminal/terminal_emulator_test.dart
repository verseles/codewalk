import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// What full-screen programs send to the vendored emulator (#774).
void main() {
  late List<String> sent;
  late Terminal t;

  setUp(() {
    sent = [];
    t = Terminal(onOutput: sent.add)..resize(10, 5);
  });

  String row(int y) => t.buffer.lines[t.buffer.scrollBack + y].getText();
  (int, int) at() => (t.buffer.cursorX, t.buffer.cursorY);
  CellData cell(int x, [int y = 0]) {
    final data = CellData.empty();
    t.buffer.lines[t.buffer.scrollBack + y].getCellData(x, data);
    return data;
  }

  int rgb(int value) => value | CellColor.rgb;

  group('what shows nothing', () {
    for (final (name, sequence) in [
      ('DCS', '\x1bP+q4d73\x1b\\'),
      ('APC', '\x1b_Gi=31337,a=q;AAAA\x1b\\'),
      ('PM', '\x1b^private\x1b\\'),
      ('a screen title', '\x1bktitle\x1b\\'),
      ('DECALN', '\x1b#8'),
      ('G2', '\x1b*B'),
      ('UTF-8', '\x1b%G'),
      ('7-bit controls', '\x1b F'),
      ('modifyOtherKeys', '\x1b[>4;2m'),
      ('kitty keys', '\x1b[>1u\x1b[<u\x1b[=1;1u'),
      ('a cursor style', '\x1b[2 q'),
      ('DEL and C1', '\x7f\u0085'),
      ('a cancelled sequence', '\x1b[3\x18'),
      ('escape twice', '\x1b\x1b[0m'),
    ]) {
      test(name, () {
        t.write('a${sequence}b');
        expect(row(0), 'ab');
        expect([cell(0).flags, cell(1).flags], [0, 0]);
      });

      test('$name, one character at a time', () {
        'a${sequence}b'.split('').forEach(t.write);
        expect(row(0), 'ab');
      });
    }
  });

  group('styles', () {
    test('22 ends bold and faint', () {
      t.write('\x1b[1;2ma\x1b[22mb');
      expect(cell(0).flags, CellAttr.bold | CellAttr.faint);
      expect(cell(1).flags, 0);
    });

    test('arguments with colons', () {
      t.write(
        '\x1b[4:3ma\x1b[4:0mb\x1b[38:2::1:2:3mc\x1b[38:2:1:2:3md'
        '\x1b[0;48:5:196me',
      );
      expect(cell(0).flags, CellAttr.underline);
      expect(cell(0).background, 0);
      expect(cell(1).flags, 0);
      expect(cell(2).foreground, rgb(0x010203));
      expect(cell(3).foreground, rgb(0x010203));
      expect(cell(4).background, 196 | CellColor.palette);
    });

    test('the color of an underline is not a style', () {
      t.write('\x1b[58;5;1ma\x1b[58;2;1;5;7mb\x1b[31mc');
      expect([cell(0).flags, cell(1).flags], [0, 0]);
      expect(cell(2).foreground, 1 | CellColor.named);
    });

    test('incomplete or wrong colors are ignored', () {
      t.write('\x1b[38m\x1b[38;2;1;2m\x1b[48;5m\x1b[38;5;999m\x1b[38;9ma');
      expect(cell(0).foreground, 0);
      expect(row(0), 'a');
    });
  });

  group('the cursor', () {
    test('parameters that are left out', () {
      t.write('\x1b[4H');
      expect(at(), (0, 3));
      t.write('\x1b[;7H');
      expect(at(), (6, 0));
    });

    test('tabs, both ways', () {
      t.write('\x1b[I');
      expect(at(), (8, 0));
      t.write('\x1b[I');
      expect(at(), (9, 0));
      t.write('\x1b[2Z');
      expect(at(), (0, 0));
      t.write('\x1b[4G\x1bH\r\t');
      expect(at(), (3, 0));
    });

    test('saved and restored, also in a smaller screen', () {
      t.write('\x1b[5;10H\x1b[s\x1b[H\x1b[u');
      expect(at(), (9, 4));
      t.write('\x1b[?1049h\x1b[5;10H\x1b7');
      t.resize(4, 2);
      t.write('\x1b8x');
      expect(at().$2, lessThan(2));
    });

    test('margins take it home and stop it', () {
      t.write('\x1b[3;3H\x1b[2;4r');
      expect(at(), (0, 0));
      t.write('\x1b[3H\x1b[9B');
      expect(at(), (0, 3));
      t.write('\x1b[9A');
      expect(at(), (0, 1));
    });

    test('nothing scrolls below the margins', () {
      t.write('top\x1b[1;4r\x1b[5Hbar\n\n');
      expect(row(0), 'top');
      expect(row(4), 'bar');
    });

    test('moving ends a pending wrap', () {
      t.write('0123456789\x1b[Bx');
      expect(row(0), '0123456789');
      expect(row(1).trimLeft(), 'x');
      t.write('\x1b[H0123456789\x1b[K');
      expect(row(0), '012345678');
    });

    test('without automatic wrap the last column is written over', () {
      t.write('\x1b[?7l0123456789xyz');
      expect(row(0), '012345678z');
      expect(row(1), isEmpty);
    });
  });

  group('widths', () {
    test('marks take no cell', () {
      t.write('e\u0301a\u200d\ufe0fb');
      expect(row(0), 'éab');
      expect(at(), (3, 0));
    });

    test('newer emoji take two', () {
      t.write('\u{1FAE0}');
      expect(at(), (2, 0));
    });

    test('a wide character is not cut at the end', () {
      t.write('012345678漢');
      expect(row(0), '012345678');
      expect(row(1), startsWith('漢'));
    });

    test('writing over half of it removes the rest', () {
      t.write('漢漢\x1b[2Gx');
      expect(cell(0).content & CellContent.codepointMask, 0);
      expect(cell(1).content & CellContent.codepointMask, 0x78);
      expect(cell(2).content & CellContent.codepointMask, 0x6f22);
    });
  });

  test('0 counts as 1', () {
    t.write('abc\x1b[1G\x1b[0P');
    expect(row(0), 'bc');
    t.write('\x1b[0L');
    expect(row(1), 'bc');
  });

  test('insert mode', () {
    t.write('bc\x1b[4h\ra');
    expect(row(0), 'abc');
  });

  test('erased cells and new lines take the background alone', () {
    t.write('\x1b[4;44mab\x1b[K\x1b[2;4r\x1b[4H\n');
    expect(cell(5).flags, 0);
    expect(cell(5).background, 4 | CellColor.named);
    expect(cell(0, 3).background, 4 | CellColor.named);
  });

  test('a reset leaves nothing behind', () {
    void check() {
      expect(t.isUsingAltBuffer, isFalse);
      expect(t.mouseMode, MouseMode.none);
      expect(t.cursorVisibleMode, isTrue);
      expect(t.cursorKeysMode, isFalse);
      t.write('x');
      expect(cell(0).foreground, 0);
      expect(row(0), 'x');
    }

    const busy =
        '\x1b[31mold\x1b[?1049h\x1b[?1000h\x1b[?25l\x1b[?1h\x1b[2;3r\x1b(0';
    t.write('$busy\x1bcab\r\x1b[K');
    check();
    // One that stopped in the middle of a sequence.
    t
      ..write('$busy\x1bPnever ends')
      ..reset();
    check();
  });

  test('another shell gets a clean parser and alternate screen', () {
    t.write('old\x1b[?1049h\x1b[2;3r\x1b(0\x1bPnever ends');
    t.resetModes();
    t.write('\r\nnew\x1b[?1049hq');
    expect(t.buffer.marginBottom, 4);
    expect(row(0), 'q');
    expect(t.mainBuffer.lines[0].getText(), 'old');
    expect(t.mainBuffer.lines[1].getText(), 'new');
  });

  test('a program does not set the size', () {
    t.write('\x1b[8;100000000;100000000t');
    expect((t.viewWidth, t.viewHeight), (10, 5));
  });

  test('says which modes are on', () {
    t.write('\x1b[?25\$p\x1b[?1049\$p\x1b[?2026\$p\x1b[4\$p');
    expect(sent, [
      '\x1b[?25;1\$y',
      '\x1b[?1049;2\$y',
      '\x1b[?2026;0\$y',
      '\x1b[4;2\$y',
    ]);
  });

  test('the wheel is buttons 64 and 65, and lines count from 1', () {
    t.write('\x1b[?1000h\x1b[?1006h');
    for (final button in [
      TerminalMouseButton.wheelUp,
      TerminalMouseButton.wheelDown,
    ]) {
      t.mouseInput(
        button,
        TerminalMouseButtonState.down,
        const CellOffset(0, 0),
      );
    }
    expect(sent, ['\x1b[<64;1;1M', '\x1b[<65;1;1M']);
  });
}
