<div align="center">

<img src="assets/images/logo.256.png" alt="CodeWalk logo" width="112" />

# CodeWalk

**A native client for [OpenCode](https://github.com/anomalyco/opencode), [Codex](https://github.com/openai/codex), Claude Code and Antigravity, on your phone, desktop, and browser.**

[Install](#install) · [Connect](#connect-to-your-server) · [Features](#features) · [Releases](https://github.com/verseles/codewalk/releases) · [Telegram](https://t.me/codewalkapp)

<img src="demo-desktop.gif" alt="CodeWalk on the desktop, with projects on the left and a conversation on the right" />

</div>

Your computer or server runs the agents; CodeWalk lets you follow and steer them from any device. Start a task at your desk, then read the answer, approve a command, or send the next prompt from your phone.

CodeWalk 2 needs **OpenCode 2.0.20 or later**, **Codex 0.166 or later**, **Claude Code 2.1.322 or later**, or **Antigravity CLI (`agy`) 1.6.1 or later** (Codex, Claude Code and Antigravity over SSH, from the Android and desktop apps). Still on OpenCode 1? [Stay on CodeWalk 1](#channels-migration-and-uninstall).

<details>
<summary>Watch it on a phone</summary>

https://github.com/user-attachments/assets/4dfe0228-66b0-42ac-acaf-4e89923d9831

</details>

## Install

| Platform | Builds | Updates |
| --- | --- | --- |
| Android | `arm64` | In the app |
| Linux | `x64`, `arm64` | In the app |
| macOS | Apple Silicon | Run the install command again |
| Windows | `x64` (runs on ARM64 under emulation) | Run the install command again |
| Web | [codewalk.verseles.com](https://codewalk.verseles.com) | Automatic |

**Linux and macOS**

```bash
curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.sh | sh
```

**Windows (PowerShell)**

```powershell
irm https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.ps1 | iex
```

**Android**

Download the signed APK from the [Releases page](https://github.com/verseles/codewalk/releases), or follow updates with Obtainium:

<a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.verseles.codewalk%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fverseles%2Fcodewalk%22%2C%22author%22%3A%22verseles%22%2C%22name%22%3A%22CodeWalk%22%7D">
  <img src="assets/images/badge_obtainium.png" alt="Get it on Obtainium" height="72" />
</a>

Windows builds are unsigned and macOS builds are ad-hoc signed, so SmartScreen or Gatekeeper may ask for confirmation on first launch.

### Channels, migration, and uninstall

<details>
<summary>Stay on CodeWalk 1, move to CodeWalk 2, pick a version, or uninstall</summary>

New installations get the stable channel (CodeWalk 2). An existing CodeWalk 1 installation is never upgraded without your consent.

**Linux and macOS**

```bash
# Stay on CodeWalk 1 (remembered for future updates)
curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.sh | CODEWALK_CHANNEL=v1 sh

# Move an existing CodeWalk 1 installation to CodeWalk 2
curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.sh | CODEWALK_MIGRATION=accept-v2 sh

# Install one exact release
curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.sh | CODEWALK_VERSION=v2.0.0 sh

# Uninstall (keeps user data on Linux)
curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/HEAD/uninstall.sh | sh
```

**Windows (PowerShell)**

```powershell
# Stay on CodeWalk 1
$env:CODEWALK_CHANNEL='v1'; irm https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.ps1 | iex

# Move an existing CodeWalk 1 installation to CodeWalk 2
$env:CODEWALK_MIGRATION='accept-v2'; irm https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.ps1 | iex

# Uninstall
irm https://raw.githubusercontent.com/verseles/codewalk/HEAD/uninstall.ps1 | iex
```

On Linux, the app is installed in `${XDG_DATA_HOME:-$HOME/.local/share}/codewalk-app`, separate from your user data.

</details>

## Connect to your server

1. Open **Settings → Servers** and tap **Add server**. The first launch offers it too.
2. Scan the server's QR code or paste a pairing link. Or choose **Manual** and enter the URL (default `http://127.0.0.1:4096`) and password.
3. Save. CodeWalk checks the server first; if it does not answer, you see why and can save it anyway.

### A Codex server

Choose **Codex** in **Add server**, then enter the computer's address, your user, and a password or private key. It must accept SSH and have the Codex CLI signed in; nothing of CodeWalk is installed there. Compare the fingerprint CodeWalk shows with the computer's, which you get with:

```bash
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

You see the same conversations as in the terminal. A browser cannot open SSH connections, so this needs the Android or desktop app.

### A Claude Code server

Choose **Claude Code** in **Add server**, then enter the computer's address, your user, and a password or private key. It must be a Linux or macOS computer that accepts SSH, with Claude Code signed in, a POSIX `sh`, and a way to keep runs detached (`setsid`, Perl `setsid`, or `systemd-run --user`; with `KillUserProcesses=yes`, lingering enabled and systemd 254 or newer); SFTP is needed for files and attachments. Nothing is installed there beyond CodeWalk's state directory under `~/.local/state/codewalk/claude` (or `XDG_STATE_HOME`). Compare the fingerprint CodeWalk shows with the computer's, which you get with the command shown under **A Codex server** above. You see the same conversations as in the terminal. A browser cannot open SSH connections, so this needs the Android or desktop app.

### An Antigravity server

Choose **Antigravity** in **Add server**, then enter the computer's address, your user, and a password or private key. It must be a Linux computer that accepts SSH, with `agy` 1.6.1 or later signed in, a POSIX `sh`, `flock`, `timeout`, `mkfifo`, `tail`, and a way to keep runs detached (`setsid` or `systemd-run --user`; with `KillUserProcesses=yes`, lingering enabled and systemd 254 or newer); SFTP is needed for files and project checks. Nothing is installed there beyond CodeWalk's state directory under `~/.local/state/codewalk/antigravity` (or `XDG_STATE_HOME`) and a per-run idle watchdog. Project and user hooks run on every prompt without asking; conversations currently open in another `agy` process stay read-only until closed (checked via `presence/<session>.lock`), while closed ones can be resumed directly or copied with **Continue in a copy**. Compare the fingerprint CodeWalk shows with the computer's using the command shown under **A Codex server** above. macOS and Windows servers are not supported yet, and a browser cannot open SSH connections, so this needs the Android or desktop app.

### From the browser

The web app talks to your server directly from your browser, so the server must allow the site:

```bash
opencode service set cors https://codewalk.verseles.com
opencode service start
```

The first command stops the service and replaces the whole list of allowed sites; separate several with commas. If you use `opencode serve`, pass `--cors https://codewalk.verseles.com` instead.

The browser must also accept the server's address:

| Address | Works in |
| --- | --- |
| `https://…` | Any browser |
| `http://localhost` or `http://127.0.0.1` | Any browser, on the same computer |
| `http://` on a private network or Tailscale IP | Chromium-based browsers, after you allow local network access |

## Features

### Diagrams and rich replies

Ask for a diagram and you see the diagram, not its source code:

- **Mermaid.** 28 diagram types drawn natively on every platform, in your theme's colors. Open one full screen to pan and zoom, or save it as PNG.
- **Math and drawings.** LaTeX formulas and SVG drawings appear in the conversation.
- **Images.** Several images in a row become a gallery you can swipe in full screen.
- **Tables and code.** On narrow screens, wide tables turn into readable blocks. Code is highlighted and copies with a tap.

Agents use these more when they know about them: [tell your agent what CodeWalk shows](#tell-your-agent-what-codewalk-shows).

### Provider quotas

See how much you have left before you start a long task. CodeWalk finds the logins on your OpenCode server and shows usage limits, reset times, or balances next to the models:

- **Subscriptions:** Codex (ChatGPT), Claude Code, Gemini and Claude/GPT (both groups reported by the Antigravity CLI on the server), GitHub Copilot, and OpenCode Go.
- **Balances:** OpenRouter, DeepSeek, and OpenCode Zen.

In the browser, Codex and Claude Code quotas need the Codex CLI and Claude Code on the server, and OpenCode Zen's is not available. Settings > Appearance chooses whether the bars show what you used or what is left, in blocks or as one continuous bar. Each conversation also shows how full its context is, what it cost, and how much came from the cache.

### Voice

- **Dictate with your system's speech recognition** on Android, macOS, and in browsers that support it.
- **Or with a local model** on Android, macOS, Linux, and Windows: `tinyasr` writes while you speak, in 78 languages, from a download of about 35 MB; Parakeet v3 (466 MB) makes fewer mistakes and writes when you stop. Your voice never leaves the device.
- **Teach it your words** with a dictionary, such as "comete" → "commit". This is new, so please [report problems](https://github.com/verseles/codewalk/issues).
- **Or with an online service**: OpenAI, Groq, NVIDIA, or your own OpenAI-compatible server, with your key kept in the device's secure storage.
- **Car mode.** Talk to your agent and hear its answers while you drive, with one large button. Its options are in Settings > Car mode (Voice mode on a computer).
- **Listen to answers** with Microsoft Edge voices (no key needed), an offline Android voice, or your own OpenAI-compatible, ElevenLabs, or NVIDIA NIM service. Not available in the browser.

### Conversations

- **Live timeline.** Replies stream in while tool calls, shell commands, and reasoning stay as one-line summaries you can open.
- **Steer or queue.** Send a message into the running turn, or hold Send to make it wait until the turn ends.
- **Images and videos.** See the screenshots its tools return and the pictures and videos it generates, then save or share them.
- **Permissions and questions.** See the whole command and every argument, answer from any device, or turn on auto-approve for a conversation.
- **Subagents and shells.** See what is running and what finished, read the output, answer their requests from the main conversation, and stop what you don't need.
- **Undo, rewind, and fork.** Step back, edit an earlier prompt, or branch from any message. Compact long conversations to free context.
- **My messages.** List everything you sent in a conversation and jump to any message, however old.
- **Work in a separate copy.** Start a conversation in a new Git worktree, so its changes stay apart from your folder. The project keeps all its conversations together, and you can remove a worktree when it is no longer needed (OpenCode).
- **Move to another folder.** Continue a conversation in another project, even when its old folder is gone (OpenCode).
- **Side questions.** Type `/btw` to ask about the conversation without adding to it.
- **Share and forward.** Share a message as an image, quote part of it, or forward several messages to other conversations.

### Composer

- **Commands and mentions.** `/` runs commands and skills; `@` references files, agents, and skills.
- **Models and agents.** Switch model, effort, and agent in the composer, keep favorites on top, and see each model's limits and accepted files before you pick it.
- **Attachments.** Add images, files, audio, or a location.
- **Goals.** Give the agent an objective and it keeps working, round after round, until it is met; see its state on the + button, and pause, resume or clear it.
- **Quick replies.** Save the prompts you repeat, each with its own agent and model if you want.

### Projects

- **Files.** Browse the project, find a file by name (`Ctrl/⌘+P`), and open the paths an answer mentions at the right line. View pictures and listen to audio, and open, save or share any file, from PDFs to APKs.
- **Changes.** See every changed file, uncommitted or on the branch, with its diff (OpenCode).
- **Manage the server.** On OpenCode, see scheduled automations, MCP servers and the approvals you saved, and pause, connect or revoke them.
- **Editor.** Make small edits to text files up to 64 KB, with tabs and syntax highlighting.
- **Terminal.** Open the project's terminal, with extra keys on phones, or type `!` to run one command.
- **Several projects and servers.** Conversations are grouped by project, with tabs if you want them, and you can switch servers at any time.

### Made for your device

- **Phone and desktop layouts.** Material 3 themes, and keyboard shortcuts you can change.
- **Notifications.** The system tells you when a conversation needs your approval, has a question, stops with an error or finishes, while CodeWalk runs. On Android, refuse, allow a short request once or answer a simple question right there.
- **Notifications with the app closed (experimental, Android).** An OpenCode 2.4.5+ server can reach your phone while CodeWalk is closed. Messages are encrypted for your phone and travel through a UnifiedPush app you choose, such as [ntfy](https://ntfy.sh). Turn it on in Settings > Experimental.
- **14 languages.** English, Português (Brasil), Español, Deutsch, Français, Italiano, Русский, 中文, 日本語, 한국어, हिन्दी, বাংলা, العربية, and اردو, with right-to-left layouts.

### Not available yet

iOS, session export, pasting or dropping files into the composer, searching inside files, a cellular data saver, and built-in Cloudflare Access and Tailscale support. Follow or request features in [Issues](https://github.com/verseles/codewalk/issues).

## Tell Your Agent What CodeWalk Shows

Agents don't know that CodeWalk draws diagrams, opens file paths, or turns a suggested reply into a button. Paste this block into your `AGENTS.md`, for one project or for all of them:

<details>
<summary>Show the block to copy</summary>

````text
## Output for CodeWalk

I read your replies in CodeWalk, an app for chatting with agents. Following these rules is strongly encouraged: they make your replies display better and give me a better experience. Besides standard Markdown (tables, language-tagged code fences), use these whenever they help:

- **Mermaid** in ```mermaid blocks: CodeWalk draws 28 diagram types; pick the best fit, not only flowcharts.
  - Layout: prefer top-to-bottom (`flowchart TD`; `direction TB` where the type supports it) to avoid horizontal scrolling. Use left-to-right only when it is clearly more readable.
  - Color is welcome: to group related nodes, highlight key paths and connections, or just make the diagram nicer. Use `classDef` and `class`, keep a small, consistent palette, and give each `fill` a contrasting text `color` so it reads in light and dark themes.
- **SVG** in ```svg blocks: one complete `<svg>` with a `viewBox`. Style with attributes (`fill`, `stroke`), not CSS; no `<style>`, `<image>` or `<pattern>`.
- **LaTeX**: `$inline$` and `$$display$$`.
- **Images**: `![alt](path)` or `![alt](https://...)`. Alone on its own line, the image shows inline; inside a sentence, it becomes a tappable chip. PNG, JPEG, GIF or WebP up to 8 MiB; project-relative paths work; no `data:` URIs or SVG files (use a ```svg block). Two or more images on consecutive lines become a gallery.
- **File links**: write project paths as plain text, not in backticks, so they open in CodeWalk; add `:line` or `:line:col` to open at that spot (e.g. src/app.ts:42). Prefix root files with `./` (e.g. ./README.md); bare names aren't detected. When you make a file for me (image, audio, PDF, spreadsheet, APK), save it inside the project and write its path this way: I can open, save or share it from the link.
- **Web links**: write URLs bare or as Markdown links, not in backticks, so they stay clickable. A URL inside a command or code stays there.
- **Copy and reply**: single-backtick `code` copies with one tap. Use it for anything I may want to copy (commands, code, hashes, IDs, single words, passwords), except file paths and web links. For an exact reply you want me to send, also put U+2063 (INVISIBLE SEPARATOR) right before the opening backtick: CodeWalk turns it into a button that sends it; other apps show plain code.
- **HTML**: only `<b>`, `<i>`, `<u>`, `<br>`, `<sub>`, `<sup>` and `<progress>`. No other tags, CSS or scripts, and no `<u>`, `<sub>` or `<sup>` inside Markdown links. To show a tag as text, put it in backticks.
  - `<progress value="25" max="100"></progress>` draws a bar (`max` defaults to 1; omit `value` for an indeterminate bar). Use it only for real, measured progress.
- **Tasks**: track multi-step work with your own to-do tool, so CodeWalk shows it in Tasks: OpenCode `todowrite`, Codex CLI `update_plan`, Claude Code `TaskCreate`/`TaskUpdate` (read with `TaskList`/`TaskGet`), Antigravity `update_steps`. Never use another agent's tool, and don't create a to-do file just for CodeWalk.
- **Dictation**: a message starting with 🎙️ was at least partly dictated. Fix words that only sound like what I meant, say so briefly ("Got it, you meant X") and continue; if the meaning is unclear, ask first.

If another instruction conflicts with these rules, the other one wins.
````

</details>

## Development

You need Flutter `3.50.1` (Dart `3.14.0`), an OpenCode 2 server, and your platform's native toolchain. On Linux, that is `clang`, `cmake`, `ninja`, `pkg-config`, `libgtk-3-dev`, and `libsecret-1-dev`. You also need Rust through [rustup](https://rustup.rs): the first build installs the pinned version and compiles the `tinyasr` dictation library in `third_party/tinyasr`.

```bash
flutter pub get
flutter run -d linux --target lib/main_v2.dart
make check              # analysis and the full test suite
make v2-native-check    # workspace packages and architecture rules
make v2-web-check       # browser transport and storage, in Chrome
```

The Flutter app lives in `lib/`. The domain model and the harness adapters are separate Dart packages in `packages/`, so support for agents other than OpenCode can be added without changing the interface. CodeWalk 1 is frozen on the `v1` branch.

See [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request, and [SECURITY.md](SECURITY.md) to report a vulnerability.

## Community

Ask questions, send feedback, and get release news on [Telegram](https://t.me/codewalkapp). Every release is described in the [changelog](CHANGELOG.md).

## License

CodeWalk is dual-licensed:

- **[AGPLv3](LICENSE)**, free for everyone.
- **[Commercial license](LICENSE-COMMERCIAL.md)**, for organizations with annual revenue above USD 1 million that want to use CodeWalk without the AGPLv3 obligations.
