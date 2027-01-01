import 'dart:io';

import 'claude_paths.dart';

/// Looks for a program in the folders of Windows, with one of these endings.
typedef ClaudeProgramFinder =
    Future<String?> Function(
      String name, {
      List<String> extensions,
      Pattern? except,
    });

/// Where a `claude.exe` is the desktop app, which would open its window, or a
/// name that Windows gives to an app of its store.
final _others = RegExp(
  r'[\\/](AnthropicClaude|WindowsApps)[\\/]',
  caseSensitive: false,
);

/// Claude Code itself on Windows, or null. A script of a package manager is
/// only followed to the program beside it, never run: `cmd.exe` would read the
/// quotes of what it is given in its own way.
Future<String?> findWindowsClaude(ClaudeProgramFinder find) async {
  final program = await find(
    'claude',
    extensions: const ['.exe'],
    except: _others,
  );
  if (program != null) return program;
  final script = await find(
    'claude',
    extensions: const ['.cmd'],
    except: _others,
  );
  if (script == null) return null;
  final package =
      '${script.substring(0, script.lastIndexOf(RegExp(r'[\\/]')))}'
      r'\node_modules\@anthropic-ai\claude-code';
  for (final program in ['$package\\bin\\claude.exe', '$package\\claude.exe']) {
    if (await FileSystemEntity.isFile(program)) return program;
  }
  return null;
}

/// What the scripts read on Windows, where they take paths with `/`: the
/// [program] that was found and the user's own [configRoot], if any.
Map<String, String> claudeWindowsVariables({
  String? program,
  String? configRoot,
}) => {
  'CODEWALK_CLAUDE': ?_path(program),
  'CLAUDE_CONFIG_DIR': ?_path(configRoot),
};

String? _path(String? path) => path == null ? null : claudeScriptPath(path);
