import 'dart:convert';
import 'dart:io';

/// A completer alone would let the program end.
Future<void> _forever() => Future.delayed(const Duration(days: 1));

/// Stands in for `claude.exe`, compiled by `claude_windows_test.dart`. It tells
/// what it was given in `<FAKE_DIR>\fake.log`, one JSON line each, and answers
/// each line of its input with itself. `FAKE_KIDS` gives it a child and a
/// grandchild, and with `FAKE_DEAF` it goes on after the end of its input.
Future<void> main(List<String> arguments) async {
  final variables = Platform.environment;
  void log(
    Map<String, Object?> what,
  ) => File('${variables['FAKE_DIR']}\\fake.log').writeAsStringSync(
    '${jsonEncode({...what, 'pid': pid, 'at': DateTime.now().millisecondsSinceEpoch})}\n',
    mode: FileMode.append,
    flush: true,
  );
  Future<void> child(String depth) => Process.start(
    Platform.resolvedExecutable,
    ['--child', depth],
    mode: ProcessStartMode.normal,
  );

  switch (arguments) {
    case ['--version']:
      return stdout.writeln('2.1.356 (Claude Code)');
    case ['auth', 'status']:
      return stdout.writeln('{"loggedIn": true, "authMethod": "claude.ai"}');
    case ['agents', ...]:
      // The real one lists each conversation that is open, by its own number.
      final file = File('${variables['FAKE_DIR']}\\fake.log');
      final rows = [
        if (file.existsSync())
          for (final line in file.readAsLinesSync()) jsonDecode(line) as Map,
      ];
      return stdout.writeln(
        jsonEncode([
          for (final row in rows)
            if (row['start'] case final List<Object?> start
                when start.contains('--session-id'))
              {
                'pid': row['pid'],
                'sessionId': start[start.indexOf('--session-id') + 1],
                'cwd': row['cwd'],
                'kind': 'interactive',
              },
        ]),
      );
    case ['--child', final depth]:
      log({'child': depth});
      if (depth == '1') await child('2');
      await _forever();
  }
  log({
    'start': arguments,
    'cwd': Directory.current.path,
    for (final name in const [
      'FAKE_PATHS',
      'HOME',
      'CODEWALK_LOCAL',
      'CODEWALK_STATE_HOME',
      'CODEWALK_CLAUDE',
      'CODEWALK_USER_HOME',
      'CLAUDE_CODE_ENABLE_TODO_TOOLS',
    ])
      name: variables[name],
  });
  if (variables['FAKE_KIDS'] == '1') await child('1');
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    log({'read': line.length, 'uuid': (jsonDecode(line) as Map)['uuid']});
    stdout.writeln(line.length > 4096 ? '{"long":${line.length}}' : line);
    await stdout.flush();
  }
  log({'end': true});
  if (variables['FAKE_DEAF'] == '1') await _forever();
  exit(0);
}
