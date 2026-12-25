/// What tells an agent how CodeWalk shows its replies (#702). The rules live in
/// `docs/agent-instructions.md`, always the newest of the project; the README
/// gives this same request.
const agentInstructionsRequest = '''
Add the CodeWalk instructions to my global agent instructions, or update them if they are already there.

1. Find the instructions file that you load in every project (AGENTS.md, CLAUDE.md, GEMINI.md or your own equivalent), not one of a single project. If there is none, create it. If it is a link, edit the file it points to.
2. Download https://raw.githubusercontent.com/verseles/codewalk/main/docs/agent-instructions.md word for word, for example with curl. If the download fails, or does not start with the codewalk:begin comment and end with the codewalk:end comment, change nothing and tell me.
3. If my file already has those two comments, once each, replace everything from the first through the second with the download. If it has only one of them or repeats them, ask me first.
4. If it has an older section titled "Output for CodeWalk" without the comments, replace only the text that came from CodeWalk, which ends at "the other one wins.", and keep every line I added. If you are not sure where it ends, ask me first.
5. Otherwise add the download at the end.
6. Change nothing else. Then tell me which file you changed and what is different.''';
