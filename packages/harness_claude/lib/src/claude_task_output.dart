import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_paths.dart';
import 'claude_shell.dart';

/// Prints the size of a background command's output, then up to so many of its
/// bytes from an offset (#730). Only a plain file Claude Code itself keeps such
/// output in is read.
///
/// Arguments: path, offset, limit.
const claudeTaskOutputScript = r'''set -u
[ "$#" -eq 3 ] || exit 64
f=$1
case "$f" in
  *[!A-Za-z0-9._/@+-]*|*/../*|*/./*) exit 64 ;;
  /*/tasks/*.output) ;;
  *) exit 64 ;;
esac
case "$2$3" in
  *[!0-9]*) exit 64 ;;
esac
[ -f "$f" ] && [ ! -L "$f" ] || exit 66
size=$(wc -c 2>/dev/null < "$f" | tr -d ' ')
[ -n "$size" ] || exit 66
printf '%s\n' "$size"
[ "$2" -lt "$size" ] || exit 0
tail -c "+$(($2 + 1))" "$f" 2>/dev/null | head -c "$3"
''';

final _taskOutput = RegExp(
  r'Output is being written to: '
  // A folder of Windows is often named after a person, with spaces.
  r'(/\S+/tasks/[A-Za-z0-9_-]+\.output|'
  r'[A-Za-z]:[\\/](?:[^\r\n]*?[\\/])?tasks[\\/][A-Za-z0-9_-]+\.output)'
  r'(?=[\s.]|$)',
);

/// Where Claude Code says it writes what the background command [id] prints.
String? claudeTaskOutputPath(String id, Object? details, String? told) {
  final path =
      nonempty(object(details)['backgroundOutputPath']) ??
      nonempty(object(details)['output_file']) ??
      (told == null ? null : _taskOutput.firstMatch(told)?.group(1));
  return path != null && claudeScriptPath(path).endsWith('/tasks/$id.output')
      ? path
      : null;
}

/// One page of [path] from the byte [cursor]; null when the file is gone.
Future<ShellOutputPage?> readClaudeTaskOutput(
  ClaudeShell shell,
  String path, {
  int cursor = 0,
  int limit = 16 * 1024,
}) async {
  final result = await shell.run(claudeTaskOutputScript, [
    path,
    '$cursor',
    '$limit',
  ], timeout: const Duration(seconds: 20));
  if (result.exitCode == 66 || result.exitCode == 64) return null;
  final end = result.stdout.indexOf(10);
  final size = end < 0
      ? null
      : int.tryParse(ascii.decode(result.stdout.sublist(0, end)));
  if (result.exitCode != 0 || size == null) {
    throw const FormatException('unreadable task output');
  }
  var bytes = result.stdout.sublist(end + 1);
  // A character cut by the page, or still being written, comes with the next.
  if (bytes.isNotEmpty) {
    var start = bytes.length - 1;
    while (start > max(0, bytes.length - 4) && bytes[start] & 0xc0 == 0x80) {
      start--;
    }
    final lead = bytes[start];
    final need = switch (lead) {
      >= 0xf0 && < 0xf5 => 4,
      >= 0xe0 && < 0xf0 => 3,
      >= 0xc2 && < 0xe0 => 2,
      _ => 1,
    };
    if (start > 0 && bytes.length - start < need) {
      bytes = bytes.sublist(0, start);
    }
  }
  final next = cursor + bytes.length;
  return ShellOutputPage(
    output: utf8.decode(bytes, allowMalformed: true),
    cursor: next,
    // It may have grown between the two reads.
    size: max(size, next),
    truncated: false,
  );
}
