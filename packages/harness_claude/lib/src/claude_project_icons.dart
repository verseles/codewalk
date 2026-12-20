import 'dart:convert';

import 'claude_shell.dart';

/// Claude Code has no project image field. Read conventional PNG favicons
/// in one bounded trip, without following links or executing project code.
Future<Map<String, Uri>> claudeProjectIcons(
  ClaudeShell shell,
  Iterable<String> projects,
) async {
  final roots = projects
      .where(
        (root) =>
            root.startsWith('/') &&
            !root.contains('\x00') &&
            !root.split('/').contains('..') &&
            root.length <= 1024,
      )
      .take(64)
      .toList();
  final icons = <String, Uri>{};
  if (roots.isEmpty) return icons;
  try {
    final result = await shell.run(
      claudeProjectIconsScript,
      roots,
      timeout: const Duration(seconds: 4),
    );
    for (final line in const LineSplitter().convert(result.stdoutText)) {
      final fields = line.split(' ');
      if (fields.length != 2) continue;
      final index = int.tryParse(fields.first);
      final png = fields.last;
      if (index == null ||
          index < 1 ||
          index > roots.length ||
          png.length > 64000 ||
          !png.startsWith('iVBORw0KGgo')) {
        continue;
      }
      icons[roots[index - 1]] = Uri.dataFromBytes(
        base64Decode(png),
        mimeType: 'image/png',
      );
    }
  } on Object {
    // Optional artwork must never hide the project list.
  }
  return icons;
}

const claudeProjectIconsScript = r'''
i=0
for root do
  i=$((i+1))
  [ -d "$root" ] && [ ! -L "$root" ] || continue
  for dir in "$root" "$root/public" "$root/web"; do
    file="$dir/favicon.png"
    [ ! -L "$dir" ] && [ ! -L "$file" ] && [ -f "$file" ] && [ -r "$file" ] || continue
    size=$(wc -c < "$file") || continue
    [ "$size" -gt 0 ] && [ "$size" -le 48000 ] || continue
    printf '%s ' "$i"
    dd if="$file" bs=48000 count=1 2>/dev/null | base64 | tr -d '\n'
    printf '\n'
    break
  done
done
''';
