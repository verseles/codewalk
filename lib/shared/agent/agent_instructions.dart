import '../l10n/generated/v2_localizations.dart';

/// The rules that tell an agent how CodeWalk shows its replies (#702): always
/// the newest of the project, so the agent downloads them itself.
const agentRulesUrl =
    'https://raw.githubusercontent.com/verseles/codewalk/main/docs/agent-instructions.md';

/// The revision of the rules the app invites the user to (#744). Raised only
/// when an agent should behave differently; a typo renews [agentRulesDigest]
/// alone.
const agentRulesRevision = 2;

/// The SHA-256 of `docs/agent-instructions.md`, with LF line ends.
const agentRulesDigest =
    '4556550333c77160baa5e333cc50b8da3ee1a38b00c2d647011012a2dad823e8';

/// The last line of an agent that did what the app asked it to.
const agentRulesOk = 'codewalk:rules=ok';

/// The request that adds or renews the rules, in the user's language; the
/// README gives the English one. [report] also asks for [agentRulesOk].
String agentInstructionsRequest(V2Localizations l, {bool report = false}) {
  final request = l.agentRulesRequest(
    'AGENTS.md',
    'CLAUDE.md',
    'GEMINI.md',
    agentRulesUrl,
    'codewalk:begin',
    'codewalk:end',
    'Output for CodeWalk',
    'the other one wins.',
  );
  return report ? '$request\n\n${l.agentRulesReport(agentRulesOk)}' : request;
}
