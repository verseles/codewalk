# CodeWalk

<p align="center"><img src="demo-desktop.gif" alt="CodeWalk desktop demo" /></p>
<p align="center">https://github.com/user-attachments/assets/032f64e2-e8ee-4024-b49a-ca95a774653f</p>

![CodeWalk Logo](assets/images/logo.256.png)

A fast, native cross-platform client for [OpenCode](https://github.com/anomalyco/opencode) servers — built for mobile and desktop.

> **CodeWalk 2.0** connects directly to **OpenCode 2** servers on Android, Linux, Windows, macOS (Apple Silicon), and in the browser at [codewalk.verseles.com](https://codewalk.verseles.com). Using OpenCode 1? You can stay on CodeWalk 1 via `CODEWALK_CHANNEL=v1`.

---

## Features

### Chat & Workspace
- 💬 **Realtime AI chat** — streaming responses, quick history loading, and persistent message drafts.
- 🧩 **Compact activity timeline** — tool calls, shell runs, and reasoning start as clean single lines and collapse neatly once the assistant replies, with tokens-per-second stats and floating message actions (copy, share as themed PNG, read aloud, forward, undo, rewind, and fork).
- 🤖 **Subagents & live shells capsule** — track active and completed subagents and shell commands from one floating pill, inspect live output, or stop running tasks.
- 🗂 **Project sidebar & session tabs** — conversations grouped by project with automatic project icons and browser-style tabs on desktop *(per-project tab colors: v2 soon)*.
- 🧠 **Models, agents & permissions** — switch providers, models, variants, and agents, save favorites, answer permission and question prompts, or toggle auto-approval per session.
- ✨ **Rich replies** — Markdown, syntax-highlighted code blocks, native Mermaid diagrams (28 types + fullscreen zoom), LaTeX math, inline and fullscreen lightbox Markdown images (project-local and external), clickable project file links, and [basic HTML formatting](#basic-html-in-assistant-replies).
- 📁 **Project files & micro editor** — browse a conversation's project tree, jump by filename with Quick Open (`Ctrl/⌘+P`), tap file paths in answers to open at the exact line, and edit/save UTF-8 text files (up to 64 KB) in a multi-tab micro editor with optional autosave *(create/rename/delete & content search: v2 soon)*.
- 📊 **Context usage & provider quotas** — monitor context window usage and remaining quota for connected ChatGPT, GitHub Copilot, OpenRouter, DeepSeek, Claude, OpenCode Go, and OpenCode Zen accounts (auto-enabled per detected server login; ChatGPT, Claude, and OpenCode Zen are unavailable in the browser).
- 📎 **Attachments** — attach images, files/PDFs, audio, and geographic location from the composer `+` button, with timeline image lightbox previews, file cards, inline audio player, and clickable map cards *(drag-and-drop & clipboard paste: v2 soon)*.
- ↩️ **Undo, redo, fork & compact** — step back or rewind/edit earlier turns, fork conversations from any message, and compact long sessions *(visual diff view: v2 soon)*.

### Platforms & Experience
- 📱 **Mobile & desktop native** — Material 3 across **Android**, **Linux**, **Windows**, and **macOS (Apple Silicon)** with customizable themes, palettes, and desktop keyboard shortcuts *(iOS: v2 soon)*.
- 🌍 **Web app** — [codewalk.verseles.com](https://codewalk.verseles.com) runs CodeWalk 2 and talks to your server straight from the browser, with saved passwords kept encrypted in that browser; the server must allow the site (see [Connect from the browser](#connect-from-the-browser)).
- 🖧 **Multi-server profiles & QR pairing** — switch between multiple OpenCode 2 servers, check connection status, and pair in seconds via QR code or pairing link *(one-click local OpenCode install/launch: v2 soon)*.
- 🌐 **14 languages** — English, Português (Brasil), Español, Deutsch, Français, Italiano, Русский, 中文, 日本語, 한국어, हिन्दी, বাংলা, العربية, and اردو, with right-to-left layout support.
- 🎙 **Voice dictation & read aloud** — built-in speech-to-text on Android and macOS, plus read-aloud TTS via Microsoft Edge voices (no key needed), OpenAI-compatible, ElevenLabs, or NVIDIA NIM *(Linux/Windows voice input: v2 soon)*.
- 🔄 **Seamless updates** — automatic update checks and verified in-app installs on Android and managed Linux installs (Windows and macOS update via the one-command scripts below).

### Coming from v1 *(v2 soon)*
- 🖥 **Embedded terminal** *(v2 soon)* — run commands directly on your OpenCode host.
- 🏷 **Skills & `@` mentions** *(v2 soon)* — reference project files, directories, agents, and skills directly in the composer.
- 📤 **Session export** *(v2 soon)* — export sessions to Markdown or JSON.
- 💬 **Canned answers** *(v2 soon)* — reusable global or per-project quick replies.
- 🔔 **Notifications & sounds** *(v2 soon)* — alerts when prompts finish or need your approval.
- 🔐 **Cloudflare Access & Tailscale** *(v2 soon)* — built-in support for private remote servers.
- 📶 **Data saver** *(v2 soon)* — reduce background sync on cellular connections.

---

## Install

### Linux & macOS (Apple Silicon)

```bash
curl -fsSL install.cat/verseles/codewalk | sh
```

### Windows (PowerShell)

```powershell
irm install.cat/verseles/codewalk | iex
```

### Android

Open [install.cat/verseles/codewalk](https://install.cat/verseles/codewalk) in your Android browser to download the signed APK, or grab any build from the [Releases page](https://github.com/verseles/codewalk/releases).

> Run the same install command again any time to update. Published desktop builds cover **Linux (`x64`, `arm64`)**, **Windows (`x64`; Windows ARM64 runs `x64` under emulation)**, and **macOS Apple Silicon (`arm64`)**. Unsigned Windows and ad-hoc signed macOS builds may show a SmartScreen or Gatekeeper prompt on first launch (`install.sh` clears macOS quarantine automatically).

<details>
<summary>Channels, v1 → v2 migration & uninstall</summary>

New installations default to `stable` (CodeWalk 2). Existing CodeWalk 1 installations are protected from accidental upgrades and require explicit consent (`CODEWALK_MIGRATION=accept-v2`).

**Linux & macOS:**

```bash
# Stay on CodeWalk 1 (remembered for future updates)
curl -fsSL install.cat/verseles/codewalk | CODEWALK_CHANNEL=v1 sh

# Migrate an existing CodeWalk 1 installation to CodeWalk 2
curl -fsSL install.cat/verseles/codewalk | CODEWALK_MIGRATION=accept-v2 sh

# Install one exact release
curl -fsSL install.cat/verseles/codewalk | CODEWALK_VERSION=v2.0.0 sh

# Uninstall (preserves user data on Linux)
curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/main/uninstall.sh | sh
```

**Windows (PowerShell):**

```powershell
# Stay on CodeWalk 1
$env:CODEWALK_CHANNEL='v1'; irm install.cat/verseles/codewalk | iex

# Migrate an existing CodeWalk 1 installation to CodeWalk 2
$env:CODEWALK_MIGRATION='accept-v2'; irm install.cat/verseles/codewalk | iex

# Uninstall
irm https://raw.githubusercontent.com/verseles/codewalk/main/uninstall.ps1 | iex
```

On Linux, binaries install to `${XDG_DATA_HOME:-$HOME/.local/share}/codewalk-app`, keeping application files separate from user data (`com.verseles.codewalk` and legacy `codewalk`).

</details>

### Connect to Your Server

1. Launch CodeWalk and open **Settings → Servers**, then tap **Add server** (also offered on first launch).
2. Keep the harness on OpenCode, then scan your server's QR code or paste a pairing link, or switch to **Manual** and enter your server URL (default `http://127.0.0.1:4096`) and password.
3. Save: CodeWalk checks the server first. If the check fails, it shows why and offers **Save anyway**, which keeps the server as Offline until it answers.

### Connect from the browser

The web app connects from your browser to your server, so the server has to allow the site and the browser has to be able to reach it:

1. Allow the site on your server, then start the service again (setting it stops the service):

   ```bash
   opencode service set cors https://codewalk.verseles.com
   opencode service start
   ```

   The value replaces the whole list; separate several origins with commas. With `opencode serve`, pass `--cors https://codewalk.verseles.com` instead.
2. Use an address the browser accepts from a secure page:
   - an `https://` address works anywhere (for example behind a TLS proxy or a tunnel);
   - plain `http://` works on the same computer (`http://localhost:4096`, `http://127.0.0.1:4096`);
   - plain `http://` on a private address (`192.168.x.x`, `10.x.x.x`, `172.16–31.x.x`, Tailscale's `100.64–127.x.x`) works only in Chromium-based browsers, which ask for permission to access your local network; other browsers need `https://`.
3. Add the server as above. If the browser cannot reach it, CodeWalk shows the CORS command to copy; the browser does not say whether the address, TLS, or CORS was the cause.

---

## Basic HTML in Assistant Replies

<details>
<summary>Supported tags and examples</summary>

Assistant replies can mix these case-insensitive HTML tags with Markdown. Formatting and progress bars follow the app theme on mobile and desktop.

| Tag | Effect | Example |
| --- | --- | --- |
| `<b>` | Bold | `<b>Important</b>` |
| `<i>` | Italic | `<i>Note</i>` |
| `<u>` | Underline | `<u>Highlighted</u>` |
| `<br>` | Line break; `<br/>` and `<br />` also work | `First line<br>Second line` |
| `<sub>` | Subscript | `H<sub>2</sub>O` |
| `<sup>` | Superscript | `x<sup>2</sup>` |
| `<progress>` | Native progress bar | `<progress value="25" max="100">Loading</progress>` |

Tags inside code blocks stay literal, and copying a message preserves its original markup. Support is limited to the tags above; arbitrary HTML and CSS are not rendered.

</details>

## Tell Your Agent What CodeWalk Shows

<details>
<summary>A block to paste into your <code>AGENTS.md</code></summary>

CodeWalk renders more than plain Markdown. Paste this block into your `AGENTS.md` (project or global) so your agent uses it:

````text
## Output for CodeWalk

I read your replies in CodeWalk, an app to chat with agents. Besides standard Markdown (including tables and
language-tagged fenced code blocks for syntax highlighting), you may use:

- Mermaid diagrams in ```mermaid fenced blocks (28 diagram types rendered
  natively on mobile, desktop and Web, themed to the app, with a full-screen
  view to drag and zoom).
- LaTeX math: $inline$ and $$display$$ blocks.
- Markdown images: put `![alt](path)` or `![alt](https://...)` alone on its own
  line to render it inline in the timeline (loads once the reply finishes and
  opens in a zoomable full-screen lightbox on tap). Images embedded inside a
  sentence stay compact clickable chips until tapped. Supported: PNG, JPEG,
  GIF, WebP up to 8 MiB; project-relative paths load through the server; no
  `data:` URIs or SVGs.
- Clickable project file paths: write project file paths in plain prose (outside
  backticks), optionally with `:line` or `:line:col` (e.g. `lib/main.dart:42`),
  so CodeWalk turns them into links that open directly at that line in the
  built-in Files viewer and micro editor. Paths outside the project stay plain
  text.
- Single backticks: I copy `inline code` with one tap, so wrap anything I may
  want to copy quickly in them: commands, code, hashes, IDs, single words, even
  passwords (keep project file paths in plain prose when you want me to open
  them rather than copy them).
- These HTML tags, and no others: <b>, <i>, <u>, <br>, <sub>, <sup> and <progress>.
  - <progress value="25" max="100"></progress> shows a bar (max defaults to 1);
    leave out value for an indeterminate one. Show only real, measured progress.
  - Do not place <u>, <sub> or <sup> inside Markdown links.

No other HTML, no inline CSS, no scripts.

Track multi-step work with the to-do tool of the agent you run in, so CodeWalk
shows it in its Tasks widget:
- OpenCode: todowrite
- Codex CLI: update_plan
- Claude Code: TaskCreate / TaskUpdate (TaskList / TaskGet to read)
- Antigravity: update_steps
Never call another agent's tool, and never keep a to-do list in a file only to show in codewalk.
````

</details>

---

## Development

<details>
<summary>Building, testing & releasing from source</summary>

### Prerequisites

- Flutter SDK (`3.50.1`, Dart `3.14.0`)
- An OpenCode 2 server instance
- Platform toolchain:
  - Linux: `clang`, `cmake`, `ninja`, `pkg-config`, `libgtk-3-dev`, `libsecret-1-dev`
  - Windows / macOS: native host toolchain

### Run & Build

```bash
flutter pub get
flutter run -d linux --target lib/main_v2.dart
flutter build linux --release --target lib/main_v2.dart
```

### Make Targets

```bash
make check               # deps + analyze + coverage/v2/release tool tests + full test suite
make check-fast          # fast subset of checks
make test-release-tools  # release plan, artifact verifier & publication guards
make v2-native-check     # workspace packages, architecture guard & contract tests
make v2-web-check        # browser transport, reach rules & encrypted credentials in Chrome
make coverage            # full tests with 85% coverage floor
make release V=stable    # cut a stable v2 release on main (DRY_RUN=1 prints plan only)
```

On `main`, the Release workflow builds and verifies five targets from `lib/main_v2.dart` (Android arm64, Linux x64/ARM64, Windows x64, macOS arm64) and publishes the release via a create-only release script. Manual dispatch from `main` with `dry_run_version` builds and verifies all five targets without publishing. CodeWalk 1 releases stay on the `v1` branch.

### Architecture & Tech Stack

CodeWalk 2 uses a modular Dart workspace (`packages/codewalk_core`, `packages/codewalk_net`, `packages/harness_opencode`, `packages/harness_host`) separating canonical domain models and harness adapters from the Flutter UI (`lib/`).

- **Framework:** Flutter & Dart (Material Design 3)
- **Routing & State:** GoRouter, Provider, GetIt
- **Storage:** SharedPreferences & FlutterSecureStorage

</details>

---

## Community

Chat with users, get release news, and send feedback: [Telegram — t.me/codewalkapp](https://t.me/codewalkapp). Release highlights also appear in-app under **Settings → Version and updates**, below the update controls.

## License

This project is dual-licensed:

- **Open Source:** [GNU Affero General Public License v3.0 (AGPLv3)](LICENSE) — free for everyone.
- **Commercial:** A [separate commercial license](LICENSE-COMMERCIAL.md) is available for organizations with annual revenue exceeding USD 1M that wish to use the software without AGPLv3 obligations.

## Origin and Acknowledgment

CodeWalk is a fork of [OpenMode](https://github.com/easychen/openMode), originally created by [easychen](https://github.com/easychen) under the MIT license. See [NOTICE](NOTICE) for full attribution details.
