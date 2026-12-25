import 'dart:convert';

import 'claude_initialize.dart';
import 'claude_json.dart';

/// Prints what decides the model of a new conversation in the project `$1`:
/// the environment's own choices, then each settings file, encoded, from the
/// one that wins to the one that yields.
const claudeDefaultModelScript = r'''
set -u
HOME="${HOME:-}"
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
printf 'env %s\n' "$(printf '%s' "${ANTHROPIC_MODEL:-}" | base64 | tr -d '\n')"
printf 'fallback %s\n' "$(printf '%s' "${ANTHROPIC_DEFAULT_MODEL:-}" | base64 | tr -d '\n')"
emit() {
  [ -f "$1" ] && [ -r "$1" ] || return 0
  size=$(wc -c < "$1" | tr -d ' ')
  [ "$size" -le 262144 ] || return 0
  printf 'file %s\n' "$(base64 < "$1" | tr -d '\n')"
}
for dir in /etc/claude-code "/Library/Application Support/ClaudeCode"; do
  LC_ALL=C ls -r "$dir/managed-settings.d" 2>/dev/null |
    while IFS= read -r name; do
      case "$name" in *.json) emit "$dir/managed-settings.d/$name" ;; esac
    done
  emit "$dir/managed-settings.json"
done
# The local file belongs to the repository's root, or its main checkout's.
# The patterns keep their opening parenthesis: macOS's sh (bash 3.2) cannot
# parse them without it inside $( ).
root=$(cd "$1" 2>/dev/null && common=$(git rev-parse --git-common-dir 2>/dev/null) &&
  case "$common" in
    (.git|*/.git) cd "$common/.." && pwd -P ;;
    (*) git rev-parse --show-toplevel ;;
  esac) || root=
if [ -n "$root" ] && [ "$root" != "$(cd "$HOME" && pwd -P)" ]; then
  emit "$root/.claude/settings.local.json"
fi
emit "$1/.claude/settings.local.json"
emit "$1/.claude/settings.json"
emit "$config/settings.json"
''';

/// The model Claude Code itself starts with, from what
/// [claudeDefaultModelScript] printed, or null for the account's default. As
/// its documentation orders them (model-config, 2026-12-25): ANTHROPIC_MODEL,
/// then the settings, then ANTHROPIC_DEFAULT_MODEL. Nothing else in those
/// files is kept.
String? claudeSavedModel(String printed) {
  final env = <String, String>{};
  final files = <ClaudeJson>[];
  for (final line in const LineSplitter().convert(printed)) {
    final space = line.indexOf(' ');
    if (space < 0) continue;
    final String text;
    try {
      text = utf8.decode(base64.decode(line.substring(space + 1).trim()));
      switch (line.substring(0, space)) {
        case 'file':
          files.add(object(jsonDecode(text)));
        case final name:
          env[name] = text;
      }
    } on FormatException {
      continue;
    }
  }
  // A file that sets it to nothing cancels what the shell exported.
  String? named(String variable, String own) {
    for (final file in files) {
      final set = object(file['env']);
      if (set.containsKey(variable)) return nonempty(set[variable]);
    }
    return nonempty(env[own]);
  }

  final model =
      named('ANTHROPIC_MODEL', 'env') ??
      files.map((file) => nonempty(file['model'])).nonNulls.firstOrNull ??
      switch (named('ANTHROPIC_DEFAULT_MODEL', 'fallback')) {
        // Claude Code ignores these here.
        'inherit' || 'opusplan' || 'haiku' => null,
        final other => other,
      };
  return model == null || model == 'default' ? null : model;
}

/// The name shown for the model a new conversation starts with: [saved] as
/// [catalog] names it, or what the catalog says its default is now; null when
/// neither tells.
String? claudeDefaultModelName(ClaudeInitialize? catalog, String? saved) {
  final id = saved ?? 'default';
  final model = catalog?.models.where((model) => model.value == id).firstOrNull;
  final name =
      model?.versionName ??
      (saved == null ? null : model?.displayName ?? saved);
  return name == null ? null : safeText(name, 200);
}
