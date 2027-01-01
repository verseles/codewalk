import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_mutation_scripts.dart';
import 'package:harness_claude/src/claude_session_scripts.dart';
import 'package:test/test.dart';

/// Every script, and how often its form for Windows accepts a drive in a path,
/// asks who a process is, starts a shell, and takes CodeWalk's names away.
const _scripts =
    <(String, String, {int paths, int lives, int shells, int clean})>[
      ('probe', claudeProbeScript, paths: 1, lives: 0, shells: 0, clean: 0),
      ('launch', claudeLaunchScript, paths: 2, lives: 4, shells: 2, clean: 1),
      ('follow', claudeFollowScript, paths: 0, lives: 0, shells: 0, clean: 0),
      ('state', claudeStateScript, paths: 0, lives: 1, shells: 0, clean: 0),
      ('stop', claudeStopScript, paths: 0, lives: 1, shells: 0, clean: 0),
      ('runs', claudeRunsScript, paths: 0, lives: 1, shells: 0, clean: 0),
      ('prune', claudePruneScript, paths: 0, lives: 1, shells: 0, clean: 0),
      ('agents', claudeAgentsScript, paths: 1, lives: 0, shells: 0, clean: 1),
      ('locate', claudeLocateScript, paths: 1, lives: 0, shells: 0, clean: 0),
      (
        'sessions',
        claudeSessionsScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      ('read', claudeReadScript, paths: 1, lives: 0, shells: 0, clean: 0),
      ('write', claudeWriteScript, paths: 0, lives: 3, shells: 0, clean: 0),
      ('tail', claudeTailScript, paths: 0, lives: 0, shells: 0, clean: 0),
      ('logHas', claudeLogHasScript, paths: 0, lives: 0, shells: 0, clean: 0),
      (
        'outOlder',
        claudeOutOlderScript,
        paths: 0,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      ('runWork', claudeRunWorkScript, paths: 0, lives: 1, shells: 0, clean: 0),
      (
        'mutate',
        claudeMutateTranscriptScript,
        paths: 3,
        lives: 3,
        shells: 0,
        clean: 0,
      ),
      (
        'forkRead',
        claudeForkReadScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      (
        'forkWrite',
        claudeForkWriteScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      (
        'forkUploads',
        claudeForkUploadsScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      (
        'forkRemoveUploads',
        claudeForkRemoveUploadsScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      (
        'forkRemove',
        claudeForkRemoveScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      ('mcp', claudeMcpScript, paths: 2, lives: 0, shells: 0, clean: 1),
      (
        'side',
        claudeSideQuestionScript,
        paths: 0,
        lives: 0,
        shells: 0,
        clean: 1,
      ),
      (
        'subagents',
        claudeSubagentsScript,
        paths: 1,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      (
        'model',
        claudeDefaultModelScript,
        paths: 0,
        lives: 0,
        shells: 0,
        clean: 0,
      ),
      ('task', claudeTaskOutputScript, paths: 0, lives: 0, shells: 0, clean: 0),
    ];

void main() {
  for (final (name, posix, :paths, :lives, :shells, :clean) in _scripts) {
    final text = claudeWindowsScript(posix);
    int count(String part) => part.allMatches(text).length;

    test('$name has its form for Windows', () {
      expect(count('/*|[A-Za-z]:/*)'), paths);
      expect(count('lives "'), lives);
      expect(count('sh -X -c'), shells);
      expect(count('unset CODEWALK_LOCAL'), clean);
      // What the shell or Windows lacks, or where a number alone is believed.
      for (final gone in const [
        'mkfifo "',
        'kill -TERM',
        'setsid sh',
        'systemd-run -',
        '/proc/sys',
        'sysctl',
        r'kill -0 "$pid"',
        r'kill -0 "$m_pid"',
        r'kill -0 "$slp"',
        r'kill -0 "$rp"',
      ]) {
        expect(text, isNot(contains(gone)));
      }
      // Helpers come with what uses them, and a loop over the runs asks once.
      expect(text.contains('\nlives() {'), lives > 0);
      expect(
        text.startsWith('once=1\n'),
        const {'runs', 'prune', 'runWork'}.contains(name),
      );
    });

    test('$name fits in a command line of Windows', () {
      // As Dart writes it there: the longest that passed had 31,000.
      final written = text.replaceAllMapped(
        RegExp(r'(\\*)"'),
        (match) => '${match[1]}${match[1]}\\"',
      );
      expect(written.length, lessThan(24000));
    });

    test('$name is read by a BusyBox shell', () {
      final result = Process.runSync('busybox', ['sh', '-n', '-c', text]);
      expect(result.stderr, '');
      expect(result.exitCode, 0);
    }, skip: _busybox ? false : 'no busybox');
  }

  test('texts inside quotes hold no quote of their own', () {
    final launch = claudeWindowsScript(claudeLaunchScript);
    for (final (start, end) in const [
      ("runner='", "'\npidfile="),
      ("watcher='", "'\nsh -X"),
    ]) {
      final from = launch.indexOf(start) + start.length;
      expect(launch.indexOf("'", from), launch.indexOf(end, from));
    }
  });

  test('a script that changed without its form for Windows is refused', () {
    expect(() => claudeWindowsScript('kill -TERM "\$pid"\n'), throwsStateError);
    expect(claudeWindowsScript('echo "\$1"\n'), 'echo "\$1"\n');
  });

  group('the program', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('cw-claude-'));
    tearDown(() => temp.deleteSync(recursive: true));

    test('is a real one before the script of a package manager', () async {
      final asked = <List<String>>[];
      final found = await findWindowsClaude((
        name, {
        extensions = const [],
        except,
      }) async {
        expect(r'C:\AnthropicClaude\claude.exe'.contains(except!), isTrue);
        expect(r'C:\WinGet\claude.exe'.contains(except), isFalse);
        asked.add(extensions);
        return extensions.contains('.exe') ? r'C:\b\claude.exe' : null;
      });
      expect(found, r'C:\b\claude.exe');
      expect(asked, [
        ['.exe'],
      ]);
    });

    test('is not a script with no program beside it', () async {
      expect(
        await findWindowsClaude(
          (name, {extensions = const [], except}) async =>
              extensions.contains('.cmd') ? '${temp.path}/claude.cmd' : null,
        ),
        isNull,
      );
    });

    test('is told to the scripts with the slashes they take', () {
      expect(
        claudeWindowsVariables(
          program: r'C:\José é\claude.exe',
          configRoot: r'D:\cfg',
        ),
        {
          'CODEWALK_CLAUDE': 'C:/José é/claude.exe',
          'CLAUDE_CONFIG_DIR': 'D:/cfg',
        },
      );
      expect(claudeWindowsVariables(), isEmpty);
    });
  });
}

final _busybox = () {
  try {
    return Process.runSync('busybox', ['true']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();
