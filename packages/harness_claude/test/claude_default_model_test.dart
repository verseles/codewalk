import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late String project;
  late String config;
  late String script;

  setUp(() {
    root = Directory.systemTemp.createTempSync('cw-model');
    project = '${root.path}/a project';
    config = '${root.path}/config';
    Directory('$project/.claude').createSync(recursive: true);
    Directory(config).createSync();
    script = claudeDefaultModelScript;
  });
  tearDown(() => root.deleteSync(recursive: true));

  void settings(String path, Object? json) =>
      File(path).writeAsStringSync(json is String ? json : jsonEncode(json));

  String? saved([Map<String, String> env = const {}, bool home = true]) {
    final result = Process.runSync(
      'sh',
      ['-c', script, 'sh', project],
      environment: {
        'PATH': Platform.environment['PATH']!,
        if (home) 'HOME': root.path,
        'CLAUDE_CONFIG_DIR': config,
        ...env,
      },
      includeParentEnvironment: false,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return claudeSavedModel(result.stdout as String);
  }

  test('the model is the one Claude Code itself would start with (#709)', () {
    expect(saved(), isNull);
    expect(saved({'ANTHROPIC_DEFAULT_MODEL': 'sonnet'}), 'sonnet');
    expect(saved({'ANTHROPIC_MODEL': 'opus'}, false), 'opus');
    for (final ignored in ['default', 'inherit', 'opusplan', 'haiku']) {
      expect(saved({'ANTHROPIC_DEFAULT_MODEL': ignored}), isNull);
    }
    settings('$config/settings.json', {'model': 'opus', 'theme': 'dark'});
    expect(saved({'ANTHROPIC_DEFAULT_MODEL': 'sonnet'}), 'opus');
    settings('$project/.claude/settings.json', {'model': 'sonnet'});
    expect(saved(), 'sonnet');
    settings('$project/.claude/settings.local.json', {'model': 'haiku'});
    expect(saved(), 'haiku');
    expect(saved({'ANTHROPIC_MODEL': 'opus[1m]'}), 'opus[1m]');
    settings('$config/settings.json', {
      'env': {'ANTHROPIC_MODEL': 'claude-sonnet-5-6'},
    });
    expect(saved({'ANTHROPIC_MODEL': 'opus'}), 'claude-sonnet-5-6');
    // An empty one there cancels the shell's.
    settings('$config/settings.json', {
      'env': {'ANTHROPIC_MODEL': ''},
    });
    expect(saved({'ANTHROPIC_MODEL': 'opus'}), 'haiku');
  });

  test('a repository keeps its local settings at the main checkout', () {
    void git(List<String> args) {
      final result = Process.runSync('git', [
        '-c', 'user.name=t', '-c', 'user.email=t@t', ...args, //
      ], workingDirectory: project);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    git(['init', '-q']);
    git(['commit', '-q', '--allow-empty', '-m', 'one']);
    git(['worktree', 'add', '-q', '${root.path}/tree']);
    settings('$config/settings.json', {'model': 'opus'});
    settings('$project/.claude/settings.local.json', {'model': 'haiku'});
    final main = project;
    for (final place in ['$main/sub', '${root.path}/tree']) {
      project = place;
      Directory('$place/.claude').createSync(recursive: true);
      settings('$place/.claude/settings.local.json', {'model': 'sonnet'});
      expect(saved(), 'haiku', reason: place);
    }
    // A home that is itself a repository is not one of its projects' roots.
    project = '$main/sub';
    expect(saved({'HOME': main}), 'sonnet');
  });

  test('managed settings win, the last drop-in first', () {
    final managed = '${root.path}/managed';
    Directory('$managed/managed-settings.d').createSync(recursive: true);
    script = claudeDefaultModelScript.replaceFirst('/etc/claude-code', managed);
    settings('$project/.claude/settings.local.json', {'model': 'haiku'});
    settings('$managed/managed-settings.json', {'model': 'opus'});
    expect(saved(), 'opus');
    settings('$managed/managed-settings.d/10 a.json', {'model': 'one'});
    settings('$managed/managed-settings.d/20-b.json', {'model': 'two'});
    expect(saved(), 'two');
  });

  test("a case inside \$( ) keeps its opening parenthesis, for macOS's sh", () {
    final inside = claudeDefaultModelScript.substring(
      claudeDefaultModelScript.indexOf(r'root=$('),
      claudeDefaultModelScript.indexOf('|| root='),
    );
    final patterns = RegExp(
      r'case .* in\n([\s\S]*?)esac',
    ).firstMatch(inside)![1]!;
    for (final line in patterns.trim().split('\n')) {
      expect(line.trim(), startsWith('('));
    }
  });

  test('a broken file and the default name nothing', () {
    settings('$project/.claude/settings.json', '{"model": ');
    settings('$config/settings.json', {'model': 'default'});
    expect(saved(), isNull);
    settings('$config/settings.json', {'model': 7});
    expect(saved(), isNull);
    expect(claudeSavedModel('noise\nfile ???\n'), isNull);
  });

  test('the name comes from the catalog, with its version', () {
    final catalog = ClaudeInitialize.fromCatalog({
      'models': [
        {
          'value': 'default',
          'displayName': 'Default (recommended)',
          'description': r'Use the default model (currently Opus 5.5) · $4/$20',
        },
        {
          'value': 'sonnet',
          'displayName': 'Sonnet',
          'description': 'Sonnet 5.5 · For everyday tasks',
        },
        {'value': 'haiku', 'displayName': 'Haiku', 'description': 'Fastest'},
      ],
    });
    // The kept catalog tells the same.
    for (final from in [
      catalog,
      ClaudeInitialize.fromCatalog(catalog!.toCatalog()),
    ]) {
      expect(claudeDefaultModelName(from, null), 'Opus 5.5');
      expect(claudeDefaultModelName(from, 'sonnet'), 'Sonnet 5.5');
    }
    expect(claudeDefaultModelName(catalog, 'haiku'), 'Haiku');
    expect(claudeDefaultModelName(catalog, 'my-model'), 'my-model');
    expect(claudeDefaultModelName(null, 'opus'), 'opus');
    expect(claudeDefaultModelName(null, null), isNull);
  });
}
