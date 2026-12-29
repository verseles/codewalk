import 'dart:convert';

import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'local_host_io.dart';

const _programs = {
  'opencode': 'opencode',
  'codex': 'codex',
  'claude': 'claude',
  'antigravity': 'agy',
  'omp': 'omp',
};

const _script = r'''
PATH="$PATH:$HOME/.local/bin:$HOME/.opencode/bin:$HOME/.bun/bin:$HOME/.codex/bin:$HOME/.claude/local:/opt/homebrew/bin:/usr/local/bin"
for name do
  if command -v "$name" >/dev/null 2>&1; then printf '%s\n' "$name"; fi
done
''';

/// The harnesses whose program is on this computer, by kind. It runs none of
/// them, and is a hint: one it does not find can still be chosen.
Future<Set<String>> detectLocalHarnesses({HostConnection? on}) async {
  try {
    final host = on ?? await openLocalHost();
    final result = await host.run(
      shellCommand(_script, _programs.values),
      timeout: const Duration(seconds: 10),
    );
    final found = utf8
        .decode(result.stdout, allowMalformed: true)
        .split('\n')
        .toSet();
    return {
      for (final MapEntry(key: kind, value: program) in _programs.entries)
        if (found.contains(program)) kind,
    };
  } on Object {
    return const {};
  }
}
