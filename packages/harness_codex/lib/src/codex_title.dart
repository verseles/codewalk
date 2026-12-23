import 'package:codewalk_core/codewalk_core.dart';

import 'codex_json.dart';

/// The longest title asked for; Codex shows little more in its own list.
const _titleLength = 60;

/// Asks for a thread's title (#670), under the 4,000 bytes Codex takes. The
/// answer enters no history: Codex has no request of its own for this.
String codexTitlePrompt(String current) {
  final title = safeText(_line(current), 200);
  return 'Write a title for this conversation, for a list of many. Name the '
      'concrete subject as it stands now, in the language the user writes in. '
      'Answer with the title alone: one line of at most $_titleLength '
      'characters, with no quotes, no Markdown and no final period. '
      'Use no tools.'
      '${title.isEmpty ? '' : ' The title it has now, only for reference: '
                '"$title"'}';
}

/// The title in the model's answer, or null when it holds none.
String? codexTitleAnswer(String? answer) {
  for (final raw in (answer ?? '').split('\n')) {
    var line = _line(raw).replaceFirst(RegExp(r'^(?:#{1,6}|[-*>])\s+'), '');
    // A model may still quote or emphasize the whole line.
    for (
      var match = _wrapped.firstMatch(line);
      match != null;
      match = _wrapped.firstMatch(line)
    ) {
      line = (match.group(2) ?? match.group(3)!).trim();
    }
    line = sessionTitleText(line).trim();
    if (line.isNotEmpty && !line.startsWith('```')) return safeText(line, 100);
  }
  return null;
}

final _wrapped = RegExp(
  r'''^(?:(\*\*|__|["'`*_])((?:(?!\1).)+)\1|[“«„‘]([^”»“’]+)[”»“’])$''',
);

String _line(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
