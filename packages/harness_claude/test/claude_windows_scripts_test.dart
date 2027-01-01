import 'dart:convert';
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
      ('launch', claudeLaunchScript, paths: 2, lives: 7, shells: 2, clean: 1),
      ('follow', claudeFollowScript, paths: 0, lives: 0, shells: 0, clean: 0),
      ('state', claudeStateScript, paths: 0, lives: 1, shells: 0, clean: 0),
      ('stop', claudeStopScript, paths: 0, lives: 2, shells: 0, clean: 0),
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

  group('in a BusyBox shell with a `ps` of the test', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('cw-claude-'));
    tearDown(() => temp.deleteSync(recursive: true));

    String sh(String text, [List<String> args = const []]) {
      final result = Process.runSync(
        'busybox',
        ['sh', '-c', text, 'sh', ...args],
        environment: {'CODEWALK_STATE_HOME': temp.path},
      );
      expect(result.stderr, '');
      return '${result.stdout}'.trim();
    }

    /// Whether process 77, of which `ps` tells [age], wrote a file [wrote]
    /// seconds ago.
    String lives(String age, int wrote) {
      final meta = File('${temp.path}/meta')..createSync();
      meta.setLastModifiedSync(
        DateTime.now().subtract(Duration(seconds: wrote)),
      );
      return sh(
        "kill() { :; }\nps() { printf '%s\\n' 'PID ELAPSED' '1 9:00' '$age'; }\n"
        '${claudeWindowsScript('meta=\$1; pid=77\nif kill -0 "\$pid" 2>/dev/null; then echo alive; else echo gone; fi\n')}',
        [meta.path],
      );
    }

    const hour = 3600, day = 86400;
    test('a process is the one meant only when born before the file', () {
      expect(lives('77 5:00', 290), 'alive');
      expect(lives('77 5:00', 400), 'gone');
      expect(lives('77 1h05', hour), 'alive');
      expect(lives('77 1h05', 2 * hour), 'gone');
      expect(lives('77 3d02', 3 * day), 'alive');
      expect(lives('77 3d02', 4 * day), 'gone');
      // 2^32 ms are 49 days, 17 hours and 2 minutes.
      expect(lives('77 49d17', 10 * day), 'gone');
      expect(lives('77 49d17', 60), 'alive');
      expect(lives('77 52d17', 2 * day), 'alive');
      expect(lives('77 52d17', 4 * day), 'gone');
      // Twice over, where whole days are told.
      expect(lives('77 101d', day), 'alive');
      expect(lives('77 101d', 5 * day), 'gone');
      // Not told.
      expect(lives('78 5:00', day), 'alive');
      expect(lives('77 ?', day), 'alive');
    });

    test('a stop takes children no older than their parent', () {
      final session = claudeNewId(), run = claudeNewId();
      final dir = '${temp.path}/codewalk/claude/$session/$run';
      File('$dir/meta')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          'pid=77\nclaude=78\nboot=windows\nsession=$session\nrun=$run\n',
        );
      String killed(List<(int, int, String)> rows) {
        final family = rows.map((r) => "'${r.$1} ${r.$2} ${r.$3}'").join(' ');
        final ages = rows.map((r) => "'${r.$1} ${r.$3}'").join(' ');
        for (final name in const ['killed', 'end']) {
          final file = File('$dir/$name');
          if (file.existsSync()) file.deleteSync();
        }
        final said = sh(
          // The program stays until it is ended.
          'usleep() { :; }\n'
          'kill() {\n'
          '  if [ "\$1" = -0 ]; then [ ! -e "$dir/killed" ]\n'
          '  else echo "\$2" >> "$dir/killed"; fi\n'
          '}\n'
          'ps() {\n'
          "  case \"\$*\" in *ppid*) printf '%s\\n' $family ;;\n"
          "    *) printf '%s\\n' $ages ;; esac\n"
          '}\n'
          '${claudeWindowsScript(claudeStopScript)}',
          [dir, session],
        );
        expect(said, contains('"stopped":true'));
        return File('$dir/killed').readAsLinesSync().join(' ');
      }

      expect(
        killed(const [
          (77, 1, '0:30'), (78, 77, '0:29'), (79, 78, '0:10'),
          // Of an earlier 77, and what that one started.
          (80, 77, '5:00'), (81, 80, '0:05'),
          (82, 1, '0:10'), (83, 77, '?'), //
        ]),
        '77 78 79',
      );
      // Coarse ages, and a child born after 2^32 ms.
      expect(
        killed(const [(77, 1, '1h05'), (78, 77, '1h05'), (79, 78, '49d17')]),
        '77 78 79',
      );
    });

    test('a stop ends nothing when `ps` does not tell', () {
      final session = claudeNewId(), run = claudeNewId();
      final dir = '${temp.path}/codewalk/claude/$session/$run';
      File('$dir/meta')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          'pid=77\nboot=windows\nsession=$session\nrun=$run\n',
        );
      for (final row in const ['78 1:00', '77 ?']) {
        final said = sh(
          'kill() { [ "\$1" = -0 ] || echo killed; }\nps() { echo "$row"; }\n'
          '${claudeWindowsScript(claudeStopScript)}',
          [dir, session],
        );
        expect(said, '{"stopped":false,"reason":"not-running"}');
      }
    });

    test('the program of a run is told, not the shell around it', () {
      final session = claudeNewId(), run = claudeNewId();
      final dir = '${temp.path}/codewalk/claude/$session/$run';
      final meta = File('$dir/meta')..createSync(recursive: true);
      for (final (own, told) in const [('claude=78\n', 78), ('', 77)]) {
        meta.writeAsStringSync(
          'pid=77\n${own}boot=windows\nsession=$session\nrun=$run\n',
        );
        const fakes = 'kill() { :; }\nps() { echo "77 9:00"; }\n';
        final state = jsonDecode(
          sh('$fakes${claudeWindowsScript(claudeStateScript)}', [dir]),
        );
        expect((state['meta']['pid'], state['alive']), (told, true));
        final runs = jsonDecode(
          sh('$fakes${claudeWindowsScript(claudeRunsScript)}'),
        );
        expect(runs['runs'][0]['meta']['pid'], told);
        expect(runs['runs'][0]['alive'], isTrue);
        File('$dir/out.jsonl').writeAsStringSync('');
        File('$dir/in.jsonl').writeAsStringSync('');
        expect(
          sh('$fakes${claudeWindowsScript(claudeRunWorkScript)}', ['4096']),
          startsWith('run $session $run '),
        );
      }
    });

    test('the list of conversations is the one of the other systems', () {
      for (final folder in const ['a 100%', 'b', 'empty']) {
        Directory('${temp.path}/projects/$folder').createSync(recursive: true);
      }
      final old = DateTime.utc(2026);
      for (var i = 0; i < 230; i++) {
        File('${temp.path}/projects/${i.isEven ? 'a 100%' : 'b'}/é $i.jsonl')
          ..writeAsStringSync('{"i":$i}\n')
          ..setLastModifiedSync(old.add(Duration(minutes: i)));
      }
      File('${temp.path}/projects/b/-n.txt').createSync();
      for (final args in [
        [temp.path, '0'],
        [temp.path, '5', '${old.millisecondsSinceEpoch ~/ 1000 + 6000}'],
      ]) {
        final said = sh(claudeWindowsScript(claudeSessionsScript), args);
        expect(said, sh(claudeSessionsScript, args));
        expect('"path"'.allMatches(said).length, args[1] == '0' ? 230 : 5);
      }
    });
  }, skip: _busybox ? false : 'no busybox');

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
          configRoot: r'd:\cfg',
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
