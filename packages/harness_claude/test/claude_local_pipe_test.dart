@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

void main() {
  test(
    'a write to a script that already ended is not an error (#771)',
    () async {
      final process = await LocalClaudeShell(
        sh: '/bin/sh',
      ).start('exit 66', const []);
      // Blocks the event loop: the script ends before Dart can know of it.
      sleep(const Duration(milliseconds: 500));
      process.stdin.add([1]);
      expect(await process.exitCode, 66);
      // An error that nobody takes would fail the test in this time; closing the
      // input would take it.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await process.stdin.close().timeout(const Duration(seconds: 5));
    },
  );
}
