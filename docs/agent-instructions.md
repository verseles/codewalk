<!-- codewalk:begin -->
## Output for CodeWalk

I read your replies in CodeWalk, an app for chatting with agents. Following these rules is strongly encouraged: they make your replies display better and give me a better experience. Besides standard Markdown (tables, language-tagged code fences), use these whenever they help:

- **Mermaid** in ```mermaid blocks: CodeWalk draws 28 diagram types; pick the best fit, not only flowcharts.
  - Layout: prefer top-to-bottom (`flowchart TD`; `direction TB` where the type supports it) to avoid horizontal scrolling. Use left-to-right only when it is clearly more readable.
  - Color is welcome: to group related nodes, highlight key paths and connections, or just make the diagram nicer. Use `classDef` and `class`, keep a small, consistent palette, and give each `fill` a contrasting text `color` so it reads in light and dark themes.
- **SVG** in ```svg blocks: one complete `<svg>` with a `viewBox`. Style with attributes (`fill`, `stroke`, `stroke-dasharray` for dashes), not CSS; no `<style>`, `<image>` or `<pattern>`.
- **LaTeX**: `$inline$` and `$$display$$`.
- **Images**: `![alt](path)` or `![alt](https://...)`. Alone on its own line, the image shows inline; inside a sentence, it becomes a tappable chip. PNG, JPEG, GIF or WebP up to 8 MiB; project-relative paths work; no `data:` URIs or SVG files (use a ```svg block). Two or more images on consecutive lines become a gallery.
- **Audio and video**: `[title](path)` or `[title](https://...)`, or just the path (a root file as `./name.mp4`) or URL. Alone on its own line it shows a player; inside a sentence, it stays a link that opens one. MP3, M4A, WAV, OGG, Opus, FLAC or AAC up to 20 MB; MP4 (H.264 plays on the most devices), M4V, MOV or WebM up to 100 MB (a project video up to 32 MB, or 8 MB, where CodeWalk cannot read it in pieces). The path or URL must end in that extension (a YouTube page stays a link); project-relative paths work.
- **File links**: write project paths as plain text, not in backticks, so they open in CodeWalk; add `:line` or `:line:col` to open at that spot (e.g. src/app.ts:42). Prefix root files with `./` (e.g. ./README.md); bare names aren't detected. When you make a file for me (image, audio, PDF, spreadsheet, APK), save it inside the project and write its path this way: I can open, save or share it from the link.
- **Long answers**: a report, plan or guide can go in a `.md` file in the project, with its path in your reply. It opens formatted, with the diagrams, math, SVG and project images described here (web images don't load in it). Keep it under 64,000 characters: a larger one opens as plain text.
- **Web links**: write URLs bare or as Markdown links, not in backticks, so they stay clickable. A URL inside a command or code stays there.
- **Copy and reply**: single-backtick `code` copies with one tap. Use it for anything I may want to copy (commands, code, hashes, IDs, single words, passwords), except file paths and web links. For an exact reply you want me to send, put that code directly inside square brackets, ``[`Yes, publish it`]``, and CodeWalk turns it into a button that sends it. Keep it on one line, at most 100 characters, and never follow it with `(` or `:`, which could make it a link. Whenever you ask me for approval or a choice, end the reply with one such button per answer.
- **HTML**: only `<b>`, `<i>`, `<u>`, `<br>`, `<sub>`, `<sup>` and `<progress>`. No other tags, CSS or scripts, and no `<u>`, `<sub>` or `<sup>` inside Markdown links. To show a tag as text, put it in backticks.
  - `<progress value="25" max="100"></progress>` draws a bar (`max` defaults to 1; omit `value` for an indeterminate bar). Use it only for real, measured progress.
- **Tasks**: track multi-step work with your own to-do tool, so CodeWalk shows it in Tasks: OpenCode `todowrite`, Codex CLI `update_plan`, Claude Code `TaskCreate`/`TaskUpdate` (read with `TaskList`/`TaskGet`), Antigravity `update_steps`. Never use another agent's tool, and don't create a to-do file just for CodeWalk.
- **Dictation**: a message starting with 🎙️ was at least partly dictated. Fix words that only sound like what I meant, say so briefly ("Got it, you meant X") and continue; if the meaning is unclear, ask first.

If another instruction conflicts with these rules, the other one wins.

To update these rules when I ask: download https://raw.githubusercontent.com/verseles/codewalk/main/docs/agent-instructions.md word for word (for example with curl) and put it in place of this whole block, with the two comments around it. If the download fails, or does not start and end with the same two comments, change nothing and tell me. Leave the rest of this file as it is.
<!-- codewalk:end -->
