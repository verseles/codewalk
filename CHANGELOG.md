# Changelog

Release notes for tagged CodeWalk versions. GitHub Issues remain the canonical tracker for planned work and acceptance criteria.

## v2.142.0 - 2027-01-02

> 📣 On the Web, a CodeWalk tab no longer undoes what you changed in another one, from pinned conversations to an Ask you chose.

### CodeWalk in several browser tabs (#788)

- **Your choices stay:** open projects, pinned conversations, favorite models, the default server, shortcuts, the send words of dictation and the voice settings keep the changes of every tab.
- **Ask means ask:** choosing Ask in one tab, for a conversation or as the default, also holds in tabs that were already open. CodeWalk checks it again before it approves anything by itself.
- **Same shortcut twice:** if two tabs give two actions the same keys, the later choice wins.

## v2.141.0 - 2027-01-01

> 📣 The password of the OpenCode on your computer now goes only to OpenCode itself, on Linux and macOS too.

### OpenCode on this computer (#776)

- **The right program, every time:** CodeWalk checks which program is at the other end of each connection before it sends the password. If another one took the port, nothing is sent and OpenCode reads as unreachable. Windows already worked this way.
- **No wait you would notice:** the check takes about a hundredth of a second.

## v2.140.0 - 2027-01-01

> 📣 On the Web, two CodeWalk tabs no longer erase each other's unsent text.

### CodeWalk in two browser tabs (#788)

- **Each tab keeps its own text:** what you type in one tab, in a conversation or in New Chat, stays safe when another tab types, sends or clears. Attachments too.
- **Drafts come back:** a tab you open later shows the last text written. Once that is sent or cleared, the one before comes back.
- **No double send:** in New Chat, a text that another tab is sending, or sent without an answer, is not sent a second time. CodeWalk tells you that the conversation may already exist.
- **On every platform:** if you start typing before a saved draft shows up, both are kept.

### Also fixed

- **Top bar buttons (#767):** pinning or moving buttons in two tabs keeps both changes.

## v2.139.0 - 2027-01-01

> 📣 A zoomed picture now uses the whole screen, and the project picker has a single Open folder button.

### Pictures (#784)

- **Zoom on the whole screen:** a zoomed picture is no longer cut to the area it had before. Pinch and drag anywhere, also on the black around it, and the picture stops at its own edges. Small pictures can grow to fill the screen.

### Project picker (#785)

- **One Open folder button:** there were two with the same name that opened different folders. The one that stays opens what you see: the folder shown while browsing, or the path you typed while searching. Typing goes back to the search.

### Also fixed

- **Quotas (#783):** when a service asks to wait, CodeWalk respects it also after you show another server and come back, or turn the service off and on.
- **Claude Code on servers such as Alpine (#787):** a sub-agent keeps its start time, so its card opens the right conversation.

## v2.138.0 - 2027-01-01

> 📣 The Claude quota no longer fails on busy servers or ones with a long history: it is read in under a second, and a passing failure is tried again by itself.

### Claude quota (#779)

- **Fast and steady:** to tell the quota, Claude Code first read every conversation of the last week, which took about 15 seconds on a server with a long history and could pass the time limit. CodeWalk now asks for the limits alone, with the same numbers. It needs Claude Code 2.1.261 or later to be fast.
- **The right reason:** when Claude Code cannot get the limits at that moment, the app says that the service is failing, no longer that the login is not supported.

### Every quota

- **Tried again by itself:** while a quota ring or panel is open, a connection or service failure is asked again after 1 and then 5 minutes, instead of staying for up to 20. A longer wait that the service asks for is respected.

## v2.137.0 - 2027-01-01

> 📣 The Gemini quota now shows on OpenCode servers that run as a system service, where it said "not connected" although the server was signed in.

### Gemini quota (#782)

- **Found where it was missed:** on a server started by systemd, the Antigravity CLI did not find a login kept in a file. When the first read fails, CodeWalk now asks once more in the way that finds it.
- **Which account it is:** the CLI does not say. If the server has an old login in a file, or a Google login beside an API key, the quota shown may be of that login.

### Claude Code over SSH (#760)

- **No long wait for an answer:** when the connection drops as you send a message, CodeWalk checks whether it arrived within one time limit, and otherwise marks it as not confirmed.

## v2.136.0 - 2027-01-01

> 📣 Over SSH, Claude Code and Antigravity stop making you wait: on a distant server, sending a message or opening a conversation takes about half a second, instead of 2 to 5. And the quota rings now show every quota at once, each in its color.

### Agents over SSH (#760)

Measured with Claude Code, from a PC to a server 117 ms away, with a week of use behind it:

| What you do | Before | Now |
|---|---|---|
| Send a message in an open conversation | 1.6 s | 0.3 s |
| Open a conversation that is working | 4.8 s | 0.5 s |
| Open one that has stopped | 2.8 s | 0.5 s |
| Send a message to one that has stopped | 6.3 s | 1.1 s |
| Start a conversation and send its first message | 7.3 s | 0.8 s |

- **The connection answers at once:** Codex and the terminal over SSH also gain from it.
- **Nothing new on your server:** nothing is installed, and what CodeWalk starts there for this ends with the connection.
- **On a local network** little changes, because it was already quick.

### Quota rings (#781)

- **Every quota in one ring:** 5 hours in blue, weekly in yellow and monthly in red, each when the service has it. The one that fills less stays on top, so you always see them all; one alone is blue.
- **A warning near the limit:** a small badge shows when any of them reaches 85%.
- **Tap the ring** to see each quota with its color, value and reset time.
- **Prefer the old one?** Choose "Most used only" in Settings > Appearance > Quota bars.

### Adding a server (#643)

- **Project hooks are announced:** Claude Code and Antigravity run the commands that a project sets as hooks without asking you. CodeWalk now says so before you add one of them.

## v2.135.0 - 2026-12-31

> 📣 On Windows, CodeWalk now brings the Microsoft runtime it was built with, which should end most of its sudden closings. On Android, stickers and GIFs from the keyboard go in as attachments.

### Windows (#780)

- **Fewer sudden closings:** CodeWalk used the Visual C++ runtime of your Windows, and an old one made it close by itself. It now brings its own. Closings inside the video driver or the graphics engine have another cause and may still happen.

### Messages on Android (#742)

- **Pictures from the keyboard:** a sticker, GIF or screenshot that you insert from the keyboard is attached like a pasted picture, in a conversation and in New Chat. When files cannot go in, such as in shell mode or offline, CodeWalk says so.

### Top bar (#777)

- **Room for one more:** on phones and tablets, from four pinned buttons on, or when fewer do not fit, each button takes less width and keeps its height. One more fits, or the title gets the space.
- **Right width on every screen:** the bar now counts the width that the buttons really take. On computers more of them fit, and on phones with compact density they no longer squeeze the title.

## v2.134.0 - 2026-12-31

> 📣 The terminal opens without a stray R, and CodeWalk updates itself on Windows again after you install this version with the command.

### Terminal

- **No more `R` at the prompt:** a program in the shell's startup files can ask where the cursor is and give up before the answer arrives, above all from a phone. CodeWalk no longer sends that answer once the prompt is there.

### Messages

- **When it was written:** the buttons that show when you rest the mouse on a message, or tap it, now come with its time, and its day when that is not today. Antigravity does not tell when it answered, so its answers show no time.

### Top bar

- **Cache shows its number:** the pinned Cache button now reads, for example, `87%`, instead of a refresh icon: green from 95%, yellow from 50% and red below. The first answer of a conversation does not count.

### Updates on Windows

- **Install now finishes:** CodeWalk downloaded the update and then failed to unpack it, every time. Versions up to v2.133.0 still have this fault, so run the command shown in Settings once to get this one.
- **App Logs:** when collection is on, a failed update on Windows or Linux is recorded with its reason.

### Adding a server (#778)

- **Add server asks first where your agents are:** this computer, another one over SSH, or a pairing link, QR code or password. This computer and SSH are saved right there; the form you know comes next for the others, and is always one tap away in **Advanced setup**.

## v2.133.0 - 2026-12-30

> 📣 On Windows, CodeWalk now uses the OpenCode of your own PC: pick This computer, with no link, password or SSH.

### OpenCode on this Windows computer (#763)

- **This computer:** in **Add server** or the setup assistant, choose OpenCode and **This computer**. CodeWalk finds the OpenCode installed on Windows and starts its background service when you open it.
- **It keeps running:** closing CodeWalk does not end what OpenCode is doing.
- **Not installed yet?** CodeWalk shows the WinGet command to copy, and **Check again** finds OpenCode without restarting the app.
- Codex, Claude Code, Antigravity and OMP on Windows still connect to another computer over SSH.

## v2.132.0 - 2026-12-30

> 📣 Stopping Claude Code just as it finishes no longer leaves the conversation stuck.

### Claude Code (#775)

- **Stop at the last moment:** if the answer ended by itself right when you tapped Stop, the conversation could keep showing that it was stopping until you sent another message. Now it is simply done.

## v2.131.0 - 2026-12-30

> 📣 Copy and paste in the terminal: hold a finger on it, or right-click, for a menu. Links open with a tap, and two fingers change the text size.

### Terminal (#773)

- **Copy and paste:** hold a finger to select, adjust with the handles and pick Copy or Paste. On computers and the Web, right-click opens the same menu, or use Ctrl+Shift+C and Ctrl+Shift+V (⌘C and ⌘V on a Mac).
- **Links:** tap one to open it, or use Ctrl or ⌘ with a click. The menu lists every link in the terminal.
- **Text size:** pinch with two fingers, or press Ctrl or ⌘ with plus, minus or 0. CodeWalk remembers it.
- **More keys on the phone:** Home, End, PgUp, PgDn, `/`, `-`, `|` and Paste. Hold Ctrl or Alt to keep it on.
- Ctrl+A and, outside Windows, Ctrl+V now reach the shell.

## v2.130.0 - 2026-12-30

> 📣 Full-screen programs such as vim, htop and btop now look right in CodeWalk's terminal.

### Terminal (#774)

- **The right size from the start:** programs are told the real size of the screen when the terminal opens and after a reconnection. They used to draw for 80 columns and 24 lines until something else changed the size.
- **No stray text or styles:** commands the terminal does not support no longer appear on screen, and bold, underlines and colors apply as programs ask.
- **Clean borders, bars and graphs:** they are drawn without gaps, and icons show even when the device has no font for them.
- **Accents and emoji** take the space programs expect, and the letter under the cursor is visible.
- **Keys and mouse:** the extra arrow keys and the wheel now send what vim, less and tmux expect.
- Closing a terminal leaves nothing of the last program behind.

### Google Play

- The Google Play build is produced again; it failed since v2.126.0.

## v2.129.0 - 2026-12-30

> 📣 The terminal no longer opens with stray characters such as `;0R;21R`.

### Terminal (#772)

- **No more stray characters:** opening a terminal again only draws its earlier output. CodeWalk used to answer the old questions in it once more, and the shell took the answers for typing.
- **The right cursor position:** programs that ask where the cursor is now get positions counted from 1, as they expect.
- The fix covers the terminal of every agent that offers one.

## v2.128.0 - 2026-12-30

> 📣 CodeWalk now updates itself on Windows: Install prepares the new version while you work, and Restart opens it. To get there, run the Windows install command once more; from this version on, updates are in the app.

### Updates on Windows (#770, ADR-094)

- **In the app:** the update card and notices work as on Linux. The download is checked against the release's checksums, and nothing changes until you restart.
- **The old version stays until the new one opens.** If the new one does not start, the previous version comes back and says so.
- **Another CodeWalk window open?** Restart asks you to close it, and closes nothing by itself.

### Windows Install Command

- Works when your user PATH has a single entry, which used to stop it halfway, after the old version was gone.
- No longer closes your terminal or a CodeWalk that is open, and keeps the previous version until the new one is in place.
- Checks the package before installing, and keeps variables such as `%USERPROFILE%` in your PATH. The uninstall command got the same care.

## v2.127.0 - 2026-12-30

> 📣 New to CodeWalk? An assistant now finds the agents on your computer, or on a server over SSH, and takes you to your first chat. It opens by itself only on a new installation, and a quick tour is there if you want it.

### Setup Assistant (#766, ADR-093)

- **Where are your agents?** On Linux and macOS, start with this computer or with another one. Phones, browsers and Windows start at how to connect: link, QR code or password, or SSH where it is available.
- **What was found:** each agent shows as ready, signed out, outdated or not installed, with one action for it. Looking saves nothing and starts no service; only Use does.
- **One SSH access for all:** type it once, confirm the server once, and CodeWalk looks for every agent it supports there.
- **Never in your way:** updating an app you already use does not open it. Skip it, close it, or open it again from Settings > Help. Advanced setup is on every step.

### Quick Tour

- Offered at the end of the assistant and in Settings > Help. It starts only when you ask, points at the main controls, and respects reduced motion.

### Fixes

- A server list that could only be read in part no longer looks like having no servers.
- The dictation release test waits for the first word on slow machines (#769).

## v2.126.0 - 2026-12-29

> 📣 Missing an agent? CodeWalk now shows the vendor's command and checks again when you are done. On Linux, it can also install OpenCode for you, after showing exactly what it will download and create.

### Setup Guidance for Missing Agents (#765)

- **Commands to copy:** when an agent is missing or outdated, the add screen, the saved server and the connection recovery show the vendor's command and a link to its official help. Claude Code and Antigravity also show how to sign in. CodeWalk never runs these commands.
- **Check again on this computer:** after installing an agent, look for it again without closing the form. It starts no service and saves nothing; Save still makes the connection check.
- **OpenCode 1:** the upgrade instructions stay available from the add form when an older OpenCode is found.

### Install OpenCode on Linux (#765, ADR-092)

- **Review first:** on a Linux desktop (x64 or arm64) without OpenCode, tap Install to see the computer, the version, the download address, its size and the program file. Nothing is written before you confirm.
- **Only that program:** CodeWalk downloads OpenCode's own published file, checks its size and SHA-256, tries the program in a temporary home and puts it in `~/.opencode/bin`. It replaces no file, runs no vendor script, edits no shell file and starts no service. If your terminal would not find the program, it shows the line to add.
- **When it steps aside:** an existing OpenCode, or data left by an earlier one, refuses the installation and changes nothing; the vendor's command stays there to copy. Canceling removes the download.
- **For now:** updates, other agents, macOS, Windows and SSH servers keep the manual commands. The arm64 program was tested by us; the x64 one was checked by digest and structure, and is tried on your computer before it is installed.

### Tests

- The keychain write test no longer fails by chance when a random name starts with 1 (#768).

## v2.125.0 - 2026-12-29

> 📣 Track prompt cache hit rates and per-provider quota rings right from the toolbar, with uncapped downgrade-safe pinning, anchored wide popovers, and locale-aware inline turn cache readouts.

### Prompt Cache Hit Ring & Turn Suffix (#762)

- **Toolbar cache ring (`CacheUsageButton`):** optional unpinned-by-default ring displaying the latest assistant step's prompt cache hit rate, independent of `supportsContext` (so harnesses without a context-window meter still show cache metrics when tokens are reported; cumulative OMP `meterObs.tokens` is never treated as the latest step).
- **Reusable `UsageRing` & cache breakdown rows:** migrated Context Usage and Cache rings onto one shared `UsageRing` with `65/35` cache-hit color thresholds. Cache popovers and sheets display primary and session cache rows outside the token-breakdown list.
- **Locale-aware inline turn cache suffix:** assistant turn stats lines now append the turn's cache read percentage when tok/s is shown, formatted per active locale with invariant fallback.
- **All 14 languages updated:** added 10 localized strings across all ARBs via `tool/l10n/cache_quota_rings_catalog.py`.

### Per-Provider Quota Rings (#764)

- **Quota rings in the toolbar (`ProviderQuotaRingButton`):** one optional unpinned-by-default ring per enabled percentage-capable quota provider, rendering a non-scaling brand logo inside the ring (ADR-068 preserved; no new `SimpleIcons`).
- **Tightest window & Gemini own-service filter:** `selectTightestQuotaWindow` keeps Gemini rings scoped to Gemini's own models (`ownService`). Past-reset windows stay marked stale with the last reported max; non-`ok` error states render a neutral nonnumeric ring with an error badge only.
- **Foreground-safe reset refresh & lifecycle resync:** `ProviderQuotaLeaseDriver` holds one lease per pinned provider (upgrading to `keepFresh` once enabled), coalesces simultaneous expired-reset refreshes bypassing the 60 s TTL while honoring `minRefreshGap` and `retryAfter`, acknowledges reset keys only when `source.read` dispatches, avoids background retry loops, never cancels another bound server's in-flight read, and resyncs via `WidgetsBindingObserver` on `AppLifecycleState.resumed`.
- **Throttled cold-start discovery:** opening the overflow menu triggers `ensureDetected` with a per-binding TTL cooldown recorded only when a real `source.detect()` call dispatches.

### Uncapped, Downgrade-Safe Toolbar Pins & Wide Popovers

- **Removed the 4-pin cap (`cw2.settings.appBarActionsV2`):** stores uncapped pins and order in one serialized record while maintaining downgrade-safe pure v1 mirrors (`appBarPins` capped at 4 frozen names, `appBarOrder`), pending markers, unknown-future-ID preservation, `3->4` / `4->4` headroom eviction masking, interrupted-unpin non-resurrection, and relative legacy order preservation.
- **Single-root overflow `MenuAnchor` & shell-owned budget:** wide windows open anchored Cache and Quota popovers from the overflow menu without nested `MenuAnchor` bugs, keeping pinned disabled quotas visible only to unpin. Fixed-control width subtraction runs inside `WorkspaceAppBarActions` alongside a shell-owned `widePinBudget`.

## v2.124.0 - 2026-12-29

> 📣 Oh My Pi (OMP) joins CodeWalk: browse saved sessions without claiming write leases, launch detached Linux or SSH RPC runs with strict approval guards, validate forms on-device, and catch unsupported attachments before sending.

### Oh My Pi (OMP) Harness (#761, ADR-091)

- **New `packages/harness_omp` adapter:** full support for Oh My Pi (`19.8.15+`) on Linux (**This computer**) and over SSH on Android and desktop (browsers cannot open SSH; macOS/Windows stay SSH-only until verified). Listing, projects and history scan saved JSONL session files directly without starting `omp` or taking its write lease.
- **Detached RPC runs & ownership checks:** sending launches a detached `omp --mode rpc-ui` process with a private `--config` approval overlay, confirms the session id and daemon lease before marking the run ready (`$rd/ready`), enforces a 50 s startup dead-man deadline, and keeps sessions read-only when another process holds the lease or `omp` moves the run to a sibling id.
- **Hardened approval & concurrency guards:** disabling **Allow all** tightens the live run's `approval.yml` atomically outside both the Dart queue and the FIFO writer lock (with single-flight tracking and 2 s retry on transient failures) and refuses sends into runs with prior `yolo` exposure. Enabling **Allow all** saves `yolo` for the next run and replaces an idle `always-ask` run only after a size-fenced, settled journal check — never relaxing an in-flight protected turn. A client's local policy always overrides the shared host preference synchronously at send, launch and retry time.
- **Outbox, Stop & selection fidelity:** command-id fate tracking settles refused and `abort_and_restore_queue`-returned prompts without ambiguous text matching (recovering up to 5 newest ended runs chronologically without inventing returned fates on hard exit). Urgent **Stop** bypasses the session queue targeting the captured run; queued replies recheck authorization, `runId` and request identity; `set_model`/`set_thinking_level` wait for correlated client-nonce replies; and chunked `rpc_chunk` model discovery and cursor checks verify chunk-0 headers with incremental byte-suffix polling and exact written byte tracking.
- **Shared host & SSH mechanics:** extracted detached-run shell/log mechanics into `packages/codewalk_ssh` and shared scripted-harness helpers into `lib/platform/sessions/host/` (`HostAttachmentRejector`, `HostPromptFate`). Quotas, rename and delete are omitted for OMP.

### On-Device Form Validation & Attachment Feedback

- **Form rules (`brokenFormRule` + bounded `isSafeFormPattern`):** `ask` form cards validate `required` (including whitespace-only), `minimum`, `maximum`, `minLength`, `maxLength`, `pattern` and `format` before submit. Patterns outside a strict bounded subset (nested/adjacent repetitions, lookarounds, backreferences, uninterpreted escapes, >4 variable quantifiers or >4 alternations) fall back safely to Dismiss-only.
- **Unsupported attachments:** PDFs and undecodable images are refused on-device before sending to OMP (avoiding silent `[image omitted: undecodable ...]` placeholders), with localized composer feedback across all 14 languages.

## v2.123.0 - 2026-12-29

> 📣 Run OpenCode, Codex and Claude Code directly on your Mac with no SSH setup: CodeWalk leaves the macOS App Sandbox with safe data migration and login-keychain secrets, plus unpublished v2.121.0 and v2.122.0 Linux local-harness and SSH pool updates.

### macOS: Unsandboxed App, Migration & Login Keychain (#249)

- **App Sandbox removed:** CodeWalk on macOS now runs outside the App Sandbox (distributed outside the Mac App Store), unblocking local CLI harnesses, Unix sockets and login-shell environments.
- **Safe, copy-only container migration:** on startup before any storage opens, CodeWalk validates existing sandboxed container preferences, copies missing support files (settings, drafts, saved copies, downloaded models) via staging, and publishes either by an atomic directory rename or under a persisted rollback journal (with backup bytes for merged `cw2_blobs/pins.json`). Caches are skipped, only error domain/code are logged, and the original container is never modified or deleted.
- **Failure recovery & retry:** if migration fails, a localized recovery screen holds the app (with nothing deleted) offering **Try again** or **Start without old data** (after confirmation, rolling back any partial merge). While waiting, missing Classic first-run defaults stay in memory across launches, explicit resets are recorded in `cw2.containerMigration.cleared`, and **Settings → Version and updates** lets you schedule a retry on the next start — merging validated profile catalog indexes (ID, label, URL, retired markers, `maxProfiles = 100`) and missing `cw2_blobs/pins.json` owners without overwriting newer entries or explicit resets. Unreadable `pins.json` fails closed so pinned attachments are never evicted.
- **Login keychain via `/usr/bin/security`:** server credentials, push registrations and voice keys are stored in the resolved login keychain through macOS's `security` tool on stdin (never argv), avoiding per-update keychain password prompts on ad hoc builds. Multi-part secrets journal both generations in `.pending`, block overwrite/removal while stale cleanup fails, and stop immediately on timeout. Any same-user program can read unlocked items until Developer ID signing; dictation and keyed Read aloud fail closed (`unavailable` / `failed`) when secret storage refuses reads.
- **Release validation:** the macOS release workflow now runs both `login_keychain_test.dart` (real keychain) and `xcodebuild` `RunnerTests` (`ContainerMigration`), and keeps the `macos-15` → `macos-26` runner fallback.

### This Computer on macOS & Linux (#763)

- **macOS joins Linux:** add OpenCode, Codex or Claude Code directly as **This computer** on macOS (Antigravity remains Linux-only because its scripts read `/proc`, and is blocked across probing, sessions, history, actions, live routing, quotas and management on macOS). Local OpenCode verifies `/bin/ps` under fixed `LC_ALL=C TZ=UTC` so login-shell and GUI environments always agree.
- **From unpublished v2.122.0 (Linux):** add OpenCode, Codex, Claude Code or Antigravity locally on Linux with zero SSH setup, persistent detached runs (`systemd-run --user --scope` / `setsid`), hardened loopback-only OpenCode access bypassing proxies, passive reads with guarded explicit start, downgrade-safe `cw2.localProfiles` catalog, and pairing-link switching fix. Windows support comes later.

### SSH Performance & Diagnostics (from unpublished v2.121.0)

- **Shared SSH connection pool (#760):** Codex, Claude Code and Antigravity reuse warm authenticated transports (3 min foreground, 20 s background cap) with per-harness channel isolation, single-flight reconnects, bounded overflow retries, 8 s pings, and credential-change revocation on complete reconciliation.
- **Default-off App Logs timings:** enabling **Settings → App Logs** captures content-free SSH, probe, switch, resume and UI-stall timings/counts (zero allocations when disabled, 64 KiB keep-newest export).

## v2.122.0 - 2026-12-28

> 📣 Run OpenCode, Codex, Claude Code and Antigravity directly on your Linux computer with no SSH setup, plus shared warm SSH connections and default-off App Logs timings (also delivering v2.121.0, which could not publish earlier).

### This Computer (Linux)

- **No SSH required on Linux:** add OpenCode, Codex, Claude Code or Antigravity as **This computer** directly from the Add Server screen. Installed harnesses are marked, each option states whether it stays on this computer or works from your phone too, and missing or outdated agents show the vendor's install or update command to copy.
- **Persistent detached runs:** agents run with your login-shell environment (plus your SSH agent) and leave the app's control group where systemd allows it, so conversations continue after you close CodeWalk. Claude Code and Antigravity share CodeWalk's SSH state root (note: `sshd`-only overrides such as `SetEnv XDG_STATE_HOME` can split discovery and locks), keep Allow all enabled with no extra warning, and omit local terminals for now (OpenCode and Codex keep theirs).
- **Hardened local OpenCode access:** CodeWalk reads OpenCode's official `service.json` registration, keeps its password in memory only, forces direct loopback-only connections bypassing HTTP proxies, checks the registered process before sending credentials, and verifies the process start token across socket dials. Background restore, history and reconnects never restart a stopped service; tapping the server (even when stopped and already selected) or running **Check connection** starts it and surfaces redacted startup errors.
- **Downgrade-safe storage & pairing fix:** local entries live in a separate `cw2.localProfiles` catalog so older builds still load remote servers cleanly, and cold or incoming pairing links now switch away from harnesses without pairing links to open the link form.
- **Scope note:** macOS support waits for sandbox removal (#249), and Windows support comes later.

### Release Reliability

- **macOS runner fallback (#249):** release builds now try `macos-15` first and fall back to `macos-26` only when the first attempt does not succeed (unless cancelled). Publication still requires verified artifacts for every platform.

### SSH Performance & Reliability (from unpublished v2.121.0)

- **Shared SSH connection pool (#760):** Codex, Claude Code and Antigravity share authenticated transports for identical confirmed credentials and host keys, keeping connections warm for 3 minutes in the foreground (capped at 20 seconds in the background) so switching sessions, projects or harnesses avoids repeated handshakes.
- **Safer lifecycle and concurrency:** each harness owns and closes only its own channels, concurrent reconnects coalesce into one dial, pre-command channel-open refusals retry once on an overflow transport (up to 3 transports), idle/wake checks use a bounded 8-second ping, deleted or edited credentials revoke old transports on complete profile reconciliation, and manual Add/Edit/Renew checks always dial fresh.

### Diagnostics (App Logs, from unpublished v2.121.0)

- **Default-off SSH and switch timings:** enabling **Settings → App Logs** records content-free timings and counts for SSH key parsing, TCP connect, handshake/auth, pool reuse/overflow, channel opens (including refusal stage), exec duration, drops, server probes, session/project switches, app resumes and foreground UI stalls — with zero allocations when disabled and keep-newest 64 KiB clipboard export.
- **Privacy unchanged:** no hosts, users, ports, commands, paths, credentials or conversation content are ever recorded; opaque per-run link numbers reset on clear or disable.

## v2.121.0 - 2026-12-28

> 📣 Codex, Claude Code and Antigravity now share a warm SSH connection pool with bounded wake verification and fresh credential checks, plus default-off App Logs timing for SSH phases, channel refusals, switches and UI stalls.

### SSH Performance & Reliability

- **Shared SSH connection pool:** Codex, Claude Code and Antigravity now share authenticated transports for identical confirmed credentials and host keys, keeping connections warm for 3 minutes in the foreground (capped at 20 seconds in the background) so switching sessions, projects or harnesses avoids repeated TCP and SSH handshakes.
- **Safer lifecycle and concurrency:** each harness owns and closes only its own channels, concurrent reconnects coalesce into one dial, pre-command channel-open refusals retry once on an overflow transport (up to 3 transports), idle/wake checks use a bounded 8-second ping, deleted or edited credentials revoke old transports on complete profile reconciliation, and manual Add/Edit/Renew checks always dial fresh.

### Diagnostics (App Logs)

- **Default-off SSH and switch timings:** enabling **Settings → App Logs** now records content-free timings and counts for SSH key parsing, TCP connect, handshake/auth, pool reuse/overflow, channel opens (including refusal stage), exec duration, drops, server probes, session/project switches, app resumes and foreground UI stalls — with zero allocations when disabled and keep-newest 64 KiB clipboard export.
- **Privacy unchanged:** no hosts, users, ports, commands, paths, credentials or conversation content are ever recorded; opaque per-run link numbers reset on clear or disable.

## v2.120.0 - 2026-12-28

> 📣 The top bar now pins the prompt behind what you are reading, Gemini codename chips are shorter, and Codex, Claude Code and Antigravity match OpenCode during brief reconnects.

### Conversation

- **Contextual pinned prompt:** while scrolling or reading older history, the pinned top bar now shows the user message that originated the text at the top of the screen (instead of always the newest message). It hides whenever that prompt is visible, and tapping it scrolls straight to that prompt without leaving an older history stretch.
- **Shorter Gemini model chips:** the composer chip now removes "Gemini " before Helium, Neon, Argon, Carbon, Hydrogen and Titanium (so "Gemini Helium" shows as "Helium", while versioned names keep their version like "4 Neon").
- **Smoother reconnects across harnesses:** Codex, Claude Code and Antigravity now match OpenCode by marking a session stale only after its first sync and omitting connection failures during transient reconnects, keeping the 7-second quiet window consistent across harnesses.

## v2.119.0 - 2026-12-28

> 📣 Conversation audio and read aloud now keep playing on Android with the screen off or while you use other apps, with full lock-screen and headset controls.

### Android background playback

- **Screen off and other apps:** audio clips and read aloud now run as a dedicated Android media-playback foreground service (in both the GitHub APK and the Google Play bundle), so playback continues when the screen turns off or you switch apps.
- **Lock-screen and headset controls:** play, pause, stop and audio focus stay synchronized between the card, the pinned bar and Android's media notification. A pause holds the service briefly (up to 10 minutes) so you can resume right away, then steps down cleanly.
- **Privacy and safety:** notifications continue to honor "Hide content", showing generic labels ("Audio" or "Read aloud") when enabled. Stopping, ending, losing audio focus permanently or dismissing the session releases the service and wake lock immediately.

## v2.118.0 - 2026-12-28

> 📣 Control the audio and video of a conversation from your lock screen, headset and media keys, and answer your agent with new 3D reply buttons.

### Conversation

- **System media controls:** the audio or video that plays shows in Android's notification and lock screen, Windows' media overlay, macOS' Now Playing, Linux desktops (audio) and the browser (video), with its name, play, pause, stop and position. Headset buttons and media keys work too.
- **Private by choice:** the name follows the "Hide content" setting of notifications: when it is on, only "Audio" or "Video" shows.
- **Android in the background:** the system may stop audio once CodeWalk is out of sight. On Android 17 it pauses, and you can go on when you return.
- **3D reply buttons:** the answers an agent offers now look like real buttons, with an edge they sink into when you press.
- **Reply buttons without hidden characters:** agents now write them as code in square brackets, such as ``[`Yes, publish it`]``, which more harnesses keep intact. The old hidden mark no longer works: accept the invite to update your agent's rules, or ask for it in Settings.

## v2.117.0 - 2026-12-28

> 📣 Audio and video keep playing on a slim bar at the top while you scroll, and OpenCode's system messages now say what happened in a few words.

### Conversation

- **What plays stays in reach:** when the card of a playing audio or video leaves the screen, one line at the top shows its name, play or pause, and close. Tap the name to go back to the card. A playing video no longer stops when you scroll away.
- **Clearer system notes:** on OpenCode, changed instructions, a restart, finished background scripts and jobs, and automations show as one short line instead of the text written for the model. Tap the line to read all of it.

## v2.116.0 - 2026-12-28

> 📣 Read code and text blocks in full screen, see website favicons beside external links in native apps, and find the active model check right after its name.

### Conversation

- **Full screen for code and text blocks:** a new button, left of Copy and Wrap lines, opens the block over the whole app. Scroll both ways, select, copy, and wrap or unwrap the lines just for that view. Close it with the button, Esc or back.
- **Website favicons beside links:** public `http`/`https` links show their site icon after a short wait so streaming stays quiet. Turn it off anytime in **Display** with **Link favicons** (not shown on Web, where Google sends no CORS header, and never fetched in formatted project files).

### Models

- **Active model check beside its name:** in the model picker, the checkmark now sits right after the model name so variant menus, details, and favorites stay aligned across every row.

## v2.115.0 - 2026-12-28

> 📣 Links with a title now open your project's files, right inside CodeWalk.

### Conversation

- **Titled links to files work:** tapping `[title](docs/file.md)` in a message or in a plan opens the file in the project's files, as the plain path already did. A line in the link, such as `src/app.ts:42`, opens at that spot.

## v2.114.0 - 2026-12-27

> 📣 Codex and Antigravity now start with everything allowed, like Claude Code: your agent no longer stops to ask.

### Agents

- **Codex and Antigravity run without asking:** Allow all is on by default and is now one switch. The agent itself stops asking, so work goes on with the app closed. In Codex this also turns its sandbox off, in every app that uses that conversation. Your existing conversations change with the next message you send from CodeWalk.
- **Prefer to be asked?** Turn off Allow all in the conversation's model and permissions menu. A conversation you had set to Ask stays that way.
- **Ask and Plan are stricter:** with either one, a message only leaves when CodeWalk knows the agent isn't running with full access; otherwise it stays as a draft. In Plan, CodeWalk no longer approves requests by itself in Codex and Antigravity.

## v2.113.0 - 2026-12-27

> 📣 DeepSeek models show OFF-PEAK or PEAK 2x again, whichever provider you choose.

### Models

- Look for the DeepSeek hours in the message composer and model picker, including on free DeepSeek models. Your provider sets the actual price. You can hide the indicator in Display settings.

### Agent rules

- The invitation to teach your agent about CodeWalk is shorter and still names the model it will use.

## v2.112.0 - 2026-12-27

> 📣 CodeWalk can now teach your agent how to make the most of it, in one tap.

### Agents

- **Teach your agent about CodeWalk:** once you are connected and have used a conversation, a card offers to add CodeWalk's rules to your agent's global instructions, so it knows about diagrams, file links and reply buttons. Tap Install and it runs in a separate conversation, on a light model named on the card. Your agent reports the result; CodeWalk can't read the file itself.
- **When the rules change:** a new version of CodeWalk offers to update them, once or always. You can turn automatic updates off in Settings > About.
- **In your language:** the card and the request follow the app's language.

## v2.111.0 - 2026-12-27

> 📣 On Linux, closing CodeWalk no longer crashes, and the last words you typed are kept.

### Desktop

- **Closing on Linux:** closing the window while something is moving on screen no longer crashes the app.
- **Drafts:** what you typed just before closing the window, or quitting with Ctrl+Q, is saved and comes back when you reopen. Text you cleared stays cleared.

## v2.110.0 - 2026-12-27

> 📣 On the Web, attaching a large file now uses far less memory.

### Web

- **Large attachments:** files over 1 MB are prepared in small pieces instead of being loaded whole, so attaching a big file is less likely to crash a phone or tablet browser. Sending still loads the file whole.
- **No duplicate copies:** the same file is kept only once in the browser's storage.
- **After updating:** reload CodeWalk tabs that were already open, or they may not open attachments added by the new version.

## v2.109.0 - 2026-12-27

> 📣 Paste files, screenshots and copied images straight into the message box, with the keyboard or from the menu.

### Attachments

- **Paste:** copy a file, take a screenshot or copy an image, then paste it into the message box. It attaches like a file picked with **+**, with the same limits, and nothing is sent until you press Send.
- **Text stays text:** when what you copied has real text, such as spreadsheet cells, the text is pasted as before.
- **Clear refusals:** copied folders are refused with a message, and so is a second picture pasted while the first is still being prepared.
- **On the Web:** the menu's Paste can attach a copied picture, where the browser allows it. To paste a copied file, use the keyboard shortcut.
- **On Android:** paste a copied picture from the menu. Stickers and GIFs inserted directly by the keyboard are not supported yet.

## v2.108.0 - 2026-12-27

> 📣 Projects now show their own picture in the Recent list and in the tabs, even when a color is set for them in OpenCode.

### Projects

- **Project pictures:** a color chosen for a project in OpenCode no longer hides its picture. Projects without a picture keep the folder icon or their name, as before.

## v2.107.0 - 2026-12-27

> 📣 Drag files and images from other apps straight into the message box, on desktop, on the Web, and on Android tablets, DeX and phones.

### Attachments

- **Drag and drop:** drag files over the window and the message box shows "Drop files here". They attach like the ones you pick with **+**, with the same limits, and nothing is sent until you press Send.
- **Good files are kept:** when one file cannot be attached, the others still go in, and a message says why. Folders are refused.
- **Pictures from the browser:** an image dragged from a web page attaches when the browser hands over the picture itself. A dragged web address is never downloaded.

### Fixes

- **Large attachments:** adding several big files at once, with more than 256 MB in total, could lose the first one. This also happened with **+**.
- **Saved drafts:** attachments already saved in a draft are no longer lost when you add a file while the draft is still loading.

## v2.106.0 - 2026-12-26

> 📣 CodeWalk now has a Google Play edition in the making. The app you install from GitHub keeps updating itself as before.

### Android

- **Google Play edition:** each stable release now also builds a separate package for Google Play, without the in-app updater, because Google Play updates its apps itself. It is not in the store yet.
- **The GitHub app does not change:** it still finds, downloads and installs its own updates.
- **Newer phones:** the on-device dictation library is now ready for Android devices that use 16 KB memory pages.

## v2.105.0 - 2026-12-26

> 📣 Videos now play inside the conversation, from your project or from the web.

### Conversations

- **Video player:** when your agent links a video on its own line, CodeWalk shows a player for it, with full screen. It also plays the videos your agent generates and the ones you open in Files.
- **Nothing downloads until you press Play**, up to 100 MB, and large videos ask first on mobile data. MP4, M4V, MOV and WebM work (no WebM on macOS).
- **On Linux**, Play video opens your device's player.
- **Tell your agent:** the instructions for agents now cover video. Update yours in Settings > About > Teach your agent about CodeWalk.

## v2.104.0 - 2026-12-26

> 📣 SVG drawings in a conversation can now use dashed lines.

### Conversations

- **Dashed lines:** an SVG drawing with `stroke-dasharray` is now drawn, dashes included. Before, the whole drawing showed as code. Extreme values become a solid line.
- **Safer drawings:** a small SVG that multiplies itself into millions of shapes now shows as code instead of freezing the app. Project icons have the same protection.

## v2.103.0 - 2026-12-26

> 📣 With Codex and Claude Code, you can send right away when you come back to a conversation.

### Conversations

- **Codex and Claude Code:** Send is no longer refused for a moment when you return to a conversation.
- **Codex:** Redo is no longer shown, since Codex can't undo and redo a turn from CodeWalk.

## v2.102.0 - 2026-12-26

> 📣 Audio links in a conversation are now players: tap Play and listen without leaving the chat.

### Conversations

- **Audio player:** when your agent links an audio file on its own line, from your project or from the web, CodeWalk shows a player for it. A link inside a sentence opens the player when you tap it.
- **Nothing downloads until you press Play**, up to 20 MB. MP3, M4A, WAV, OGG, Opus, FLAC and AAC work. In the browser version, links stay links.
- **Tell your agent:** the instructions for agents now cover audio. Update yours in Settings > About > Teach your agent about CodeWalk.

## v2.101.0 - 2026-12-26

> 📣 Read aloud with NVIDIA: pick the model and the voice, and see why when something fails.

### Voice

- **Models and voices:** in Settings > Read aloud, NVIDIA now lists its hosted models, Magpie and Chatterbox, and the voices of each. The documented voices show even when NVIDIA does not send its list.
- **Clear reasons:** when NVIDIA refuses, CodeWalk says whether it is the key, your account's access, a limit or the connection. NVIDIA no longer marks these voices as free, so some accounts may not have them.

## v2.100.0 - 2026-12-26

> 📣 CodeWalk has a new look: a renewed Classic theme, six more palettes, and themes inspired by Claude and Codex.

### Appearance

- **Renewed Classic:** cleaner backgrounds, a stronger blue, and green for what went well.
- **New palettes:** Jade, Ocean, Coral, Amber, Aurora and Graphite, plus Claude and Codex, inspired by the colors of those apps. Choose one in Settings > Appearance > Brand color, with the CodeWalk Classic theme selected.
- **Your theme stays:** if you use another theme or your wallpaper's colors, nothing changes. If you picked one of the old brand colors, you get the closest new palette. New installs now start on the renewed Classic.

## v2.99.0 - 2026-12-26

> 📣 New fonts for conversations: Roboto Flex for text and Monaspace Neon for code.

### Appearance

- **New fonts:** conversations now use Roboto Flex, which adjusts its shapes to the text size, and Monaspace Neon with Nerd Font icons for code. They look the same on every device and work offline.
- **Your choice:** Settings > Appearance > Fonts has separate options for text and code. Pick "System font" to go back to how it was.

## v2.98.0 - 2026-12-25

> 📣 Claude Code: know when a conversation you left needs you or has finished.

### Claude Code

- **Conversations that are not open:** the list now shows which ones need you and which ones are really working, and CodeWalk notifies you when one asks for something, finishes, or fails. It works for the conversations CodeWalk runs, while the app is open. The notice can take from 10 seconds to a minute.

## v2.97.0 - 2026-12-25

> 📣 Claude Code: undo now takes the message out of the conversation too, and Redo brings it back.

### Claude Code

- **Undo the conversation, not only the files:** undoing a message restores the files and also takes the message and its answer out of what Claude remembers. The text returns to the field, and Redo brings the conversation back until you send the next message. Restored files stay restored.
- **Stopped before an answer:** stopping a message Claude had not answered yet takes it out of the conversation, as on OpenCode. The first message of a conversation stays.

## v2.96.0 - 2026-12-25

> 📣 Claude Code: see a project's MCP servers and turn them on or off from the app.

### Claude Code

- **MCP servers:** the project's menu now has "MCP servers" on Claude Code too, with each server's state and error. Turn one off or on, or try again one that failed. Claude Code keeps the choice for the project. Signing in to a server is still done in Claude Code itself.

## v2.95.0 - 2026-12-25

> 📣 Claude Code: tap a command running in the background to see what it prints.

### Claude Code

- **Background command output:** in the activity list, tap a command the agent left running to read its output, refresh it, or stop it. The window stays readable after the command ends.

## v2.94.0 - 2026-12-25

> 📣 Claude Code: ask quick side questions with /btw, answered apart from the conversation, even while the agent works.

### Claude Code

- **Side questions:** type `/btw` and your question. A copy of the conversation answers once, with everything it knows, and neither the question nor the answer enters the history. It works while the agent is busy, and it cannot touch your files.

## v2.93.0 - 2026-12-25

> 📣 Claude Code: your plan's usage meters now move as the agent works, and a turn stopped by a limit tells when it renews.

### Claude Code

- **Live usage:** once the meters are open, the five hours and the week follow your conversations as they work, without waiting for the next read.
- **Stopped by a limit:** the turn now shows "Usage limit reached" with the time it renews, when Claude Code tells it.

## v2.92.0 - 2026-12-25

> 📣 Claude Code: ultracode is now one of the effort levels, and changing the effort takes effect right away.

### Claude Code

- **Ultracode:** pick it like any other effort level, on the models that support it.
- **Effort changes at once:** a new effort level is used from then on, even while the agent is working. If your Claude Code does not confirm the change, it applies the next time the agent starts, as before.

## v2.91.0 - 2026-12-25

> 📣 Claude Code: allow a command for good, switch to Accept edits right from a request, and find approved plans in the conversation.

### Claude Code

- **More answers to a request:** when Claude Code suggests it, the card also offers to always allow that kind of command, with the exact rule shown, or to allow it and switch to Accept edits.
- **Approve a plan your way:** approve it as before, or approve it and go on in Accept edits or Auto.
- **Plans stay in the conversation:** an answered plan leaves a line saying whether it was approved or sent back, with your note. Tap it to read the whole plan.

## v2.90.0 - 2026-12-25

> 📣 Links to conversations in a worktree always open in the right project, and a first message is never marked as doubtful by mistake.

### Worktrees

- **Links to a worktree:** opening a conversation in a worktree CodeWalk did not know yet now opens the project it belongs to, also on a server you never used here or right after switching servers.
- **First message in a new worktree:** if Android closes the app while the worktree is being made, the draft comes back as it was, ready to send.
- **Projects still loading:** a project read while the server was starting is checked again, so its worktrees show up.

## v2.89.0 - 2026-12-25

> 📣 Files Claude Code creates in your project get your server's normal permissions, so web servers and teammates can read them.

### Claude Code

- **File permissions:** files and folders created by the agent were readable only by you. They now follow your own umask, as when you run Claude Code yourself. CodeWalk's own files on the server stay private. This applies to conversations started or resumed from now on.

## v2.88.0 - 2026-12-25

> 📣 Answer the forms MCP servers open in Claude Code; before, they left the conversation waiting for ever.

### Conversation

- **Forms from MCP servers in Claude Code:** they show as a card to fill in, with the server's name. A request CodeWalk cannot show is refused at once, so the conversation goes on.
- **Pages to visit in OpenCode forms:** Submit now tells OpenCode that you visited the page, so the form is accepted. The address shows before you open it.

## v2.87.0 - 2026-12-25

> 📣 See what an update brings and install it right from its notice, already downloaded when you are on Wi-Fi.

### Updates

- **Two buttons in the notice:** What's new shows the notes of every version since yours, and Install updates at once, without going to Settings. The notice stays until you answer it.
- **Ready to install on Android:** with automatic checks on, a new version is downloaded and verified in the background on Wi-Fi without a data limit, so Install only has to install it.

## v2.86.0 - 2026-12-25

> 📣 Your last message stays in sight at the top of the conversation while you read a long answer.

### Conversation

- **Last message at the top:** when the last message you sent is off the screen, it shows on one line at the top. Tap it to go back to it.

## v2.85.1 - 2026-12-25

> 📣 Small fixes for adding servers over SSH and for the model shown in new Claude Code conversations.

### Fixes

- **Add server:** when the saved server you picked is changed or removed while the form is open, the form follows it and clears the old error.
- **Claude Code, new conversation:** a slow server no longer holds the draft while its default model is read, and Auto is offered again when the server's settings name a model by its full name.
- **Claude Code, saved choices:** a model or effort you dropped no longer comes back after a restart, and a model picked on another device is noticed also while the conversation is still loading.
- **OpenCode:** a draft no longer shows the default agent's model after you switch to another agent.

## v2.85.0 - 2026-12-25

> 📣 You can now open the conversation of a Claude Code sub-agent and follow what it does.

### Claude Code

- **Sub-agents:** tap a sub-agent in the activity list, or its call in the conversation, to read its whole conversation, including those started by other sub-agents. It is read only and updates while the sub-agent works.
- **Background commands** now show under Shells in the activity list, and workflows have their own icon. Before, both looked like sub-agents.

## v2.84.0 - 2026-12-25

> 📣 With Allow all on, Claude Code no longer asks for permission, even with the app closed.

### Claude Code

- **Allow all** now runs Claude Code without its permission checks, like `--dangerously-skip-permissions`. It works with the app closed and for sub-agents too. Allow all is on by default, so this also applies to conversations where you never changed it.
- **To be asked again,** turn Allow all off: the run goes back to the mode you chose at once if the conversation is open, or else when you open it or send there. Plan mode still only plans, and questions and plan approvals still wait for you.
- **On a server used as root,** or where your organization forbids it, Claude Code refuses this and CodeWalk answers the requests while the conversation is open, as before.

## v2.83.0 - 2026-12-25

> 📣 Permission requests from Claude Code sub-agents can now be answered in the conversation.

### Claude Code

- **Sub-agents that ask for permission** show the request in the conversation, marked as a sub-agent's, and you allow or reject it there. With **Allow all** on, it is answered for you while the conversation is open. Before, they stayed waiting with no way to answer.

## v2.82.0 - 2026-12-25

> 📣 Claude Code conversations remember the model and effort you chose after the app restarts.

### Claude Code

- **Model and effort:** closing and reopening the app keeps the model, effort and agent you chose in each conversation, and the next message uses them. Choices are kept per device, and give way to a model chosen elsewhere since.
- **Model names:** a model is shown by its name, such as Sonnet, instead of its full id.

## v2.81.0 - 2026-12-25

> 📣 Claude Code conversations keep their title as you send more messages.

### Claude Code

- **Titles:** a conversation without a name of its own is titled by its first message, and no longer changes to the last one you sent. A name given by you or by Claude Code still comes first.

## v2.80.0 - 2026-12-25

> 📣 Removing a server now also erases the sign-ins of the addresses it had before.

### Servers

- **Removing a server** on Android and desktop also erases the password or key saved for each address it had before an edit. Addresses left before this version are not known to the app, so their sign-ins stay in the system's secure storage.

## v2.79.0 - 2026-12-25

> 📣 Add another agent on the same machine without typing its SSH access again.

### Servers

- **Add server over SSH:** choose a server you already saved for another agent, and CodeWalk uses its address, user and password or key. The password and key are never shown.

## v2.78.0 - 2026-12-25

> 📣 A new Claude Code conversation now says which model it will use.

### Claude Code

- **New conversation:** the model button shows the model Claude Code will start with, such as Opus 5.5, instead of only "Default". It follows the choice you saved with `/model` and your project's settings. Pick another one there, as before.

## v2.77.0 - 2026-12-25

> 📣 Messages sent with files show only your words again on Claude Code and Antigravity.

### Conversations

- **Attached files:** the message no longer repeats `[Attached file: …]` lines after your text. The files stay above it, also after the conversation is opened again, and a copy, a forward or a session title no longer carries those lines.

## v2.76.0 - 2026-12-25

> 📣 OpenRouter joins the voice services, with free models for dictation and reading aloud.

### Voice

- **Read aloud with OpenRouter:** save your key and pick a model; the free ones come first. The page shows a voice, a speed or a voice style only when the model takes it.
- **Voice style:** describe the voice you want, or pick one of twenty suggestions, such as "Warm energetic male".
- **Dictate with OpenRouter:** the same list, with a free transcription model already chosen.
- Free models have daily limits, and some only work after you allow free providers in your OpenRouter privacy settings.

## v2.75.0 - 2026-12-25

> 📣 Google Gemini can now read messages aloud and write what you dictate.

### Voice

- **Dictate with Gemini:** in Settings > Voice input, choose Google Gemini and save your key. Pick another of its models if you like.
- **Read aloud with Gemini:** the same in Settings > Read aloud, with 30 voices.
- On Gemini's free plan, Google may use what you send to improve its products, and people may read it.

## v2.74.0 - 2026-12-25

> 📣 NVIDIA voices and speech models now need only your key.

### Voice

- **Read aloud with NVIDIA NIM:** save your NVIDIA key and pick a voice. The server address is already filled in, and you can still use your own server. If you had saved a key with the address empty, save it once more.
- **Dictation with NVIDIA:** choose among the models NVIDIA hosts, in Settings > Voice input. Before, only one was available.

## v2.73.0 - 2026-12-25

> 📣 Teach the microphone a word once: the dictionary can now sync between your devices.

### Voice

- **Sync with my devices**, in Settings > Voice input > Dictionary: turn it on, copy the key, and choose **Use another key** on your other device. Words you add, change, or remove on one reach the other.
- It is off until you turn it on. The words are kept at kv.helio.me, a public service: anyone who has your key can read and change them. The key is random unless you type your own.
- **Delete online copy** removes them from the service. The words stay on your device.

## v2.72.0 - 2026-12-25

> 📣 One tap writes the request that teaches your agent how CodeWalk shows its replies.

### Settings

- **Teach your agent about CodeWalk**, in Settings > About: CodeWalk writes a request in a new conversation, for you to read and send. Your agent then adds the rules to its own instructions file: diagrams, file links, reply buttons, and more. You can also copy the request.
- **Easy to update:** send the request again later. Your agent replaces only the CodeWalk block and leaves the rest of the file alone. If you pasted the older block by hand, it is replaced too.
- The rules now live in [their own file](https://github.com/verseles/codewalk/blob/main/docs/agent-instructions.md), out of the README.

## v2.71.0 - 2026-12-25

> 📣 Car mode and Voice mode now have their own place in Settings.

### Settings

- **Car mode** (**Voice mode** on a computer) opens straight from the main Settings list. Before, you had to look for it inside Behavior.

## v2.70.0 - 2026-12-25

> 📣 Your phone can now hear from OpenCode while CodeWalk is closed.

### Notifications with the app closed (experimental, Android)

- Turn it on in **Settings > Experimental**. It needs an OpenCode server on 2.4.5 or later and a UnifiedPush app of your choice, such as ntfy.
- Approvals, questions, failures and finished turns arrive **encrypted for your phone**: the app in between cannot read them.
- A notification leaves by itself once you answered or saw it on another device.
- Each server shows where it stands, with the time of its last message.
- Your sounds, muted conversations and **Hide content** apply as before.
- It is off by default, and messages may be late.

## v2.69.0 - 2026-12-25

> 📣 Answer your agent straight from the notification on Android.

### Notifications

- **Refuse** a request without opening the app, even with the phone locked.
- **Allow once** appears only when the notification shows the whole request, and asks you to unlock first.
- **Simple questions** can be answered right there, by typing or picking an option.
- CodeWalk reads the request again before sending anything. If it changed or was already answered, nothing is sent and it tells you.

## v2.68.0 - 2026-12-25

> 📣 Give a conversation its own Git worktree, so its changes stay apart from your folder.

### Conversations

- **New worktree** (OpenCode): in a new chat, turn it on and pick the branch to start from. CodeWalk creates the worktree when you send the first message, so nothing is made if you change your mind.
- **All in one project:** worktree conversations are listed inside their project, marked with the worktree's name, along with those started in other OpenCode apps.
- **Safe to interrupt:** if the connection drops while a worktree is being made, CodeWalk looks for it on the server instead of making a second one.
- **Worktrees** in the project's menu lists them and removes the ones you no longer need. It asks first, and asks again before discarding uncommitted changes. The conversations stay in the project.

## v2.67.0 - 2026-12-25

> 📣 Move a conversation to another folder, even when its old one is gone.

### Conversations

- **Move to…** (OpenCode): open the menu of a conversation, choose a folder, and keep going there. Its pin, tab, draft, and attachments go along; your files stay where they are.
- **A way out of a missing folder:** when a conversation's folder no longer exists, the notice now offers to move it. The text you were writing is kept.
- CodeWalk moves a conversation only while nothing is running or waiting in it, tells you why when it can't, and says it moved only after the server shows the new folder.

## v2.66.0 - 2026-12-25

> 📣 Jump to any message you sent, however old, and keep reading from there.

### My messages

- **Find what you asked:** open the menu of a conversation and choose **My messages** to see everything you sent, with a filter.
- **Go straight to it:** tap a message to open the conversation at that point. Keep reading up or down, or return to the newest message with one tap.
- On OpenCode this works for the whole conversation. With Codex, Claude Code and Antigravity, it lists the messages already loaded.

## v2.65.0 - 2026-12-24

> 📣 Compare models before you pick one, and see what the cache saves and what your sub-agents spend.

### Models

- **Model details:** tap the info button beside a model to see its context and output limits, what files it accepts and whether it can use tools. Works with OpenCode, and with Codex for accepted files.

### Usage

- **Input from cache:** the usage details show how much of the last request came from the cache.
- **Sub-agents:** on OpenCode, see what all the sub-agents of a conversation spent, apart from its own cost.
- Claude Code and Antigravity now show the tokens of the last turn, and Codex those of the last request.

## v2.64.0 - 2026-12-24

> 📣 See the images and videos your agent makes, and what each script did, right in the conversation.

### Images and videos

- **Screenshots and other images a tool returns** now show as thumbnails. Tap one to see it full screen, save it or share it.
- **Generated images and videos** get a card with Save, Share and Open. Videos play in your device's own player.
- A generated file outside your project loads only when you tap it.
- Tool images work with OpenCode, Codex and Claude Code. Generated images work with OpenCode and Codex, and generated videos with OpenCode.

### Scripts

- **See what a script called:** the row shows how many tools it used and their names, and the details list each call with its arguments, failed ones first.
- **A failed script now says so.** It used to look finished.

## v2.63.0 - 2026-12-24

> 📣 Manage your OpenCode server from the app: scheduled automations, MCP servers and the approvals you saved.

Open the menu of any project in the list to find the three. They work with OpenCode servers.

### Automations

- **See what runs by itself:** every automation of the server, with its schedule, its next run and how the last one went.
- **Pause, resume, run now or delete** one, and open the conversation it writes to. Run now needs OpenCode 2.4.5 or later.

### MCP servers

- **See the state** of each MCP server of the project, and why one failed.
- **Connect or disconnect** one until the server restarts.
- **Sign in and out:** the sign-in opens in your browser. When it ends on a page that does not load, copy that page's address and paste it in the app.

### Always allowed

- **See every approval saved for a project and stop any of them.** The server then follows its own rules again.

## v2.62.0 - 2026-12-23

> 📣 See which project needs you, and answer a sub-agent however deep it is, from the main conversation.

### Projects

- **Who needs you, in any project:** the project list marks every open project with a conversation that waits for your approval or an answer, and the conversation itself, without opening the project.

### Sub-agents

- **Nothing gets stuck out of sight:** when a sub-agent starts another one and it asks for something, the request now shows in the main conversation too, and you answer it there. On OpenCode.
- **Auto-approve looks at the whole chain:** an "Ask" set on any conversation above a sub-agent is respected, also when you open the sub-agent by itself.

## v2.61.0 - 2026-12-23

> 📣 See what changed in your project: every changed file and its diff, without leaving the conversation.

### Changes

- **What is not committed yet:** open the conversation's menu and pick **Changes** to list the new, changed and deleted files, with the lines each one gained and lost.
- **The whole branch:** switch to **Branch** to see everything since it left its base.
- **Readable diffs:** tap a file to see its changed sections. Long ones start folded, lines wrap on a phone, and on a wide window the list stays beside the diff.
- **Open in Files** takes you to the first changed line.

It works with OpenCode servers. You can pin **Changes** to the toolbar, like the other menu items.

## v2.60.0 - 2026-12-23

> 📣 Car mode: talk to your agent and hear its answers while you drive, with one large button.

### Car mode

- **Hands on the wheel:** turn on car mode and, with Read aloud on, new answers are spoken, with one large button to talk, cancel or send. What you dictate is sent 3 seconds after you stop, with Cancel in the same place. On a computer it is called voice mode.
- **Approvals stay yours:** a request is announced by voice, and only your tap answers it.
- **Offered when you need it:** on Android, CodeWalk can notice a trip from your car's Bluetooth, Android Auto or your movement, and shows the button then. Movement needs a permission that you can refuse, and nothing about your trips is stored or sent. You can also keep the button always visible in Settings.
- **Reading aloud:** pausing before the audio starts now works, and other apps' sound returns while a reading is paused.

## v2.59.0 - 2026-12-23

> 📣 CodeWalk now tells you when a conversation needs you. And a message you stopped too early comes back to the field.

### Notifications

- **Know when to come back:** your device notifies when an agent needs your approval, has a question, finishes or stops with an error. A tap opens the conversation. It works on Android, Linux, macOS, Windows and desktop browsers, while CodeWalk is open.
- **Only when it matters:** nothing shows for the conversation in front of you, and a notification leaves by itself once you answer. In **Settings > Notifications** each kind can have sound, be silent or be off.
- **Private screens:** hide what is asked, so the notification only says that a conversation needs you.
- **Mute one conversation** from its menu, on this device.

On Android, the system may pause CodeWalk soon after you leave it, and notifications stop until you return. Claude Code and Antigravity conversations notify while they are open in CodeWalk.

### Your messages

- **A stopped message comes back:** stop before the agent answers anything and your text, attachments and mentions return to the field. On OpenCode and Codex the message also leaves the conversation, without touching your files; on Claude Code and Antigravity it stays and you get a copy. Nothing is ever sent by itself.
- **Earlier prompts:** open **+** and pick **Earlier prompts** to search what you already sent in the conversation and use it again. It asks before it replaces a draft, and Undo brings the draft back.
- **Long messages fold:** a message of yours longer than 12 lines shows its first 8, with **Show more**. The place where you are reading does not move.

## v2.58.0 - 2026-12-23

> 📣 Before you approve, you now see the whole command and every argument, not only the tool's name.

### Approvals

- **See what will run:** a request shows the whole command, all its arguments and every file, address or access it touches. A very long one shows its beginning and its end, with "Show more" for the rest, so nothing important hides at the end.
- **Nothing hidden in silence:** when the agent's server tells only part of a request, or a part had to be cut, the card says that it may not be the whole request. Invisible characters are written out, and what looks like a key or a strong password shows as `[redacted]`, with a note that it still runs. When in doubt, the card shows the text.
- **On every agent:** OpenCode, Codex, Claude Code and Antigravity, as far as each one tells what it is about to run.

## v2.57.0 - 2026-12-23

### Sessions

- **Archived sessions stay out of the way:** a session you archived in another OpenCode app no longer shows in the lists, the search or Recent, and its tab closes. The one you are reading stays open, and its pins and drafts are kept for when you bring it back.
- **See where you left a draft:** a small pencil marks every session with text you typed and did not send, in the lists and on the tabs.
- **Sub-agents count too:** when a sub-agent works or needs your approval, its main session shows it, even with the sub-agent's own session closed. On OpenCode and Codex.

## v2.56.0 - 2026-12-23

### Conversations

- **Long conversations stay light:** in a conversation that has been going for a long time, the app keeps only the newest messages ready and puts the older ones away. Scroll up, search or go to the first message and they come back at once, without asking the server and without moving what you are reading.
- **Faster return to a long conversation:** going back to a tab with hundreds of steps takes about a tenth of the time it took before, and conversations with many commands keep up better while the agent writes.

## v2.55.0 - 2026-12-23

> 📣 Open, save and share the files your agent makes: pictures, audio, PDFs, spreadsheets, APKs and any other file of the project.

### Files

- **Markdown shown formatted:** `.md` files open ready to read, with headings, tables, code and links between documents. A button switches to the source, where you edit as before.
- **Pictures and audio:** open an image with zoom, or play an audio file, right in the Files viewer.
- **Save, share and open any file:** from the file's menu, or from a file link in an answer, save it to your device, share it with another app or open it in the app you use for it. It works for PDFs, archives, videos and APKs too. On mobile data, the app asks before a large download. On Linux there is no Share, and in the browser you can only save.
- **Tell your agent:** ask it for the path of what it makes, such as `out/report.pdf`, and tap it in the answer.

### Sessions

- **Suggest new title:** next to Rename, in the session menus. The agent reads the session and writes a title that fits what it became. On OpenCode and Codex.
- **Titles that keep up:** a new OpenCode session gets its first title as before, and the app asks for a fresh one after the first, third and eighth answers, when the subject is clearer. If you rename the session, here or in another app, your name stays. The one exception: a name typed in another app at the very moment a new title is being written can be replaced.
- **Undo:** Rename offers the previous title back.

### Fixes

- **Claude Code on recent Ubuntu servers (25.10 or later):** two devices that acted at the same moment could start the same session twice or send an answer twice. Now only one goes ahead.
- **Compact in Claude Code:** the button no longer stays blocked when there was nothing to compact.

## v2.54.0 - 2026-12-23

> 📣 On the first start after this update, most of your saved tabs close. No session is lost: each one is still in its project's list.

### Sessions

- **Few tabs at start:** for each server, the app opens with your last tab, one more if you opened it within the last hour, and the pinned ones. While the app is open, a tab you leave idle for 24 hours closes by itself.
- **Only what you open becomes a tab:** sessions that start on their own or on another device no longer add tabs. You find them in Recent.
- **Who waits for you comes first:** a session that needs your approval or an answer goes to the top of Recent with its own icon, from any open project, and stays there until you answer. The menu button shows a mark too. On Claude Code and Antigravity, only the session you have open can show this for now.

## v2.53.0 - 2026-12-23

### Limits and quotas

- **When you can use it again:** when a usage limit stops the agent, the card now says the day and time it is released, in your time zone, as soon as OpenCode tells it.
- **OpenCode Go in the quota panel:** if you connected with your OpenCode account, without pasting a key, the panel shows your Go plan too: the 5-hour, weekly and monthly use. It needs a recent OpenCode server, and it is a route OpenCode still calls experimental: if it changes, the panel says that it could not read it.

## v2.52.0 - 2026-12-23

> 📣 Send a dictated message without touching the screen: finish with a word you chose, such as "over" or "pode enviar", and it goes after a 3-second countdown you can cancel.

### Voice

- **Send words:** in Settings > Voice input > Send words, pick suggested words or add your own, with at least four letters. When you finish a dictation with one of them, the message is sent by itself after a short countdown. Tap Cancel, press Escape, write something or leave the app to keep it in the field.
- **Dictated messages are marked:** a message written with the microphone, in whole or in part, now reaches the agent with 🎙️ at the start, so it knows that a strange word may be a hearing slip. In the conversation you see a small microphone icon.
- **Tell your agent:** the README block "Tell Your Agent What CodeWalk Shows" explains the mark. Copy it again to your `AGENTS.md` so your agent fixes small slips by itself and asks when something is unclear.

## v2.51.0 - 2026-12-23

> 📣 Recent conversations are easier to use: taller rows, the open one stays in the list and is highlighted, and each has the full menu without opening it first.

### Recent conversations

- **Taller rows:** each row is easier to hit, on the phone and on the computer, and shows the same state icon as the project lists.
- **The open conversation stays:** it no longer disappears from Recent when you open it. It is highlighted there and in its project.
- **Full menu:** a long press, or a right click on the computer, opens the conversation's menu for any open project: rename, continue in a copy, delete, pin, mark as viewed and history.
- **Tabs follow:** when you rename or delete a conversation of another project from there, its tab changes too.

## v2.50.0 - 2026-12-23

> 📣 The usage limits panel is faster and easier to read: each service appears as soon as it answers, with its own logo, color and bars made of blocks.

### Usage limits

- **Each service on its own:** a service shows its numbers the moment it answers. A slow one, or one that fails, no longer holds the others back.
- **See what just changed:** a row whose numbers were just read lights up for a moment.
- **Clear names:** "Claude Code" and "Codex" replace "Anthropic" and "ChatGPT", because those are the limits being measured.
- **Logo and color:** each service has its logo, and Claude Code, Gemini and Codex have their own color.
- **Bars in blocks:** the bars are now made of small rounded blocks. In Settings > Appearance > Quota bars you can go back to a continuous bar, now with rounded ends.
- **Used or remaining:** in the same place you choose whether the bars and numbers show how much was used, as today, or how much is left.
- **Updated time:** after a server failure, the panel no longer shows the time of a read that failed.

## v2.49.0 - 2026-12-23

> 📣 You can approve or refuse Claude Code's requests from the app again, and the model picker shows DeepSeek's peak hours before you choose.

### Approvals

- **Claude Code requests can be answered:** a permission request from Claude Code showed what it wanted to run but no button. It now offers Allow once and Reject.

### Models

- **DeepSeek peak hours in the picker:** each model of DeepSeek's own provider shows `OFF-PEAK` or `PEAK 2x` in the list, also in favorites, recents and search, so you know the price before you choose.
- **Only where it applies:** the sign next to the message box no longer appears for DeepSeek models served by other providers, whose prices follow their own rules.

## v2.48.0 - 2026-12-23

> 📣 Claude Code conversations can be deleted from the app again, and the conversation menu only offers what each agent can really do.

### Conversations

- **Delete on Claude Code:** the Delete button of the confirmation works. It used to stay off forever, because the app waited for a number of child conversations that Claude Code does not report. The confirmation now says that conversations of its subagents go too, and that a conversation in use is not deleted.
- **Only what works:** Antigravity conversations no longer show Rename and Delete, which did nothing there.
- **Refusals are visible:** when a rename, copy, delete or "mark as viewed" is refused, a message says so from every menu. Before, from a tab or from the conversation title, nothing appeared.

## v2.47.1 - 2026-12-22

> 📣 Claude Code plans can now be approved or sent back from the app, questions show what each option means, the current OpenCode QR code pairs again, and live updates use far less data.

### Questions and plans

- **Plan approval for Claude Code:** when Claude finishes a plan and asks to leave Plan mode, the conversation shows the plan with Approve plan and Keep planning, and room to say what should change. Before, the app only said it was waiting for you.
- **Codex questions:** what Codex asks you now shows as a card you can answer. Before, the app only said it was waiting for you.
- **Options explained:** each option of a question shows its explanation below it.
- **Your own answer:** you can type another answer also when several options can be picked, and in every Claude Code question.

### Servers

- **Current QR code:** the QR code of `opencode pair` and of the OpenCode Desktop app works again. When it lists several addresses, CodeWalk finds the one where your server answers before using the one-time code.
- **How to get it:** the add-server screen names the command to run.

### Conversations

- **Less data:** on Android and desktop, live updates and lists from OpenCode servers now travel compressed. In our tests a live stream used about 80% less data, with no visible delay.
- **Search the whole server:** on OpenCode and Codex servers, the search in the conversation list also finds conversations of other projects, and opens them.
- **Wrap long code lines:** a code block with lines that do not fit has a button to wrap them. It applies to every block and is remembered on the device.

### Fixes

- A message refused because the conversation's folder was deleted on the server now says so, instead of saying the conversation is gone.
- ChatGPT and OpenCode Go usage limits show as what they are instead of an unexpected error.
- The notice of a finished image or video no longer shows technical tags.
- Long questions without options are shown whole instead of cut to one line.

### Release

- v2.46.0 and v2.47.0 were tagged but never published. GitHub had no macOS build machine for v2.46.0. For v2.47.0, the publishing step failed because the changelog had outgrown the size Linux allows in one command argument; it is read another way now. No app code changed since v2.47.0.

### Also new if you come from v2.45.0

v2.46.0 was never published either, so its changes arrive now too:

- **Antigravity, no more lost turns:** when `agy` in a terminal or another program continues a conversation, CodeWalk notices it and reads those turns before writing, instead of erasing them. On servers with recent Ubuntu versions, two devices can no longer write to one conversation at the same moment.
- **Antigravity, faster and clearer:** the model, thinking level or mode you pick shows at once, and picking, creating and reopening conversations take far fewer trips to the server. If a model change is never answered, tap the model chip and then "Check again".
- **Antigravity files:** files the agent creates in your project get your user's normal permissions.
- **Claude Code:** a conversation taken over by another `claude` process turns read-only when you open it or when its run ends, instead of looking editable for up to a minute.

## v2.47.0 - 2026-12-22

> 📣 Claude Code plans can now be approved or sent back from the app, questions show what each option means, the current OpenCode QR code pairs again, and live updates use far less data.

### Questions and plans

- **Plan approval for Claude Code:** when Claude finishes a plan and asks to leave Plan mode, the conversation shows the plan with Approve plan and Keep planning, and room to say what should change. Before, the app only said it was waiting for you.
- **Codex questions:** what Codex asks you now shows as a card you can answer. Before, the app only said it was waiting for you.
- **Options explained:** each option of a question shows its explanation below it.
- **Your own answer:** you can type another answer also when several options can be picked, and in every Claude Code question.

### Servers

- **Current QR code:** the QR code of `opencode pair` and of the OpenCode Desktop app works again. When it lists several addresses, CodeWalk finds the one where your server answers before using the one-time code.
- **How to get it:** the add-server screen names the command to run.

### Conversations

- **Less data:** on Android and desktop, live updates and lists from OpenCode servers now travel compressed. In our tests a live stream used about 80% less data, with no visible delay.
- **Search the whole server:** on OpenCode and Codex servers, the search in the conversation list also finds conversations of other projects, and opens them.
- **Wrap long code lines:** a code block with lines that do not fit has a button to wrap them. It applies to every block and is remembered on the device.

### Fixes

- A message refused because the conversation's folder was deleted on the server now says so, instead of saying the conversation is gone.
- ChatGPT and OpenCode Go usage limits show as what they are instead of an unexpected error.
- The notice of a finished image or video no longer shows technical tags.
- Long questions without options are shown whole instead of cut to one line.

### Also new if you come from v2.45.0

v2.46.0 was tagged but never published, so its changes arrive with this version:

- **Antigravity, no more lost turns:** when `agy` in a terminal or another program continues a conversation, CodeWalk notices it and reads those turns before writing, instead of erasing them. On servers with recent Ubuntu versions, two devices can no longer write to one conversation at the same moment.
- **Antigravity, faster and clearer:** the model, thinking level or mode you pick shows at once, and picking, creating and reopening conversations take far fewer trips to the server. If a model change is never answered, tap the model chip and then "Check again".
- **Antigravity files:** files the agent creates in your project get your user's normal permissions.
- **Claude Code:** a conversation taken over by another `claude` process turns read-only when you open it or when its run ends, instead of looking editable for up to a minute.

## v2.46.0 - 2026-12-22

> 📣 Continuing an Antigravity conversation in the terminal and coming back to CodeWalk no longer erases what was written there. Picking an Antigravity model is now fast and shows your choice at once. Please update if you use both.

### Antigravity over SSH

- **No more lost turns:** when `agy` in a terminal or another program continues a conversation, CodeWalk now notices it. The next message or model pick restarts the conversation's process so it reads the new turns first, which takes a few extra seconds that one time. Before, that message could erase them.
- **One writer at a time:** on servers with recent Ubuntu versions, two devices acting at the very same moment could both write to a conversation. Now only one can.
- **A way out of an unanswered pick:** if Antigravity never answers a model change, tap the model chip and then "Check again"; the conversation goes on with the last confirmed model.
- **File permissions:** files the agent creates in your project now get your user's normal permissions instead of being readable only by you.
- **Instant model picks:** the model, thinking level or mode you pick shows on the chip at once, with a progress ring while the server applies it. If the server refuses, the chip goes back to the real selection and says so.
- **Far fewer server trips:** a pick takes about 2 trips instead of 16 to 19, a new conversation 5 to 9 instead of 22 to 30, and reopening one 4 instead of 8, so everything feels lighter on a phone connection.
- **Visible loading:** while a conversation opens, its model chip shows the ring instead of sitting disabled with no sign. Opening the picker no longer reloads the conversation.
- **New Chat:** the last known models show immediately while the server is still connecting, and refresh when it answers.
- **Safe on bad connections:** a pick is applied as one step, so a dropped connection halfway never lets a prompt go out between the model and its thinking level, and Stop and Interrupt still work meanwhile.

### Claude Code

- **Ownership in time:** a conversation taken over by another `claude` process turns read-only when you open it or when its run ends, instead of looking editable for up to a minute. A run started while another process holds the conversation is stopped rather than left behind.

## v2.45.0 - 2026-12-21

> 📣 Antigravity sessions now offer Compact and Goal, and the model picker lists your Antigravity models before the first prompt instead of staying stuck on the account default.

### Antigravity over SSH

- **Compact:** "Compact now" works on Antigravity sessions that advertise `/compact`, shows progress until the compaction finishes, and is hidden on conversations held open by another `agy` process.
- **Goal:** the Goal button starts (and starts again) an objective with `/goal` when the session advertises it and accepts writes. Antigravity reports no goal status, so CodeWalk shows no pause, resume or clear.
- **Model picker:** opened sessions use the live catalog, and New Chat drafts read `agy models` without creating a conversation. The chosen model and thinking level are reapplied when a run starts, since `agy` resets them to the account default.
- **Steadier controls:** Send keeps working while the app returns from the background, Redo stays hidden where Antigravity has no redo, `/undo` says it is unavailable, Compact and Goal refuse a run that turned busy while reattaching, and overlapping reconnects no longer leave a conversation stuck on reconnecting.

## v2.44.0 - 2026-12-21

> 📣 Closed Antigravity CLI conversations can now be resumed directly in CodeWalk over SSH. Conversations currently open in another `agy` process stay read-only and unlock automatically once closed.

### Antigravity over SSH

- **Resume closed terminal conversations:** Antigravity conversations started outside CodeWalk are no longer permanently read-only. Once closed in the terminal or IDE, you can send messages and change model, effort or mode directly in CodeWalk (claiming the conversation on write).
- **Safe handoff while open elsewhere:** CodeWalk checks the advisory lock that interactive `agy` holds on `~/.gemini/antigravity-cli/presence/<session>.lock` (failing closed on symlinks, missing `flock`, or invalid paths). Conversations open in another `agy` process stay marked as running elsewhere, refuse prompts, selection changes and approvals cleanly without getting stuck as unconfirmed (while Stop and Interrupt can still end CodeWalk's own live run), and unlock automatically once closed — including if a terminal opens a conversation whose idle CodeWalk run was still alive.
- **No live terminal sync:** `agy acp` still cannot live-sync with an interactive terminal `agy` session, though multiple CodeWalk screens attached to the same server stay in sync.

## v2.43.1 - 2026-12-21

> 📣 Antigravity servers over SSH are now selectable when adding a server on Android and desktop (Linux servers running agy 1.6.1+; disabled in browsers).

### Servers and SSH

- **Antigravity enabled:** Antigravity is no longer marked "Coming soon" in the Add server harness picker on Android and desktop apps, so you can now connect to Linux servers running `agy 1.6.1` or newer over SSH. Browsers still list it as unavailable because browsers cannot open SSH connections.
- **Note:** this release enables Antigravity ahead of full real-device SSH validation; macOS and Windows servers remain unsupported for now (ADR-074).

## v2.43.0 - 2026-12-21

> 📣 Antigravity quotas now show both limit groups (Gemini and Claude/GPT), SSH status messages name the right harness (legacy SSH servers show Codex instead of OpenCode), and Antigravity appears in the server picker as coming soon.

### Quotas

- **Both Antigravity limit groups:** OpenCode servers using `agy usage --json` now show both reported groups ("Gemini Models" and "Claude and GPT models") with their weekly and five-hour windows, each labeled by its group so the shared Claude/GPT limit is never presented as Gemini's own. API-key logins are no longer inferred from `GOOGLE_CLOUD_PROJECT` alone.

### Servers and SSH

- **Harness-neutral SSH messages:** signed-out, unsupported-server and cannot-detach status messages now name the server's harness instead of a hardcoded one.
- **Legacy SSH profiles:** saved SSH servers without a stored harness kind now show as Codex (instead of OpenCode) on the server card and hide pairing-only menu actions.
- **Antigravity over SSH (preview wiring):** the harness picker now lists Antigravity as coming soon while real-device SSH validation is pending. It is not selectable yet.

## v2.42.0 - 2026-12-20

> 📣 Claude Code servers catch up: a met goal shows as met, the context button shows your Claude limits, the top bar shows the real title, projects get their icon and the terminal works. Codex projects get their icon too.

### Claude Code

- **Goals finish:** a goal Claude Code meets now shows as met, both in the open conversation and when you reopen it. A goal typed as `/goal <objective>` is tracked like one started from the Goal control, and cancelling a queued goal before it starts keeps the previous one.
- **Usage limits:** the context button shows the limits of the account the server's Claude Code is signed in to, read with its own `/usage` over the same SSH connection, as on OpenCode servers.
- **Title:** the top bar shows the conversation's real title, the same as the list, instead of "Claude Code".
- **Project icons:** a project with a `favicon.png` in its root, `public/` or `web/` folder shows it as its icon.
- **Terminal:** the terminal opens and works over the server's SSH connection.

### Codex

- **Project icons:** Codex projects show their `favicon.png` as an icon, the same way.

## v2.41.0 - 2026-12-19

> 📣 Claude Code servers are much faster: recent conversations open in a fraction of a second, a new conversation lets you pick its model first and starts in Auto, the first message goes out sooner, and the Goal control is here.

### Claude Code

- **Recent conversations open fast:** the list reads only the newest conversations it shows, instead of every transcript on the server. On a server with a few hundred conversations it went from about 13 seconds to under a tenth of a second.
- **Pick the model before the first message:** a new conversation offers the models this server's Claude Code reported last, so you can choose one before sending.
- **Starts in Auto:** a new conversation begins in Auto when the chosen model supports it, otherwise in Ask. A mode you pick yourself is kept. Allow all works as before.
- **First message sooner:** sending the first message makes fewer trips to the server, and creating a conversation no longer waits for its history.
- **Goal:** the Goal control appears in the composer as on other servers, with the start actions Claude Code offers. A read-only conversation shows the goal without offering to start one.
- **Safer sending:** when CodeWalk cannot confirm that a new conversation was created, the next send goes into that same conversation instead of creating a second one.

## v2.40.1 - 2026-12-19

> 📣 Claude Code servers work again when Claude Code has background agents running, and the first message in a project starts right away, with no trust question.

### Claude Code

- **Models and sending fixed:** when Claude Code was running a background agent on the computer, CodeWalk refused its whole list of running sessions. The model picker then showed only **Default**, and a message stayed unconfirmed and offered to be sent again. Background agents are now understood, and the session they hold stays read-only here.
- **No trust question:** sending the first message in a project starts the conversation directly, as with Codex and OpenCode servers.

## v2.40.0 - 2026-12-18

> 📣 CodeWalk now speaks to Claude Code. Add your computer over SSH and carry on your Claude Code conversations from your phone or desktop: send, queue, approve, answer questions, compact, undo file edits, browse files and open a terminal. Nothing to install there.

### Claude Code

- **Add it like any server:** in **Servers**, tap **Add Server**, pick **Claude Code**, and enter the address, your user, and a password or private key. CodeWalk shows the server's fingerprint once, so you can check it is yours.
- **The same conversations as in your terminal:** CodeWalk talks to the Claude Code signed in on that computer, so a conversation continues wherever you left it. A conversation another `claude` process is using is read-only, with **Continue in a copy**.
- **It keeps working without you:** an answer keeps running on the computer when the app closes or the connection drops, and the app picks it up again when you return. A prompt is never run twice.
- **Trust first:** the first time a conversation runs in a project, CodeWalk asks you once whether to trust that project.
- **What you already know works:** queued messages, stopping, questions, approvals and plan approvals, Allow all, goals, compacting, renaming, deleting, Continue in a copy, slash commands, skills, images and files, `@` files, the file browser and editor, and the terminal.
- **Models, effort, modes and agents:** pick Claude Code's models with their effort levels, its permission modes (Ask, Accept edits, Plan, and Auto where supported) and its agents.
- **Background work and tasks:** commands left running in the background are listed and can be stopped, and Claude Code's own task list shows as the task list.
- **Usage:** each turn's tokens, an estimated cost, and how full the context is.
- **Your credentials stay put:** the file browser never shows Claude Code's own configuration folder.

### Known limits with Claude Code

- It needs Claude Code 2.1.322 or later on a Linux or macOS computer, and the Android or desktop app: a browser cannot open SSH connections.
- Undo restores your files to that message's checkpoint and keeps the conversation; it asks first and has no redo.
- A goal can be started, but not paused, resumed or cleared here.
- Your account's usage limits are not shown, and there is no Unrestricted switch.
- The terminal closes when the connection does.

### Codex

- **Unrestricted, on purpose:** a separate switch lets Codex run commands and edits without asking or a sandbox. It warns you, asks for confirmation, and never turns on by itself.

## v2.39.0 - 2026-12-17

> 📣 CodeWalk now speaks to Codex. Add your computer over SSH and carry on your Codex conversations from your phone or desktop: send, steer, approve, set goals, browse files and open a terminal. Nothing to install on the computer.

### Codex

- **Add it like any server:** in **Servers**, tap **Add Server**, pick **Codex**, and enter the address, your user, and a password or private key. CodeWalk shows the server's fingerprint once, so you can check it is yours.
- **The same conversations as in your terminal:** CodeWalk connects to the Codex on that computer, so what you start in one place continues in the other. Nothing of CodeWalk is installed there.
- **What you already know works:** steering and queued messages, stopping, questions and approvals, Auto-approve, goals, quick questions, compacting, renaming, forking, images and files, `@` files, skills, the file browser and editor, the terminal, and `!` commands.
- **Build and Plan:** Codex has no agents, so its two modes appear in their place, in green and pink.
- **Your own settings:** a new conversation starts with the model and effort from your Codex configuration.
- **Your limits:** the usage of the ChatGPT account Codex is signed in to appears next to the models, without your login leaving the computer.

### Known limits with Codex

- It needs Codex 0.166 or later on a Linux computer (a Mac should work, but was not tested yet), and the Android or desktop app: a browser cannot open SSH connections.
- Undo removes the whole turn at once, gives its text back, and has no redo. Your files are not restored.
- A command's output appears when the command ends.
- The terminal closes when the connection does.
- Unrestricted is not offered, and a command that asks to reach beyond the sandbox always asks you, even with Auto-approve on.

## v2.38.0 - 2026-12-17

> 📣 Give your agent a goal and watch it work until it gets there. Set it from the + button, see at a glance whether it is running, stopped or met, and pause, resume or clear it whenever you want.

### Goals

- **Set a goal from the + button:** tap **+**, then **Goal**, and write what you want done. The agent keeps working by itself, round after round, until the goal is met.
- **The + shows how it is going:** rings that breathe slowly while the agent pursues the goal, two orange bars when it is paused or stopped, and a green check once it is met. The check stays until you tap it or send a new message.
- **Everything in one place:** the panel shows the objective, the round, and the reason the agent gave for going on or stopping, with **Pause**, **Resume** and **Clear**.
- **Cleaner conversations:** the instructions OpenCode writes to the model to pursue a goal no longer appear among your messages.

### Conversations

- **Fewer sync notices:** the app tells you it is syncing only when that takes longer than 7 seconds.

### Known limits

- Goals need an OpenCode server that has the `/goal` command. On other servers the option does not appear.
- Stopping the conversation also pauses its goal.
- Files attached in the message box are not sent with a goal started from the panel.

## v2.37.0 - 2026-12-17

> 📣 Your conversations are there the moment you open the app, and the one you are reading syncs first. Dictate through OpenAI, Groq, NVIDIA or your own server, and see how much Gemini quota you have left.

### Conversations

- **Instant reopening:** on Android and desktop, a conversation shows its latest messages right after you open the app, even with the server offline. It updates by itself as soon as the server answers.
- **The one you are reading comes first:** when you come back to the app or the connection returns, the open conversation no longer waits for your other tabs to sync. In our simulation with eight open tabs, it was ready in 1.0 s instead of 3.7 s.
- **Steer reaches the agent sooner:** a steer sent while a command blocks the agent moves that command to the background, so the agent reads your message at its next step.
- **Fewer stuck conversations:** one that the server rate limited, or that failed for a passing reason, tries again by itself. A message that was already delivered no longer shows as waiting.

### Voice input

- **Online services for the mic:** OpenAI, Groq, NVIDIA or your own OpenAI-compatible server, in Settings > Voice input. It writes when you stop, in the language you speak. Your recording goes only to the service you choose, and the key stays in your device's secure storage.

### Quotas

- **Gemini:** see your weekly and five-hour limits, read by the Antigravity CLI on your server.
- **ChatGPT and Claude in the browser:** shown when the server has the Codex CLI or Claude Code.

### In the browser

- **Reload without losing work:** attachments you added and large messages whose delivery was not confirmed survive a page reload.

### Known limits

- NVIDIA dictation was tested with a real key. OpenAI and Groq were tested only up to their refusal of an invalid key. Please report what you see.
- Instant reopening is not available in the browser.

## v2.36.0 - 2026-12-17

> 📣 See your words as you speak: a small new dictation model writes live in 78 languages, on your device, and a dictionary fixes the words it gets wrong.

### Voice input

- **Words while you speak:** the new `tinyasr` model, the speech engine Telegram for Android uses, writes in the message field as you talk. It runs on your device, in 78 languages.
- **No setup:** it is now the default. Your first tap on the mic downloads your device's language (about 35 MB), with a ring around the mic showing the progress.
- **Hold to talk:** hold the mic to dictate and let go to stop. A simple tap still listens until the next tap.
- **You choose what the mic uses** in Settings > Voice input: your system's speech service (Android and macOS), `tinyasr` (recommended) or Parakeet v3 (more accurate, 466 MB, writes when you stop). If you already use Parakeet, it stays in use.
- **Dictionary:** teach the mic your words, such as "comete" → "commit". It works with every recognizer, live words included.
- **Your choice is kept:** your voice never goes to another service because a model is missing. The mic downloads `tinyasr` again, or opens the settings for Parakeet.

### Known limits

- `tinyasr` makes a few more mistakes than Parakeet (6.0% against 4.9% of words in our Brazilian Portuguese test), mostly in foreign words.
- It listens for one language at a time.
- ⚠️ Recording through a microphone was not tested on Windows or macOS for this release. Please report what you see.

### For those who build from source

- Building now needs Rust, through [rustup](https://rustup.rs).

## v2.35.0 - 2026-12-16

> 📣 Wide tables read as tidy blocks on phones, image galleries swipe in full screen, and the on-device speech model comes to Android and macOS.

### Conversation

- **Tables on small screens:** a table with headers that does not fit becomes one block per row, each value next to its column's name.
- **Galleries:** in full screen, swipe to the next image. Arrow keys work too, and wide windows show side buttons. A zoomed image still pans.
- **Suggested replies** now look like compact buttons.
- **Mermaid:** decision diamonds, hexagons and the other angular shapes have softly rounded corners, like the boxes.
- **Composer:** on a phone it stays expanded while it holds text.

### Menu, files and side questions

- **More actions:** drag the grip on any row to reorder the menu in place. The separate reorder sheet is gone.
- **Side questions:** reopen earlier `/btw` answers from "Side questions" in the More actions menu, or by sending `/btw` alone. They last until the app closes.
- **File links with a line number** open with that line in the middle of the editor.

### Voice input on Android and macOS

- **Settings > Voice input** now offers the downloadable speech model there too (about 466 MB). Once installed, the mic uses it instead of the system's speech service, and your voice stays on the device.
- On Android the download is offered only on phones sold with about 6 GB of memory or more.

### Quotas

- Codex quotas now work for ChatGPT logins that share their token with OpenCode: CodeWalk reads them through the Codex CLI installed on the server and names that source.

### Known limits

- ⚠️ The speech model was not tested on a physical Android phone or a Mac for this release. Please report what you see.
- Unpacking the model can take several minutes on a phone and needs about 2 GB free for a while.

## v2.34.0 - 2026-12-15

> 📣 Dictate on Linux and Windows: download a speech model once in Settings and the mic recognizes your voice on your own computer.

### Voice input on Linux and Windows

- **Settings > Voice input** downloads Parakeet TDT 0.6B v3 (about 466 MB), a multilingual speech model from NVIDIA that runs on your computer. The download can be cancelled and resumes where it stopped; the file is checked before it is unpacked.
- With the model, the mic records until you tap it again, then writes what you said at once. Nothing is sent anywhere.
- Without the model, the mic opens Voice input instead.
- Linux records through PipeWire (`pw-record`), PulseAudio (`parecord`) or ALSA (`arecord`), whichever is installed.

### Known limits

- ⚠️ Windows dictation and live microphone capture were not tested on real hardware for this release: only model download, unpacking and recognition from recorded audio were checked, on Linux x64 and arm64. Please report what you see.
- Recognition starts when you stop, so longer dictations take a few seconds to appear; a dictation stops by itself after 3 minutes.

## v2.33.0 - 2026-12-15

> 📣 Ask a quick side question with /btw without adding it to the conversation, tap a reply the agent offers to send it, and see several images as a gallery. Diagrams, tables, progress bars and SVG drawings look cleaner, and Thinking now shows leaves in the wind.

### Side questions

- Type `/btw` and your question to ask about the conversation without adding anything to it. The answer opens in a sheet on phones and in a panel on the right on wide windows, where you can ask more.
- Side questions are kept only while the app is open. They need a server that answers them (OpenCode v2).

### Replies you can tap

- When the agent offers an exact reply, it shows as a highlighted button in its last answer. A tap sends it as your next message and leaves your draft alone.
- Anywhere else, the same text is ordinary code that copies with a tap.

### Images and drawings

- Two or more images on consecutive lines become a gallery: one main image above a strip of thumbnails. Tap a thumbnail to show it, tap the main image or double tap a thumbnail to open it full screen.
- SVG drawings in ```svg blocks now show as pictures, on a light plate in dark themes, with full screen. A drawing that uses CSS or embedded images stays as code.
- A single image is centered.

### Diagrams, tables and progress

- Mermaid diagrams sit on the message without a card and are centered when narrower than it.
- Boxes the author colored keep their colors, with the same rounded corners. A diagram whose steps are already numbered gets no second numbering.
- Table text wraps to fit the message; only a table with many columns still scrolls sideways.
- Progress bars are thicker, rounded, and striped along the filled part.

### Composer and toolbar

- While the agent thinks or reasons, three leaves drift in the wind, in colors that follow your theme. With reduced motion they hold still.
- The collapsed task list names the next task when none is in progress.
- **Reorder actions** at the end of the More actions menu sets one order for the menu and the pinned toolbar buttons.

## v2.32.0 - 2026-12-15

> 📣 Selecting text in a reply now shows a bar of icons at once, including Quote speaking, which quotes and starts the mic. Claude plans connected through Claude Agent now show their limits, and the sidebar is lighter: one activity icon per conversation and a green icon when an update is ready.

### Selection bar

- Select text inside a reply and a bar of icons appears above it, with a mouse too: no right click or long press needed.
- **Copy** copies the selection. **Quote** puts it in the message as a quote and opens the keyboard. **Quote speaking** puts in the same quote and starts the mic, with the keyboard closed.
- Quote speaking shows only where the device can dictate. If the mic is refused, the field opens for typing instead. Select all is gone: the message's own Copy already copies everything.
- With a mouse, the bar closes when you click away, press Escape, scroll or change the selection.

### Dictation

- When the text you dictate passes the field's three lines, the field now scrolls to show the end of what you are saying.

### Provider quotas

- A Claude plan connected through OpenCode's **Claude Agent** now shows its five-hour, weekly and per-model limits. The server runs Claude Code's `/usage` once per refresh and removes the run afterwards. If the server also has an Anthropic login, CodeWalk says there is more than one login instead of guessing.
- ChatGPT shows every window it can read even when another part of the answer is odd. It also shows a workspace **spending limit**, and an account with no limits yet shows "No limits" instead of an error.
- A ChatGPT login whose usage only the website shows now says "login not supported" instead of "expired".

### Sidebar

- Each conversation shows a single activity icon: needs you, then running, then unread. Titles stay on one line.
- Recent conversations show their project's icon; hover or long-press it to see the name.
- A green download icon appears next to the server switcher when an update is ready to install or available.

### Files

- The editor marks the line the cursor is on and bolds its number.

### README

- Install and connect come first, then the feature list.

## v2.31.0 - 2026-12-15

> 📣 Save the replies you type all the time and use them from the composer's + menu, with their own agent and model if you want. Sub-agents now follow the main conversation's automatic permission switch.

### Quick replies

- Tap **+**, then **Quick replies**, to show your saved replies beside the attachments. The panel opens the way you last left it and does not close the keyboard.
- Insert at the cursor or replace the whole text, with Undo. Keep each reply for this project or for any project.
- A reply can send itself. If you edit the text, attach something, open another page or lose the connection meanwhile, the text stays in the field and sending is up to you.
- Under **Advanced**, choose an agent, model and variant. CodeWalk switches, waits for the confirmation and only then sends; the conversation stays on the new choice.
- If a server does not offer the saved agent or model, you pick another one, remembered for that server only.
- Long-press a reply to edit it, or use the pencil on desktop. Replies stay on this device.

### Permissions for sub-agents

- Where the server's session rules hold the automatic permission switch, the one in the main conversation now also decides for its sub-agents: on answers their requests, off leaves them to you.
- Questions, forms and requests the server marks as required always wait for you.

## v2.30.0 - 2026-12-15

> 📣 A sent prompt no longer stays looking "just sent" after the agent has already answered it: CodeWalk now settles it from the conversation's own history.

### Sent prompts settle on their own

- A prompt that the agent already received stops showing as waiting as soon as the conversation's history shows it, without closing and reopening the session.
- When a turn ends with a prompt still waiting, CodeWalk reads the session again once to confirm what really happened.
- A prompt that is truly still queued keeps waiting: an answer, an idle session or elapsed time is never taken as delivery.

## v2.29.0 - 2026-12-13

> 📣 Forward several messages as one, find destinations across the whole server, and read messages aloud with an offline voice installed on your Android device.

### Forward messages together

- Select prompts and answers in the live timeline and send them as one combined message, with the origin and You/Agent labels.
- Open projects appear first; typing also searches unarchived top-level conversations across the server when supported.
- Available attachments are re-staged safely, anything omitted is stated, and the destination outbox marks the prompt as forwarded.

### Your Android voice, offline

- Choose Device voice in Read aloud settings to use an installed offline voice without sending message text to a service.
- Pause and resume by sentence, adjust speed and pitch, and open Android speech settings when a voice needs attention.
- Microsoft Edge remains the default. Switching to the device voice is always explicit, never a silent fallback.

## v2.28.0 - 2026-12-12

> 📣 Mermaid flowcharts now have numbered steps and clearer connections. Save a full diagram as a PNG on desktop or share it from your phone, even when you’re zoomed in.

### Easier-to-read flowcharts

- Follow numbered steps through rounded boxes, tinted groups and clearly outlined arrow labels in both light and dark themes.
- Short horizontal chains can stack vertically to fit a narrow phone screen. Open full screen to explore the same layout with pan, zoom and fit controls.

### Save and share diagrams

- Save a PNG on Linux, macOS or Windows, or open the system share sheet on mobile. Both the diagram card and full-screen view offer the action.
- The image includes the entire diagram, with its theme and a small margin. While a reply is streaming, export waits for the drawing to match the latest source.

## v2.27.1 - 2026-12-12

> 📣 CodeWalk 2.27.1 publishes everything from 2.27.0, which never shipped because GitHub's new Windows build machine lacks a tool the release needs: the file sidebar is back on wide windows, resizable and hideable, with a Reload button.

### Build & release

- GitHub's Windows runner image from December 7 no longer includes `unzip`, which the Flutter setup step needs, so the 2.27.0 Windows build stopped and 2.27.0 was never published. The release now installs `unzip` first when it is missing. No app code changed for this release.

### Included from 2.27.0

- **File sidebar on wide windows (#588):** On a window at least 1100 pixels wide (desktop and Samsung DeX), a Files sidebar now shows the project's tree between the conversations and the chat. Folders open in place and a file opens in Files, already shown in its tree. Drag the sidebar's edge to resize it (double-tap resets), and hide it from its header or bring it back with the new toolbar button; both choices are remembered.
- **Reload:** The sidebar's header has **Reload**, which reads the open folders again so files the agent just created, renamed or deleted show up.
- Narrower windows and phones are unchanged: Files still opens as before.

## v2.27.0 - 2026-12-12

> 📣 CodeWalk 2.27.0 brings the file sidebar back on wide windows: the project's file tree sits beside the chat, resizable and hideable, with a Reload button.

### Files

- **File sidebar on wide windows (#588):** On a window at least 1100 pixels wide (desktop and Samsung DeX), a Files sidebar now shows the project's tree between the conversations and the chat. Folders open in place and a file opens in Files, already shown in its tree. Drag the sidebar's edge to resize it (double-tap resets), and hide it from its header or bring it back with the new toolbar button; both choices are remembered.
- **Reload:** The sidebar's header has **Reload**, which reads the open folders again so files the agent just created, renamed or deleted show up.
- Narrower windows and phones are unchanged: Files still opens as before.

## v2.26.0 - 2026-12-11

> 📣 CodeWalk 2.26.0 gives every file its own icon in Files and in tool rows, and shows a file opened from the conversation right where it lives in the file tree.

### Files

- **An icon per file type (#586):** File rows, editor tabs and the single-file header in Files now show a logo for the file's type (Dart, Python, Rust, Docker, Markdown and many more), in the theme's color. Images, PDFs, archives, audio, video, tables and fonts get their own symbols, and unknown types keep the generic file icon.
- **Opened files are shown in the tree (#587):** A file opened from a link in the conversation is now revealed in the Files tree: its folders open and its row is scrolled into view and highlighted. On a phone, the tree is already in place when you go back from the file. It also works when a Windows project's link uses a different letter case.

### Timeline

- **File-type icons in tool rows (#592):** A read, edit or write of a file of a known type shows that type's icon in its row and in the tool details, so you can tell at a glance what kind of file the agent touched.

## v2.25.0 - 2026-12-11

> 📣 CodeWalk 2.25.0 keeps an unfinished task list on screen after you send a message, brings Recent back to the sidebar, stops tabs of other projects from vanishing at once, lists a reopened project by its last tab and last hour, and calms the Android terminal keyboard.

### Task list

- **Stays while tasks are open (#606):** The task list no longer disappears when you send a new message while it still has a pending or in-progress task. It stays until a new list arrives or every task is completed or cancelled. A finished list still clears with your next message.

### Tabs and sidebar

- **Tabs of other projects leave on time (#608):** An idle tab still closes on its own after three hours, but tabs of a project you are not looking at now follow the same clock. They no longer linger and then disappear all together the moment you open or switch projects.
- **Reopened projects start short (#609):** The project shown when the app starts, a project you open again, and a project you return to after more than an hour list only their last opened tab and the sessions active in the last hour. The selected, pinned, running and waiting tabs always stay; the others come back when they get a new update. Archived sessions never become tabs.
- **Recent is back (#610):** A **Recent** section leads the sidebar, above the projects, with up to five sessions across all open projects: those updated in the last hour and the one last shown in each recently used project. Sessions that need you come first. Turn it off or on with **Recent sessions** in the Display menu.

### Desktop

- **Toolbar in the window band (#607):** On Linux with the integrated title bar, session tabs turned off and a window at least 840 pixels wide, the toolbar now sits in the same row as minimize, maximize and close instead of under an empty band. Its free space still drags the window and maximizes it on a double click.

### Terminal

- **Android keyboard without suggestions (#591):** The terminal now asks Android for a keyboard without word suggestions or autocorrect, so the keyboard no longer rewrites what you type. On Android and iOS, Backspace always reaches the shell, also right after a suggested word.

## v2.24.0 - 2026-12-11

> 📣 CodeWalk 2.24.0 splits the robot chip into sub-agent and shell tabs listed newest first, hides quick shells even from hidden tabs, sums a collapsed activity stretch's time with an Activity details view, names skills in tool rows, and highlights picked @ mentions.

### Sub-agents and shells

- **Four tabs, newest first (#589, #580):** The robot chip's pop-in now has **Sub-agents Active**, **Sub-agents Completed**, **Shells Active** and **Shells Completed** tabs, each with its kind's icon above the label. It opens on the first tab with something in it, and every tab lists the newest first: active rows by when they started, completed rows by when they finished.
- **Quick shells stay out (#557):** A shell that runs for less than 5 seconds no longer shows up in the chip or its pop-in, even when it started and ended while its session tab was in the background. When the server reports a shell's start and end, those times decide, and a reported end also takes Stop away from a shell the live list has not caught up with yet.
- **Whole command in the output dialog (#604):** A running shell's output dialog shows its full command (credentials redacted), selectable, in a bounded scroll area. The pop-in row still shows two lines.

### Timeline

- **Time of a collapsed stretch (#598):** A collapsed tool and thought stretch now shows the summed time of its model steps. Tap it for **Activity details**: total time, average speed (same formula as the official clients), step count and tokens. A single step keeps its own elapsed chip.
- **Skill names in tool rows (#605):** A skill call reads **Skill · name** without being opened. It uses the loaded skill's own name once the server reports it, and the requested id until then.

### Composer

- **Highlighted mentions (#603):** Files, agents and other mentions picked from the **@** list get a tinted background in the live and New Chat composers, so you can tell they will be sent as references. While a mention is highlighted, the platform's spell-check underlines pause; suggestions and autocorrect keep working.

### Fixes

- **CI architecture guard:** The session live controller is back under the 1,500-line limit, which had failed CI since the previous release.

## v2.23.0 - 2026-12-09

> 📣 CodeWalk 2.23.0 adds bulk tab closing with aggregate Undo, more pinnable toolbar actions, a session-actions menu on the toolbar title when tabs are hidden, and cleaner Settings/Servers transitions without overlapping app bars.

### Session tabs & navigation

- **Bulk close tabs (#595):** Each session tab's context menu now includes a cascading **Close tabs** submenu (**Close tabs to the right** — localized to the visual trailing side in RTL — **Close others in project**, and **Close other tabs**) that always preserves the anchor and pinned tabs, saves atomically, and offers a single aggregate **Undo** restoring the original tab order.
- **Session actions from toolbar title when tabs are off (#599):** With session tabs hidden, long-pressing, right-clicking, or pressing `Menu`/`Shift+F10` on the session title in the top bar opens the shared session actions menu (Pin/Unpin, History, Mark as viewed, Rename, Fork, Delete).
- **Clean Settings ↔ Servers navigation (#556):** Navigating between Settings and Servers now uses instant page transitions, eliminating the transient duplicate app bar and back button overlap on both phone and desktop widths.

### Toolbar customization

- **More pinnable toolbar actions (#582):** You can now pin **Files** and **Display** on both compact and wide layouts, plus **Terminal**, **Search**, **Undo**, **Redo next**, **Redo all**, and **Compact context** on compact layouts (keeping the 4-pin cap and fixing oldest-pin eviction so newly pinned items are never self-evicted).

## v2.22.0 - 2026-12-09

> 📣 CodeWalk 2.22.0 adds Quote-to-composer from message text selection, a desktop timeline width slider, wider user bubbles for tables and code, cleaner mouse/touch selection without focus outlines, and a 115% default conversation text scale.

### Message selection & quoting

- **Quote selected text:** Live conversation bubbles now include a **Quote** action right after **Copy** in the text-selection menu whenever the composer is available and its draft has settled, inserting the selection as a Markdown blockquote and focusing the composer.
- **Cleaner pointer selection:** Selecting or clicking message text with a mouse or touch no longer leaves a keyboard focus outline around the bubble, while keyboard traversal (`Tab`/`Shift+Tab`) and message shortcuts (`Menu`, `Shift+F10`, `Escape`) keep their focus ring.

### Reading layout & text scale

- **Desktop timeline width:** Settings > Behavior now includes a **Timeline width** slider on desktop platforms (Linux, macOS, Windows) that widens only the conversation timeline from the default reading lane up to the full available window width while keeping headers and the composer anchored at 960 dp.
- **Wider user bubbles for tables and code:** User messages containing Markdown tables or fenced code blocks over 72 characters now expand up to the reading width before scrolling horizontally, while ordinary prose stays compact.
- **115% default conversation text scale:** Conversation text now defaults to 115% for easier reading out of the box, while explicit 100% preferences continue to persist.

## v2.21.0 - 2026-12-08

> 📣 CodeWalk 2.21.0 adds direct effort picking on the composer model chip, a DeepSeek OFF-PEAK / PEAK 2x indicator, consistent money-off icons for free models, accent-colored unread tab bells, and cleaner tok/s turn stats.

### Composer quick actions & indicators

- **Direct effort picker:** Tap the effort segment on the composer's model chip to switch effort levels (or return to Auto) without opening the full model selector, with full screen-reader tap actions, keyboard traversal, stale-selection protection, and reconnect safety.
- **DeepSeek pricing window:** When a DeepSeek model is active, a compact `OFF-PEAK` / `PEAK 2x` indicator appears beside the model chip based on DeepSeek's weekly UTC schedule, updating cleanly across window boundaries with a Display-menu toggle to hide it.

### Badges, tabs & turn stats

- **Consistent Free icons:** Zero-cost catalog models now display the same `money_off` icon in both the model picker badge and the composer chip without duplicating the icon when the model name also says Free.
- **Themed unread tab bell:** Unread session tab bells now highlight in the active theme's accent color, contrast-adjusted for both light and dark tab surfaces.
- **Cleaner turn speed format:** Inline turn stats now render as `138 tok/s • 28s` (or `138 tok/s` when elapsed time is absent), matching Message Info.

## v2.20.1 - 2026-12-07

> 📣 CodeWalk 2.20.1 fixes a mobile keyboard bug where the `/` command and `@` mention pickers disappeared as soon as you typed any letter after `/` or `@`.

### Composer autocomplete

- Kept the `/` command picker and `@` mention picker open and filtering while mobile keyboards hold the active word in IME composition for autocorrect or suggestions.
- Kept hardware keyboard navigation and Enter/Tab/Escape guarded during active composition so desktop IMEs continue to confirm candidates normally.

## v2.20.0 - 2026-12-07

> 📣 CodeWalk 2.20.0 adds harness slash commands, skills, and structured @ mentions for files, subagents, and skills in both live conversations and New Chat, with draft and outbox support.

### Slash commands and skills

- Type `/` in the live composer or New Chat to pick built-in CodeWalk commands or server-defined slash commands and skills, with descriptions and built-in precedence when names overlap.
- Server commands run through the harness command endpoint without auto-replaying uncertain outcomes; if a command cannot be confirmed, CodeWalk preserves the text and lets you decide whether to send again.

### Structured @ mentions

- Type `@` in the live composer or New Chat to reference project files, subagents, and skills with live filtering and keyboard or tap selection.
- Selected mentions stay aligned as you edit, persist in New Chat drafts and queued outbox entries, and are sent as structured harness references alongside inline attachments.

## v2.19.0 - 2026-12-02

> 📣 CodeWalk 2.19.0 adds a resizable OpenCode terminal with fullscreen mode and mobile extra keys. Reopen a minimized terminal to pick up where you left off, or type `!` in an empty conversation composer to run a shell command.

### Terminal and shell mode

- Open the project's terminal from a live OpenCode conversation on desktop, Android or a browser that can reach the server over WebSocket. Resize the panel, maximize it, or use the mobile Esc, Tab, arrow, Ctrl and Alt keys.
- A minimized terminal keeps running. Reopening restores available output, and reconnecting resumes from the last confirmed cursor. Close asks the server to end the shell and reports a failure when it cannot.
- Type `!` in an empty live composer to run a single shell command in the conversation. Escape or the mode chip returns to chat.

## v2.18.0 - 2026-12-02

> 📣 CodeWalk 2.18.0 adds a multi-tab micro editor for saving project text files directly from Files, renders local and external Markdown images inline and fullscreen in conversations, and keeps the context button visible after returning from Settings.

### Micro editor & guarded file writes

- Existing UTF-8 project text and empty files (up to 64 KiB) can now be edited and saved directly in the Files dialog with a multi-tab strip, virtualized line numbers, syntax highlighting, BOM and line-ending preservation, Undo/Redo, Add to chat, `Ctrl/Cmd+S`, platform clipboard menus, and optional debounced Autosave (`#290`).
- OpenCode writes run behind **Settings > Experimental > File writes** (on by default, toggleable off with an explicit symlink/TOCTOU warning) using lexical confinement, a confined read pre-check with conflict detection and reconciliation, binding/lease checks, and echoed-path validation. Harnesses without write support stay read-only.

### Markdown images & navigation

- Standalone Markdown images in conversations render inline once streaming finishes and expand into a zoomable fullscreen lightbox on tap, while inline images stay compact chips until tapped. Project-local paths load through the server file API and external URLs load uncredentialed with safe format, size, and pixel limits (`#561`).
- Returning from Settings with the system back gesture or button now keeps the active conversation's context usage button visible without needing to switch sessions (`#569`).

## v2.17.0 - 2026-12-01

> 📣 CodeWalk 2.17.0 turns provider quotas on by themselves: every service your OpenCode server holds a login for shows its quota until you turn it off, your choices survive address edits, and OpenCode Go and Zen join the list.

### Provider quotas

- A service whose login your OpenCode server stores is now on by default. The app learns which logins exist from the server's integration list, which carries no secrets, and turning a service off keeps it off for that server (`#558`).
- Your choices now belong to the server: editing its address keeps them, and only removing the server clears them. Choices saved by earlier versions for the current address carry over.
- OpenCode Go shows its five-hour, weekly and monthly usage from the official usage route, also in the browser.
- OpenCode Zen shows your Console organization's balance in US dollars. It works with a Console sign-in, not with an API key, and not in the browser.
- Claude turns on and off like any other service, without a warning, and plain-HTTP servers no longer ask for confirmation.
- The official/unofficial label is gone; a service read from an unofficial route says so only when that route moved or answered unexpectedly.

## v2.16.0 - 2026-11-29

> 📣 CodeWalk 2.16.0 adds read-only project files: browse a conversation's project, find files by name with Quick Open (Ctrl/⌘+P), read them with highlighting, and open the files that answers link to.

### Project files

- Files opens a conversation's project from the workspace menu, from Quick Open (Ctrl/⌘+P) or from a file link in an answer. It appears when the server exposes the project's files, as OpenCode does (`#289`).
- The tree reads each folder when you open it. Quick Open searches file and folder names; searching inside files waits for a server route (`#568`).
- Text files open with syntax highlighting for common languages. A file over 256 KB is refused, and a file over 2,000 lines is cut with a notice. Binary, empty, missing and unreadable files say why, and a failed read can be retried (`#289`).
- A file link in an answer opens only a file inside the conversation's project; any other path stays plain text (`#289`).
- On a compact window the file replaces the tree until you go back. System Back and Esc close the file first (`#289`).
- The browser closes when the conversation moves to another project or a link takes you to another screen. A reconnect to the same project keeps it open (`#289`).
- It is read-only: creating, renaming, deleting and editing files come later (`#353`, `#290`).

## v2.15.0 - 2026-11-29

> 📣 CodeWalk 2.15.0 puts CodeWalk 2 on the web, connected straight from the browser, shows the quotas of the services your OpenCode servers use, draws Mermaid diagrams on every platform with a full-screen view, and makes new conversations and syncing more reliable.

### Web

- The web app at codewalk.verseles.com is now CodeWalk 2 and connects to your OpenCode servers straight from the browser. The server must allow the site (CORS); plain HTTP works only to the same machine or, in Chromium, private addresses. The v1 web app is retired (`#247`, `#358`).

### Provider quotas

- The context screen shows how much quota is left on the services an OpenCode server is connected to: ChatGPT, GitHub Copilot, OpenRouter, DeepSeek and Anthropic. The model picker shows a short bar per provider group (`#558`).
- Every service is off until you enable it for that server in Settings > Provider quotas. The app reads the login the server already stores and asks each service from your device; nothing is saved or sent anywhere else. In the browser, ChatGPT and Anthropic are not available (`#558`).

### Diagrams

- Mermaid diagrams are drawn natively on every platform, the web included, with 28 diagram types and colors that follow your theme. A diagram that cannot be drawn shows its source (`#560`).
- A full-screen button opens the diagram over the whole app to drag and zoom; Esc, back or the close button returns (`#563`).

### Reliability

- A conversation opened while the server list was reloading no longer stays unable to send until you switch sessions (`#564`).
- The menu no longer shows a red dot while conversations sync. Nothing shows during a normal sync; a neutral dot appears only if syncing lasts more than 30 seconds (`#562`).
- After a reconnect, two conversations catch up at a time, the one on screen first, so one slow conversation no longer holds the others in line (`#562`).

## v2.14.1 - 2026-11-28

> 📣 CodeWalk 2.14.1 starts new installs on phones and tablets without session tabs, while desktops keep them; existing installs keep their choice.

### Settings and appearance

- A new install on a phone or tablet (Android, iOS) starts without session tabs, so the toolbar shows the conversation's title led by its project's icon. Desktops (Linux, macOS, Windows) start with tabs, and an existing install keeps what it had. Settings > Appearance > Session tabs changes it at any time.

### Build & release

- The Linux preview check reads the theme from the window's title bar, so the "What's new" message of a published release no longer hides it and the main branch checks pass again.

## v2.14.0 - 2026-11-28

> 📣 CodeWalk 2.14.0 gives every message a floating action bar (copy, share as image, read aloud, forward, undo, rewind, fork), a tidier sidebar around the active project, calmer timelines and composer, one top bar in Settings, and the GitHub theme on new installs.

### Messages

- Message text is always selectable: a long press, double tap or double click selects words natively, and no message copies itself on a double tap any more (`#539`).
- Tapping a message (or long pressing a clean area, the Menu key, Shift+F10 or a right click beside it) opens a floating bar on its own side with Copy all, Forward, Read aloud, Share as image, Undo this turn and a menu with Rewind and edit from here and Fork from here. On desktop, resting the mouse on a message shows it. Actions that cannot run are left out (`#539`).
- Share as image turns the message alone into a PNG on the theme's surface and opens the share sheet (Android, macOS, Windows) or a Save dialog (Linux) (`#540`).
- Read aloud speaks a message with Microsoft Edge's voices by default, no key needed, or with OpenAI-compatible, ElevenLabs or NVIDIA NIM voices using your own key. A pill pauses, resumes or stops it, and Settings > Read aloud picks the service, voice, speed and a test phrase. Keys stay in secure storage (`#541`).
- Forward sends a message to one or more other conversations, each marked "Forwarded from: project / title", and reports Queued, Sent, Not sent with the reason, Stopped or Not confirmed for each; an unconfirmed send is never repeated blindly (`#542`).

### Timeline

- Tool calls and reasoning start as one-line summaries, also while they run; Display > Expanded tools brings back the step-by-step rows (`#537`).
- Tokens per second is on by default and shows as `138tps 28s` right after the answer's last word, without icons (`#538`).
- On phones the timeline keeps a 12 dp side margin, up from 8 dp (`#536`).

### Sidebar

- The sidebar starts with the active project: its first five conversations (the one on screen always among them), then the other open projects by recency with up to three previews. The Recent sessions section is gone (`#534`).
- The server and Settings row sits 8 dp from the top, with sync notices below it, and the confusing stale-list notices are gone (`#532`, `#533`).
- Without session tabs, the toolbar shows the conversation's title led by its project's icon, which opens the project picker (`#535`).

### Composer

- The composer no longer shows "Subagents running": the robot capsule counts them (`#543`).
- A shell command joins the capsule's count only after running for 5 seconds, so quick commands no longer make it flicker (`#544`).
- After a send, the mic waits 1.5 seconds before taking Send's place, so it no longer jumps back and forth (`#545`).
- Dictating opens the composer expanded without the keyboard and lets the text grow to three lines (`#546`).
- Switching to a model picks the effort variant you last used with it on this server, in any project (`#547`).
- Composer tips are now real tips about what the app does, with a tappable link to the menu or setting they mention (`#548`).

### Tasks

- The task widget is titled "Tasks" without repeating the count, and its list opens by default with five rows centered on the task in progress (`#549`, `#550`).

### Settings and appearance

- Settings has one top bar with the only back button and title: an open section shows its name there, and no section repeats it below (`#551`).
- The release news card has an X to dismiss it, is titled "What's new", and once seen in Settings it is gone on the next visit (`#552`).
- New installs start on the GitHub theme; existing installs keep theirs (`#553`).

## v2.13.0 - 2026-11-27

> 📣 CodeWalk 2.13.0 puts Version and updates and the release history on one Settings screen: your version and update controls first, the history right below, and the Changelog shortcuts land straight on it.

### Settings

- Settings > Help has one Version and updates entry instead of two: the installed version and update controls come first, and the release history follows below them in the same scroll. Searching Settings for "history" or "changelog" finds it (`#519`).
- What's new Changelog and About's Release history open this screen at the history, which stays in view while it loads or an update appears above it, until you scroll. Choosing Version and updates itself always opens at the top (`#519`).

## v2.12.1 - 2026-11-27

> 📣 CodeWalk 2.12.1 publishes everything from 2.12.0, which never shipped because GitHub had no macOS runner for its release build: servers are added from one screen, healthy servers read Online on every OpenCode 2 version, and the server list is tidier.

### Build & release

- The 2.12.0 release build stopped when GitHub could not assign a macOS (Apple Silicon) runner, so 2.12.0 was never published. No app code changed for this release.
- The Linux preview check now opens the new Add Server screen instead of the removed "Pair a server" button, so the main branch checks pass again.

### Included from 2.12.0

- One Add server screen replaces the separate Add and Pair buttons: a full page on phones and a dialog over the server list from 600 dp. Pair again and Renew open it too (`#506`).
- The screen starts with a harness picker (OpenCode; Codex is listed as Coming soon) and the choice is kept with the server. Below it, a Pairing link | Manual switch opens on the link, with QR scanning and image import inside (`#504`).
- In Manual mode, Save checks the server and saves it at once when it answers. When the check fails, the reason is shown and "Save anyway" keeps the server as Offline; OpenCode 1 servers are still refused (`#504`).
- Server cards show the name with an Active badge, one status line with harness and version (for example "Online · OpenCode 2.0.23"), the URL on one line, and a quiet line with Default, sign-in and pairing expiry (with the year). A reason in red appears only when something is wrong (`#505`).
- Every stable OpenCode 2 version from 2.0.20 on reads as Online, and a first check shows a neutral "Checking…" that turns Delayed only after 5 seconds without an answer (`#507`, `#514`).

## v2.12.0 - 2026-11-27

> 📣 CodeWalk 2.12.0 adds servers from one screen with a harness picker, pairing link or manual URL, saves a server even when it is down, shows healthy servers as Online on every OpenCode 2 version, and tidies the server list with one status line and the version.

### Servers

- One Add server screen replaces the separate Add and Pair buttons: a full page on phones and a dialog over the server list from 600 dp. Pair again and Renew open it too (`#506`).
- The screen starts with a harness picker (OpenCode; Codex is listed as Coming soon) and the choice is kept with the server. Below it, a Pairing link | Manual switch opens on the link, with QR scanning and image import inside (`#504`).
- In Manual mode, Save checks the server and saves it at once when it answers. When the check fails, the reason is shown and "Save anyway" keeps the server as Offline; OpenCode 1 servers are still refused (`#504`).
- A pairing link that arrives while the screen is open, or leaving the screen, cancels a manual check in progress; a late answer never saves or closes anything. Names and passwords are validated before the check (`#506`).
- Server cards show the name with an Active badge, one status line with harness and version (for example "Online · OpenCode 2.0.23"), the URL on one line, and a quiet line with Default, sign-in and pairing expiry (with the year). A reason in red appears only when something is wrong, with upgrade steps or until when the server asked to wait (`#505`).

### Health

- Every stable OpenCode 2 version from 2.0.20 on reads as Online; the "untested version" warning is gone (`#507`, `#514`).
- A first check shows a neutral "Checking…" and turns Delayed only after 5 seconds without an answer; later rechecks keep the last status (`#514`).

## v2.11.1 - 2026-11-27

> 📣 CodeWalk 2.11.1 fixes the Android release build that kept 2.11.0 from being published, so it is the first published 2.11 release and ships everything from 2.11.0: Flutter 3.50.1, crisp Linux high-DPI circles, smooth desktop animations and the sub-agent capsule glow.

### Build & release

- Updates the Android Gradle Plugin from 9.3.1 to 9.3.3, whose bundled lint no longer crashes on JDK 17 (`NoSuchMethodError: java.util.List.removeLast()`, Google issue 522845800). That crash failed the 2.11.0 Android release build, so 2.11.0 was never published (`#460`).

### Included from 2.11.0

- Adds a luminous sweeping border glow around the floating sub-agent and shell activity capsule whenever active sub-agents or running shells are present (`#525`).
- Replaces the indeterminate ring on in-progress task list items with a static RTL-aware double-arrow icon (`#511`).
- Restores smooth native continuous indeterminate animations across all platforms and sizes, including compact desktop rings and updater progress bars (`#510`, ADR-062).
- Upgrades the Flutter SDK from 3.47.9 to 3.50.1 (Dart 3.14.0) for crisp circles and arcs on high-DPI Linux displays, and updates the Android Gradle toolchain to Gradle 9.5.0 and KGP 2.4.20 (`#509`).

## v2.11.0 - 2026-11-27

> 📣 CodeWalk 2.11.0 upgrades to Flutter 3.50.1 to fix jagged circles on Linux high-DPI screens, restores smooth indeterminate animations on desktop, adds a sweeping glow to the active sub-agent/shell capsule, and updates the in-progress task icon.

### Sessions & activity indicators

- Adds a luminous sweeping border glow around the floating sub-agent and shell activity capsule whenever active sub-agents or running shells are present (`#525`). The animation pauses automatically with `TickerMode`, disappears when the count drops to zero or the connection becomes stale, and falls back to a static primary outline under reduced motion.
- Replaces the indeterminate ring on in-progress task list items (both the collapsed header and expanded rows) with a static RTL-aware double-arrow icon (`#511`).
- Restores smooth native continuous indeterminate animations across all platforms and sizes, including compact desktop rings and updater progress bars (`#510`, ADR-062). Reduced motion continues to show static indicators with zero scheduled frames.

### Platform & rendering

- Upgrades the Flutter SDK from 3.47.9 to 3.50.1 (Dart 3.14.0) to bring in Linux Impeller MSAA rendering fixes for crisp circles and arcs on high-DPI Linux displays (`#509`).
- Updates the Android Gradle toolchain (Gradle 9.5.0, AGP 9.3.1, KGP 2.4.20) to meet Flutter 3.50.1 requirements (`#509`).

## v2.10.0 - 2026-11-27

> 📣 CodeWalk 2.10.0 reworks the model picker: models ordered and searched like the official OpenCode clients, older releases out of the way, effort-level icons, favorites by long press on phones, a shorter auto-approve switch and short model names in the composer chip.

### Model picker

- Lists Favorites, then Recent, then each provider's models, every model once (`#515`). Providers follow the official Web client's order (OpenCode Go, OpenCode, Anthropic, GitHub Copilot, OpenAI, Google, OpenRouter, Vercel), then the rest by name; inside a provider free models come first, then the newest release.
- Keeps only the newest release of each model family in the list; older releases and the same model in other regions at the same date stay one search away, and favorites, recents and the current model always show (`#515`). Retired models leave the picker and `mod+m` unless the session runs them.
- Ranks search results in one list, best match first, with each row naming its provider; case, punctuation and spacing no longer matter, so "gpt 6" finds "GPT-6.2" and "githubcopilot" finds GitHub Copilot (`#515`).
- Writes the variant choice that leaves the effort to the server as "Auto" in every language, like the variant names beside it (`#517`), and shows an effort-level icon before each known level in the open variant menu (`#526`).
- On phones and narrow windows the favorite star leaves the row: a long press adds or removes a favorite, a yellow bar marks favorites, and a short toast confirms (`#516`). A screen reader gets the same action; wider windows keep the star.
- Titles the permission switch simply "Auto-approve" in each language, without the server explanation below it (`#518`); errors and the count of waiting requests still show.

### Composer

- Shortens long model names in the composer's chip only, such as "Claude Opus 5.5" to "Opus 5.5", "GPT-6.2 Sol" to "6.2 Sol" and "DeepSeek V4 Pro" to "DS V4 Pro", and shows a no-cost icon in place of "Free" (`#524`). The tooltip, the screen reader, search and the picker keep the full name.

## v2.9.0 - 2026-11-26

> 📣 CodeWalk 2.9.0 smooths the composer and the return to the app: waiting messages sit at the end of the conversation, the mic takes the idle Send's place on phones, shell commands leave the status bar, and coming back no longer flashes a reconnect.

### Composer and waiting messages

- Shows each message the server holds but has not delivered yet, queued, steering or from another client, as a bubble pinned at the end of the conversation instead of a bar stuck above the composer (`#502`). Its fill is fainter and slowly breathes until delivery (held still with reduced motion), then it becomes an ordinary message in the place history gives it, after everything that arrived while it waited. By design, a waiting message offers no Cancel; sends that failed or are not confirmed keep their Check again line.
- On phones and small windows that can dictate, the mic stands in the idle Send's place and slides back beside Send as soon as there is something to send or work resumes, without ending a dictation (`#501`). Desktop windows keep the idle check, its double-tap Continue and the delivery choice.
- Keeps shell commands out of the composer status bar (`#521`); the timeline and the sub-agents and shells capsule already show them, and the bar reports what came before.

### Returning to the app

- Keeps the event stream when the app comes back after a short trip away, as the official OpenCode client does: a stream that heard from the server, its 15-second heartbeat included, within the last 20 seconds is not reconnected, and a network change still reconnects at once (`#503`).
- For up to 7 seconds after a return, a conversation that was live hides a reconnect that is still settling: no reconnecting label, no hourglass, and the field, attachments, mic, Send and the model picker keep working. A message sent meanwhile is kept and goes out as soon as the conversation is current again, then waits pinned at the end until the conversation shows it; if the refreshed conversation has a staged revert, the draft stays in the field until you tap Send again. A model or agent pick is applied as soon as the connection is back. A server confirmed offline ends the grace at once, and the menu's server alert now waits the same 7 seconds.

## v2.8.0 - 2026-11-25

> 📣 CodeWalk 2.8.0 refines the conversation timeline: user bubbles shrink to fit their text, context compaction becomes a quiet centered divider, and an optional tokens-per-second chip shows each finished turn's speed.

### Timeline and messages

- Shrinks user message bubbles horizontally to fit their content (`#500`), capped at `min(640, 85% of the lane)` with no wide minimum width, while keeping a 48 dp tap target and right alignment on phone and desktop.
- Renders automatic and manual context compaction as one centered hairline divider (`#520`): a spinner while it runs, **Context compacted** collapsed until tapped to reveal the summary and optional token counts, an interrupted state, and an error state with bounded, redacted details instead of a bulky "Details" card.
- Adds an optional **Tokens per second** switch to the chat's **Display** menu (`#499`, off by default). When on, each completed turn's final answer shows a discreet `tok/s` chip beside its elapsed time, in live and history views, using the official OpenCode turn formula over every step; the message details gain a Speed row. Turns still running, failed, interrupted, partially loaded, or without streaming timestamps show no rate rather than an estimate.

## v2.7.0 - 2026-11-25

> 📣 CodeWalk 2.7.0 polishes the sidebar and tab strip: removes the Filter menu and local hide, omits unknown ownership labels, caps Recent sessions to 2 per open project, highlights selected sessions with a subtle fill, and keeps clicked tabs in place.

### Cleaner sidebar & project drawer

- Removes the sidebar **Filter** button along with legacy filter, sort, and local Hide/Unhide controls and storage (`#513`), keeping session search, project pins, and tolerant parsing of legacy workspace preferences intact.
- Omits the `"Unknown ownership"` subtitle from sidebar session rows whenever session ownership is unproven, stale, or expired (`#508`), while preserving ownership labels for future harnesses that prove ownership.
- Replaces the fixed 5-session global cap in **Recent sessions** with a per-open-project limit of up to 2 root sessions per open project (`#512`), keeping attention-first ordering and deduplication before slot counting.
- Reserves the start-edge accent bar exclusively for selected project headers and highlights the active session row (in both the project list and **Recent sessions**) with a subtle theme-consistent surface fill in light and dark modes (`#523`), fixing live same-project selection updates on desktop without remounting row controls or dropping keyboard focus.

### Stable session tab strip

- Stops clicking a tab from promoting it to the front of its project group (`#498`), keeping displayed tab order and close-neighbour handover consistent across selection changes.
- Leaves the horizontal tab strip scroll offset untouched when clicking an already-visible tab, while still scrolling clipped or off-screen tabs minimally into view across both LTR and RTL layouts.

## v2.6.0 - 2026-11-24

> 📣 CodeWalk 2.6.0 hardens large and long-lived OpenCode v2 sessions with adaptive history paging, bounded tool results and error messages, automatic repair budget recovery, and smooth viewport backfill.

### Large & long-lived session resilience

- Lowers live hydration and older-history paging to 20 native messages per page and automatically halves the requested page size down to 1 whenever a response exceeds the HTTP body limit or projection budget, preventing large conversations from degrading with a false "could not keep session up to date" banner.
- Adds a bounded post-layout timeline backfill probe (up to 9 additional older pages while following a short viewport) so conversations with compact or folded rows fill the screen smoothly without losing follow mode or marking jump-to-latest.
- Preserves resident older history, pagination cursors, and untrimmed window state across overlapping tail re-hydrations, and replaces stale disjoint windows cleanly when reconnecting after many new messages.
- Isolates routine child-session and manual refreshes from the per-generation error-repair strike counter, resets the repair budget after a 30-second healthy cooldown or a clean settled turn, skips validated pre-hydration no-op streaming tool-input frames, and clears any sticky degraded status once a live snapshot arrives.

### Bounded tool inputs, outputs, and error messages

- Replaces atomic rejection of oversized tool inputs, outputs (>64 KiB JSON-escaped, 4,096 nodes, or 128 output parts), and tool/compaction error messages (>8 KiB) with bounded, redacted prefixes that keep primary target keys (`command`, `path`, `filePath`, `pattern`, `url`, `query`, `name`, `header`) first and redact credentials against the full source text before cutting.
- Labels client-shortened tool outputs and error messages clearly inside the tool details dialog across all 14 locales while keeping single-message budget overflow and malformed payloads fail-closed.

## v2.5.0 - 2026-11-23

> 📣 CodeWalk 2.5.0 brings back the top-pinned visual session task list with distinct collapsed and expanded views, an animated progress bar, a Display menu toggle, and clean OpenCode v2 structured plan integration.

### Top-pinned visual session task list

- Adds a read-only task list panel pinned at the top of live conversations with distinct collapsed and expanded views over a shared full-width animated progress bar: collapsed shows the active task and count-first summary (`2/5 Title` on phones, `Task 2/5 · Title` on wide screens) plus a `+N` badge for parallel tasks; expanded shows `Tasks (N)`, `completed/total`, optional cancelled and parallel badges, and a bounded scrollable task list that auto-scrolls to the active item.
- Keeps the current turn's task list visible during execution and after the turn ends (including at 100% completed or cancelled) until you send a new message, while keeping it visible across permission approvals and question forms within the same turn.
- Restores the surviving earlier turn's task list during staged Undo and brings back the newer list on Redo, and recovers older current-turn plans when loading older conversation history.
- Adds a persisted **Task list** toggle in the workspace **Display** menu (enabled by default), persists collapsed state across restarts, automatically collapses on compact viewports while the software keyboard is open without altering your preference, and supports all 14 locales, RTL layouts, 2x text scaling, reduced motion, and screen-reader announcements.

### Clean timeline & harness-neutral OpenCode v2 plan projection

- Derives OpenCode v2 plans directly from completed `todowrite` tool calls (supporting both `experimental.todo` config and `OPENCODE_FLAGS=todo`) with strict input size bounds, UTF-16 surrogate checks, and credential redaction.
- Hides structured plan tool calls (`todowrite` / `todoread`) from the live and history timelines, activity stretches, composer status, and conversation search.
- Exposes structured plans and the `plan.observe` capability through canonical `codewalk_core` types so future harnesses (Codex, Claude Code, Muse, Grok) share the same panel seamlessly.

## v2.4.0 - 2026-11-22

> 📣 CodeWalk 2.4.0 makes Markdown links clickable across chats, notices, and subagent reports, renders background shell completion results cleanly instead of raw XML, and aligns OpenCode event handling with the official v2.3+ Web client.

### Clickable Markdown links

- Tapping Markdown links and bare URLs (`http`, `https`, `//`, `www.`, `mailto:`) inside live and read-only history timelines — including assistant and user messages, expanded reasoning, light notices, and subagent replies — now opens them externally in the browser or default handler.
- Validates link schemes before launch so unsafe or relative links (`javascript:`, `file:`, `data:`, local paths) never execute and show a localized **Unable to open link** message.
- Moves the collapse tap target of expanded rich light notices onto the leading icon so tapping links or selecting text inside an expanded note works without collapsing it.

### Background shell results & shell status handling

- Parses background shell completion messages (`<shell ...>` and OpenCode 2.3+ `<background-result kind="shell" ...>`) into compact single-line shell rows with command text, exit/timeout/killed/interrupted badges, and full credential-redacted output in the details dialog.
- Folds background shell reports into activity stretches as commands, enriches matching background shell entries in the robot capsule with their terminal outcome and output, and suppresses duplicate echoes of user `!` shell runs.
- Strips host `PID:` and capture-file lines from background/interrupted shell output, projects `Command cancelled` / interrupted shell failures as interrupted, and supports `killed` / `signal` facts plus legacy `bash`, `apply_patch`, and `task` tool names.

### Official OpenCode Web client event parity

- Handles OpenCode 2.3+ stream and history events cleanly: `session.step.first-token`, `session.skill.activated` (quiet skill note), `session.moved` (live directory update, move notice, and automatic model/agent catalog refresh), `session.archived` / `session.unarchived`, `worktree.updated` / `worktree.resolved`, and `idle` direct error cards.
- Refreshes location model/agent catalogs on `integration.updated`, `config.updated`, `credential.updated`, and `credential.switched` events, and triggers a bounded state repair if execution finishes while a tool call is still open in streaming/pending state.
- Unwraps `<background-result>` (subagent and other background jobs), `<system-update>`, and `<fork-notice>` envelopes cleanly and maps OpenCode 2.3+ provider limit errors (`free-limit`, `go-limit`, `budget-limit`, `model-budget-limit`) to quota error cards.

## v2.3.0 - 2026-11-22

> 📣 CodeWalk 2.3.0 upgrades the Android updater to a native PackageInstaller session for unattended self-updates on Android 12+, keeps downloaded APKs cached across restarts with a drawer quick-install tile, and cleans up the workspace hamburger badge.

### Unattended Android self-updates & post-update notification

- Replaces the external file-opener handoff in the Android updater with a native `PackageInstaller` session (`MODE_FULL_INSTALL`) that uses `USER_ACTION_NOT_REQUIRED` and `UPDATE_PACKAGES_WITHOUT_USER_ACTION` on Android 12+ (API 31+) to install verified updates without a confirmation prompt whenever the OS permits.
- Automatically launches the native confirmation screen when Android returns `STATUS_PENDING_USER_ACTION`, and returns cleanly to **Install** (`ready`) without an error banner if the confirmation dialog is cancelled (`STATUS_FAILURE_ABORTED`).
- On Android 8+ (API 26+), checks `canRequestPackageInstalls()` before creating a session and opens the system **Install unknown apps** settings screen for CodeWalk if needed, continuing directly into the installation when granted on return.
- Posts a local notification after a CodeWalk-initiated self-update replaces the app (`ACTION_MY_PACKAGE_REPLACED` gated by a private 24-hour update marker, never firing on external or ADB installs) so CodeWalk can be reopened in one tap.

### Persistent cached APK & workspace update reminder

- Stores downloaded verified Android APKs in persistent non-backed-up storage (`noBackupFilesDir/updates`) with a metadata sidecar so a postponed or interrupted installation survives the 24-hour partial cleanup and app restarts without re-downloading.
- Displays a download/update icon on the workspace hamburger button and a one-tap quick-install notice at the top of the navigation drawer whenever a verified update is cached on disk (or a new release is available).
- Excludes child/sub-agent sessions, hidden sessions, and unread replies older than 1 hour from the workspace hamburger badge, and renders active alert dots filled instead of hollow.

## v2.2.0 - 2026-11-21

> 📣 CodeWalk 2.2.0 brings the circular context-usage knob and session usage details back to the workspace toolbar — pinned by default beside New Chat, with token breakdown, cumulative session cost, and a one-tap Compact now action.

### Context usage knob & toolbar pinning

- Adds a circular context-usage ring button to the workspace AppBar, pinned by default immediately to the left of **New Chat** (with the AppBar pin cap raised from 3 to 4).
- Existing installations migrate once to include the context-usage knob beside **New Chat**, and unpinning or re-pinning it from the `⋮` overflow menu persists cleanly across restarts.
- Stays hidden from the toolbar when no live session is active or the connected harness exposes no usage capabilities, while remaining listed in the overflow menu so pinning stays accessible.

### Session usage details & compaction

- Opens a popover on wide layouts and a modal sheet or dialog on compact layouts showing live context occupancy (`used / limit` and percentage), input/output/reasoning/cache token breakdown, and cumulative session cost.
- Follows the OpenCode 2 usage contract: context occupancy tracks the latest assistant step after the last completed compaction and before any staged revert boundary, never showing unknown or untouched values as zero.
- Includes a full-width **Compact now** action inside the details panel whenever the active session supports compaction, alongside an honest notice when a harness does not expose remaining external quota windows.

## v2.1.1 - 2026-11-20

> 📣 CodeWalk 2.1.1 fixes image attachments on sessions using the default or agent model: images now go inline to the model, and images sent as files preview from your device instead of showing "Preview unavailable".

### Fixes

- Sessions without a model of their own now read the input capabilities of the model the server actually runs (the agent's model or the location default), instead of failing to match its display name.
- Images are sent inline unless the active model declares it cannot read images, matching OpenCode's default text and image input. PDFs still require declared PDF support, and the composer now marks undeclared PDFs as uploaded files.
- Attachments sent as server files record their size and SHA-256, so the device that sent them previews its own local copy in the timeline. Messages sent by earlier versions keep showing the unavailable card.

## v2.1.0 - 2026-11-20

> 📣 CodeWalk 2.1.0 adds composer and timeline attachments — attach images, files, PDFs, audio, and GPS or manual coordinates from the `+` button, and view image lightboxes, documents, an inline audio player with scrubber, and clickable map cards right in the conversation.

### Composer attachments (`+` button)

- Tap the dedicated `+` button in the live session composer or new-chat workspace draft to attach **Image**, **File** (including PDF and UTF-8 text), **Audio**, or **Location** (current GPS coordinates or manual latitude/longitude with an optional label), with a staged attachment strip showing thumbnails, file sizes, model modality hints, and removal controls before sending.
- Follows the official OpenCode 2 attachment contract: PNG, JPEG, GIF, WebP (when the active model advertises image input), PDF (when the active model advertises PDF input), and UTF-8 text files (`<= 256 KiB`) send inline via `files[]` (`<= 20 MiB`), while larger or non-native files and audio stream via `POST /api/experimental/fs/write` to a strictly confined server temporary upload directory (`<= 100 MiB`).
- Pending and uncertain sends spill large sealed attachment payloads out-of-band into a content-addressed store verified by SHA-256 and byte length, replay without re-uploading, and preserve both clean prompt text and staged attachment chips on Take Back.

### Timeline attachments

- User messages render a unified attachment strip in both live sessions and older history, negotiating `X-OpenCode-Capabilities: experimental-media-uri` (`GET /api/experimental/media/:hash`) with automatic headerless fallback and a 256 MiB local content-addressed LRU cache.
- **Images:** Bounded thumbnail previews with a `> 25 MP` pixel-area guard on fetched bytes and a tap-to-zoom `InteractiveViewer` fullscreen lightbox.
- **Files & PDFs:** Metadata cards opening app-owned cached bytes in the platform viewer.
- **Audio:** Inline audio player cards with play/pause, interactive `Slider` scrubber, and `m:ss` duration clock.
- **Locations:** Clickable geographic cards opening the user's maps app via allowlisted numeric `geo:` or OpenStreetMap HTTPS links, with coordinate copy fallback.

## v2.0.0 - 2026-11-19

> 📣 CodeWalk 2.0.0 is now stable for Android, Linux (x64 & ARM64), Windows (x64), and macOS (Apple Silicon) — built fresh for OpenCode 2 with compact timelines, subagent + shell capsule, workspace tabs, QR pairing, and verified in-app updates.

### Built fresh for OpenCode 2

- New CodeWalk 2 native architecture connecting directly to OpenCode 2 servers with multi-server profiles, QR code and deep-link pairing, live SSE event streaming, older-history paging, offline draft persistence, and automatic network reconnect.
- Responsive Material 3 workspace across mobile and desktop with dynamic color, customizable palettes, browser-style session tabs with per-project icons, integrated desktop title bar on Linux, keyboard navigation, and model/agent/variant selection.

### Compact timeline & unified activity capsule

- Tool calls, shell runs, and reasoning render as clean single-line rows that auto-compact into one expandable summary once the assistant replies, while intermediate assistant text remains permanently visible in both live chat and history.
- The floating robot capsule tracks both active and completed subagents and live shell commands together, with bounded, credential-redacted paged output and direct Stop support when the server allows it.

### Installers, platforms & migration

- Ships signed Android arm64 APK, Linux x64 and ARM64 bundles, Windows x64 zip (ARM64 runs x64 under emulation), and macOS Apple Silicon (ARM64) app bundle.
- One-command desktop installers (`install.sh` and `install.ps1`) default to CodeWalk 2 stable, protect existing CodeWalk 1 installations until `CODEWALK_MIGRATION=accept-v2` is passed, keep `CODEWALK_CHANNEL=v1` to stay on CodeWalk 1, and graduate existing Linux beta installations to stable automatically.
- In-app verified updates run on Android and managed Linux installations; Windows and macOS update through the desktop installer scripts. Unsigned Windows and ad-hoc signed macOS builds may prompt SmartScreen or Gatekeeper on first run.

## v1.265.0 - 2026-10-01

> 📣 Fixed desktop code editor right-click crashes. Clipboard menus now open reliably while preserving mobile selection, read-only behavior, and light and dark themes.

- fix(editor): prevent desktop context menu crashes and own toolbar lifecycle
- docs(chat): describe empty-send continue, dialog save shortcuts, and active task summaries

## v1.264.0 - 2026-09-30

> 📣 Double-tap an idle, empty Send button to send continue. Save with Ctrl+S or Cmd+S from anywhere in the editor dialog, and see the current task in collapsed task lists.

- feat(chat): add empty-send continue gesture, dialog-wide save, and active task summaries
- docs(chat): document project icons, JSONC editing, and code scrollbar behavior

## v1.263.0 - 2026-09-30

> 📣 CodeWalk now shows project icons in the top bar, highlights JSONC comments in the native editor, and adds accessible horizontal scrollbars to long code blocks.

- fix(chat): keep code scrollbars clear of mobile safe-area insets
- feat(chat): show project icons, highlight JSONC, and add accessible code scrollbars

## v1.262.1 - 2026-09-30

- fix(tabs): soften the recent sessions section heading
- docs(tabs): describe recent-session menu and guarded project picker

## v1.262.0 - 2026-09-30

> 📣 Switch between a project's recent sessions directly from its tab menu, with clear status indicators and quick access to more conversations.

- fix(tabs): guard project picker navigation and root session scopes
- chore: align Flutter lockfile and remove obsolete todo notes
- feat(tabs): switch recent project sessions from the context menu (#222)
- docs(tabs): document menu dismissal and responsive footer

## v1.261.1 - 2026-09-30

- fix(tabs): dismiss context menus on switch and balance mobile actions
- docs(tabs): describe grouped accessible context actions

## v1.261.0 - 2026-09-30

> 📣 Session tab actions are now grouped into a compact, accessible icon menu with clearer keyboard, mouse, and touch navigation.

- fix(tabs): respect popup safe-area width when wrapping actions
- feat(tabs): group context actions into an accessible icon menu (#221)
- docs(updates): describe announcement history and archive contract

## v1.260.0 - 2026-09-29

> 📣 Catch up on announcements from the releases you skipped, and revisit recent announcements and changelogs anytime in Settings > About.

- fix(updates): retain pending news offline and detect legacy installs
- feat(updates): preserve missed announcements and release history
- docs: update project guidance and issue status
- fix(test): harden suite reliability and coverage gates
- docs(chat): describe Mermaid theme limits and rounded tables

## v1.259.0 - 2026-09-29

> 📣 Assistant replies now render Mermaid diagrams more clearly across light and dark themes, with rounded Markdown tables and more legible headers.

- fix(chat): guarantee Mermaid contrast and reuse theme style
- feat(chat): theme Mermaid and style Markdown tables
- docs: mark issue 213 closed
- Merge remote-tracking branch 'origin/main'
- docs(tabs): describe contrast-aware project palettes
- fix(tabs): choose palette ink by surface contrast
- fix(tabs): preserve dark palette foregrounds
- fix(tabs): show project palettes in light themes
- docs(todo): mark project tab colors issue closed
- docs(tabs): describe accent-aware project palettes
- Merge remote-tracking branch 'origin/main'
- fix(tabs): retain hue for dark project artwork
- fix(tabs): prefer icon accent colors over dark outlines
- docs: describe project icon colors in session tabs

## v1.258.2 - 2026-09-27

- fix(tabs): choose palette ink by surface contrast
- fix(tabs): preserve dark palette foregrounds
- fix(tabs): show project palettes in light themes

## v1.258.1 - 2026-09-27

- fix(tabs): retain hue for dark project artwork
- fix(tabs): prefer icon accent colors over dark outlines

## v1.258.0 - 2026-09-27

> 📣 Session tabs now pick up a subtle color palette from project icons. You can turn this off in Settings > Appearance.

- fix(tabs): preserve contrast and guard palette lifecycle races
- feat(tabs): tint session tabs from project icon colors
- docs: describe refined Settings and unified server selection

## v1.257.0 - 2026-09-26

> 📣 Settings now has a cleaner Refined look and unified server selection. Sherpa speech recognition is presented without experimental warnings.

- feat(settings): unify server selection and simplify refined surfaces
- docs: confirm rate-limit release validation
- docs: describe rate-limit windows and visible sidebar refresh

## v1.256.0 - 2026-09-26

> 📣 Rate limits now refresh automatically in the visible desktop sidebar. Codex labels reflect actual usage windows, and xAI shows Pace when billing-period timing is available.

- docs: record closure of the released workspace flow
- fix(quota): keep sidebar refresh mounted and clear invalid snapshots
- fix(quota): use actual usage windows and refresh the visible desktop sidebar
- docs: describe unified project navigation and drive-root handling

## v1.255.0 - 2026-09-26

> 📣 Open projects faster with unified fuzzy search. Desktop sidebars resize and hide instantly, essential controls remain accessible, and Settings no longer leaves inactive chat tabs on screen.

- fix(files): reuse canonical drive-root paths for chat links and read fallbacks
- fix(paths): keep drive-root consumers consistent across workspace operations
- fix(workspace): preserve Windows drive roots and UNC project paths
- fix(workspace): guard picker scope and fit panes within the viewport
- feat(workspace): unify project search and restore responsive desktop navigation
- docs(agents): document Workmanager isolation in Linux tests
- test(feedback): avoid Android worker setup in platform-neutral suite
- docs: describe resident speech models and Android download recovery

## v1.254.0 - 2026-09-25

> 📣 Offline voice input now keeps your last-used model in memory for faster repeat recordings. Enabled by default, with one model at a time and an option to turn it off in Settings.

- fix(speech): keep Android model extraction isolate-safe and log failures
- build(android): align Gradle and Kotlin plugins with Flutter
- fix(speech): stage Sherpa downloads and isolate session cleanup
- feat(speech): retain one on-device model between recordings

## v1.253.0 - 2026-09-25

> 📣 Offline speech just got better: Nemotron 3.5 and downloadable on-device models now work on Android, with downloads continuing as you navigate.

- feat(speech): keep model download progress across settings navigation
- feat(speech): enable downloadable on-device STT on Android
- feat(speech): add downloadable Nemotron 3.5 streaming STT
- docs: refresh OpenCode config, server, and web anchors
- fix(speech): show offline STT before the mic is stopped

## v1.252.0 - 2026-09-21

> 📣 Simplified assistant work groups: completed tool activity now collapses into a single expandable header with no inner preview panel.

- docs(agents): clarify ANNOUNCE text is in English
- fix(chat): collapse assistant work into simple header-only group, drop bounded preview panel

## v1.251.0 - 2026-09-21

> 📣 Lateral desktop agora mostra contexto/custo junto com Cotas.

- docs(#199): full context-usage mirror in desktop utility pane
- fix(desktop): include provider catalog signature in context-usage keys (#199)
- feat(desktop): mirror full context-usage section in utility pane (#199)
- docs(behavior): settled answer visible without tab switch despite stale REST

## v1.250.0 - 2026-09-20

> 📣 Responses now appear instantly, no more stuck on reasoning, no need to switch tabs.

- fix(chat): stamp settlement on duplicate session.idle for background sessions
- fix(chat): require responding equality for timeline cache reuse
- fix(chat): unify REST stale-busy guard on latest-tail with session.idle settlement

## v1.249.0 - 2026-09-20

> 📣 News update: full changelog in About, plus quick links to Changelog and our Telegram group.

- fix(review): restore lockfile pins (keep CI resolution)
- fix(review): restore lockfile pins plus About-side notes assertion
- fix(review): honest landing notes behavior plus search reset on Changelog
- feat(news): More/Changelog/Our group actions plus full changelog in About
- docs: flow proposes release text upfront for user approval

## v1.248.0 - 2026-09-20

> 📣 Telegram community is live — join us at https://t.me/codewalkapp. Release notes now surface in-app under Settings What's new.

- fix(review): strip empty announcement blocks and pin multiline strip
- fix(review): address round-1 findings on news announcements
- feat(news): in-app release announcements plus Telegram community entry
- chore: sync flow step wording in AGENTS.md
- fix(settings): chain forced settings-open check behind in-flight silent check
- feat(settings): silent update check on settings open throttled to 20min

## v1.247.0 - 2026-09-20

- docs: behavior and codebase map for per-project tab grouping (#200)
- fix(tabs): defer post-switch composer clear past rebuild
- fix(tabs): clear lingering composer after real project switch
- fix(tabs): root anchor verification and hidden target draft
- fix(tabs): root scope, cross-project draft, semantics from review
- feat(tabs): group session tabs by project with per-group new-chat button
- test(chat): harden batch timing tests with linux window

## v1.246.0 - 2026-09-19

- docs(chat): composer settles on terminal frames without navigation
- test(chat): lock terminal-flush batching for tool-only steps
- fix(review): narrow terminal flush to revealable tails, guard stale onDone
- fix(chat): settle composer progress on terminal frames without navigation

## v1.245.0 - 2026-09-18

- docs(settings): describe direct option search with exact control reveal
- fix(review): order servers reveal and avoid build-time controller clear
- fix(ui): refresh terminal and settings controls and add direct option search
- docs(readme): highlight HTML replies with collapsible tag reference

## v1.244.0 - 2026-09-18

- docs(chat): describe basic HTML replies and native progress bars
- fix(review): retain invalid table content and nested progress rendering
- fix(review): preserve Markdown tables links and nested HTML math
- feat(chat): render basic HTML formatting and progress in assistant replies
- docs(adr): record interaction-frame budget for session switching (ADR-057)

## v1.243.0 - 2026-09-17

- fix(review): superseded switch bails before mutating selection state
- fix(review): capture same-session decision before policy await
- fix(review): same-session reentry keeps in-flight switch, add latest-wins test
- fix(review): guard stale switches, drop dead mirror, freeze scope
- perf(switch): write-behind session select without storage awaits
- fix(tasks): hourglass glyph for the in-progress todo

## v1.242.0 - 2026-09-17

- fix(review): exclude fake percent on static bars
- fix(review): size-aware rings, semantics, muted freeze, remaining bars
- perf(motion): bound desktop indeterminate indicators globally (ADR-056)

## v1.241.0 - 2026-09-17

- test: clear analyzer budget drift
- chore: refresh lockfile and analyzer excludes
- fix(tasks): honor reduced motion in implicit animations and cover it
- fix(tasks): restore pixel-identical spinner rendering
- perf(tasks): isolate in-progress spinner and respect reduced motion

## v1.240.0 - 2026-09-16

- fix(review): gate markdown throttle per platform and sync perf docs
- perf(chat): coalesce streaming rebuilds and duty-cycle busy sweep
- feat(mobile): seed default pinned app bar actions on fresh install

## v1.239.0 - 2026-09-13

- fix(composer): pin extras popover bottom edge to the button

## v1.238.0 - 2026-09-13

- docs(behavior): long-press quick reply opens editor directly with footer delete
- fix(composer): recheck mounted before focus after create persist
- fix(composer): guard quick-reply edit focus and clamp index after delete
- feat(composer): long-press quick reply opens editor directly with footer delete
- fix(files): stop root auto-load after failure to avoid retry loop
- fix(files): notify Files dialog on cold root load and show tree skeleton
- fix(files): refresh mobile Files dialog on expand, collapse and retry
- feat(composer): raise extras popover cap to 6 rows

## v1.237.0 - 2026-09-13

- docs: Lote A behavior (floating extras, agent-menu auto-approve, Attach)
- fix(composer): stale empty-query loads no longer clobber extras overlay
- fix(composer): review r1 findings on Lote A overlays
- feat(composer): floating extras overlay, auto-approve in agent menu, short Attach label

## v1.236.1 - 2026-09-13

- test(terminal): cover ignored resize under the keyboard
- fix(terminal): preserve persisted height while the IME owns the panel
- fix(terminal): keep extra keys above the IME on the inline panel
- Docs: close flow issues only after release CI is green

## v1.236.0 - 2026-09-13

- Docs: AMOLED tab indicator + terminal extra keys shrink-first row
- Fix AMOLED tab selection + terminal extra keys single row

## v1.235.0 - 2026-09-13

- Docs: timeline visuals use dialog details, borderless bubbles, elapsed chip
- Review fix: markdown stylesheet cache tracks color scheme
- Review fixes round 2: test key, cache axes, dialog context, scroll
- Review fixes: chip touch target, dialog ripple and insets, cache keys
- Chat timeline visuals: borderless assistant bubbles, tool details dialog, elapsed chip

## v1.234.0 - 2026-09-12

- fix(files): dispose Quick Open controller on dialog unmount
- feat(quota): add xAI, DeepSeek, and ClinePass OpenCode shell probes
- fix(i18n): add missing useTailscaleWebOsLevel to 12 locales

## v1.233.0 - 2026-09-12

- docs: record solid UX fixes for search, quota, export, and tabs
- fix(export): keep indic combining marks and truncate filenames on runes
- chore(i18n): sync arb_strings with translated tab-switcher copy
- fix(test): allow extra time for event-feedback independence case
- fix(test): look up Material Symbols expand icons in quota group row
- fix(i18n): translate session tab switcher strings in 13 locales
- fix(chat): restart completed-todo hide timer and clamp in-progress scroll
- fix(quota): expose expand/collapse semantics and use Symbols icons
- feat(chat): add copy action to block LaTeX math headers
- fix(tabs): show preset and project icons in the Ctrl+Tab switcher
- fix(i18n): format untitled session dates with the active locale
- fix(chat): detect Windows file paths on every client OS
- fix(export): keep non-latin letters in session export filenames
- fix(chat): close timeline search on Escape and step results with Enter/F3
- fix(files): dispose Quick Open controller and ignore late search updates
- fix(quota): stop logging from popup rebuilds and eager fetch summaries
- fix(quota): use semantic success color for healthy usage bars
- fix(chat): show fallback when attachment image decode or load fails
- fix(chat): do not treat incidental 429 digits as rate limit
- docs: tmp-full and format-churn pitfalls

## v1.232.0 - 2026-09-11

- docs: utility-pane quota mirror and collapsible shortcuts (#166, #165)
- fix(test): assert post-reload state in quota race test (#166)
- fix(review): quota server-switch generation guard, toggle semantics, ADR-029 mirror (#166, #165)
- feat(chat): mirror quota in desktop utility pane and collapsible shortcuts (#166, #165)

## v1.231.0 - 2026-09-11

- docs: document browser-style Ctrl+Tab session tab switcher (#171)
- fix(review): single-step no-selection anchor and repeat consume (#171)
- fix(review): scope custom bindings to Ctrl overlay, draft MRU anchor, overlay guards (#171)
- feat(tabs): browser-style Ctrl+Tab session tab switcher (MRU overlay, #171)

## v1.230.0 - 2026-09-10

- fix(review): rename-over-replace cache writes with unique temps and rollback tests
- fix(review): atomic cache writes, corruption-only deletion and user-data ceiling naming
- fix(review): platform-wide prefs ceiling, robust cache reads and user-data routing
- fix(android): cure any oversized prefs value and route provider catalogs to the file store
- fix(review): align drop and clipboard rejection feedback
- fix(review): bound unknown-size attachment reads and per-family draft purge
- fix(android): contain composer-draft attachment giants and extend startup cure
- docs: record anchor-stable timeline ordering behavior (#179)
- fix(review): round-2 corrections for anchor ordering (#179)
- fix(review): judge-approved corrections for anchor ordering (#179)
- fix(chat): stable anchor-based timeline ordering for late echoes (#179)

## v1.229.0 - 2026-09-10

- docs: record OOM cure in ADR-016, BEHAVIOR and CODEBASE
- fix(review): keep legacy selection fallback when blob write is refused
- fix(review): close prefs-bypass, stale-memory and UTF-8 gaps in OOM cure
- fix(android): cure startup OOM from oversized prefs payloads with size ceilings
- Announce browser availability via codewalk.verseles.com (+ --cors note)
- Deploy web contínuo na main via Wrangler (Cloudflare Pages)
- Hide Tailscale peer/auth panel on web edit flow (reviewer loop)
- Revert ineffective web auto-reconnect (reviewer loop)
- Attempt web auto-reconnect on return from background
- Web add-server: OS-level Tailscale note instead of toggle, hide OAuth
- Add web startup loader (spinner removed on flutter-first-frame)
- Fix web gray messages: guard Platform.isWindows with kIsWeb in FilePathDetector

## v1.228.0 - 2026-09-07

- docs: record variant dismiss no-op and selection blob persistence
- fix(review): close check-to-queue window and guard direct persists
- fix(review): harden blob persist ordering and retry bounds
- fix(review): close selection persistence races flagged on 1678f033
- perf(desktop): root-cause jank fixes for composer menus, tabs and context switches

## v1.227.0 - 2026-09-07

- docs(behavior): document top older-history loading pill (issue #178)
- fix(review): invalidate older-history load token on session churn (issue #178)
- feat(chat): show top older-history loading pill during pagination (issue #178)

## v1.226.0 - 2026-09-06

- docs(behavior): document Tailscale login-first URL gating and cancellable save/test (issue #177)
- fix(review): scope cancel token to caller pass, guard failed-add latch, invalidate alt step-1 exits (issue #177)
- fix(server-setup): Tailscale login-first URL gating + cancellable save/test (issue #177)

## v1.225.0 - 2026-09-06

- docs: map snapshot persistence test in CODEBASE (issue #180)
- docs(comments): reference issue #180 for generic perf follow-up (was #177)
- fix(review): route snapshot-ids clear through per-scope queue (perf R2)
- fix(review): R1 perf corrections (rejected-draft guard, scope touch queue, mirror ordering)
- perf: generic cuts in I/O, CPU and RAM (health storm, snapshots, attachments, contexts)
- docs: update CODEBASE for realtime batch + attention fast-path (issue #176)

## v1.224.0 - 2026-09-05

- fix(review): flush staged draft on server scope change (issue #176)
- fix(review): flush draft before scope transitions in notification-tap (issue #176)
- fix(review): flush staged composer draft on notification-tap switch (issue #176)
- fix(review): R1 corrections for desktop jank mitigations (issue #176)
- perf(desktop): mitigate generalized jank on Linux/Windows (issue #176)
- flow update
- fix(sync): rebase fresh values onto scheduling origin (review follow-up)
- fix(sync): capture persistence origin at schedule time, explicit directory (issue follow-up)
- fix(sync): scope remote selection sync and settings push to originating context

## v1.223.1 - 2026-09-04

- docs(tabs): dialog close shares the tab-strip row (issue 167)
- refactor(tabs): hoist shared dialog close builder (issue 167)
- fix(tabs): dialog close shares the tab-strip row, slim side margins (issue 167)

## v1.223.0 - 2026-09-04

- docs(tabs): unify file editor tabs behavior and code map (issue 167)
- test(tabs): isolate file-tab close semantics assertion (issue 167)
- fix(tabs): keep close-button tap semantics and shrinkWrap hit area (issue 167)
- fix(tabs): harden dialog exits and tab a11y after review (issue 167)
- feat(tabs): unify file editor tabs with session tab strip (issue 167)

## v1.222.0 - 2026-09-04

- fix(terminal): route embedded terminal through Tailscale transport
- docs

## v1.221.1 - 2026-09-03

- fix(projects): never persist placeholder root as last project

## v1.221.0 - 2026-09-03

- feat(tailscale): setup reorder, Custom Tab login, logout, busy UX and cold-start hint
- fix(tailscale): reliable embedded login, single device identity and working probes

## v1.220.4 - 2026-09-03

- chore(android): accept Flutter migrator gradle flags
- fix(settings): restore live updates in all settings sections on Android release

## v1.220.3 - 2026-09-03

- fix(ci): build prototype macOS with CocoaPods too
- fix(ci): build macOS with CocoaPods instead of SPM
- fix(tests): install workmanager fake after singleton auto-select

## v1.220.2 - 2026-09-03

- ci: run coverage at -j 4
- fix(tests): keep settings tests hermetic under parallel load
- fix(macos): downgrade connectivity_plus to ^6.1.5

## v1.220.1 - 2026-09-03

- chore: ignore Eclipse/Buildship metadata
- feat: enable Impeller on Android and upgrade major dependencies
- fix(ci): remove unnecessary foundation import to fit analyze budget

## v1.220.0 - 2026-09-02

- fix(android): restore live UI updates in release builds

## v1.219.3 - 2026-09-01

- fix(android): disable Impeller to fix retained OpacityLayer ghosting (fixes #153, #175)

## v1.219.2 - 2026-09-01

- fix(android): ensure theme and update progress rebuild on Android (fixes #153, #175)

## v1.219.1 - 2026-08-31

- fix(app): correct Zone for WidgetsBinding and remove palliative Settings route provider (fixes #153, #175)
- chore(ci): raise analyze budget 335->337 to match current 337 infos

## v1.219.0 - 2026-08-31

- test(settings): add Selector-aware one-pump regression and align CI budget
- fix(settings): restore immediate reactivity for toggles and dropdowns (fixes #153, #175)

## v1.218.0 - 2026-08-31

- docs: update BEHAVIOR and CODEBASE for unified menus and Close project (#162, #163)
- fix: root scope close, no-snapshot rename, archive rollback and event race
- fix: address reviewer findings for unified menus and Close project
- feat: unify session context menus and add Close project (#162, #163)

## v1.217.0 - 2026-08-31

- fix(chat): preserve parent viewport when returning from subagent (fixes #172)

## v1.216.0 - 2026-08-27

- fix(settings): ensure final dispose drain and flush awaits in-flight encode (review #161)
- fix(review): address reviewer findings for #161 (dispose, cross-scope flush, isolate)
- perf(desktop): coalesce persistence and offload encode to fix jank (fixes #161)

## v1.215.1 - 2026-08-24

- fix(speech): cancel in-flight Linux mic probing when stop() arrives
- fix(speech): add multi-backend Linux microphone capture for STT

## v1.215.0 - 2026-08-22

- docs(chat): document bounded history window behavior and ADR-020 refinement (#160)
- feat(chat): bounded history window with sentinel chunked pagination (#160)

## v1.214.0 - 2026-08-22

- fix(chat): treat server+session as composer draft identity
- fix(chat): pin composer draft identity across switches and clears
- docs(adr): record Android FGS anti-regression boundary and persistence rules
- feat(chat): persist composer drafts per session across restarts

## v1.213.0 - 2026-08-21

- chore(chat): clear session-tab persistence generations on dispose
- fix(chat): retry failed flushed tab writes via generation passthrough
- fix(chat): address review findings on tab persistence and image decode
- fix(android): keep process alive in background and harden tab persistence

## v1.212.0 - 2026-08-19

- fix(chat): align slash command payload with OpenCode

## v1.211.1 - 2026-08-19

- fix(ci): use reliable Ubuntu mirror for Linux release build

## v1.211.0 - 2026-08-19

- test: scroll to Logs in settings before tapping (new tts section pushed it off-screen)
- docs: document Text to speech section, playback controls, and audio cache
- fix(tts): harden async guards found in review
- feat(tts): cache generated read-aloud audio in memory
- feat(tts): add pause/resume/stop read-aloud controls
- feat(tts): separate Text-to-Speech settings section with auto voice test
- feat(tts): localize TTS strings and flag missing saved models

## v1.210.0 - 2026-08-19

- feat(tts): add an ElevenLabs model picker with a dynamic `/v1/models` list and provider-reported character preflight
- feat(tts): add a curated NVIDIA NIM TTS model list
- fix(tts): map ElevenLabs speed to the API-valid 0.7-1.2 range

## v1.209.1 - 2026-08-18

- fix(tts): map ElevenLabs speed to the API-valid 0.7-1.2 range
- docs(codebase): map ElevenLabs and NVIDIA NIM TTS backends

## v1.209.0 - 2026-08-18

- docs(behavior): document ElevenLabs and NVIDIA NIM read-aloud providers
- test(tts): harden voice-picker race handling and lock key-save guard
- fix(tts): snapshot discovery key before the key-save write
- fix(tts): keep voice picker attached to in-flight discovery
- fix(tts): trigger remote voice discovery only on explicit submit
- fix(tts): address reviewer findings for cloud read-aloud providers
- feat(tts): add ElevenLabs and NVIDIA NIM read-aloud providers

## v1.208.0 - 2026-08-18

- fix(notifications): keep cached session title for background group summary
- fix(notifications): include session title in all OS notifications

## v1.207.0 - 2026-08-17

- fix(app): avoid rebuilding MaterialApp for unrelated settings

## v1.206.0 - 2026-08-17

- docs(behavior): document live settings updates and About update check
- fix(settings): keep settings UI live when a settings listener fails

## v1.205.0 - 2026-08-17

- fix(android): resume chat reliably and record bounded process diagnostics

## v1.204.0 - 2026-08-17

- feat(chat): add session tab draft flow

## v1.203.0 - 2026-08-17

- fix(chat): coalesce desktop persistence writes
- fix(chat): reduce desktop persistence jank

## v1.202.0 - 2026-08-16

- fix(tabs): stop inactive tabs from reserving the context-usage knob space
- feat(tabs): size session tab widths to titles between minimum and maximum

## v1.201.0 - 2026-08-16

- docs(behavior): document pending-question rehydration and view-question action
- fix(chat): drop invalidated pending-interaction loads from coalescing
- fix(chat): key pending-interaction coalescing by effective scope
- fix(chat): invalidate and coalesce pending-interaction loads per reviewer
- fix(chat): harden pending-question rehydration after review
- fix(chat): rehydrate pending question cards on session re-entry

## v1.200.2 - 2026-08-15

- fix(tts): mark aggregate completed-turn silence as non-retryable
- fix(tts): apply review corrections to Edge voice fallback
- fix(tts): recover from discontinued Edge voices and warn in settings

## v1.200.1 - 2026-08-15

- feat(settings): add search to read-aloud voice pickers

## v1.200.0 - 2026-08-15

- test(tts): pin splitter invariants and skip unspeakable chunks
- fix(tts): refine Edge TTS chunking and cancellation after re-review
- fix(tts): apply review corrections to Edge TTS error handling
- fix(tts): diagnose and recover from premature Edge TTS failures

## v1.199.3 - 2026-08-14

- fix(chat): compact inactive pinned tabs and fit the expanded selected one

## v1.199.2 - 2026-08-14

- fix(chat): restore cache-first session tab performance

## v1.199.1 - 2026-08-13

- fix(android): enable auto messaging in release

## v1.199.0 - 2026-08-13

- feat(android): add experimental auto messaging

## v1.198.0 - 2026-08-13

- feat(speech): add configurable API transcription
- fix(quota): validate OpenCode Go usage correctly
- feat(i18n): complete interface localization
- docs: sync ai-docs with latest OpenCode content
- feat(chat): customize session tab icons
- feat(chat): sync pinned session tabs
- perf(chat): replace title polling with SSE waiter
- feat(settings): clarify navigation and grouping
- fix(linux): preserve data across updates
- fix(terminal): recover Android IME-cancelled controls
- remove file
- fix(chat): support nested subagent navigation
- fix: complete queued client corrections

## v1.197.0 - 2026-08-09

- Merge pull request #126 from charleypeng/main
- fix(oauth): harden profile lifecycle and Android flow
- docs(CODEBASE): resolve merge descriptions for MainActivity
- Merge remote-tracking branch 'origin/main'
- Merge remote-tracking branch 'verseles/main'
- fix(oauth): secure Android loopback authorization
- plan: correct PR #126 Android OAuth flow
- fix(oauth): intercept the loopback redirect in the Android auth WebView
- fix(oauth): retry token exchange on transient network errors
- fix(oauth): run the Android consent flow in an in-app WebView
- feat(oauth): make PKCE flow failures self-diagnosing + add loopback probe tool
- fix(oauth): never leave the connection-test spinner hanging on OAuth failures
- fix(oauth): run in-app loopback redirect server on Android, drop flutter_appauth
- fix(oauth): use private-use URI scheme redirect on Android instead of loopback HTTP

## v1.196.2 - 2026-08-05

- fix(desktop): route integrated context usage popover

## v1.196.1 - 2026-08-04

- fix(desktop): restore integrated titlebar controls

## v1.196.0 - 2026-08-04

- fix(scope): smooth cached project transitions

## v1.195.1 - 2026-08-03

- fix(tabs): expire close snackbar

## v1.195.0 - 2026-08-02

- docs(tabs): describe refined tab behavior
- fix(tabs): restore unloaded session tabs
- fix(tabs): keep selected tab visible
- feat(tabs): refine navigation and recovery

## v1.194.0 - 2026-08-02

- docs(tabs): document gesture controls
- fix(tabs): preserve deferred and keyboard controls
- fix(tabs): expose session actions to keyboard
- feat(tabs): move session controls into tabs
- fix(tabs): limit newly opened project sessions
- fix(tabs): overlay session activity on project icons
- fix(tabs): straighten tab sides

## v1.193.0 - 2026-08-02

- fix(chat): harden block mode transitions
- fix(composer): harden external file attachments
- fix(android): harden session attention overlay
- fix(files): make autosave context-safe
- fix(files): harden duplicate and cached reloads
- fix(chat): harden subagent navigation and reconciliation
- fix(tabs): enlarge touch close targets
- fix(tabs): keep close actions accessible
- fix(desktop): preserve integrated chrome across routes
- docs(readme): add the capabilities shipped over the last two months
- docs(readme): merge the two feature lists into one written for users
- feat(chat): draft automatically when a project has no sessions

## v1.192.0 - 2026-08-01

- fix(chat): publish finished blocks while a Block-mode turn continues

## v1.191.0 - 2026-08-01

- feat(composer): attach images and PDFs by dragging or pasting
- feat(composer): show a collapse arrow while the extras popover is open
- chore(terminal): trace header control activations
- feat(terminal): acknowledge opening and fit the extra keys on narrow phones
- fix(files): honour dedicated clipboard keys in the file editor

## v1.190.0 - 2026-08-01

- fix(android): revive overlay taps, hide it in foreground, make it sizeable

## v1.189.0 - 2026-08-01

- feat(files): add undo, redo and autosave to the file editor
- fix(files): offer cut and paste in the file editor selection menu
- fix(files): give the file editor a selection toolbar

## v1.188.0 - 2026-08-01

- fix(files): revalidate file content when a tab is reopened
- feat(files): highlight every language the package ships with
- feat(files): duplicate a file from the micro file manager

## v1.187.0 - 2026-08-01

- fix(chat): stop stale payloads and subagent traffic from disturbing the timeline

## v1.186.0 - 2026-08-01

- fix(ui): refine tab silhouette, background and close affordance

## v1.185.0 - 2026-08-01

- fix(desktop): drop native registrations for the removed multi-window plugin

## v1.184.0 - 2026-08-01

- feat(desktop): remove the Bubble and Panel attention surfaces

## v1.183.0 - 2026-08-01

- feat(desktop): show the attention bubble without stealing focus
- feat(ui): give session tabs a real browser silhouette
- fix(desktop): keep window buttons flush against the trailing edge

## v1.182.0 - 2026-07-31

- fix(desktop): make the attention bubble frameless and stop focus theft

## v1.181.0 - 2026-07-31

- chore: ignore the local agent task checkpoint
- feat(desktop): move session tabs into the window title bar
- fix(ui): drop duplicated card wrappers from auxiliary sidebars

## v1.180.0 - 2026-07-30

- feat: add recent session tabs
- plan: implement recent session tabs
- delete roadmap done

## v1.179.0 - 2026-07-28

- chore(agent): [Step 3/3] Document mobile terminal extra keys
- chore(agent): [Step 2/3] Integrate mobile terminal extra keys
- chore(agent): [Step 1/3] Add mobile terminal input protocol
- plan: add mobile terminal extra keys

## v1.178.0 - 2026-07-18

- chore(agent): [Step 2/2] Document OpenCode compatibility
- chore(agent): [Step 1/2] Align OpenCode compatibility
- plan: align OpenCode v1.18.3 compatibility

## v1.177.0 - 2026-07-15

- docs: clarify OpenCode source investigation
- chore(agent): [Step 2/2] Prove and document watchdog behavior
- fix(android): publish overlay foreground readiness
- fix(android): stabilize overlay runtime matrix
- chore(agent): [Step 1/2] Bound first-frame watchdog
- plan: stabilize API 34 overlay first frame
- fix(android): launch overlay from its Dart library
- docs: constrain tester command execution
- fix(ci): preserve overlay runner shell state
- fix(ci): stabilize Android overlay instrumentation
- fix(android): guard overlay capture without BuildConfig
- chore(agent): [Step 3/3] Automate validation and document behavior
- chore(agent): [Step 2/3] Add overlay visual regression coverage
- chore(agent): [Step 1/3] Fix overlay composition and geometry
- plan: fix Android session overlay transparency

## v1.176.0 - 2026-07-13

- fix(ci): restore ADB startup for runtime matrix
- chore(agent): [Step 7/8] complete session attention integration
- chore(agent): [Step 6/8] implement desktop and iOS attention hosts
- chore(agent): [Step 5/8] implement Android overlay host and activation
- chore(agent): [Step 4/8] add reusable TTS and shared attention UI
- chore(agent): [Step 3/8] add encrypted snapshots and completion resolution
- chore(agent): [Step 2/8] add settings and attention domain state
- chore(agent): [Step 1/8] validate session attention prototypes
- fix(ci): apply compile-only Android prototype gate
- fix(ci): start ADB before Android emulator
- fix(ci): configure Android runtime jobs without APK build
- fix(ci): run Android overlay tests on Intel macOS
- fix(ci): defer Android emulator capability check
- fix(ci): accelerate Android overlay runtime tests
- fix(ci): prepare Gradle wrapper before emulator tests
- test(android): gate overlay service on API 34-36
- fix(ci): install Go in desktop prototype jobs
- fix(ci): validate prototypes on project Flutter
- fix(ci): provision prototype native toolchains
- chore(prototype): add session overlay platform gates
- plan: add cross-platform session attention overlay
- chore: remove obsolete planning files

## v1.175.0 - 2026-07-11

- chore(agent): [Step 4/5] document adaptive onboarding
- chore(agent): [Step 3/5] validate and review onboarding
- chore(agent): [Step 2/5] harden managed onboarding completion
- chore(agent): [Step 1/5] simplify first-run welcome
- plan: simplify first-run welcome

## v1.174.1 - 2026-07-11

- chore(agent): [Step 4/5] document negotiated shell file transport
- chore(agent): [Step 3/5] validate and bound shell file saves
- chore(agent): [Step 2/5] run file mutations in one shell pipeline
- chore(agent): [Step 1/5] parse official shell tool responses
- plan: harden workspace shell transport responses

## v1.174.0 - 2026-07-10

- chore(agent): [Step 4/5] document race-safe file operations
- chore(agent): [Step 3/5] validate and harden file operations
- chore(agent): [Step 2/5] add file save and delete regressions
- chore(agent): [Step 1/5] scope file mutations and reconcile deletes
- plan: fix workspace file save and delete

## v1.173.0 - 2026-07-09

- chore(agent): [Step 4/5] validate read-aloud playback UX changes
- chore(agent): [Step 3/5] document read-aloud playback UX changes
- chore(agent): [Step 2/5] add read-aloud button loading and settings shortcut
- chore(agent): [Step 1/5] preserve TTS playback across lifecycle changes
- plan: keep TTS playback across window switches

## v1.172.2 - 2026-07-08

- chore(agent): [Step 4/5] validate adaptive TTS defaults
- chore(agent): [Step 3/5] document adaptive TTS defaults
- chore(agent): [Step 2/5] wire adaptive TTS first-run defaults
- chore(agent): [Step 1/5] add adaptive TTS default resolver
- plan: adaptive TTS provider defaults

## v1.172.1 - 2026-07-08

- chore(agent): [Step 5/6] validate Edge TTS reviews
- chore(agent): [Step 4/6] document direct Edge TTS
- chore(agent): [Step 3/6] wire Edge TTS voices
- chore(agent): [Step 2/6] implement direct Edge websocket TTS
- chore(agent): [Step 1/6] add Edge TTS protocol primitives
- plan: implement direct Edge TTS

## v1.172.0 - 2026-07-08

- chore(agent): [Step 6/6] resolve cloud TTS reviews
- chore(agent): [Step 5/6] document cloud TTS
- chore(agent): [Step 4/6] wire read aloud UI
- chore(agent): [Step 3/6] add cloud TTS provider backends
- chore(agent): [Step 2/6] introduce TTS backends and audio playback
- chore(agent): [Step 1/6] add TTS provider settings and key storage
- plan: implement cloud TTS providers

## v1.171.1 - 2026-07-07

- fix(settings): default new installs to refined visual style

## v1.171.0 - 2026-07-07

- fix(docs): add refined visual layer ADR
- chore(agent): [Step 5/6] validate and document refined visual layer
- chore(agent): [Step 4/6] apply refined chat surfaces
- chore(agent): [Step 3/6] add visual style settings UI
- chore(agent): [Step 2/6] add visual style theme tokens
- chore(agent): [Step 1/6] add visual style persistence
- plan: implement CodeWalk refined visual layer

## v1.170.1 - 2026-07-07

- fix(chat): add quick-reply model routing

## v1.170.0 - 2026-07-07

- chore(agent): [Step 5/6] apply reviewer validation fixes
- chore(agent): [Step 4/6] document and localize quick-reply routing UI
- chore(agent): [Step 3/6] redesign quick-reply editor and override apply
- chore(agent): [Step 2/6] wire quick-reply selection plumbing
- chore(agent): [Step 1/6] extend canned answer routing metadata
- plan: implement quick-reply agent and thinking selection

## v1.169.0 - 2026-07-06

- chore(agent): [Step 7/8] document chat stability behavior
- chore(agent): [Step 6/8] apply reviewer chat stability fixes
- chore(agent): [Step 4/8] harden cross-stream event dedupe
- chore(agent): [Step 3/8] harden chat viewport resume ownership
- chore(agent): [Step 2/8] implement provider non-regressive refresh merge
- chore(agent): [Step 1/8] add chat stability regressions
- plan: fix chat stability regressions

## v1.168.1 - 2026-07-05

- fix(files): surface delete failure diagnostics

## v1.168.0 - 2026-07-05

- chore(agent): [Step 5/5] validate file editor delivery
- chore(agent): [Step 4/5] document file editor write support
- chore(agent): [Step 3/5] wire file editor save UX
- chore(agent): [Step 2/5] add safe file write operation
- chore(agent): [Step 1/5] add focused file editor
- plan: implement focused file editor

## v1.167.0 - 2026-07-03

- feat(project): auto-discover project icons

## v1.166.2 - 2026-07-03

- fix(project): stabilize ico project icons

## v1.166.1 - 2026-07-03

- fix(project): discover server favicons

## v1.166.0 - 2026-07-03

- docs(stt): document Windows WASAPI speech path
- fix(stt): preserve locale copy for Windows policy
- fix(stt): harden Windows capture failures
- fix(stt): route Windows voice through WASAPI
- plan: fix Windows speech-to-text crash

## v1.165.1 - 2026-07-03

- fix(sync): preserve active realtime and project contexts

## v1.165.0 - 2026-07-02

- docs(files): document shell-gated file manager
- fix(files): refresh stale file tree loads
- fix(files): close canonical root bypass
- fix(files): tighten file operation scope
- fix(files): fall back when file ops service is absent
- feat(files): add file tree management actions
- feat(files): add shell-gated file operations service
- plan: implement files micro manager

## v1.164.0 - 2026-07-02

- docs(chat): map scoped desktop rebuild selectors
- fix(chat): narrow desktop composer selection rebuilds
- plan: fix desktop composer selection stutter

## v1.163.0 - 2026-07-02

- docs: remove final plan artifact
- docs(chat): document connected model selector contract
- fix(chat): require selectable model before sending
- feat(chat): filter model selector by connected providers
- plan: dynamic connected model selector

## v1.162.0 - 2026-07-01

- docs(chat): map split reducer parts
- refactor(chat): split event reducer parts
- plan: split oversized Dart files

## v1.161.0 - 2026-07-01

- docs(agent): clarify Flutter PATH setup
- feat(data-saver): scope aggressive cellular sync
- plan: aggressive cellular data saver

## v1.160.0 - 2026-06-29

- feat(logging): add tagged task timing

## v1.159.2 - 2026-06-28

- fix(chat): restore session alerts and collapse review changes

## v1.159.1 - 2026-06-28

- feat(projects): discover app icons
- docs(agent): tune validation gates

## v1.159.0 - 2026-06-28

- feat(projects): discover per-project icons

## v1.158.0 - 2026-06-28

- fix(projects): clarify open folder flow

## v1.157.0 - 2026-06-27

- docs(web): document Cloudflare Pages deploy

## v1.156.0 - 2026-06-27

- fix(review): keep changes diff focused

## v1.155.0 - 2026-06-27

- fix(snackbar): adapt in-app toasts by viewport

## v1.154.1 - 2026-06-27

- fix(sidebar): close drawer for new chat

## v1.154.0 - 2026-06-27

- fix(sidebar): combine session filter controls (#79)

## v1.153.0 - 2026-06-26

- feat(composer): add native spell check toggle (#74)

## v1.152.0 - 2026-06-26

- fix(sidebar): lighten server header controls (#81)

## v1.151.0 - 2026-06-26

- fix(chat): preserve user-owned scroll position

## v1.150.2 - 2026-06-26

- fix(composer): keep multi-attachment part ids unique

## v1.150.1 - 2026-06-26

- fix(composer): tighten multi-attachment feedback

## v1.150.0 - 2026-06-26

- fix(composer): support multi-file attachment picks (#80)

## v1.149.0 - 2026-06-26

- fix(i18n): localize quota copy

## v1.148.3 - 2026-06-26

- test(sync): preserve resume grace health coverage
- test(sync): retry connected signal in coverage tests

## v1.148.2 - 2026-06-26

- test(sync): stabilize coverage timing checks
- fix(sync): keep resume restart quiet after background

## v1.148.1 - 2026-06-26

- fix(tailscale): recover connected status after up failure

## v1.148.0 - 2026-06-26

- fix: open embedded Tailscale login flow
- test: stabilize realtime resume grace validation

## v1.147.1 - 2026-06-25

- fix(composer): randomize across all receiving tips

## v1.147.0 - 2026-06-25

- feat(composer): expand agent prompt tips

## v1.146.0 - 2026-06-25

- docs(sync): document foreground resume grace
- fix(sync): debounce foreground resume warnings

## v1.145.0 - 2026-06-25

- fix(onboarding): unblock failed health checks

## v1.144.0 - 2026-06-25

- docs(logging): document global logging toggle
- fix(logging): recheck gate before lazy context
- fix(logging): lazy-build performance log context
- fix(logging): keep startup logging disabled by default
- fix(logging): preserve explicit diagnostic opt-ins
- feat(logging): add global logging toggle

## v1.143.0 - 2026-06-25

- fix(chat): scope inactive session events

## v1.142.0 - 2026-06-25

- fix(chat): align server status summary with health

## v1.141.1 - 2026-06-24

- fix(chat): harden fullscreen terminal restore

## v1.141.0 - 2026-06-24

- feat(chat/terminal): make maximize truly full-screen

## v1.140.0 - 2026-06-24

- feat(settings): add update release fallback
- docs(chat): document stability invariants
- fix(chat): stabilize final reveal scrolling
- fix(chat): guard assistant fallback reconciliation
- plan: issue 76 chat stability

## v1.139.0 - 2026-06-24

- feat(settings): surface CodeWalk update notice

## v1.138.1 - 2026-06-24

- Release maintenance.

## v1.138.0 - 2026-06-23

- fix(shortcuts): move agent cycling off Ctrl+J

## v1.137.0 - 2026-06-23

- fix(cache): use file-backed chat cache on native platforms

## v1.136.1 - 2026-06-23

- fix(logging): trace desktop performance bottlenecks

## v1.136.0 - 2026-06-23

- feat(logging): add opt-in performance tracing

## v1.135.0 - 2026-06-22

- fix: reduce Windows notification cleanup and STT shortcut risk

## v1.134.0 - 2026-06-22

- fix: harden message image sharing
- fix: share message images as PNG files on Windows (#55)

## v1.133.0 - 2026-06-22

- fix(notifications): focus app on notification taps

## v1.132.0 - 2026-06-20

- fix(chat): hide active block-render work runs
- feat(chat): add block response render mode (#72)

## v1.131.0 - 2026-06-20

- fix: constrain composer chip avatars
- fix: preserve composer permission hit target
- merge: integrate composer density controls
- fix: respect density in composer model controls

## v1.130.3 - 2026-06-20

- fix(sidebar): simplify recent session rows

## v1.130.2 - 2026-06-20

- fix(sidebar): align compact session actions

## v1.130.1 - 2026-06-20

- fix(sidebar): tighten recent session rows

## v1.130.0 - 2026-06-19

- fix(review): address sidebar menu findings
- feat(sidebar): add row menus and flatten session surfaces
- docs(sidebar): decide project icon discovery plan

## v1.129.0 - 2026-06-18

- fix(review): restore data saver realtime transitions
- feat: add aggressive data saver resume policy

## v1.128.0 - 2026-06-18

- fix(review): address group A release findings
- merge: integrate android cache payload hotfix
- fix(android): move chat cache payloads back to files
- docs: update behavior for group A UI changes
- feat(mobile): allow three pinned app bar actions
- fix(files): show file tree loading and retry states
- fix(chat): give session search the sidebar header
- feat(chat): grid context usage metrics
- fix(chat): widen compact context hit area

## v1.127.1 - 2026-06-17

- fix(chat): stabilize final response settlement

## v1.127.0 - 2026-06-17

- chore: remove obsolete Windows desktop build script
- Add Windows desktop build wrapper
- Stabilize final response reading viewport
- chore: refresh root docs and stale validation
- docs: prefer GitHub Issues over roadmap

## v1.126.1 - 2026-06-15

- Release maintenance for v1.126.1.
