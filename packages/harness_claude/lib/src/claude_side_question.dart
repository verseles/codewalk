import 'dart:convert';

import 'claude_json.dart';
import 'claude_scripts.dart';
import 'claude_shell.dart';

/// Answers one question in a copy of a conversation that is never written:
/// no session file, no tools, no MCP server and none of the user's hooks, so
/// nothing but the answer comes out of it (#728).
///
/// Arguments: Claude Code, session, project directory, model or empty. The
/// question comes on stdin.
const claudeSideQuestionScript = r'''set -u
[ "$#" -eq 4 ] || exit 64
claude=$1
session=$2
project=$3
model=$4
cd "$project" || exit 66
set -- -p --resume "$session" --fork-session --no-session-persistence
set -- "$@" --strict-mcp-config --tools ''
set -- "$@" --settings '{"disableAllHooks":true}' --output-format json
[ -z "$model" ] || set -- "$@" --model "$model"
unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE
exec "$claude" "$@"
''';

/// What goes before the question. A copy taken while the conversation works
/// sees the calls still running as interrupted.
const claudeSideQuestionPreamble =
    'This is a quick side question from the user, apart from the work of this '
    'conversation, which goes on elsewhere: a tool call that looks interrupted '
    'to you may still be running there. Answer it now, in one reply, from what '
    'this conversation already holds. You have no tools here; do not continue '
    'the work or promise to.';

enum ClaudeSideFailure { notFound, unavailable, failed }

/// The answer of [sessionId]'s conversation to [question], or why there is
/// none.
Future<({String? text, ClaudeSideFailure? failure})> askClaudeSideQuestion(
  ClaudeShell shell, {
  required String claudePath,
  required String sessionId,
  required String projectDir,
  required String question,
  String? model,
  Duration timeout = const Duration(minutes: 3),
}) async {
  if (!isClaudeUuid(sessionId) ||
      !claudeIsAbsolute(projectDir) ||
      question.trim().isEmpty) {
    return (text: null, failure: ClaudeSideFailure.unavailable);
  }
  final ClaudeShellResult result;
  try {
    result = await shell.run(
      claudeSideQuestionScript,
      [
        claudePath,
        sessionId,
        projectDir,
        model != null && isClaudeLaunchToken(model) ? model : '',
      ],
      stdin: utf8.encode('$claudeSideQuestionPreamble\n\n$question'),
      timeout: timeout,
    );
  } on Object {
    return (text: null, failure: ClaudeSideFailure.failed);
  }
  for (final line in const LineSplitter().convert(result.stdoutText)) {
    final Object? answer;
    try {
      answer = jsonDecode(line);
    } on FormatException {
      continue;
    }
    // A verbose Claude Code prints every message, in a list.
    final json = object(
      answer is List
          ? answer
                .where((entry) => object(entry)['type'] == 'result')
                .lastOrNull
          : answer,
    );
    final text = nonempty(json['result']);
    if (text != null && json['is_error'] != true && result.exitCode == 0) {
      return (text: text, failure: null);
    }
  }
  return (
    text: null,
    failure: result.stderrText.contains('No conversation found')
        ? ClaudeSideFailure.notFound
        : ClaudeSideFailure.failed,
  );
}
