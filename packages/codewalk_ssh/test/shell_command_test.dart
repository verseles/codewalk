import 'dart:io';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:test/test.dart';

/// Reads a word as [fish] does, or as a POSIX shell.
String _read(String quoted, {required bool fish}) {
  final out = StringBuffer();
  var inside = false;
  for (var i = 0; i < quoted.length; i++) {
    final char = quoted[i];
    final next = i + 1 < quoted.length ? quoted[i + 1] : '';
    if (char == "'") {
      inside = !inside;
    } else if (char == r'\' && (!inside || fish && r"\'".contains(next))) {
      out.write(next);
      i++;
    } else {
      if (!inside) fail('$char outside of the quotes of $quoted');
      out.write(char);
    }
  }
  expect(inside, isFalse, reason: 'open quote in $quoted');
  return out.toString();
}

void main() {
  const values = [
    '',
    'plain',
    "it's",
    r'\',
    r'\\',
    r'\\\',
    r"\'",
    r"\\'",
    r"'\",
    r'''*[\\\"]*) gsub(/\\/, "\\\\") ;; '\n' ''',
    r'$HOME `id` "x" !1 {a,b} ~ *',
    'line\nbreak\\\n',
  ];

  test('a quoted word reads the same in fish and in a POSIX shell', () {
    for (final value in values) {
      final quoted = shellQuote(value);
      expect(_read(quoted, fish: false), value);
      expect(_read(quoted, fish: true), value);
    }
  });

  for (final shell in ['/bin/sh', '/usr/bin/bash', '/usr/bin/fish']) {
    test('$shell passes the arguments as they are', () async {
      final result = await Process.run(shell, [
        '-c',
        shellCommand(r'printf "%s\0" "$@"', values),
      ]);
      expect(result.stderr, isEmpty);
      expect(result.stdout, values.map((value) => '$value\u0000').join());
    }, skip: File(shell).existsSync() ? null : 'no $shell here');
  }
}
