# CodeWalk v2 — Implementation Plan

> **Status:** Reference document since 2026-11-05. The MVP was accepted on 2026-11-04 (V2-086, #321). The order of work is `ROADMAP.md`, scope lives in GitHub Issues and owner commands are in `AGENTS.md`. Here remain product intent, invariants, architecture and the decision log (§17). On 2026-10-03, `main` was at `8280ea80`, retaining the legacy reference tree; local `v1` was at `cb582cf9`, descending from its creation point `d1ed5ee9`. Reconcile live refs, Issues and publication evidence before acting; these snapshots are not checkout instructions or completion claims.
> **Inventory baseline:** repository revision `14fbf519`, CodeWalk `1.265.0+1790827338`. Legacy maintenance has since advanced; do not infer the current release or branch state from this inventory baseline.
> **Evidence snapshot:** 2026-10-02; Codex server/transport facts rechecked on 2026-10-03 against CLI/source 0.160.0 (§3.3). Upstream projects change weekly; every pinned fact below must be re-checked by the spike that owns it before code depends on it.
> **Inputs:** the research pack in `plan/` (dossiers `00`–`31` plus raw evidence folders), the historical decision round `plan/02-decisions.md`, sixteen original planner reports in `plan/helper-plans/`, and a subsequent twelve-helper readiness assessment reconciled against local evidence. Current decisions are in §2, not in the historical answers or helper proposals.
> **Language:** English (decision D12). The product discussion happened in Portuguese; decisions are recorded here in English with their intent.
> **Current MVP boundary (owner amendment, 2026-10-08):** Android/Linux only. Web/Chrome, Safari, iOS, Windows and macOS follow MVP and remain full-GA obligations. The opt-in native v1.266 cohort was published before MVP; v1 data is not migrated to v2 (owner amendment, 2026-10-23). Final stable v1.266.0 and Windows/macOS transition acceptance follow it (§9, ADR-060). This is planned scope, not completed acceptance. **Gate placement (owner amendment, 2026-10-21):** the MVP beta requires G3, G4 and the provisional G5 revision; G1, G2 and the final G5 are the first post-MVP phase, required before any other post-MVP feature, v2.1 Host work and GA (§11.6).

---

## Table of contents

0. [How to use this document](#0-how-to-use-this-document)
1. [Executive summary](#1-executive-summary)
2. [Decision record (D01–D16)](#2-decision-record-d01d16)
3. [Verified facts that shape the design](#3-verified-facts-that-shape-the-design)
4. [Non-negotiable invariants](#4-non-negotiable-invariants)
5. [Intended product behavior](#5-intended-product-behavior)
6. [Architecture](#6-architecture)
7. [Harness capability matrix](#7-harness-capability-matrix)
8. [Rewrite, reuse, discard](#8-rewrite-reuse-discard)
9. [Transition: legacy, versions, data, branches](#9-transition-legacy-versions-data-branches)
10. [Documentation and ADR plan](#10-documentation-and-adr-plan)
11. [Delivery plan: release train, gates, spikes](#11-delivery-plan-release-train-gates-spikes)
12. [Work breakdown: GitHub milestones and issues](#12-work-breakdown-github-milestones-and-issues)
13. [Testing and validation](#13-testing-and-validation)
14. [Risks and mitigations](#14-risks-and-mitigations)
15. [Assumptions, open questions, prerequisites](#15-assumptions-open-questions-prerequisites)
16. [Out of scope and deferred](#16-out-of-scope-and-deferred)
17. [Changing this plan](#17-changing-this-plan)
18. [Glossary](#18-glossary)
19. [Evidence index](#19-evidence-index)
20. [Execution start](#20-execution-start)

---

## 0. How to use this document

**Purpose.** This is the single source of intent for CodeWalk v2. Implementation details will change as spikes and real code produce evidence. To make that safe, every important rule states **why** it exists. When a detail must change, keep the intent, change the detail, and record the change (§17).

**Authority and live state.** Applicable project rules govern execution; §2 and §17 govern current product intent. Pinned official contracts and the owning spike govern upstream facts. `plan/02-decisions.md`, original helper reports and older summaries are historical inputs, not newer decisions. GitHub Issues are the canonical task tracker. This document defines scope, dependencies and acceptance; its checklist does not replace live Issue state. The orchestrator's Task Memory is its recovery mechanism, not another backlog.

**Execution boundary.** Work follows the first open line of `ROADMAP.md` under `AGENTS.md`; dependency readiness alone never makes another Issue eligible. Planning estimates are not execution units. A plan item that mentions a commit, push, installer, release or deploy does not itself authorize that action; follow the authorization already granted for the active task and applicable project rules. Technical choices that preserve decisions and invariants belong to the orchestrator; consequential changes follow §17.

**Normative words.**

- **MUST** — an invariant. Changing it requires updating this plan and, where an ADR exists, the ADR flow.
- **SHOULD** — the default. Deviating requires a short written reason in the issue or PR.
- **MAY** — an allowed option.

**Evidence tags.**

- **[V]** verified in pinned upstream source, official documentation, or this repository.
- **[H]** reported by one or more planner reports and not independently re-verified.
- **[I]** inference from verified facts.
- **[U]** unverified; the named spike owns the verification and the fallback.

**Identifiers.** Decisions `D01`–`D16`; release gates `G1`–`G5`; spikes `SP-01`…; work items `V1-xx`, `V2-xxx`, `V21-xxx`, `V22-xxx`, `V23-xxx`, `BL-xx` (backlog). Child IDs append a stable letter, such as `V2-005A`. GitHub Issues carry these IDs in their titles; retain parent IDs when splitting work.

**Reading order for a new contributor.** §1 → §2 → §4 → §6.2 (patterns) → the Issue you are taking → the sections it references.

---

## 1. Executive summary

CodeWalk v2 is a rewrite of the client on a new skeleton inside this repository. It speaks **OpenCode v2 only**; OpenCode v1 support stays with legacy CodeWalk v1. It is designed **from day one** to host several coding harnesses, even though only OpenCode ships in v2.0.

The seven key outcomes:

1. **OpenCode v2, direct.** The app connects straight to the official OpenCode v2 service (`/api/*`, pairing, one live event stream). No extra software is required for OpenCode users in v2.0.
2. **Multi-harness by design.** Ports and adapters, a canonical event model, and capability descriptors exist from the first commit. OpenCode is simply the first adapter. Five release gates (G1–G5) prevent the code from becoming "OpenCode-shaped" again, which is what happened to v1. The opt-in Android/Linux MVP beta requires G3, G4 and the provisional G5; G1, G2 and the final G5 follow it as the first post-MVP phase, before any further feature, v2.1 and GA (owner amendment, 2026-10-21).
3. **Hybrid topology (D01).** OpenCode connects directly; Codex, Claude Code, Pi, Muse, Grok, and dsh are reached through the **CodeWalk Host**, a small TypeScript/Node service on the user's machine. Codex already has a native authenticated app-server; the host remains the chosen integration route for protocol translation, continuous approvals, attention, and push. The host translates every native protocol into **one** CodeWalk protocol. Additional direct adapters require the rule in §6.12 and a separate architecture decision. The path toward "everything through the host" stays open.
4. **Release train (D02).** v2.0 OpenCode → v2.1 Host + Codex → v2.2 Claude Code + Pi → v2.3 Grok Build + Muse Code. DeepSeek Harness (`dsh`) remains experimental.
5. **"Allow all" stays ON by default (D05)** for every session, as in v1. Underneath, it approves each request **once**, like the official OpenCode clients, so agent restrictions and the user's deny rules keep working and no permanent rules are written. Users can switch a session to another mode when the harness supports it.
6. **Transition (D04).** Same application ID. An opt-in Android/Linux `v1.266.0-native.N` cohort precedes the native MVP; v2 starts clean and does not import v1 data (owner amendment, 2026-10-23); final stable v1.266.0 with the gate and full Windows/macOS installer acceptance follows MVP. Acceptance freezes routine v1 maintenance, with only that finite original-transition completion remaining. Legacy stays available; stable v2 promotion is separate GA work.
7. **Honest capabilities.** What a harness cannot do is hidden or disabled with a reason. CodeWalk never emulates missing upstream features with hidden sessions, shell scripts, or credential scraping (v1 did all three).

```mermaid
flowchart LR
  V1N["v1.266.0-native.N\nreal Android/Linux cohort"] --> MVP["v2 MVP beta: Android/Linux\nroutine v1 maintenance freezes"]
  MVP --> V1F["post-MVP stable v1.266.0\nWindows/macOS transition completion"]
  V1F --> V20["v2.0 GA\nOpenCode v2\n6 platforms"]
  MVP --> GATES["G1/G2 + final G5\nfirst post-MVP phase"]
  GATES --> V20
  V20 --> V21["v2.1\nCodeWalk Host\n+ Codex\n+ push sinks"]
  V21 --> V22["v2.2\nClaude Code\n+ Pi"]
  V22 --> V23["v2.3\nGrok Build\n+ Muse Code"]
  V23 -.-> EXP["experimental\ndsh, generic ACP"]
```

---

## 2. Decision record (D01–D16)

Each decision lists what was decided, why, what was rejected, and when to revisit it. "Product owner" refers to the user who answered the decision round.

| ID | Topic | Final decision (short) | Who decided |
|---|---|---|---|
| D01 | Connection architecture | Hybrid: OpenCode direct; Codex, Claude Code and Antigravity CLI direct over SSH (ADR-072, ADR-073 and ADR-074); CodeWalk Host translates the other harnesses; direct adapters allowed for future harness servers; path to universal gateway preserved | Product owner (option A + clauses; Codex amended 2026-12-17; Claude Code amended 2026-12-18; Antigravity amended 2026-12-21) |
| D02 | Release phases | v2.0 OpenCode only, with gates G1–G5; the Android/Linux MVP beta needs G3/G4/provisional G5 and G1/G2/final G5 follow it; v2.1 Host + Codex; v2.2 Claude + Pi; v2.3 Grok + Muse; dsh experimental; Codex ships before the Host, without G1's Claude part or G5; direct Claude Code does not wait for the Host or G5 | Product owner ("A with gates"; MVP gate placement amended 2026-10-21; Codex amended 2026-12-17; Claude Code amended 2026-12-18) |
| D03 | Rewrite strategy | New skeleton in this repo; legacy `v1` branch now; `main` retains v1 reference code until validated replacement/cutover; selective reuse | Product owner (option A); initial main contents delegated to orchestrator |
| D04 | App identity and legacy | Same app ID; real native v1.266 cohort before MVP; full stable transition after MVP; routine maintenance freezes at acceptance with finite transition-completion exception; legacy stays downloadable | Product owner (option C; split-transition amendment 2026-10-08) |
| D05 | Allow-all | ON by default for all sessions; automatic one-time approval; switchable modes per harness capability | Product owner (refined) |
| D06 | Quotas and usage | Native signals first; per-provider quota readers in the app, on for each detected login until turned off, fed by OpenCode's credential API (ADR-066); host connectors in v2.1 | Product owner (baseline kept, narrowed; amended 2026-11-29 and 2026-12-01) |
| D07 | Notifications | v2.0 local while connected + one Android monitor; v2.1 host attention inbox + user-chosen push sinks + Web Push; no CodeWalk-operated push. Android with the app closed from OpenCode's own push already in v2.x, without the Host (#688) | Delegated → orchestrator |
| D08 | Networking | User-managed LAN, VPN/Tailscale, TLS reverse proxy, SSH tunnel; no CodeWalk relay | Product owner (baseline kept) |
| D09 | Platforms | Android/Linux-only MVP; macOS, Windows, Web/Chrome/Safari and iOS post-MVP; six-platform full GA with explicit capability tiers | Product owner (amendment 2026-10-08) |
| D10 | Managed OpenCode install | Desktop downloads the official v2 binary, verifies SHA-256, uses `opencode service` (port 49374, password, pairing) | Product owner (baseline kept, refined) |
| D11 | Host/harness installs | Desktop installs and updates through official channels, with explicit consent; mobile and Web connect only | Product owner (baseline kept, refined) |
| D12 | Plan language | English | Product owner |
| D13 | External sessions | Essential; capability-specific levels (live shared vs. history resume) | Product owner (baseline kept, qualified) |
| D14 | Unified session list | One list by host/project with harness badges; unsupported controls hidden or disabled with a reason | Product owner (baseline kept) |
| D15 | Host runtime | TypeScript on a pinned Node.js LTS (≥ 22.19), bundled with the desktop host | Delegated → orchestrator |
| D16 | Planning process | Process-only; 16 helpers, full plans preserved in `plan/helper-plans/` | Product owner |

### D01 — Connection architecture: hybrid with a translating host

**Decision.** The app has exactly two kinds of adapters in the first releases:

1. **OpenCode direct adapter** — speaks the official OpenCode v2 HTTP/SSE contract.
2. **Host adapter** — speaks the CodeWalk Host Protocol (CHP, §6.11) to a CodeWalk Host, which internally drives Codex, Claude Code, Pi, Muse, Grok, and dsh through their native official surfaces.

**Why.**

- OpenCode v2 already ships an authenticated, shared, network-reachable service [V]. Forcing it through another process adds installation burden for every OpenCode user and delays v2.0.
- Native integration surfaces differ: Codex has an authenticated WebSocket app-server, while its default shared daemon listens on an owner-only Unix socket; Claude Code's rich surface is an in-process SDK; Pi, Muse, and dsh speak stdio [V]. Codex goes through the host by architectural choice, not because it lacks a server: the host reaches the shared daemon, translates its protocol, and provides the same continuous approval/attention pipeline as the other harnesses. A dedicated Codex listener is a distinct topology (§3.3), not an automatic attachment to existing daemon sessions.
- The host must **understand** these protocols anyway — to answer approvals while the phone sleeps (D05) and to raise attention items (D07). Translating once in the host avoids parsing every protocol twice (TypeScript and Dart).
- Codex's protocol changes almost weekly; Claude's SDK ships near-daily [V]. A fix in the host ships through npm; a fix in the app needs app-store review (iOS can take days).
- The app keeps two adapters instead of seven.

**Clauses added by the product owner.**

1. **Future direct adapters.** "Other harnesses may get their own servers or daemons in the future." Any harness that later ships an official, authenticated, multi-client network server MAY get a direct adapter in the app, under the rule in §6.12. The host MAY also connect to such a server.
2. **Universal-gateway path preserved.** Because the host already speaks CHP, it can later also pass OpenCode through (the v2.1 OpenCode observer is the first step). Moving to "everything through the host" MUST remain possible without rewriting the app.

**Alternatives rejected.**

- *Universal gateway* (one planner): one client protocol and uniform 24/7 approvals and notifications, but every OpenCode user would have to install the host already in v2.0, including on remote servers, and v2.0 would wait for the host. Kept as a future option, not the starting point.
- *Byte-pipe host* (app translates all seven protocols): every protocol change would require an app release, and the host would still need to parse protocols for approvals and attention.

**Revisit if** host adoption after v2.1 is close to universal and maintaining two connection paths costs more than it saves, or if OpenCode adds capabilities that only a host can deliver.

**Amendment, 2026-12-17 (product owner, ADR-072).** Codex gets a direct adapter, `packages/harness_codex`: the app opens an SSH connection to the user's machine and speaks the official app-server protocol to its shared daemon. No CodeWalk program runs on the server. The Host stays the plan for Claude Code and the others, for push, and for approvals while no app is open.

**Amendment, 2026-12-18 (product owner, ADR-073).** Claude Code also gets a direct adapter, `packages/harness_claude`. The app uses the shared `packages/codewalk_ssh` transport to reach the user's installed `claude` CLI. There is no CodeWalk program to install. The Host stays the plan for push, approvals while no app is open, the Web and the other harnesses.

**Amendment, 2026-12-21 (product owner, ADR-074).** Antigravity CLI also gets a direct adapter, `packages/harness_antigravity`, speaking ACP v1 to the user's installed `agy acp` over the shared `codewalk_ssh` transport. Nothing of CodeWalk is installed on the server. The Host stays the plan for push, approvals while no app is open, the Web and the other harnesses.

### D02 — Release phases: v2.0 OpenCode only, with five gates

**Decision.** v2.0 GA = complete OpenCode v2 client on all six platforms (iOS subject to prerequisites, §15). Its earlier usable MVP is Android/Linux only and requires G3, G4 and the provisional G5 revision; G1, G2 and the final G5 are the first post-MVP phase, required before any other post-MVP feature, v2.1 Host work and GA (owner amendment, 2026-10-21). Web/Chrome/Safari, iOS, Windows and macOS follow MVP. v2.1 = CodeWalk Host + Codex (+ OpenCode observer and push sinks). v2.2 = Claude Code + Pi. v2.3 = Grok Build + Muse Code. dsh stays experimental.

**Why.**

- The v1 updater will offer v2 to every v1 user (§3.2). v2.0 therefore must be a complete OpenCode client; half a multi-harness client is worse than a whole OpenCode client.
- OpenCode v2 is already the default OpenCode installation; its users currently have no working CodeWalk.
- The host is the riskiest component (packaging a Node runtime for Linux/macOS/Windows on x64 and ARM64, pairing, security). Separating it from the OpenCode migration prevents one risk from delaying the other.
- Codex goes first among host harnesses because its shared daemon already provides files, search, terminals, rate limits, and live multi-client sessions; it exercises the host with the fewest host-provided gap services. Claude Code needs the host to provide file listing, search, git and terminals, plus a policy gate, so it follows. Pi pairs naturally with Claude (both are host-spawned stdio processes needing the same gap services). Grok and Muse are younger and extension-heavy. dsh cannot replay history through its public surface.

**The product owner's concern and the answer.** Shipping OpenCode first must **not** produce an OpenCode-shaped design that causes rework and bugs when the next harness arrives. Gates G1–G5 (§11.2) make that a release blocker: real Codex and Claude recordings MUST fit the canonical model without schema changes before v2.0 ships, a fake harness with different capabilities MUST run on the same screens, and CI MUST reject UI code that knows which harness it is talking to. **Amendment, 2026-10-21:** the opt-in MVP beta may precede G1/G2 because it is OpenCode-only, the CHP has no consumer before v2.1, and the canonical model and CHP stay at a provisional revision until G2/G5 freeze them; the gates still block v2.0 GA, every v2.1 Host unit and every other post-MVP feature, and a breaking model change before then follows §17.

**Rejected.** v2.0 with Codex (+2–3 engineering weeks before the first release, host becomes a launch prerequisite); v2.0 with Codex and Claude previews (more delay and policy risk).

**Revisit if** spikes SP-02/SP-03 show Codex or Claude are much cheaper than expected, or user demand for Claude Code is urgent.

**Amendment, 2026-12-17 (product owner, ADR-072).** Codex does not wait for the Host, the Claude Code recordings (#246) or the final CHP (#265). For it, G1 and G2 mean OpenCode and Codex. The gates stand for the Host and every harness behind it.

**Amendment, 2026-12-18 (product owner, ADR-073).** Direct Claude Code does not wait for the Host or the final CHP (#265). For Claude Code, G1 and G2 use the #246 recordings: mock-backed now, with a signed-in capture before GA. G3 and G4 are unchanged. G5 is not a prerequisite for the direct adapter.

**Amendment, 2026-12-21 (product owner, ADR-074).** Direct Antigravity does not wait for the Host or the final CHP. For Antigravity, G1 and G2 use the agy 1.6.1 fixtures recorded signed in (2026-12-21). G3 and G4 are unchanged. G5 is not a prerequisite for the direct adapter.

### D03 — New skeleton, same repository

**Decision.** Build v2 on a new skeleton in this repository. Preserve v1 on a `v1` maintenance branch. Reuse leaf widgets and services selectively (§8).

**Why.** v1's `ChatProvider` (~22.8k lines in ~30 `part` files) and `ChatPage` (~27.5k lines in ~30 files) embed OpenCode v1 wire types and recovery heuristics; 26 presentation files call Dio directly; presentation is ~83% of ~158k lines [V `plan/00`]. Incremental migration would drag 25 v1-only workarounds into a protocol that no longer needs them.

**Refinements (option A confirmed).** The legacy `v1` branch was created from `d1ed5ee9` (CodeWalk 1.265.0 plus planning); implement the split transition and bounded maintenance on that line. Verify ancestry rather than requiring its live tip to equal the creation point. Do not recreate or rewind an advanced branch, including from the future transition tag. Keep the v1 source/tests/tooling in `main` as a temporary reference for selective porting, not as a commitment to incremental migration or dual-runtime support. Separate production Web before any rewritten v2 Web publication (§9.5); native-only publication beforehand requires verified fail-closed guards for every push/tag side effect, since the assessed `web-pages.yml` deploys on every push to `main` [V].

### D04 — Same app ID; last v1 minor asks the user

**Decision (option C, amended 2026-10-08).** Keep `com.verseles.codewalk`. The last planned stable v1 minor retains the update warning, user choice and channel-aware installers. Split delivery: an explicit opt-in Android/Linux `v1.266.0-native.N` cohort before MVP; Windows/macOS acceptance and final stable v1.266.0 after MVP. The cohort is not the final stable release or an ordinary updater target. When the updater finds CodeWalk 2, explain the OpenCode 2 requirement and let users update, stay on v1 or decide later. Routine maintenance freezes at accepted Android/Linux MVP (§9.6), with only finite completion of the original transition permitted. Legacy remains downloadable; acceptance does not promote v2 to stable. **Amendment 2026-10-23:** v2 does not import v1 data; it starts clean, users add their servers again, and v1 keys stay untouched (§9.4). The owner chose this because few users run v1.

**Why.** Users must not be silently moved into an app that cannot talk to their servers. The product owner prefers giving the user an explicit, informed choice over creating a second app identity.

**Consequences that MUST be handled** (§9):

- Users who never install the transition minor before GA may still be offered v2 by the older latest-only updater [V]. Native cohorts and v2 betas must stay out of latest and ordinary stable/v1 selection. Finish the full stable transition before GA, start v2.0.0 release notes/announcement with the OpenCode 2 requirement, and show the v1-server explainer/legacy link. The 2026-10-08 split supersedes the earlier final-stable-before-first-beta sequencing rule.
- v1 and v2 cannot coexist on one Android device (same ID).
- v2 starts without v1 data. The v1 update dialog, the v2.0.0 release notes and the first v2 launch must say that servers and settings are entered again.
- Android build codes are epoch-based with a branch-local floor [V `Makefile:10,21–25`]. Verify increasing codes across **both** release lines, including concurrent builds; a branch-local floor alone is not a global ordering guarantee. A later-built, higher-code legacy APK can be a rollback path if v1 data is intact, but a frozen v1 APK is not guaranteed to install over a newer beta or GA build. Do not promise one-tap APK rollback after the freeze or create routine v1 rebuilds just to keep that promise.

**Rejected.** A separate legacy app ID (`com.verseles.codewalk.legacy`, would allow coexistence but adds an identity and starts the legacy app empty); same ID without any warning.

### D05 — "Allow all" ON by default, implemented as one-time automatic approval

**Decision (product owner).** The existing "Allow all" toggle stays and stays **ON by default**, for **all sessions**, including sessions started in a terminal. Users can switch a session to any other mode the harness supports. Questions and forms are never answered automatically.

**Mechanism.** "Allow all" answers each permission request **once**, automatically — the same mechanism the official OpenCode TUI and web app use for their auto-accept mode [V `plan/12` §7.5]. Additional modes:

| Mode | Meaning | Availability |
|---|---|---|
| **Ask** | Every request is shown to the user. | All harnesses with approvals |
| **Allow all** (default) | CodeWalk approves each request once, automatically. Includes `.env` reads and access outside the project. | All harnesses with approvals |
| **Unrestricted** | The harness's own bypass (OpenCode session wildcard rule, Codex `never` + full access, Claude `bypassPermissions`). Overrides agent restrictions. Explicit, per session, with a warning. | Where the harness offers it |
| **Native modes** | Harness-specific modes such as Claude "accept edits" or "plan", Codex sandbox levels. | Where offered |

**Why "once" instead of the server-side wildcard the product owner first chose.** In OpenCode v2, session rules are evaluated after agent rules and the last match wins, so a session-level `*:*:allow` **overrides agent deny rules** (for example, the read-only `plan` agent becomes able to edit) and is **inherited by child sessions** [V `permission.ts` via `plan/12` §7.2, §7.5]. Replying "once" preserves those protections, writes no permanent rules (v1's `always` reply would, in v2, persist approvals project-wide for every session [V]), and behaves the same across harnesses. The wildcard remains available as the explicit **Unrestricted** mode.

**Why it applies to terminal sessions too.** The product owner's reasoning: "Allow all" is about authorization; what a harness asks for, and what it shows (for example, files hidden by `.gitignore`), is the harness's decision. CodeWalk authorizes. Users who want different behavior switch that session's mode.

**Known limitation and its fix.** Without the host, automatic approval happens only while a CodeWalk client is connected (foreground app or the Android monitor). From v2.1, the host's OpenCode observer answers 24/7 and becomes the only automatic responder (§6.11.6).

### D06 — Quotas and usage

**Decision.** Use native usage signals first. Experimental, opt-in vendor usage connectors run **only on the host**, never in the app, never via hidden shell sessions, and never by reading or forwarding provider credentials (no Claude OAuth tokens, no `auth.json` scraping, no token refresh write-back).

**Why.** v1's quota probe ran JavaScript through hidden shell sessions and refreshed tokens in host files [V `plan/00` §2.10, ADR-029]. That is fragile and, for Anthropic, contrary to published policy [V `plan/21` §6].

**Consequence.** OpenCode exposes tokens, cost, and context limits but no remaining-quota API [V]. In v2.0 (no host), provider quota bars for OpenCode disappear; limit errors still show the provider's window name and reset time when present. The connector framework arrives with the host in v2.1 (`V21-011`).

**Amended 2026-11-29 (ADR-066, #558).** For OpenCode, the app reads stored logins through the official `GET /api/credential` route and asks each provider for its usage from the device: opt-in per provider and off by default, Claude included behind a policy warning, tokens only in memory, no shell, no file reading, no refresh or write-back, and a visible failure instead of a number. The host connectors of v2.1 remain the path for other harnesses and server-side reading.

**Amended 2026-12-01 (ADR-066).** A service whose login the server holds is on by default, detected without secrets through `GET /api/integration`, until the user turns it off; the choice belongs to the server and survives address edits (removal still clears it). Claude has no warning and plain HTTP asks nothing. OpenCode Go (official usage route) and OpenCode Zen (unofficial Console balance) join the readers. The experimental `GET /api/experimental/usage/limits` stays a future capability.

**Amended 2026-12-23 (ADR-066, #681).** That route is adopted for OpenCode Go: the server tells the allowance of the OpenCode account it is signed in to, and a stored Go key stays as the fallback. Console budgets are still not read.

### D07 — Notifications and background delivery (delegated; decided)

**Decision.**

- **v2.0:** local notifications while a client is connected (all platforms); one opt-in Android monitor that holds the single event stream while tracked work is running, plus a sparse catch-up check; iOS and Web are foreground-only.
- **v2.1:** the host keeps a durable **attention inbox** and delivers through user-chosen sinks — ntfy, UnifiedPush, generic webhook — and **Web Push** (VAPID keys generated by the host).
- **Not planned:** a CodeWalk-operated push service. Native iOS notifications while the app is closed would require an APNs sender holding the publisher's credentials, which conflicts with D08. iOS users can use the ntfy app or an installed Web app (Web Push) [H: WebKit documents Web Push for Home Screen web apps; verify in spike].

**Why.** No harness offers a push API usable by third parties. Detection (host) and delivery (device) are separate problems; v1's three overlapping Android detectors (in-app SSE, foreground service, WorkManager plus probe) show the cost of mixing them [V `plan/00`].

### D08 — Networking

**Decision.** Users connect over their own network: LAN, VPN/Tailscale, TLS reverse proxy, or SSH tunnel. CodeWalk operates no relay. The host binds to loopback by default; remote exposure is an explicit user action.

**Why.** Keeps session content off CodeWalk infrastructure and matches the official guidance of OpenCode and Codex [V].

### D09 — Platforms

**Decision (owner amendment, 2026-10-08).** MVP targets Android and Linux only. Web (Chrome and Safari), iOS, Windows and macOS are deferred until after MVP and remain in the full six-platform GA scope, with explicit capability tiers (§5.1). Missing checks are pending, not accepted tiers. iOS is new work (no `ios/` directory in the inventory [V]) and its distribution depends on Apple prerequisites (§15).

### D10 — Managed OpenCode installation (desktop)

**Decision.** The desktop app downloads the official OpenCode v2 binary for the platform from the official update metadata, verifies its SHA-256 and size, runs it as the shared `opencode service` (default port 49374, password, pairing), and pairs locally.

**Refinements (adopted).**

1. **Adopt before install.** If a compatible v2 service is already running (registration file `~/.local/state/opencode/service.json` holds `{id, version, url, pid, password}` [V `plan/13`]), use it. Never stop or replace a service the user started.
2. **v1 present → stop and ask.** The v2 installer writes to the same `~/.opencode/bin` path as v1 and migrates the shared history database [V `plan/10`, `plan/11` §E]. Explain this, offer a backup, and require explicit confirmation.
3. **Fresh install uses the official layout,** so the user's terminal `opencode` and the service run the same binary and `opencode upgrade` keeps working.
4. **Pin a tested version window** (for example, minimum 2.0.20, tested 2.0.21–2.0.22). Never auto-upgrade past it; show "update available" from OpenCode's own update event.
5. **Select artifacts from metadata, not from GitHub "latest"** (GitHub's latest release is still a v1 build [H]). Windows ARM64 artifacts exist in the metadata even though the curl installer rejects that target [V].
6. **Reconfiguring the service restarts it** (hostname, CORS); warn first, because running turns are interrupted (the managed service resumes them) [V `plan/12` §5].

**Why.** These refinements keep the official installation path while preventing data loss and silent replacement of the user's tools.

### D11 — Host and harness installation (desktop)

**Decision.** The desktop app installs and updates the CodeWalk Host and supported harnesses through official channels, always with explicit consent, showing the exact source and version. Harnesses that self-update (Codex daemon, Claude Code, OpenCode) keep their own updaters; CodeWalk shows compatibility and offers to run the official update command. Updates never interrupt a running turn. Mobile and Web never install anything; they show copyable setup instructions and a pairing QR.

**Why.** Several official installers are `curl | sh` or `irm | iex`; running them silently from an app is a supply-chain and consent problem. Claude's policy requires the user to log in through Anthropic's own flow on the host [V].

### D12 — English plan

This document is in English. The app keeps its 14 locales.

### D13 — External sessions (essential), with honest levels

**Decision.** Listing and continuing sessions started outside CodeWalk is essential, but "continue" means different things per harness, and the UI MUST say which:

| Harness | Discover | Continue | Live attach to a running terminal session |
|---|---|---|---|
| OpenCode | Shared service lists all sessions | Yes, natively | **Yes** — by default every local OpenCode client, including the TUI, uses one shared per-user service [V docs] |
| Codex | `thread/list` on the shared daemon | `thread/resume` | **Yes** — via the shared daemon; pending approvals are replayed on rejoin [V] |
| Claude Code | Saved transcripts and `claude agents --json --all` | `--resume` when idle; `--fork-session` for a copy | **No** — terminal sessions are history-level; CodeWalk's own runs re-attach live (ADR-073) |
| Antigravity | `session/list` filtered by `cwd` | `session/resume`; copy with `session/fork` | **No** — sessions CodeWalk did not start are read-only with "Continue in a copy"; CodeWalk's own runs re-attach live (ADR-074) |
| Pi | SDK session manager (host) | `switch_session` / fork | **No** — history resume only |
| Muse | `session/list` | `session/resume` (writer lease) | Lease-dependent; `sessionInUse` blocks [V] |
| Grok | `session/list` + extensions | `session/load` | Only when both clients use the same `serve`/leader [H] |
| dsh | Root sessions only | Resume without transcript replay | **No** |

Unsafe concurrent writing (two writers on one Claude or Pi transcript) MUST be prevented: when CodeWalk cannot establish that a session is idle, it offers "read history" and "fork" instead of "continue".

**Amendment, 2026-12-18 (product owner, ADR-073).** CodeWalk re-attaches live to the Claude Code runs it started. Sessions started in a terminal are history-level and read-only while a terminal holds them, with "Continue in a copy."

**Amendment, 2026-12-21 (product owner, ADR-074).** CodeWalk re-attaches live to the Antigravity runs it started. Sessions started elsewhere are read-only, with "Continue in a copy" (`session/fork`).

### D14 — Unified session list

**Decision.** One list grouped by host and project, with a text harness badge (no vendor logos, for trademark caution) and an ownership label. Creation asks for the harness only when more than one is available. Every control is driven by capabilities (§6.7).

### D15 — Host runtime (delegated; decided)

**Decision.** TypeScript on a **pinned Node.js LTS ≥ 22.19** (Pi's SDK requirement), bundled with the desktop host package so users never manage Node themselves. Published also as an npm package for headless hosts. Bun or Node single-executable packaging is evaluated in the packaging spike (`V21-001`), not assumed.

**Why.** The richest official integration surfaces are TypeScript: Claude Agent SDK, Muse SDK, Pi `RpcClient`, the ACP SDK; Codex publishes generated TypeScript types [V]. Dart AOT, Go, or Rust would require re-implementing these control protocols or running a Node sidecar anyway. Sixteen of sixteen planners reached the same conclusion; the reasons above, not the count, decide it.

### D16 — Planning process

Sixteen helpers produced independent plans (full texts in `plan/helper-plans/`). Their findings were verified before adoption (§3). Process-only; no product consequence.

---

## 3. Verified facts that shape the design

### 3.1 OpenCode v2 contract (pins: source v2.0.21 `8a8bd622`; npm 2.0.22 `05018b88`)

| # | Fact | Consequence | Source |
|---|---|---|---|
| 1 | All routes are under `/api/*`. Unknown paths return the web app's HTML with status 200. | Detect v2 only with authenticated `GET /api/info` (validate JSON + version). A JSON `/global/health` means v1. | [V `plan/11` §1.1] |
| 2 | Authentication is always on: HTTP Basic, user `opencode`, password = service password or a pairing token. Pairing codes are single-use, expire in 5 minutes; redeemed tokens last 30 days; rotating the password revokes all tokens. | Pairing is the mobile onboarding. Store tokens in secure storage; show "pair again" on 401. | [V `plan/11` §1.2; `auth.ts`, `pairing.ts`] |
| 3 | One shared per-user service, default port 49374; every local client, including the TUI, discovers or starts it by default. | External OpenCode sessions are live-shared (D13). | [V `plan/10` docs-cli] |
| 4 | One global SSE stream `GET /api/event`: `data:` frames, comment heartbeats every 15 s, no replay, subscriber dropped when > 4,096 events behind, first event `server.connected`. | One stream per endpoint; buffer + hydrate on every reconnect; never assume continuity. | [V `plan/12` §1; `event-feed.ts`] |
| 5 | Streaming: `session.text/reasoning/tool.input.{started,delta,ended}`; deltas batched ~100 ms; `ended` carries authoritative content. | Deltas are provisional; `ended` replaces. | [V `plan/12` §4] |
| 6 | Execution state: `session.execution.{started,succeeded,failed,interrupted}`, `session.retry.scheduled`; `GET /api/session/active` lists executions owned by **this** process. `session.status` and `session.idle` are declared but have no publisher. | Never depend on `session.status`. `interrupted{reason: shutdown}` is not "idle": the managed service may resume it. | [V `plan/12` §5; `plan/11`] |
| 7 | `POST /api/session/{id}/prompt {id?, text, files, agents, skills, metadata, delivery: steer\|queue, resume}` admits input into the durable inbox. Observed 2.0.22 pending same-ID replay ignores changed text/delivery; cross-session ID reuse returns 409. Reposting a cancelled ID re-enqueues it, and replay can wake execution. Same-ID create retains the original session despite changed title/metadata. | Preserve the exact original payload and scope. Retry safety depends on operation, connected version and lifecycle phase; cancel requested/submitting/uncertain fences original-send replay until reconciliation. Known cancellation or settlement never triggers automatic resend. | [V `session.ts:392–410`; [V2-005B native fixtures](test/contract/fixtures/opencode/2.0.22/b/README.md)] |
| 8 | Model and agent are **session** selections (`POST …/model`, `POST …/agent`); the variant lives on the model reference. | Apply selection before sending; show changes as timeline rows. | [V `plan/11`] |
| 9 | Permissions: rules `{action, resource, effect}`; agent rules then session rules; last match wins; built-in defaults `*:*:allow`, `external_directory:*:ask`, `read:*.env:ask`. Replies `once \| always \| reject` (+ optional message). `always` persists project-wide approvals. `reject` rejects the other pending requests of the same session **with or without a note**; a note lets the model continue, while no note ends the step. Child sessions ask with their own session id. | D05 mechanism; explain rejection's batch scope and surface child requests in the parent. | [V `plan/12` §7; `core/permission.ts:276–295`] |
| 10 | Questions are **forms** (`form.created/replied/cancelled`), typed fields, conditional visibility; dismissing without a message ends the step. | Generic form renderer; questions never auto-answered. | [V `plan/12` §8; `form.ts`] |
| 11 | Subagents: `subagent` tool, `background: true`, child sessions with `parentID`, synthetic parent message `{source: "subagent", childID, …}` that can wake the parent; `POST …/background` moves **all** blocking work of a session to the background; open bug #48826 reports nested background work complete too early. | Background Work tray; child state from the child's own events; never infer completion from the parent. | [V `plan/12` §11; `plan/10` §e] |
| 12 | Revert: `revert/stage` (409 while running; may apply file changes immediately when files are included), `DELETE …/revert` clears (redo), `revert/commit` (or automatic on the next prompt); needs git snapshots. | Preview before staging; label actions by effect. | [V `session.ts:531–564`; `plan/11`] |
| 13 | `PATCH /api/session/{id}` accepts `title`, `metadata`, `permissions` and, since 2.1.0, `archived`; the session list filters by `archived` since 2.1.0 too. | Native archive on servers from 2.1.0; CodeWalk lists no archived session and offers no archive action yet (#673, #483). | [V `session.ts:358–374`] |
| 14 | Files: list, find (name fuzzy), read. `POST /api/experimental/fs/write` writes a raw body to an absolute path or a path relative to the location — **"not confined to the location"**, experimental. Entry listings expose path/type, not symlink targets. No content or symbol search. | Lexical validation alone cannot prove physical containment. Saves require the flag **and** a containment mechanism verified by SP-01; otherwise write is unavailable. Rename/delete/new file wait for the host (v2.2). | [V `fs.ts:75–89`, `schema/filesystem.ts:18–20`] |
| 15 | Native 2.0.21 and 2.0.22 source forwards image media **and `application/pdf`** to the model; unsupported other MIME kinds are omitted. E observes PNG recognition without tools and PDF admission/history MIME, but its free PDF-model request failed provider authentication, so PDF recognition remains unverified. | Preserve the approved CodeWalk PDF-disabled policy, with "convert a page to an image"; do not claim upstream cannot send PDF. Re-enabling requires a new product decision and appropriate provider evidence. | [V `session/runner/to-llm-message.ts:75–81`; [V2-005E evidence](test/contract/fixtures/opencode/2.0.22/e/README.md)] |
| 16 | No todo tool or endpoint in v2; titles are native (`session.renamed`); no share; config writes only via `PATCH /api/experimental/config` for `shell`. | Drop todo panel, title generator, share, OpenCode defaults editor for OpenCode. | [V `plan/12`, `plan/11` §3] |
| 17 | No remaining-quota API; tokens and cost per step/session; model `limit.context`; typed provider errors (`provider.rate-limit`, `provider.quota` with body, `provider.auth`). | Usage vs quota separation (§5.9). | [V `plan/11` §D, `plan/12` §10] |
| 18 | `GET /api/credential` returns secret values to any authenticated client. | The app MUST never call it. | [V `plan/11` §1.7] |
| 19 | Location scoping: `location[directory]` or `x-opencode-directory`; `POST /api/session` takes `location.directory` in the body and otherwise falls back to the service's working directory (the user's home). | Always send `location.directory` on create. | [V `plan/11` §A6] |
| 20 | PTY uses a short-lived ticket on a WebSocket; persistent PTY is experimental. Experimental durable session log `GET /api/experimental/session/{id}/log?after=` with a `log.synced` watermark; durable sequence numbers are per aggregate and may have gaps. | Terminal via ticket; durable log optional behind a flag. | [V `plan/11` §A12, `plan/12` §1.4] |
| 21 | Distribution: npm `@opencode/cli`; official binaries via update metadata with per-target `{url, sha256, size}`; installer `curl -fsSL https://opencode.ai/v2/install \| bash` writes to `~/.opencode/bin` (same as v1) and rejects `windows-arm64` although the zip exists; Termux is unsupported. | D10 refinements. | [V `plan/10` §a, `docs-install-script.md:10,637`] |

### 3.2 Repository facts

| Fact | Consequence | Source |
|---|---|---|
| Updater reads GitHub `releases/latest`, takes the first `.apk`, and its `Semver` strips prerelease/build metadata before comparing. | v1 users are offered v2 automatically; v2 betas compare equal to finals. The transition minor (D04) and a new v2 updater fix both. | [V `lib/presentation/services/update_check_service.dart:5–23,156–190`] |
| Android build code = `date +%s + 2001` (minimum: previous + 1 on that line). | Keep the scheme, but verify global ordering across both lines; a frozen legacy APK may not install over a newer v2 build. | [V `Makefile:10,21–25`] |
| `release.yml` publishes every `v*` tag with `prerelease: false`. | Needs prerelease support for v2 betas and `make_latest: false` for legacy releases after v2 GA. | [V `.github/workflows/release.yml:276`] |
| `web-pages.yml` deploys `build/web` to Cloudflare Pages on push to `main` (`--branch=main`). | v2 development on `main` would replace production Web; split deployments first (§9.5). | [V `.github/workflows/web-pages.yml`] |
| macOS release build leaves the App Sandbox (`#249`, 2026-12-29); ad hoc builds use `/usr/bin/security` for the login keychain. | Managed installation and local harnesses (OpenCode, Codex, Claude Code) run outside the sandbox; stricter keychain isolation requires a Developer ID signature. | [V `macos/Runner/Release.entitlements`, `ADR-090`] |
| ADRs run up to ADR-057; ADR-023 (OpenCode contract) spans `ADR.md:1103–1255`; EXC-001 (auto-approve) at line 1213. | New ADRs start at ADR-058. | [V `ADR.md`] |
| No `ios/` directory. | iOS is new work with signing prerequisites. | [V `plan/00` §1.1] |

### 3.3 Other harnesses (summary; details in §6.13 and §7)

- **Codex:** app-server v2 JSON-RPC with native stdio, Unix-socket, and WebSocket transports; shared per-machine daemon auto-started by the TUI since 0.157.0, owner-only Unix socket with WebSocket framing; `codex app-server proxy` bridges stdio to it. A separate `--listen ws://` process does not automatically join the default daemon's live sessions, but the TUI can explicitly connect to that listener via `codex --remote`. Daemon version can differ from the CLI's (0.160.0 vs 0.159.3 observed in the original capture) [V `plan/20`; server/transport clarification below].
- **Claude Code:** Agent SDK 0.3.287 / CLI 2.1.287; no third-party network daemon; `canUseTool` callback, permission modes (pass explicitly; the SDK default changed), AskUserQuestion, background tasks, file checkpoints (Write/Edit only), `rate_limit_event`; SDK sessions are hidden from the terminal `/resume` picker by default; users authenticate on the host; credentials must never be collected or forwarded [V `plan/21`].
- **Pi:** `pi --mode rpc` strict LF JSONL; one active session per process; no permission system by design; completion is `agent_settled`; session listing via the SDK `SessionManager`, not RPC [V `plan/22`].
- **Muse Code:** MSP v1 over `muse serve` stdio; server-minted approval choices with requirement guards, user input, todos/goals/subagents, 5-hour/weekly usage windows, `sessionInUse` leases, UUIDv7 command ids, 10 MiB frame cap; closed CLI, Developer Preview, redistribution unclear [V `plan/23`].
- **Grok Build:** ACP v1 + `x.ai/*` extensions over `grok agent serve --bind … --secret …` (WebSocket, no TLS) or stdio; state survives reconnects; rewind is conversation-only [V `plan/24`].
- **dsh:** thin ACP v1 stdio profile; resume without transcript replay; one prompt at a time; `never` approval policy means reject [V `plan/25`].
- **ACP:** v1 stable (schema 1.24.1); v2 draft; stdio is the only stable transport; official TypeScript SDK; community Dart packages exist but are not needed because ACP runs in the host [V `plan/30`].

#### Codex server/transport clarification (2026-10-03, CLI/source 0.160.0)

These are distinct official surfaces, confirmed by the installed CLI help and the pinned `rust-v0.160.0` source [V; links in §19]:

| Surface | Verified behavior | Consequence for CodeWalk |
|---|---|---|
| `codex app-server --listen …` | Conversation/thread/turn JSON-RPC over `stdio://`, `unix://[PATH]`, or `ws://IP:PORT`. WebSocket auth supports `capability-token` (token file or SHA-256 digest) and `signed-bearer-token` (HS256 JWT). Non-loopback binds require auth in 0.160.0. | Codex already has a native authenticated network server; the host can consume that official protocol. Native listener schemes do not include `wss://`; remote transport protection follows D08. |
| `codex app-server daemon` / `proxy` | Manage the shared local background server / bridge stdio to its Unix control socket. | Preferred host attachment for the user's existing daemon/TUI sessions; a new WebSocket listener is not the same running server. |
| `codex --remote` | The TUI accepts `ws://`, `wss://`, and Unix-socket endpoints plus `--remote-auth-token-env`. Official docs show the TUI connecting to a separately started app-server listener. | A TUI and another client can target the same dedicated listener. Live session sharing, approval resolution, and reconnect behavior for that setup still require SP-02 evidence [U]. |
| `codex remote-control` | First-party paired-device remote access through OpenAI's relay. | Not a third-party replacement for app-server; private relay integration remains out of scope (§16). |
| `codex exec-server` | Execution-environment service for commands and filesystem operations, distinct from the thread/turn protocol. | Not the conversation API to use for the Codex adapter. |

**Version-specific limits.** The 0.160.0 WebSocket listener rejects every request carrying an `Origin` header with HTTP 403, so browser clients cannot connect directly. Auth is checked at the WebSocket upgrade. Rolling documentation still describes unauthenticated non-loopback connections during rollout, but the pinned source requires auth; use the tested version's behavior. OpenAI documents the WebSocket transport as experimental and unsupported for production workloads [V].

**Architecture consequence (product owner, 2026-10-03).** Keep D01/D02: Codex ships through the CodeWalk Host in v2.1. These findings refine the host's upstream connection options and the SP-02 checks; they do not introduce a direct Codex adapter or change the release train. The host remains responsible for canonical protocol translation, approvals while clients sleep, attention/push delivery, and the app-facing browser-compatible transport. **Superseded for Codex on 2026-12-17 (ADR-072):** the app reaches the shared daemon itself, over SSH.

### 3.4 Corrections to earlier summaries

1. OpenCode **has** an experimental file-write endpoint, and it is **not** confined to the project (the research index said "no write endpoint").
2. The earlier claim that OpenCode does not send PDFs was incorrect: official 2.0.21 and 2.0.22 source forwards `application/pdf` media (identical source). Model recognition is provider-dependent and E remains inconclusive after free-provider authentication failure. CodeWalk's approved PDF-disabled policy is unchanged.
3. Windows ARM64 OpenCode artifacts **exist** (the index said they did not); only the curl installer rejects that target.
4. A legacy APK built after a v2 release **can** install over v2 (one report said it could not).
5. ADR-045 already exists; new ADRs start at ADR-058 (one report proposed "ADR-045").
6. Codex **has** a native authenticated WebSocket app-server. A dedicated listener does not automatically share the default daemon's live sessions, but the TUI can point to it with `--remote`; "no server" and "no possible TUI sharing" are both overstatements. The CodeWalk Host remains the chosen integration route (§3.3, D01).

---

## 4. Non-negotiable invariants

These MUST hold in every release. Each line says why.

1. **No wire types above the adapters.** Widgets and controllers consume domain types only. *Why:* v1's wire leakage is the root cause of its coupling.
2. **No harness-name branching in UI.** Screens ask capabilities ("supports undo?"), never identity ("is this OpenCode?"). Enforced by CI (gate G4). *Why:* new harnesses must not require UI edits for basic behavior.
3. **No hidden sessions, shell scripts, or fake agents to emulate missing features.** *Why:* v1 used them for titles, file writes, quotas, and selection sync; they were fragile and leaked state into the user's workspace.
4. **Never read, store, or forward provider credentials** (Claude OAuth, Codex auth files, OpenCode `GET /api/credential`). Two exceptions by owner decision: reading OpenCode's stored logins for quotas (ADR-066), and handing an OpenCode server, once, the return address of an MCP sign-in the user pasted (ADR-078). *Why:* policy (Anthropic forbids intermediating credentials) and security.
5. **Never send `always` automatically.** Automatic approval uses one-time replies. *Why:* in v2, `always` persists project-wide rules for all sessions.
6. **Never answer questions, forms, plan approvals, or interaction-required requests automatically**, in any mode. *Why:* they need human judgment, not authorization.
7. **Never match messages by content or time.** Correlate by native ids or client-minted idempotency keys. *Why:* identical prompts are legitimate; v1's matching caused duplicates.
8. **Never silently resend a mutation whose delivery is uncertain** unless the connected harness version has a verified replay guarantee for that operation and lifecycle phase. A request id alone does not confer that guarantee; cancellation requested/submitting/uncertain fences original-send replay until reconciled, and known cancellation or settlement never automatically resends. *Why:* duplicate turns cost money and change code.
9. **Unknown events and items never crash a reducer and never become plain assistant text.** They render as a neutral "unsupported item" with diagnostics. *Why:* upstream adds event types weekly.
10. **The UI never claims a capability the harness does not provide** (no fake archive, fake undo, fake live attach, fake queue). *Why:* honesty prevents data loss and user confusion.
11. **Connection state and execution state are separate.** A disconnect never marks a turn as finished or failed. *Why:* the agent keeps running on the host.
12. **Every cache, draft, tab, and notification is keyed by the full session identity** (host + harness instance + native id). *Why:* native ids collide across hosts and harnesses.
13. **Host binds loopback by default; long-lived credentials never appear in URLs.** *Why:* the host can execute code on the user's machine.
14. **Any intentional divergence from an official upstream contract needs an ADR exception** (rationale, risk, rollback/flag, regression tests). *Why:* ADR-023's contract-first principle stays.

---

## 5. Intended product behavior

### 5.1 Platforms and tiers

This is the full product/GA capability matrix. MVP exercises only Android and Linux; all Web/browser, iOS, Windows and macOS work/acceptance follows MVP. Retain their criteria and evidence rather than deleting them. A Linux capability included in the MVP checklist needs its own accepted bounded producer under §11.5; full cross-platform feature parents do not become implicit MVP prerequisites.

| Capability | Android | Linux / macOS / Windows | Web | iOS |
|---|---|---|---|---|
| Connect to OpenCode (URL, QR, link, password) | Yes | Yes | Yes, HTTPS or localhost only; OpenCode CORS must allow the origin (`opencode service set cors <origin>`) | Yes; App Transport Security and Local Network permission to verify (SP-05) |
| Managed OpenCode install (D10) | No | Yes (macOS needs a non-sandboxed notarized build or a separate host, SP-06) | No | No |
| CodeWalk Host install (v2.1) | No | Yes | No | No |
| Connect to a CodeWalk Host (v2.1) | Yes | Yes | Yes (via host-issued WebSocket ticket) | Yes |
| Terminal (PTY) | Yes | Yes | If SP-04 passes | Yes |
| Background delivery | Opt-in monitor while work runs; sparse catch-up | Tray process while running | Tab only (v2.1: Web Push) | Foreground only (v2.1: ntfy app or Web Push via installed web app) |
| Embedded Tailscale | Yes (existing) | Linux/macOS yes; Windows no (existing) | No | Deferred |
| Voice (STT/TTS) | Existing engines | Existing engines | Browser speech only | Platform engine (verify plugins, SP-05) |
| Self-update | APK updater | Install scripts / updater | n/a | App Store / TestFlight |

### 5.2 Connecting

1. **Chooser.** "Connect to OpenCode" (scan QR, paste link, or URL + password) · "Set up on this computer" (desktop only) · from v2.1 "Add a CodeWalk Host".
2. **Pairing.** `opencode pair` (or the desktop app) shows a QR / link `…/auth/connect/<code>`. The app redeems it with `Accept: application/json`, stores the 30-day token in secure storage, and shows "Paired · expires in N days". A deep link `codewalk://pair?…` opens the flow. On 401: "Pairing expired — pair again". Self-renewal with the current token is [U SP-01]; fallback: warn 7 days before expiry.
3. **Compatibility check on every new endpoint.** v2 from the minimum on → proceed, with no tested/untested distinction (#507, 2026-11-27). v1 → full-screen explainer: "This server runs OpenCode 1. CodeWalk 2 needs OpenCode 2." with two actions: server upgrade instructions and the legacy CodeWalk download. Unreachable → transport help (TLS, CORS, VPN).
4. **Managed setup (desktop).** Adopt existing v2 service → else install (D10) → `opencode service start` → read credentials through official commands/registration file (never scrape logs) → pair locally → "Use from my other devices" is a separate explicit step that changes the bind address and shows a pairing QR (warn: restarts the service).

### 5.3 Sessions and external ownership

- **Grouping:** host → project (canonical directory) → sessions; only primary sessions are listed, children are reached from their parent (robot capsule or tool-call card) and never become rows or tabs; filters Active / Archived (local) / All; search uses the server where available.
- **Row content:** title (native), harness badge (text), activity (running, needs you, retrying, idle, unknown), unread (OpenCode: server `time.viewed` vs `time.idle` via `POST …/view`), background-work count, ownership label.
- **Ownership labels:** *Live shared* (OpenCode service, Codex daemon) · *Owned by this host* · *Saved history* · *Running elsewhere* · *Ownership unknown*.
- **Opening a session never starts a turn, changes its model, or stops another client.** It loads a bounded page and subscribes.
- **Actions** come from capabilities: *Open live*, *Continue*, *Read history*, *Fork from here*, *Hide in CodeWalk* (local archive), *Delete* (native; shows that children are deleted too).
- **Creating:** choose project (and harness when more than one is available), optional model/agent/effort. OpenCode `POST /api/session` always sends `location.directory`.

### 5.4 Permissions ("Allow all" and modes)

- **Global default:** "Allow all" ON (D05). New installs default ON. Migration preserves a v1 user's explicit OFF choice.
- **Per session:** a mode chip shows the **effective** mode; tapping shows the modes this harness supports (§2 D05 table) with one-line explanations. If the desired mode is unavailable (for example, Pi has no approvals), the chip says why ("Pi does not ask for approval").
- **Approval card** (Ask mode, or requests that are never automatic): action, resources, owning (child) session, diff preview when supplied, and only the choices the harness offers. OpenCode labels: **Allow once** · **Always for this project** (only when the request carries save patterns; shows them) · **Reject with note** (default reject; the model continues) · **Reject and stop** (ends the step). Both reject choices also reject the other pending requests of that same session; explain that batch scope and reconcile every resolved card, including child-origin cards.
- **Child requests** surface in the parent session with an origin badge, as the official web app does.
- **Multi-client:** first reply wins; a late reply that gets "not found / already resolved" dismisses the card silently ("answered elsewhere").
- **Unrestricted:** confirmation dialog explaining it overrides agent restrictions and is inherited by children; OFF removes only the rule CodeWalk added and warns if someone else changed the rules meanwhile (no compare-and-set exists [V]).

### 5.5 Chat lifecycle

- **Send (idle):** the bubble appears immediately with state *Sending*, becomes *Sent* when the server admits it (inbox item), *Delivered* when the turn picks it up. The draft is kept until admission.
- **Send while running:** split action **Steer** (default; delivered at the next step) / **Queue** (next turn). Queued items appear as chips above the composer with cancel and delivery-mode switch. For harnesses with one prompt at a time (dsh) the composer offers "Stop and send".
- **Stop:** interrupts the current turn only. The Background Work tray keeps showing work that continues. A separate "Stop all background work" exists where supported.
- **Uncertain delivery:** preserve the original request id, payload and scope. Reconcile authoritative state; bounded same-id replay requires the verified operation/version/phase guarantee (§6.6), with cancellation and settlement fences. Otherwise show "Delivery not confirmed" with **Check again** and **Send again (may duplicate)**. Native provider retries remain separate.
- **Retries:** show attempt and countdown from the harness's retry event; never start a second retry from the client while the harness retries.
- **Errors:** typed cards (auth, quota, rate limit, context overflow, network, content filter, tool failure, version) with one recovery action each; user-initiated stops are not errors.
- **Disconnect:** banner with cause and "last synced" time; timeline marked stale; composer keeps the draft; sends wait in the outbox (admitted only after reconnect).
- **Turn end:** a compact outcome marker (succeeded / failed with error card / interrupted). "Server restarted, resuming" for OpenCode `interrupted{reason: shutdown}`.

### 5.6 Questions and forms

A form card (bottom sheet on phones when long) renders every field type the harness declares (string, number, integer, boolean, single/multi select, custom answers, external links, secret input), conditional visibility, required fields, and validation. Answers keep native keys and types (never comma-split free text). "Dismiss" explains whether it ends the step. Forms remain visible even when the composer or terminal panel is hidden. A form resolved elsewhere closes with "answered elsewhere".

### 5.7 Subagents and background work

- **Timeline card** for each delegation: agent, description, live state, elapsed time, last activity line; tap opens the child session with a "Back to parent" breadcrumb that restores the parent's scroll position.
- **Subagents** (owner revision, 2026-11-14): a rounded Material robot capsule at the conversation's bottom end, above the composer and status strip, opens an anchored pop-in with Active and Completed tabs. The badge counts executing children and children awaiting a person; at zero only the robot remains, so recent completed children remain reachable after reconnecting or reopening. Unknown status is not completion. Each row opens the child's full conversation; Back returns to its immediate parent and restores the existing reading position. Child permission requests and question forms remain actionable in the parent; child transcript details stay in the child. The broader Background Work tray (shells, capability-gated Stop, and Stop all) remains separate.
- **Completion:** the parent's synthetic completion message renders as a compact "Subagent finished → open" row (never hidden, never shown as a user bubble).
- **Honest completion:** a child's state comes from its own execution events and the active list, never from the parent's tool result. When OpenCode bug #48826 may apply (nested background work), the row says "may still be working" until the child is observed idle. "Response ready — background work continues" replaces a misleading "done".
- **Move to background:** offered only where supported; for OpenCode labeled "Move all running work to background" (session-wide, no per-child endpoint).
- **Child input:** the child's composer is enabled only when the harness accepts direct input to children (Codex may reject it).

### 5.8 Agent task lists and plans

Shown only when the harness provides structured data (`SessionState.plan` / `PlanSnapshot`: OpenCode v2 completed `todowrite` calls, Codex plan updates, Claude task/todo tools when enabled, Muse todos/goals, Grok plan). CodeWalk never parses prose into tasks and hides `ToolKind.plan` calls from ordinary timeline rows. Pinned at the top of the live conversation for the current turn (persisting after turn end until the next active user prompt, with a Display-menu visibility toggle and automatic collapse under open mobile keyboards).

### 5.9 Usage versus quota

Four separate concepts, each with source and freshness:

1. **Context** — current model-context occupancy (OpenCode: last step's total tokens vs the model's `limit.context`; estimates labeled).
2. **Tokens** — per turn/session, with cache and reasoning breakdown.
3. **Cost** — amount and currency; "estimate" when notional (Claude subscriptions); cumulative totals never summed twice (Claude's `total_cost_usd` is cumulative).
4. **Quota** — account windows/credits when the harness reports them (Codex rate limits, Claude `rate_limit_event`, Muse windows). OpenCode: only from structured limit errors (window name, reset time); otherwise "not exposed by OpenCode".

Unknown is shown as unavailable, never as zero. Quota never blocks sending.

### 5.10 Commands, skills, mentions, attachments

- **One palette** opened by `/`, with sections and source labels: CodeWalk actions (new session, switch, export…), harness commands, skills, extension commands. Commands the harness would reject (terminal-only) are hidden.
- **Skills** keep their native invocation (OpenCode `skills[]`, Codex `$name` + skill item, Claude `/name`, Pi `/skill:name`, Muse skill part); a listed skill is not necessarily an enabled one.
- **`@` mentions** insert typed tokens: file, agent, skill, resource. OpenCode receives structured file/agent attachments with mention ranges (an improvement over v1's plain text). Harnesses that only accept text paths get text, and the chip says so. Symbol search is removed.
- **Attachments:** picker, paste, drag-and-drop; gated per harness and model (MIME and size shown before upload). OpenCode: images only; PDF disabled with "convert a page to an image". Host harnesses (v2.1+) upload files to host storage and reference them natively. Phone-local paths are never sent as host paths.

### 5.11 Model, agent, variant, effort

Chips show the harness's own catalog and labels ("variant", "effort", "thinking"). No universal effort scale. For OpenCode, changes are session mutations applied and confirmed before the next send, shown as "model switched" rows; changes made by another client update the chips. The UI states when a change applies ("next turn", "next model call").

### 5.12 Files, terminal, undo

- **Files:** tree, quick open, viewer with highlighting, formatted Markdown, pictures and audio, copies to the device (save, share, open; `files.export`, else a whole read), micro editor for existing text files (<= 64 KiB), diff viewer (OpenCode `GET /api/session/{id}/diff?from&to` replaces v1's 25-call scan). The list and the diffs of what is uncommitted or on the branch (`changes.read`, #694) are a screen of their own, whose widgets the diff of a turn (#287) reuses. Under ADR-067 (owner decision 2026-12-01), OpenCode Save requires **Settings → Experimental → File writes** (**default ON**, toggleable OFF with an explicit symlink/TOCTOU warning) and the `files.write` capability, enforced by lexical confinement, a confined `GET /api/fs/read/*` pre-check (64 KiB cap + baseline conflict check), strict binding/lease checks, and lexical validation of the returned resolved path—never claiming server-side physical confinement and never emulating writes through hidden shell sessions. New/rename/delete files (#353) wait for host workspace services (v2.2) or a future official endpoint.
- **Terminal:** OpenCode PTY via one-time ticket; reconnect resumes by cursor; leaving the terminal page asks before closing a connection-scoped terminal.
- **Undo, labeled by effect (never one generic "Undo"):**
  - OpenCode: **Revert to here** (preview first; conversation + files when requested) → banner **Restore** (clears the staged revert = redo) / **Apply** (commit; also automatic on the next prompt); disabled while running.
  - Claude (v2.2): **Rewind files to here** (dry-run preview; excludes shell and subagent edits) and **Branch conversation**.
  - Codex, Pi, Muse, Grok: **Branch from here** ("files unchanged").
  - No `git reset`/`checkout`-based undo, ever.

### 5.13 Notifications and attention

- One **attention model** feeds in-app badges, tabs, tray, local notifications, and (v2.1) push sinks.
- Categories: needs approval, question/form, error, finished (root sessions), background work needs attention. Child completion updates the tray quietly.
- Suppressed for the focused session; deduplicated by cause; a tap deep-links to the exact session and re-validates the request before enabling an approval button.
- A push payload carries no conversation content by default; titles only when the user opts in. One the harness itself seals for the phone may carry it (#688), and Hide content then applies when it is shown. A notification the client itself raises shows the title and the content it already has, private on Android's lock screen; **Hide content** removes both everywhere (#700, option A).
- Settings state the limits plainly ("iOS: alerts arrive only while CodeWalk is open, or through your notifier app").

**Built (#309, ADR-076; #688, ADR-081).** The first four categories, from a client that is running; a child's request is raised under its root conversation. See `BEHAVIOR.md` (V2 notifications) and §17.

### 5.14 App-local features kept

Drafts and input history, canned answers, tabs and MRU switcher, pins and recents, exports (Markdown/JSON), message image export and forwarding, themes (37 presets, dynamic color, contrast, density), 14 locales with RTL, accessibility (semantics, text scaling, keyboard navigation, reduced motion), voice input and read-aloud, desktop tray and window chrome, release history, sanitized logs, self-update. They are rebuilt on the new domain model and keyed by full session identity.

### 5.15 What changes for v1 users (release-note material)

- Servers must run OpenCode 2; v1 servers show an explainer and the legacy link.
- CodeWalk keeps PDF selection disabled for OpenCode in the approved v2 product scope; convert a page to an image. Native PDF forwarding exists, but model recognition was not verified by E and enabling it needs a new product decision.
- No share links; no OpenCode defaults editor; titles come from the server.
- Provider quota bars for OpenCode are gone until the host connectors (v2.1); limit errors still show reset times.
- File editor saves are experimental, off by default, and unavailable unless remote containment is verified; new/rename/delete files wait for v2.2.
- "Archive" becomes a local hide.
- Android overlay and Android Auto replies return in v2.1 on the new attention pipeline.
- Symbol search in `@` mentions is removed.
- Managed desktop install now uses the shared `opencode service` with password and pairing.

---

## 6. Architecture

### 6.1 Topology

The diagram shows the full target architecture. Only Android/Linux clients are in the MVP; the remaining client targets follow MVP without changing domain/adapter boundaries.

```mermaid
flowchart LR
  subgraph Clients["CodeWalk app (Flutter): Android · iOS · Web · Linux · macOS · Windows"]
    UI["Features / UI\n(capability-driven)"]
    CORE["codewalk_core\nidentity · domain · reducer · policy"]
    OCA["OpenCode direct adapter\n(v2.0)"]
    HA["Host adapter\n(CHP client, v2.1)"]
    UI --> CORE
    CORE --> OCA
    CORE --> HA
  end
  subgraph Machine["User's machine (desktop or server)"]
    OCS["OpenCode v2 service\n:49374 · Basic + pairing"]
    HOST["CodeWalk Host (TypeScript / Node)\nCHP · pairing · journal · approvals · attention"]
    CX["Codex shared daemon\n(Unix socket)"]
    CL["Claude Agent SDK\n(stdio subprocess)"]
    PI["Pi RPC (stdio)"]
    MU["Muse MSP (stdio)"]
    GR["Grok ACP\n(WS or stdio)"]
    DS["dsh ACP (stdio)"]
  end
  OCA -- "HTTP + SSE (user network)" --> OCS
  HA -- "CHP over HTTPS/WSS (user network)" --> HOST
  HOST --> CX & CL & PI & MU & GR & DS
  HOST -. "observer / pass-through (v2.1)" .-> OCS
```

- **v2.0** ships the left side plus the OpenCode direct adapter only.
- **v2.1** adds the host, its Codex adapter, the OpenCode observer, and the host adapter in the app.
- Every arrow crosses only the user's own network (D08).

### 6.2 Design patterns and why each exists

| Pattern | Where | Why it is here |
|---|---|---|
| **Ports and adapters (hexagonal)** | `HarnessAdapter`/`SessionHandle` ports in `codewalk_core`; OpenCode and Host adapters implement them | The UI and state never depend on a protocol. Adding a harness means adding an adapter, not editing screens. |
| **Anti-corruption layer per harness** | Inside each adapter (Dart for OpenCode; TypeScript in the host for the rest) | Upstream vocabularies (OpenCode parts, Codex items, Claude SDK messages, MSP revisions) stay at the edge; the domain keeps one vocabulary. |
| **Canonical event model + pure reducer** | `SessionEvent` union → `reduce(state, event) → (state, effects)` | Deterministic, replayable, property-testable state. Replaces v1's 22.8k-line mutable provider. Effects (refetch, rehydrate) run outside the reducer. |
| **Capability descriptors (data, not booleans or subclasses)** | `CapabilitySet` per host/session, refreshed on reconnect | The UI asks "what can this session do and with what semantics?"; differences such as "fork, files unchanged" are explicit. |
| **Optional facets** | `QueueFacet?`, `UndoFacet?`, `WorkspaceFacet?`… on the ports | A missing feature is a `null` facet (compile-visible), not a method that throws "unsupported". |
| **Command + receipt (outbox) with idempotency keys** | Every mutation carries a `CommandId`; receipts: accepted · rejected · duplicate · uncertain | Safe retries and honest "delivery not confirmed" states; no content matching. |
| **Explicit state machines** | Connection, execution, submission, interaction, work item, revert (§6.9) | Prevents v1's busy/idle heuristics and "stuck running" bugs. |
| **Strategy per harness** | Permission-mode mapping, file-write strategy, attachment encoding | The same user intent maps to each harness's native mechanism. |
| **Registry + compatibility table** | Adapter registry; `compat` table `{min, knownBad}` (no tested window since #507) per harness | Version drift is caught by the minimum, known-bad list and contract tests; newer stable versions are not flagged in the UI (#507). |
| **Open unions / forward-compatible enums** | All wire decoding | Unknown event types and enum values decode into `Unknown…` values instead of failing. |

**Deliberately not used:** a dynamic plugin runtime, a message broker, an ORM, pass-through "use case" classes per method, or a new state-management framework. *Why:* v1's problem was structure, not the `provider` package; extra frameworks add surface without solving it.

### 6.3 Repository layout

Dart 3.8 supports pub workspaces [V `pubspec.yaml` sdk ^3.8.1]. Packages enforce layering mechanically.

```text
pubspec.yaml                     # workspace root (app)
packages/
  codewalk_core/                 # pure Dart: identity, domain, events, reducer, capabilities, policy, errors
                                 #   MUST NOT import Flutter, dart:io, Dio, or any harness package
  codewalk_net/                  # transports: HTTP client, SSE parser (UTF-8 safe), WebSocket,
                                 #   auth decorators (Basic, pairing token, proxy auth, Tailscale)
  harness_opencode/              # OpenCode v2 wire DTOs, client, event decoder, projection, capabilities
  harness_host/                  # CHP DTOs + client + mapper (v2.1)
  xterm/  tailscale/             # moved from third_party/ (kept)
lib/                             # Flutter app
  app/                           # bootstrap, composition root (get_it only here), router (go_router), deep links
  features/                      # onboarding, hosts, sessions, chat, composer, interactions, work,
                                 #   files, terminal, usage, settings, voice, export, updater, migration
  platform/                      # android (monitor, overlay later), desktop (tray, window, managed install),
                                 #   web, ios, notifications, secure storage
  shared/                        # theme, markdown/math/mermaid rendering, widgets, l10n bridge
host/                            # CodeWalk Host (TypeScript), from v2.1
contracts/codewalk-host-v1/      # CHP JSON Schema + example frames (shared by host and app tests), from v2.0 (G5)
test/contract/fixtures/<harness>/<version>/   # recorded wire sessions + expected canonical output
tool/ci/                         # architecture/import rules, OpenAPI usage check, drift jobs
```

**Rules (CI-enforced, gate G4):** `codewalk_core` imports nothing platform- or protocol-specific; `package:dio` only in `codewalk_net`/`harness_*`; `features/` never imports `harness_*`; no `part of` files; no Dart file above 1,500 lines (exceptions need a recorded reason); no harness-name comparisons in `features/`; no `get_it` lookups inside widgets.

**Transitional enforcement scope.** `V2-020` establishes an explicit path manifest for the new `packages/codewalk_*`, `packages/harness_*`, `lib/app/`, `lib/features/`, `lib/platform/`, `lib/shared/` and temporary v2 entry point. G4 applies there from their first commit. Retained v1 reference paths are excluded temporarily, but new v2 code MUST NOT import them, directly or transitively; port a reusable leaf into a governed path with its tests instead. List generated and vendored files separately, with narrow reasons for any size-rule exclusion; never exclude authored v2 code wholesale. Remove the legacy exclusions at `V2-084`. CI must also discover tests in each new package and build the v2 entry point; passing the current root-only `make check` is not evidence that those packages or the v2 bootstrap were tested.

**State management:** keep `provider` with small `ChangeNotifier` controllers (one per open session, plus index, attention, usage, settings). Add `go_router` for routes and deep links (`codewalk://pair?…`, `codewalk://s/<host>/<session>`). Remove `dartz` (use a sealed `Result`). *Why:* minimal churn, explicit ownership, and v1 had no named routes or deep links.

### 6.4 Identity

```dart
extension type HostId(String value) {}            // CodeWalk-local UUID of a paired target:
                                                   // an OpenCode endpoint profile or a CodeWalk Host
extension type HarnessInstanceId(String value) {} // harness kind + installation/profile on that host
                                                   // (two CODEX_HOME folders are two instances)

final class SessionRef {                           // the ONLY key for caches, drafts, tabs, notifications
  const SessionRef(this.host, this.harness, this.nativeId);
  final HostId host;
  final HarnessInstanceId harness;
  final String nativeId;                           // ses_…, thread UUID, Claude session id, …
}

final class ProjectRef {
  const ProjectRef(this.host, this.canonicalDirectory, {this.upstreamProjectId});
  final HostId host;
  final String canonicalDirectory;                 // normalized with the HOST's rules (Windows case,
                                                   // UNC, separators); the phone never resolves symlinks
  final String? upstreamProjectId;
}
```

Rules: a URL is an alias, not an identity; a session that moves directories keeps its identity; fork lineage and parent/child lineage are separate fields; the same OpenCode service reached directly and through a host is linked only by explicit, verified aliasing (never by URL similarity); a copied host installation must not inherit the original's identity.

### 6.5 Canonical domain model (representative)

Project listings carry `ProjectInfo(ProjectRef ref, {Uri? icon})`: optional, harness-neutral presentation metadata separate from project identity. Adapters supply an image when available; other harnesses retain the themed folder/source glyph. This read-only presentation field adds no capability or editing control and is not persisted in `ProjectRef`, tab preferences or the CHP identity schema.

```dart
sealed class TimelineItem {
  ItemId get id; String? get turnId; ItemStatus get status; Provenance get source;
}
final class UserInput      extends TimelineItem { /* text, attachments, mentions, DeliveryState delivery, CommandId? commandId */ }
final class AssistantText  extends TimelineItem { /* text, complete, prefixMissing */ }
final class Reasoning      extends TimelineItem { /* text, complete (only what the harness exposes) */ }
final class ToolCall       extends TimelineItem { /* ToolKind kind, rawName, input, output, ToolDetail? detail, SessionRef? child */ }
final class ShellRun       extends TimelineItem { /* command, exitCode, OutputRef output */ }
final class Notice         extends TimelineItem { /* selection change, synthetic continuation, compaction, system */ }
final class TurnOutcome    extends TimelineItem { /* succeeded | failed(ErrorInfo) | interrupted(reason) */ }
final class UnknownItem    extends TimelineItem { /* rawType, fallbackText — rendered as a neutral chip */ }

enum ToolKind { shell, read, edit, write, search, fetch, webSearch, mcp, subagent, question, skill, other }

sealed class SessionEvent { EventMeta get meta; }   // meta: SessionRef, source cursor/seq, receivedAt, raw ref
// ItemUpserted(item) · ItemDelta(itemId, field, text) · ItemsRemoved(fromItemId)
// ExecutionChanged(ExecutionState) · RetryScheduled(attempt, at, ErrorInfo)
// PendingInputChanged(List<PendingInput>)   — steer/queue chips, level-set (replace, never merge)
// InteractionOpened(InteractionRequest) · InteractionResolved(id, by: self|elsewhere|policy|expired)
// WorkChanged(List<WorkItem>)               — background children and shells, level-set
// PlanChanged(PlanSnapshot) · UsageObserved(UsageObservation) · SelectionChanged(Selection)
// RevertChanged(RevertState) · SessionInfoChanged(SessionInfo) · ResyncRequired(reason) · UnknownEvent(raw)
```

**Reducer invariants.** Upserts are idempotent by stable id. A delta appends only to an open item of the current stream generation; a delta for a completed or unknown item is dropped. A completion (`ended`) replaces provisional content. A retry that reuses a message id starts a new generation. Level-set events replace collections. A snapshot never regresses state that newer events already established. The reducer returns effects (`Refetch`, `Rehydrate`, `Notify`) instead of performing I/O.

**Interactions.**

```dart
final class InteractionRequest {
  InteractionId id; SessionRef session; SessionRef? origin;  // origin = child session shown in a parent
  InteractionKind kind;            // permission | form | planApproval | elicitation | other
  String title; ToolDetail? subject; FormSpec? form;
  List<ApprovalChoice> choices;    // ordered, as offered by the harness; never invented
  bool autoApprovable;             // false for forms, plan approvals, interaction-required, unknown choice sets
}
final class ApprovalChoice { String id; String label; bool allows; Scope scope; bool acceptsNote; String? scopePreview; }
// Scope: once | session | persistentProject | persistentRule
```

**Usage and errors.**

```dart
final class UsageObservation {
  UsageScope scope;                // turn | session | sessionTree | account | model
  TokenBreakdown? tokens;          // input, output, reasoning, cacheRead, cacheWrite
  Cost? cost;                      // amount, currency, estimated, partial, cumulative
  ContextMeter? context;           // used, limit, measured | estimated
  List<QuotaWindow> windows;       // id, label, usedPercent (may exceed 100), resetsAt, source
  DateTime observedAt; UsageSource source; // native | hostConnector | estimate
}
final class ErrorInfo {
  ErrorKind kind;                  // auth | quota | rateLimit | contextOverflow | network | contentFilter
                                   // | permissionRejected | toolFailure | versionUnsupported | protocol | unknown
  bool retryable; DateTime? retryAt; String rawType; String rawMessage; ErrorAction? action;
}
```

### 6.6 Ports

```dart
abstract interface class HarnessAdapter {
  HarnessDescriptor get descriptor;                  // kind, version, stability, compat state
  Stream<ConnectionState> get connection;
  Future<CapabilitySet> capabilities({SessionRef? session});
  Future<Page<SessionSummary>> listSessions(SessionQuery query);
  Future<SessionHandle> open(SessionRef ref, OpenIntent intent);   // viewHistory | attachLive | continueInactive
  Future<SessionHandle> create(CreateSession request);              // commandId correlates; retry safety is operation-specific
  CatalogFacet get catalog;                          // models, agents, efforts, commands, skills
  WorkspaceFacet? get workspace;                     // files, search, terminal (null when absent)
}

abstract interface class SessionHandle {
  SessionRef get ref;
  Stream<SessionEvent> get events;
  Future<SessionSnapshot> snapshot({HistoryCursor? before, int limit = 50});
  Future<CommandReceipt> send(PromptDraft draft, {required CommandId id, Delivery? delivery});
  Future<CommandReceipt> interrupt(InterruptTarget target);         // turn | child | allBackground
  Future<CommandReceipt> respond(InteractionId id, InteractionResponse response);
  Future<CommandReceipt> select(SelectionChange change);            // model | agent | effort | permissionMode
  QueueFacet? get queue; UndoFacet? get undo; WorkFacet? get work; LifecycleFacet? get lifecycle;
  Future<void> detach();                             // stops observing; never stops the agent
}
```

An unavailable operation returns a typed `CapabilityUnavailable` **before** any mutation is sent; hiding the button is not the only enforcement.

**Retry contract by operation.** Record whether create, prompt, interrupt, interaction response, selection and workspace mutations have a verified same-command replay guarantee for the connected version and lifecycle phase. A command id alone does not confer idempotency. [V2-005B](test/contract/fixtures/opencode/2.0.22/b/README.md) observes 2.0.22 create replay separately from pending/promoted/cancelled prompt replay: changed create fields are ignored; changed pending prompt content is ignored; cancelled prompt IDs can be re-enqueued; promoted replay may echo a requested delivery without changing original history. Preserve the exact original payload, identity and scope before mutation. On uncertain delivery, reconcile authoritative state and replay only an unresolved command with the demonstrated phase-specific guarantee. Cancellation requested, submitting or uncertain fences the original send until reconciliation; known cancellation or settlement never automatically resends. Otherwise retain `uncertain` until resolved or the user deliberately resends. No automatic retry may create a second session or turn merely because a different replay scenario was safe.

### 6.7 Capability model

```dart
final class Capability {
  const Capability(this.support, {this.reason, this.semantics, this.constraints = const {}});
  final Support support;            // native | host | extension | experimental | unavailable | unknown
  final String? reason;             // shown on disabled controls
  final String? semantics;          // e.g. "conversation fork; files unchanged"
  final Map<String, Object> constraints; // e.g. {"maxBytes": 20971520, "mime": ["image/png", …]}
}
```

Capability names (grouped): `history.{list, read, resume, liveAttach, fork, archive, rename, delete, countChildren, deleteRunning, promptIndex}`, `sessions.{search, title.regenerate, title.origin}`, `input.{steer, queue, cancelQueued, editQueued, images, documents}`, `approval.{interactive, allowAllOnce, unrestricted, nativeModes, sandboxSeparate, saved}`, `forms`, `plan`, `work.{children, background, stopChild, moveToBackground, childInput}`, `undo.{conversation, files, redo}` (with mechanism stage | fork | rewindFiles | truncate), `files.{list, read, find, grep, write, export}` (stable | experimental), `media.{output}`, `changes.{read}`, `automations.{manage}`, `mcp.{manage}`, `terminal.{pty, persistent, userShell}`, `catalog.{models, agents, effort, commands, skills, mentions}`, `usage.{tokens, cost, context, quota}`.

**Effective capability** = intersection of: adapter support for the connected version; negotiated server features (OpenCode `/api/info` + route presence, Codex `initialize`, Claude `system/init`, Muse granted capabilities + schema fingerprint, ACP `agentCapabilities`); session ownership and state; selected model's modalities; administrator restrictions; client platform. **Unknown means unavailable** until verified; capabilities are never discovered by trying a mutation. A `method not found` or "requires experimental API" reply downgrades the capability and records a diagnostic.

### 6.8 Event envelope, ordering, reconciliation

```text
EventEnvelope {
  schemaVersion: 1
  stream:  { id, epoch, seq }        // CodeWalk ordering (host journal or client adapter) — NOT upstream causality
  session?: SessionRef
  source:  { harness, version, nativeType, nativeEventId?, nativeCursor?, aggregateId?, aggregateSeq?, durable }
  receivedAt
  event:   DomainEvent
  rawRef?                            // bounded, redacted diagnostic capture; disabled by default
}
```

- Sequence numbers travel as strings in JSON (64-bit precision on Dart Web and JavaScript).
- Upstream cursors stay opaque. OpenCode durable sequences are per aggregate and may skip internal records; a gap is not proof of a lost public event [V].
- On a gap in the **CodeWalk stream sequence**, or a discontinuity actually defined as loss by the native protocol, the consumer emits `ResyncRequired` and repairs from an authoritative snapshot. Do not treat allowed skips in an upstream per-aggregate sequence as missing public events; it never invents missing history.
- Multi-client: CodeWalk serializes its own mutations per session but never claims to lock other clients (TUI, IDE). Conflicts surface as "changed elsewhere" and trigger a refresh.

### 6.9 State machines

```text
Connection:  unpaired → authenticating → connecting → hydrating → live ⇄ degraded → reconnecting → hydrating
             terminal until the user acts: authRequired · incompatible
Execution:   unknown | idle | running | waitingForApproval | waitingForInput | retrying(at)
             | interrupting | interruptedPendingResume        (last outcome: succeeded | failed | interrupted)
Submission:  draft → sending → admitted(steer|queue) → delivered → settled
             sending → rejected | uncertain                   (uncertain → reconciled | resent by the user)
Interaction: pending → submitting → resolved(self | elsewhere | policy | expired) | failed (answer kept)
Work item:   queued → running ⇄ waiting → completed | failed | cancelled | unknown   (+ completionScope)
Revert:      none → staged → committed | cleared                (OpenCode)
```

A parent can be idle while children run. A disconnect changes connection confidence, never execution outcome.

### 6.10 OpenCode v2 adapter (v2.0)

**Connection and auth.** Endpoint profile = base URL + transport (plain, proxy auth, Tailscale) + credential (password or pairing token, in secure storage). Probe `GET /api/info` with auth; validate JSON shape and major version; handle `503 {code: service_starting | service_failed | service_stopping}` with `retry-after`. Web uses `fetch` streaming with the `Authorization` header (never `?auth_token=` in long-lived URLs); PTY uses its one-time ticket.

**Event stream and hydration (every connect and reconnect).**

1. Open `GET /api/event`, wait for `server.connected`, and buffer subsequent events (bounded).
2. Fetch `GET /api/session/active`; for each open session: session info, newest message page (`order=desc&limit=50`), inbox, pending permissions and forms (these lists are location-scoped: fetch per known directory).
3. Apply snapshots, then the buffered events through the reducer. Follow the official reference reducer's hydration protections, including the inbox→history promotion race [V `client-solid-data.reference-reducer.ts:593–640`]: never drop an admission observed live because two non-atomic reads missed it.
4. Optional, behind a flag: if the experimental durable log is available and a last durable sequence is known, apply `log?after=<seq>&follow=false` and treat `log.synced` as the watermark.
5. Text that was mid-stream during the gap shows "…" until its `ended` event (or the message fetch) replaces it.
6. Parse SSE in a background isolate on IO platforms; post at most one batch per 100 ms per session to the UI. *Why:* a janky UI must not let the subscriber fall 4,096 events behind and be dropped.
7. Watchdog: 45 s without bytes (three missed heartbeats) → reconnect. Backoff 1 s → 30 s with jitter; immediate retry on app resume or network change.

**Sending.**

- Mint a `msg_…` id in the official format (time-ordered; use a server-clock offset learned from event timestamps, because revert compares ids) and persist it with the draft before the request.
- `POST /api/session/{id}/prompt {id, text, files, agents, skills, delivery, resume}`; the response's inbox item is the admission.
- Timeout or disconnect after sending → reconcile inbox/history and retry an unresolved command with the same id, exact original payload and scope only when the connected version/lifecycle phase has the verified guarantee (bounded: 3 attempts with backoff). Cancel requested/submitting/uncertain fences original-send replay; known cancellation or settlement never auto-resends. On 409, show the actual identity/lifecycle conflict and keep the draft; 2.0.22 does not reject changed pending text with 409. Otherwise use the uncertainty path below; create and other mutations follow their own guarantees (§6.6).
- If SP-01 shows client ids misbehave: omit `id`, correlate via `metadata.cw.commandId`, and resolve uncertainty by reading inbox and newest messages before allowing a manual resend.
- Default delivery is **steer**; queued items are listed from the inbox and can be cancelled (`DELETE`) or switched (`PATCH`).

**Selection.** Apply model/agent/variant with the session endpoints and wait for confirmation before sending; render selection changes as notices.

**Permissions.** Map modes per §2 D05 / §5.4. "Allow all" replies `once` to every `permission.asked` for every session the client observes (all sessions, per D05), except requests marked non-automatic. Unrestricted = `PATCH /api/session/{id} {permissions: […prior, {action:"*", resource:"*", effect:"allow"}]}` remembering exactly what CodeWalk added.

**Forms.** Map `form.created/replied/cancelled`; render every declared field type; question-tool forms use `q0…qN` keys, other forms use their own keys (do not hardcode `q*`); forms with a global owner (MCP elicitation) show their location.

**Children.** Discover by tool metadata `sessionID` (ephemeral, only while the foreground call runs), `GET /api/session?parentID=`, `GET /api/session/active`, and `session.created` with `parentID`. Requests of deeper descendants show in every open conversation above them (#679): the location lists `GET /api/permission/request` and `GET /api/form` tell who asks, the chain of `parentID` who is below whom, and the per-session lists what is asked. Stop a child with `POST /api/session/{child}/interrupt`. "Move all running work to background" = `POST /api/session/{id}/background`. Interrupting a parent stops foreground children only [I].

**Revert, fork, diff.** `revert/stage` after a preview (staging may apply files immediately), `DELETE …/revert` = restore, `revert/commit` = apply; 409 while running → "another client is running this session". Fork with `before` message. Diff with `GET /api/session/{id}/diff?from&to`.

**Files, terminal, shell.** List/find/read; experimental write only when both the setting and SP-01's containment requirement pass (§5.12); PTY via ticket; `!` shell mode via `POST /api/session/{id}/shell`.

**Never used.** `session.status`/`session.idle` (no publisher); `GET /api/credential` (returns secrets); v1 routes; share; v1 `/todo` route; config writes beyond `shell`.

**Version policy.** `compat`: `min 2.0.20` plus a known-bad list; there is no tested window since #507 (2026-11-27). Below min → blocked with upgrade instructions. Above the minimum → allowed with no version chip (#507, 2026-11-27). A nightly CI job diffs the live `/openapi.json` of the latest release against the operations CodeWalk uses and opens an issue on change (`V2-056`).

### 6.11 CodeWalk Host (v2.1 and later)

#### 6.11.1 Responsibilities

- **Process owner and supervisor** for harnesses without a shared server (Claude SDK queries, Pi RPC, Muse MSP, ACP agents). Never stops externally owned services (OpenCode service, Codex daemon).
- **Translator**: native protocol → canonical events (CHP). Raw frames are kept only as bounded, redacted diagnostics.
- **Connection authority** for remote clients: pairing, device tokens, Origin checks, WebSocket tickets for browsers.
- **Replay buffer and command receipts** so phone disconnects lose nothing the host observed.
- **Sole automatic approval responder** for the sessions it can see, implementing D05 24/7.
- **Attention inbox** and push sinks (D07).
- **OpenCode observer / pass-through** (v2.1): watch-only subscription for attention and 24/7 approvals; optional same-origin pass-through for Web clients. Not a second OpenCode timeline implementation: the app keeps its Dart OpenCode adapter.
- **Workspace services** for harnesses that lack them (v2.2): files, search, git status/diff, uploads, PTY.

**Non-goals.** Not a database of record (harness stores stay authoritative), not a relay service, never a holder of provider credentials.

#### 6.11.2 CodeWalk Host Protocol (CHP) v1 — sketch, finalized in `V2-025`

- `GET /cw/v1/info` → host id, versions, harness list with install/auth state and compatibility.
- `POST /cw/v1/pair/claim` (code in the body) → per-device token (stored hashed on the host, revocable).
- `POST /cw/v1/ws-ticket` (authenticated) → single-use short-lived ticket for browser WebSockets.
- `GET /cw/v1/sessions?…`, `GET /cw/v1/sessions/{ref}/snapshot?before&limit` → canonical pages produced by the same mapper as live events, from the harness's own history.
- `POST /cw/v1/commands` → `{commandId, …}` → receipt `{state: accepted | rejected | duplicate | uncertain, nativeRef?}`; receipts kept 24 h; an acknowledgment means admitted, not finished; reconnect never replays mutations automatically.
- `POST /cw/v1/uploads` (binary, size-limited, content-addressed); workspace routes under `/cw/v1/workspace/…` (v2.2).
- `WS /cw/v1/events` frames: `hello {protocol, host, harnesses}` · `event {stream, seq, session, kind, at, data, source}` · `resync {session, reason}` · `ping/pong`. `subscribe {afterSeq}` replays from the live ring or answers `resync` so the client re-snapshots.

Default retention (tunable after measurement): live ring 2,000 events or 8 MiB per session; durable facts journal 24 h or 64 MiB per host; deltas are coalesced (about 50 ms) and not persisted once their item completes; approvals, forms and terminal states are never dropped to relieve pressure.

#### 6.11.3 Security

Loopback bind by default; remote exposure is explicit (`--bind`) and documented with VPN/TLS recipes. Pairing codes: single-use, 5 minutes. Origin allowlist and `Host` header validation (DNS-rebinding defense). No long-lived credentials in URLs, logs, or notification payloads. Workspace access confined to registered project roots with symlink-escape checks. No generic remote shell endpoint. Install recipes come only from a built-in allowlist, never from repository files or protocol payloads.

#### 6.11.4 Storage

SQLite (built-in `node:sqlite` if the pinned Node supports it reliably, otherwise a binding with tested prebuilds — decided in `V21-001`) for device registry, session index overlays (local archive, pins), command receipts, durable facts journal, attention inbox. One storage boundary; no second persistence system.

#### 6.11.5 Lifecycle and packaging

Single-instance lock; user-level service registration (`systemd --user`, launchd agent, Windows scheduled task/service); lazy spawn of harness processes; idle eviction only when the adapter can resume without losing running work; graceful stop sends interrupts first; orphan cleanup on start; resource caps. Bundled pinned Node runtime on desktop; npm package for headless servers. G5 establishes the app-facing schema in v2.0; SP-09 proves Linux x64/ARM64, macOS (signed/notarized), and Windows x64/ARM64 packaging, or the recorded npm-only fallback, before freezing the CHP **server implementation/distribution** in v2.1. Packaging does not become an implicit v2.0 prerequisite. If it exposes an app-facing contract defect, follow the schema's versioning rules and §17 rather than silently changing the published contract.

#### 6.11.6 Approvals with a host present

For an explicitly linked direct OpenCode profile and CodeWalk Host observer, `approval.hostResponder` is a **CodeWalk-owned** coordination signal delivered through the authenticated CHP connection, not an invented field in OpenCode `/api/info`. `V21-004`/`V21-007` must define the endpoint/observer identity, effective per-session mode and policy revision, activity renewal, expiry and restart epoch. Only a verified alias (§6.4) and a current activity signal suppress that CodeWalk client's automatic replies; URL similarity or an old cached flag does not.

The host is the sole automatic responder while its verified authority is current. Mode changes are submitted to that authority and acknowledged before the UI claims the new effective mode; an unavailable host leaves the requested change pending. When authority expires or the observer stops, clients resume the no-host behavior using the last acknowledged effective mode, reconciling pending requests first. A returning host renews authority before taking over. Native clients remain independent: first reply wins and late responses are dismissed as "already resolved". Prove phone + desktop + host behavior for Ask/Allow all, lost CHP connectivity, observer failure, restart, stale signals and native-client replies; do not promise globally atomic handover without upstream support.

### 6.12 Direct adapter rule (D01 clause)

A harness MAY get a direct adapter in the app (bypassing the host) only when **all** hold:

1. Its server is official and documented (not a community proxy).
2. It is authenticated and supports TLS or works through the user's tunnel without weakening auth.
3. It shares sessions with the harness's own clients (multi-client), so D13 holds.
4. Its protocol is stable or pinnable, and its event stream supports reconnect without silent loss (replay or authoritative snapshots).
5. Browser use is possible (CORS/Origin) or the harness is excluded from Web.

Codex meets the rule through SSH (ADR-072): its daemon is official, SSH authenticates and encrypts, the sessions are the terminal's own, a reconnect reads an authoritative snapshot, and the Web is excluded. Otherwise the harness goes through the host. The host MAY still connect to such servers (for 24/7 approvals and attention). *Why:* every direct adapter is another protocol translated in Dart and released through app stores; it must buy real value. Grok's `agent serve` is a candidate once it meets the rule (today: no TLS, single shared secret).

**Amendment, 2026-12-18 (product owner, ADR-073).** Claude Code meets the rule only with ADR-073's exception: it uses the official stream-json CLI over authenticated SSH, but has no official server (condition 1) or shared live terminal sessions (condition 3). Condition 4 holds through the run-ID and byte-offset cursor, gap and truncation detection, resync from transcript history and pending requests, and version-pinned recordings. Condition 5 holds because the Web is excluded.

**Amendment, 2026-12-21 (product owner, ADR-074).** Antigravity meets the rule only with ADR-074's exception, like ADR-073: it speaks ACP v1 to the user's installed `agy acp` over authenticated SSH, but has no official server (condition 1) or shared live sessions (condition 3). Condition 4 holds through the run-ID and byte-offset cursor, resync from `session/load` replay, and version-pinned fixtures of agy 1.6.1. Condition 5 holds because the Web is excluded.

### 6.13 Per-harness integration notes

**Codex (v2.1).** Attach to the **shared daemon** (start it with `codex app-server daemon start` if absent): either connect to its Unix socket with WebSocket framing or spawn the official `codex app-server proxy` and speak over its stdio (needed on Windows if Node cannot reach the socket path) [U SP-09/V21-005]. Never present a separately started `--listen ws://` server as an attachment to the default daemon's live sessions. Negotiate against the **connected app-server's** reported version (the daemon's when attached to it), not the CLI's. Route every notification by `threadId`. `thread/list` with explicit `sourceKinds` (cli, vscode, exec, appServer, subAgent) so terminal threads appear. Approvals: "Allow all" answers `accept` (never `acceptForSession` or policy amendments, which persist); Unrestricted = `approvalPolicy: "never"` plus an explicit, separate sandbox choice (`danger-full-access` shown in red); respect `configRequirements/read`. Wire enum spellings differ from docs (`on-request`, `workspace-write`) [V]. Steer with the expected active turn id; queue only when the experimental API is negotiated. Usage from `thread/tokenUsage/updated`; quota from `account/rateLimits/*` (sparse updates merged by window id; `ordinaryUsageAllowed: null` means unknown). No file undo (`thread/rollback` was removed); "Branch from here" = fork. `command/exec` terminals die with their connection; the host keeps that connection while phones come and go. Child threads may reject direct input (`canAcceptDirectInput`). Images as data URLs or host paths, never HTTP URLs. Use `clientInfo.name = "codewalk"`; local/open-source use only (no commercial relay) per Codex terms [V `plan/20` §6].

**Codex, observed on 0.166, 0.173 and 0.178 (2026-12-17); wins over the paragraph above where they differ.** `turn/start` on a busy thread silently steers, so start only when idle; steer with `expectedTurnId`; queue with `thread/queue/add`. `clientUserMessageId` does not deduplicate: never resend, find the message by its client id after a reconnect. Resume with `threadId` alone, or the overrides change the terminal's session. Joining in the middle of a message has no prefix until `item/completed`. The plan is live only. Never answer a server request the app does not know: an error reply cancels it for every client. A missing method answers -32601, or -32600 quoting the method sent. A client that is not subscribed sees `waitingOnApproval` but not the request: resume to get it. A daemon restart loses a pending approval and interrupts its turn. Collaboration modes Default and Plan are shown as Build and Plan; they are modes, not agents.

**Native listener option, still behind the host.** SP-02 also verifies a dedicated authenticated `codex app-server --listen ws://…` with the TUI explicitly using `codex --remote` (§3.3). If that option is supported later, the host connects to the selected app-server and negotiates its version; the app still speaks CHP. Keep daemon-attached and dedicated-listener sessions/ownership distinct, and never imply that the latter controls an already-running default daemon. Do not run the same live thread concurrently through independent app-server processes without verified ownership behavior [U SP-02].

**Claude Code (v2.2).** **Superseded for the direct adapter by ADR-073.** One long-lived `query()` in streaming-input mode per open session, inside the host, driving the user's installed, unmodified `claude` binary (`pathToClaudeCodeExecutable`; do not bundle the proprietary SDK/CLI until licensing is cleared, `V22-004`). Always pass `permissionMode` explicitly, `includePartialMessages: true`, `enableFileCheckpointing: true`, `perTaskStopAffordance: true` (only with a stop control in the UI), `forwardSubagentText: true`, and the user's environment. `canUseTool` and elicitation become interaction requests; AskUserQuestion and plan approval are never automatic; "Allow all" allows without `updatedPermissions` (no persistent rules); Unrestricted = `bypassPermissions` only if permitted (refused as root). External sessions: `listSessions` (+`getSessionMessages`) and resume when the transcript is idle; otherwise read-only/fork; never override `CLAUDE_CODE_ENTRYPOINT` to appear in the terminal picker. Interrupt race (#98713): if a stop is ignored, re-send it after the next `system/init` and show "stop requested". Usage: `total_cost_usd` is cumulative (never sum it); quota from `rate_limit_event`; experimental usage pull only behind the connector framework. Authentication only through Anthropic's official host flow or a user API key; CodeWalk never offers a Claude login or touches tokens; naming must not imply an official Anthropic product.

**Claude Code, observed on 2.1.322 and 2.1.350 (2026-12-18); wins over the paragraph above where they differ.** `initialize` returns models with effort levels, commands, agents, account and capabilities. A repeated `initialize` lists pending requests. Duplicate answers are ignored. A UUID never runs twice, even after `--resume`; a partial input line exits the process. `AskUserQuestion` and `ExitPlanMode` arrive as `can_use_tool` with `requires_user_interaction`. The `ExitPlanMode` request has empty input; the plan text is in the assistant's `tool_use`. `TodoWrite` is disabled in `-p`. An interrupt with a pending request emits `control_cancel_request`. `command_lifecycle` reports `queued`, `started`, `completed` and `cancelled`.

**Claude project activation.** The research snapshot records that SDK/headless execution skips the workspace trust dialog and can load project hooks/MCP [V `plan/21` §9; revalidate in SP-03]. Reading saved history does not authorize starting that runtime. Superseded on 2026-12-19 (§17): CodeWalk does not ask to trust a project; sending starts the run directly, as on Codex and OpenCode servers, so project hooks and settings apply once a run starts.

**Pi (v2.2).** One `pi --mode rpc` process per active session; strict LF-only JSONL framing (Unicode line separators inside strings are content); read stdout continuously (backpressure stalls Pi). Settled = `agent_settled`, not `agent_end`. Session listing via the SDK `SessionManager` in the host. No permission system: the mode chip reads "Pi does not ask for approval"; "Ask" is unavailable unless a future CodeWalk Pi extension provides gating. Steer / follow-up queues, `clear_queue`, abort; thinking levels `off…max`; `/skill:name`. Pass project trust explicitly at start.

**Muse Code (v2.3, after a distribution/licensing gate).** MSP v1 through `muse serve` (official TypeScript SDK where suitable); check the schema fingerprint on connect; every mutation carries a UUIDv7 `commandId` (safe same-command retry); approvals use server-minted choices and the current requirement id (a stage-one answer must never resolve stage two); `sessionInUse` → read-only until released; usage windows from `usage/read`/`usage/changed` (percentages may exceed 100); respect the 10 MiB frame cap including base64 overhead.

**Grok Build (v2.3).** ACP v1 through the official TypeScript SDK, plus a versioned `x.ai/*` extension profile enabled only for extensions advertised in `initialize`. Prefer a host-owned connection to a user-started `grok agent serve` (bound to loopback) or stdio. "Allow all" = `allow_once`; Unrestricted = always-approve/yolo where not locked by administrators (deny rules and hooks still apply). Rewind is conversation-only ("files unchanged").

**dsh (experimental).** Generic ACP profile; label "earlier transcript unavailable through this connection" on resumed sessions; one prompt at a time; host answers one-shot approvals; `never` policy = reject, not allow.

**Generic ACP agents (backlog).** Conservative capability defaults; ACP v2 only behind an experimental flag once it stabilizes.

### 6.14 Bounded polling (the only polling allowed)

| Purpose | Cadence | Stops when |
|---|---|---|
| Health of hosts without a live stream | 60 s while the host list is visible (5 min on cellular) | List hidden or app backgrounded |
| Degraded mode (stream cannot connect but HTTP works) | Repair reads at 5, 15, 30, 60 s; at most 10 min | Stream recovers, nothing active, or budget exhausted |
| Permission/form catch-up per known directory | On connect and on resume only | — |
| Android catch-up (monitor not running) | WorkManager ≥ 15 min, only while tracked work is active | No active work, Data Saver, or user disabled |
| External history index (host, harnesses without events) | File-system watch with 500 ms debounce; fallback 30 s while the list is visible | List hidden |
| Native quota reads | On opening the usage panel; minimum 60 s TTL | Panel closed |
| Experimental vendor connectors | ≥ 15 min while the usage panel is visible; honor `Retry-After` | Opt-out, auth failure, or panel closed |
| Background shell output | 1 s cursor reads while that output view is open | `shell` exits or view closed |
| Sign-in of an MCP server (#698). Missing signal: OpenCode sends no event of a sign-in attempt. Scope: one read of its state. Cost: about 200 bytes each time | 2 s while its dialog is visible | It ends, the dialog closes or hides, or the attempt's lifetime (10 min) plus 1 min |
| Runs of the Claude Code conversations that are not open (#729). Missing signal: no stream tells of them. Scope: one script over the live runs of the server shown, each log searched there for requests and turn ends, a few lines each brought back | 10 s while one of them works or waits, else 60 s, while its list is followed | List not followed or connection down |
| MCP servers of a project (#698, #725 on Claude Code, which sends no event), only without a live event stream, whose `mcp.status.changed` tells otherwise. Scope: the list and the integrations of one project, while a server starts and for 30 s after a sign-in or sign-out. Cost: up to a few hundred KB each time, since the integrations name every provider | 3 s while the screen is visible | Nothing starts, screen closed or hidden, or 5 min after the user last acted |
| Automations of a server (#697). Missing signal: OpenCode sends no event of them. Scope: one list read, of the server whose screen is open, only while a row is running or a run asked for there has not answered. Cost: about 1 KB per automation plus up to 32 KB of its last output, each time | 3 s while the screen is visible | Nothing runs, screen closed or hidden, or 5 min after the user last acted |

Everything else is event-driven. v1's send-completion watcher, 2 s status polling, and refetch-per-delta are deleted. Any adapter needing more polling must document the missing upstream signal, its scope, maximum duration, and cost.

### 6.15 Performance and battery budgets (targets to measure, not observed results)

- Cached session to first useful content: < 200 ms p95 on the reference Android device.
- Reducer batch: < 5 ms p95; UI flush at most once per frame, stream coalescing 50–100 ms.
- Resident timeline ≤ 500 items per session (pages of 50; LRU of open sessions); large tool output paged and decoded off the UI isolate above 256 KB.
- One OpenCode event stream per endpoint; zero network activity when backgrounded with nothing tracked.
- Android monitor battery and data cost measured over an 8-hour run before it is recommended in UI copy.
- Bandwidth checkpoint (G-BW, not a release gate): if SP-01 shows the unfiltered global stream is too expensive on cellular with several concurrent sessions, prioritize the host's OpenCode pass-through with server-side coalescing in v2.1. Record the measured device/network, session mix and decision threshold rather than presenting an unmeasured budget as passed.

### 6.16 Security and privacy rules

- Secrets only in platform secure storage (Keychain, Keystore, libsecret, DPAPI); Web keeps credentials in session memory by default.
- No credentials in URLs (except one-time tickets), logs, exports, or notifications.
- Never call `GET /api/credential` except for quotas (ADR-066); never read harness credential files.
- The return address of an MCP sign-in may hold a one-time code: hidden while typed, checked on the device, sent once to the profile's own server, and never stored, shown, logged or repeated by an error (ADR-078).
- Redact diagnostics; raw frame capture is opt-in, bounded (10 MiB), and excludes auth frames, attachment bodies, and secret form answers.
- Credentials are bound to their origin; never forwarded across redirects.
- Host workspace writes check root containment, symlinks, and an expected content hash; atomic replace; conflicts are reported, not overwritten.

---

## 7. Harness capability matrix

Legend: **N** native · **E** experimental upstream · **X** vendor extension · **H** provided by the CodeWalk Host · **P** partial · **L** CodeWalk-local only · **—** unavailable · **?** verify in the named spike.

| Capability | OpenCode v2 | Codex | Claude Code | Antigravity | Pi | Muse Code | Grok Build | dsh |
|---|---|---|---|---|---|---|---|---|
| Release | v2.0 | v2.1 | v2.2 | next minor | v2.2 | v2.3 | v2.3 | experimental |
| Surface | HTTP + SSE `/api/*` (direct) | app-server v2 JSON-RPC via shared daemon, over SSH (direct) | stream-json CLI over SSH (direct) | ACP v1 stdio (`agy acp`) over SSH (direct) | RPC JSONL stdio | MSP v1 stdio | ACP v1 + `x.ai/*` | ACP v1 stdio |
| Discover external sessions | N | N (`sourceKinds`) | N (local history) | N (`session/list`, cwd) | H (SDK) | N | N/X | P (roots) |
| Live attach | N | N | N for CodeWalk runs, — for terminal sessions | N for CodeWalk runs, — for others | — | ? (lease) | ? (shared serve) | — |
| Streaming text / reasoning | N (`ended` authoritative) | N | N (main thread) | N (reasoning when the model emits thought chunks) | N | N | N | P (committed chunks) |
| Tool calls and output | N | N | N | N | N | N | N | P |
| Approvals | N once/always/reject | N accept/session/decline/cancel | N `canUseTool` | N allow once / reject once | — (none by design) | N server-minted choices | N ACP options | P one-shot |
| MCP servers (state, connect, sign in, sign out) | N state and sign-in, E connect | ? (`mcpServerStatus/list`, `mcpServer/oauth/login`) | E state and on/off (2.1.358) | — | — | — | — | — |
| Automations (list, pause, run, delete) | E (2.4.0; run now 2.4.5) | — | — | — | — | — | — | — |
| Saved approvals (list, revoke) | N | — | — | — | — | — | — | — |
| Native unrestricted mode | N session wildcard | N `never` + full access (sandbox separate) | N `bypassPermissions` | — (not offered; `--dangerously-skip-permissions` out of scope) | inherent | N `allowAll` (policy may forbid) | N always-approve (deny rules remain) | — |
| Questions / forms | N forms | E user input | N AskUserQuestion, elicitation | N `elicitation/create` form | X extension UI | N `userInput` | X `ask_user_question` | — |
| Agent task list / plan | E (`todowrite` calls) | N plan updates (plan mode E) | — (`TodoWrite` disabled in `-p`) | — (plan mode writes a plan file; no plan updates) | — | N todos, goals | N plan | — |
| Session goal | N (`/goal` plugin) | N `thread/goal/*` | ? | — (hidden) | — | N goals | ? | — |
| Subagents / background work | N children + background | N child threads | N tasks + stop | — | — | N | X | — |
| Steer / queue | N / N | N / E | N (mid-turn queue) | N (prompt during a turn) / — | N / N | N / N | X / X | — / — |
| Stop | N | N | N (race #98713) | N `session/cancel` | N | N | N | N |
| Undo files | N staged revert (git) | — | P rewind (Write/Edit only) | — | — | — | — | — |
| Conversation rewind / fork | N stage-commit-clear; fork | fork | fork / resume-at | fork | fork | fork / retract | X rewind (files unchanged) | — |
| Redo | N (clear staged revert) | — | P conversation only (#724) | — | — | — | — | — |
| Slash commands | N | H (client-mapped) | N | N (`available_commands_update`) | N (extensions, templates) | — (skills only) | N/X | — |
| Skills | N | N | N | — | N | N | X | — |
| `@` file mentions | N structured | N search; text paths | H search; `@path` text | H search; text paths | H | text `@path`; H search | X search | P resource links |
| File browse / read | N | N | P read; H list/search | H | H | H | X | H |
| File write | E (unconfined) | N | H | H | H | H | X | H |
| File export in pieces | N HTTP stream | — (whole read ≤ 32 MiB) | N SFTP stream | N SFTP stream | — | — | — | — |
| Terminal | N PTY (ticket) | N (connection-scoped) | H | H | H (bash N) | N user shell; H PTY | X | H |
| Images | N PNG/JPEG/GIF/WebP ≤ 20 MiB | N data/local | N | N | N | N | N (advertisement varies) | P |
| PDF | — (convert to image) | ? | ? | ? | — | ? | ? | — |
| Model / effort | N model + variant (session) | N model + effort | N model + effort | N model + thinking level | N model + thinking | N model + effort | N | N config |
| Agent selector | N | — | N | — | — | — | P profiles | — |
| Tokens / cost / context | N | N tokens, context | N (cost estimate) | N tokens, context (no cost) | N | N | N/X | P |
| Quota windows | — (errors only) | N rate limits, credits | N `rate_limit_event` (+E pull) | N `agy usage` (Gemini and Claude/GPT groups, 5-hour and weekly) | — | N 5-hour, weekly | X billing (?) | — |
| Archive | L | N | L | L | L | L | L | L |
| Delete | N (children cascade) | N | N | — (no ACP delete; hidden) | — (L hide) | N | X | — |

Pins: OpenCode 2.0.21/2.0.22; Codex CLI 0.159.3, daemon 0.160.0; Claude SDK 0.3.287 / CLI 2.1.287 (Host research), Claude Code 2.1.322–2.1.350 (direct); Pi 1.0.0; Muse 1.4.2 (MSP v1, fingerprint `sha256:61afea…68e2`); Grok 1.0.46 (registry 1.0.47); dsh 0.2.0-rc.2; ACP schema 1.24.1; Antigravity CLI 1.6.1 (direct, ACP protocolVersion 1). Each harness's spike refreshes its column before its adapter is built.

### 7.1 Codex, feature by feature (2026-12-17)

Every CodeWalk feature on Codex over SSH (ADR-072): **same** behavior, **different** in the way named, or **hidden**. Methods come from the experimental schema of Codex CLI 0.173.0; those marked *test* are in the schema but were not observed yet. A method the connected server lacks hides its feature.

| CodeWalk feature | On Codex | How, and the stage that delivers it |
|---|---|---|
| Server health, reconnect | Same | SSH connection and `initialize`; host key and login are new screens (4) |
| Managed install, pairing link | Hidden | SSH address and login instead (4) |
| Projects, project icons | Different | Grouped by the threads' `cwd` (6) |
| Session list, grouping, activity marks | Same | `thread/list` with explicit `sourceKinds`, `thread/status/changed` (6) |
| Session search, conversation search | Same | `thread/search`; inside a conversation, over what is loaded (6) |
| History, older pages | Same | `thread/turns/list`, `thread/items/list` (6) |
| Streaming text and reasoning | Different | Joining in the middle of a message shows it from there until it completes (7) |
| Tool and shell results | Different | Command, state and time live; the output when the item completes, capped (7) |
| Create, send, Stop | Same | `thread/start`, `turn/start` only when idle, `turn/interrupt` (7) |
| Steer and queue | Same | `turn/steer` with the expected turn, `thread/queue/*` (7) |
| Prompt without a confirmed answer | Same | Never sent again; found by its client id after a reconnect (7) |
| Goal | Different | `thread/goal/*`; blocked and limited exist, rounds and reason do not (7) |
| Compaction | Same | `thread/compact/start` (7) |
| Quick question (`/btw`) | Same | `thread/sample` with a prompt (7) |
| Approvals | Different | The choices the server offers; reject also stops the turn when it is `cancel` (8) |
| Allow all | Same | On at first; one `accept` per request, commands and files only (8) |
| Questions | Same | `item/tool/requestUserInput`, `mcpServer/elicitation/request` *test* (8) |
| Model, favorites, recents, cycling | Same | `model/list`, effort as the variant (9) |
| Agent selector, agent notes, agent colors | Hidden | Codex has no agents; its modes show as Build (green) and Plan (pink), `collaborationMode/list` (9) |
| Tokens, context | Same | `thread/tokenUsage/updated` (11) |
| Cost | Hidden | Not reported |
| Quotas | Same | `account/rateLimits/read` (11) |
| Session diff | Different | Per turn, `turn/diff/updated` and file change items (12) |
| Uncommitted and branch changes | Hidden | No fitting source: `gitDiffToRemote` is deprecated, unbounded and compares with the closest pushed commit |
| Subagents, sub-conversations | Different | Child threads; some refuse direct messages (12) |
| Background work | Different | `thread/backgroundTerminals/*`; moving a running command there is hidden (12) |
| Task list | Different | `turn/plan/updated`, live only; not recovered from history (12) |
| Rename, delete, fork | Same | `thread/name/set`, `thread/delete`, `thread/fork`; a thread others were forked from cannot be deleted (13) |
| Suggest a title | Same | One `thread/sample`, then `thread/name/set`; only when asked, since it costs quota (#670) |
| Undo, rewind | Different | `thread/revert`, at once and by whole turns; files are never reverted (13) |
| Redo | Hidden | No equivalent |
| Images | Same | Data URL or a path on the server (14) |
| Other attachments | Different | Put under `/tmp` with `fs/writeFile` and named in a text part of the message (14) |
| `@` files, file browser, file editing | Same | `fuzzyFileSearch`, `fs/*` (14) |
| Skills | Same | `skills/list` (14) |
| Server slash commands | Hidden | CodeWalk's own commands stay (15) |
| Terminal | Different | `process/spawn`; ends with the connection (15) |
| Shell mode of the message box | Same | `thread/shellCommand` (15) |
| Unrestricted | Different | Separate from local Auto-approve, with a sandbox warning and confirmation. Applies from the next turn; hidden when server requirements disallow it. |
| Drafts, input history, quick replies, dictation, read aloud, forward, message image, render mode, appearance, language, tabs, panes, shortcuts | Same | Local to the app |
| Web | Hidden | A browser has no SSH; the server type says so (4) |

### 7.2 Claude Code, feature by feature (2026-12-18)

Every CodeWalk feature on Claude Code over SSH (ADR-073): **same** behavior, **different** in the way named, or **hidden**. A missing capability hides its feature.

| CodeWalk feature | On Claude Code | How, and the stage that delivers it |
|---|---|---|
| Server health, reconnect | Different | SSH; `claude --version`, `claude auth status` and the system in the probe; host key and login are the Codex screens (C4) |
| Managed install, pairing link | Hidden | SSH address and login instead (C4) |
| Projects, project icons | Different | Grouped by the transcripts' `cwd` (C5) |
| Session list, grouping, activity marks | Different | Transcripts under `~/.claude/projects`, `claude agents --json --all` and CodeWalk's run directories; refreshed only while visible (C5) |
| Session search, conversation search | Different | Server search hidden; titles filtered locally; inside a conversation, over what is loaded (C5) |
| History, older pages | Different | Transcript pages read like the official SDK; CodeWalk runs merge their live log by uuid (C5) |
| Sessions started in a terminal | Different | Read-only while a terminal holds them, with "Continue in a copy"; resumed when idle (C5, C10) |
| Streaming text and reasoning | Same | Stream deltas, then the whole assistant message (C6) |
| Tool and shell results | Same | `tool_use` and `tool_result` (C6) |
| Create, send, Stop | Same | One detached `claude -p` per session; `interrupt`, sent again after the next `system/init` if ignored (C6) |
| Steer and queue | Different | A message sent while busy waits for the tool calls or the next turn; `cancel_async_message` takes a queued one back; edit and reorder hidden (C6) |
| Prompt without a confirmed answer | Different | Sent again with the same uuid, which never runs twice (C6) |
| Project trust | Different | Not asked: sending starts the run, as on Codex and OpenCode (2026-12-19); reading history never starts a run (C7) |
| Approvals | Different | `can_use_tool`: allow with the original input, or deny with a message (C7); its suggested rule or mode by hand (#723) |
| Allow all | Same | On at first; one allow per request while a client is attached; never for questions or plan approval (C7) |
| Questions | Same | `AskUserQuestion`, answered with `updatedInput.answers`; MCP elicitation as a form or a link, recorded with 2.1.358 (#722) |
| Plan approval | Different | `ExitPlanMode`; the plan text comes from the assistant's tool call (C7) |
| Permission modes | Different | Default, accept edits and plan (auto when offered) (C7) |
| Model, favorites, recents, cycling | Same | `initialize` models, `set_model` (C8) |
| Effort | Same | Each model's effort levels; set when the run starts (C8) |
| Agent selector, agent notes, agent colors | Same | `initialize` agents; set when the run starts (C8) |
| Server slash commands | Different | `initialize` commands, sent as prompts; terminal-only commands hidden (C8) |
| Skills | Same | `initialize` skills (C8) |
| Tokens, context | Same | Result usage and `get_context_usage` (C9) |
| Cost | Different | `total_cost_usd` per turn, labelled as an estimate (C9) |
| Quotas | Different | Rate-limit events and `api_retry` usage limits; last value with its time (C9) |
| Session diff | Different | Write and Edit patches per turn (C9) |
| Uncommitted and branch changes | Hidden | Its protocol answers them only over Remote Control |
| Subagents, sub-conversations | Different | Task children by `parent_tool_use_id`, read-only (C9) |
| Background work | Different | `task_started`, `task_updated`, `task_notification`; `stop_task` (C9) |
| Task list | Hidden | `TodoWrite` is disabled in `-p` (observed) |
| Goal | Different | `/goal` as a prompt; pause and resume hidden (C10) |
| Compaction | Same | `/compact` and `compact_boundary` (C10) |
| Quick question (`/btw`) | Same | `-p --resume --fork-session --no-session-persistence --tools ""`, one answer (#728) |
| Rename, delete, fork | Different | Transcript changes as the official SDK makes them; `--fork-session`; refused while a process holds the session (C10) |
| Suggest a title | Hidden | It would need a run of its own (#670) |
| Undo, rewind | Different | `rewind_files` restores files changed by Write and Edit, for good; the conversation is cut with `--resume-session-at` at the next prompt (#724) |
| Redo | Different | Returns the conversation until the next prompt, never the files (#724) |
| Images | Same | Base64 image blocks (C11) |
| Other attachments | Different | Uploaded over SFTP and named by path (C11) |
| `@` files, file browser, file editing | Different | SFTP, with the same confinement as on Codex (C11) |
| Terminal | Different | SSH PTY shell in the project directory; ends with the connection (C11) |
| Shell mode of the message box | Hidden | Until `!command` is recorded (C11) |
| Unrestricted | Hidden | `bypassPermissions`; a separate switch like Codex's is a follow-up |
| Fast mode, output styles | Hidden | Not in this release |
| Drafts, input history, quick replies, dictation, read aloud, forward, message image, render mode, appearance, language, tabs, panes, shortcuts | Same | Local to the app |
| Web | Hidden | A browser has no SSH; the server type says so (C4) |

### 7.3 Antigravity CLI, feature by feature (2026-12-21)

Every CodeWalk feature on Antigravity CLI over SSH (ADR-074): **same** behavior, **different** in the way named, or **hidden**. Stage labels follow #643: A1 docs, A2 routing/registration, A3 package, A4 platform+quota+l10n, A5 SFTP/PTY/favicon extras, A6 real-device validation. A missing capability hides its feature.

| CodeWalk feature | On Antigravity | How |
|---|---|---|
| Server health, reconnect | Different | SSH; `agy --version`, ACP `initialize` + `session/list` as the login check (A3). |
| Managed install, pairing link | Hidden | SSH address and login instead. |
| Projects, project icons | Different | Grouped by session `cwd`; `favicon.png` over SFTP (A5). |
| Session list | Different | `session/list` per project `cwd` (no paging) plus CodeWalk's run directories (A3). |
| Session search | Different | Titles filtered locally. |
| History | Different | `session/load` replay in a short-lived process; no older pages (A3). |
| Sessions from other clients | Different | Read-only with "Continue in a copy" (`session/fork`) (A3). |
| Streaming text and reasoning | Same | `agent_message_chunk` / `agent_thought_chunk`. |
| Tool and shell results | Same | `tool_call` / `tool_call_update`. |
| Create, send, Stop | Same | One detached `agy acp` per session; `session/cancel`. |
| Steer and queue | Different | A message sent while busy steers the running turn; queue, edit and reorder hidden. |
| Project trust, hooks | Different | Not asked; project hooks run on every prompt, disclosed (ADR-074 Q3=A). |
| Approvals | Different | Allow once or reject once only. |
| Allow all | Same | Answers allow once per request while a client is attached; never questions. |
| Questions | Same | `elicitation/create` form (single, multiple, free text). |
| Plan approval | Hidden | Plan mode writes a plan file and asks in text. |
| Permission modes | Different | Default, accept edits, plan; no auto. |
| Model, favorites, recents | Same | `configOptions` model; re-applied when a run starts (agy resets it on load). |
| Effort | Same | Thinking level per model. |
| Agent selector | Hidden | No agent selector is offered. |
| Server slash commands | Different | `available_commands_update`, sent as prompts. |
| Skills | Hidden | No skills surface is offered. |
| Tokens, context | Same | Prompt `usage` and `usage_update`. |
| Cost | Hidden | Not reported. |
| Quotas | Different | Server's `agy usage --json`, both groups (ADR-066 amendment). |
| Session diff | Different | Edit tool calls' diffs when present. |
| Uncommitted and branch changes | Hidden | No source |
| Subagents, background work | Hidden | No subagent or background-work surface is offered. |
| Task list, goal | Hidden | No task list or goal surface is offered. |
| Compaction | Same | `/compact` as a prompt. |
| Quick question | Hidden | No quick-question surface is offered. |
| Rename, delete | Hidden | No ACP method. |
| Suggest a title | Hidden | It could not be set (#670). |
| Fork | Same | `session/fork`. |
| Undo, rewind, redo | Hidden | No ACP method. |
| Images | Same | Image blocks. |
| Other attachments | Different | Embedded resources / SFTP paths (A5). |
| `@` files, browser, editing | Different | SFTP, same confinement as Codex (A5). |
| Terminal | Different | SSH PTY (A5). |
| Unrestricted | Hidden | Not offered; `--dangerously-skip-permissions` out of scope. |
| Drafts, input history, quick replies, dictation, read aloud, forward, message image, render mode, appearance, language, tabs, panes, shortcuts | Same | Local to the app. |
| Web | Hidden | A browser has no SSH. |
| Windows servers | Hidden | Windows servers are unsupported. |
| macOS servers | Hidden | Hidden until verified. |

---

## 8. Rewrite, reuse, discard

### 8.1 Component map (paths verified at `14fbf519`)

| Existing | Decision | Destination / reason |
|---|---|---|
| `lib/presentation/providers/chat_provider.dart` + ~30 parts | **Discard** | Replaced by `codewalk_core` reducer + per-session controllers. Most of it compensates for v1 protocol gaps. |
| `lib/presentation/pages/chat_page.dart` + ~30 parts | **Rewrite**, reusing leaf widgets | `lib/features/chat/` split by widget; no `part of`. |
| `lib/data/datasources/chat_remote_datasource.dart`, v1 models/entities, 31 pass-through use cases | **Discard** | `packages/harness_opencode/`, `packages/codewalk_core/`. |
| `lib/presentation/providers/app_provider.dart` (2.6k lines) | **Split** | Host/endpoint registry, onboarding, managed install controllers. |
| `lib/presentation/services/local_opencode_server_runtime_{io,stub,types}.dart` | **Rewrite**, keep the interface idea and diagnostics UX | `lib/platform/desktop/managed_opencode/` using `opencode service` (D10). |
| `lib/presentation/services/chat_title_generator.dart` | **Discard** | Native titles (`session.renamed`); first-prompt fallback where a harness has no titles. |
| `lib/presentation/services/workspace_file_operations_service.dart` (shell-gated writes) | **Discard mechanism** | Experimental OpenCode write (flagged) in v2.0; host workspace service in v2.2. |
| `lib/data/datasources/quota_remote_datasource.dart` + `quota_remote_datasource.part.js.dart` | **Discard** | Native usage; host connectors (`V21-011`). |
| `lib/presentation/services/permission_auto_approve_runtime.dart` + page-level approval drains | **Rewrite** | Policy engine in `codewalk_core`; host responder in v2.1. |
| `lib/presentation/services/android_background_alert_worker.dart`, `CodeWalkForegroundService.kt`, overlay SSE | **Consolidate** | One attention monitor (§5.13); overlay (`SessionOverlayService.kt`) and Android Auto return in v2.1 on top of it. |
| `lib/presentation/utils/tool_presentation.dart` (tool-name switch) | **Discard** | `ToolKind` classification inside adapters. |
| Markdown, math, HTML subset, Mermaid: `widgets/chat_message/chat_message_text_part.dart`, `utils/math_markdown.dart`, `utils/basic_html_markdown.dart`, `widgets/mermaid_diagram_widget.dart` | **Keep** | `lib/shared/rendering/`; bind to canonical items. |
| Scroll/viewport: `pages/chat_page/chat_page_scroll_coordinator.dart`, `chat_page_timeline_viewport.dart` | **Port with their tests** | The most polished v1 behavior; port invariants before deleting v1. |
| Diff and file viewers: `widgets/session_diff_viewer.dart`, `utils/diff_parser.dart`, `pages/chat_page/chat_page_file_viewer.dart` | **Keep UI** | New data sources. |
| Tabs: `widgets/app_tab_strip.dart`, `widgets/session_tab_strip.dart` | **Keep UI, rewrite state** | Keyed by `SessionRef`. |
| Themes: `lib/presentation/theme/*` incl. `opencode_web_theme_registry.dart` | **Keep** | Verify the theme-sync source still exists for v2; freeze the registry otherwise. |
| Voice: speech input services, `read_aloud_service.dart`, `services/tts/*` | **Keep** | Behind platform capability checks. |
| Exports: `session_export_service.dart`, `message_image_export_service.dart`, `forward_message_service.dart` | **Keep, adapt** | Built from canonical items; forwarding = a new explicit send. |
| Notifications/sound: `notification_service.dart`, `sound_service.dart` | **Keep shell, rewrite inputs** | Fed by the attention model. |
| Updater: `update_check_service.dart` | **Fix and keep** | Full semver incl. prerelease; channels; major filter (§9.3). |
| Network: `lib/core/network/dio_client.dart`, `lib/core/tailscale`, `third_party/tailscale`, OAuth proxy auth | **Keep and trim** | `packages/codewalk_net`; no global mutable "active server" client. |
| Terminal: `third_party/xterm`, terminal widgets | **Keep** | New ticket-based transport. |
| Payload/SWR caches (ADR-016) | **Keep pattern** | New keys and schema version. |
| `test/support/mock_opencode_server.dart` | **Replace** | `FakeOpenCodeV2Server` with fault injection (`V2-056`). |
| Settings entities (`lib/domain/entities/experience_settings.dart`) | **Rewrite** | v2 defaults; v1 values are not imported (§9.4). |

### 8.2 The 25 v1-only workarounds (numbering of `plan/00` §3) [H mapping]

| # | Workaround | v2 disposition |
|---|---|---|
| 1–3 | Dual SSE + dedupe ring; degraded polling; post-reconnect recovery | One `/api/event`; watchdog; hydrate + optional durable log |
| 4 | Send-completion watcher (2 s × 90, 1 s × 120) | Inbox admission + execution events |
| 5–6 | Refetch on every delta; non-regressive merge | `ended` authoritative; reducer invariants |
| 7 | Optimistic echo matched by content | Client-minted message ids |
| 8–9 | Fabricated completion; abort suppression by English substring | Typed outcomes and errors |
| 10 | Busy/idle heuristics | `session.execution.*` + active list |
| 11 | History by growing `limit` | Cursor pagination |
| 12–13 | Global-event fallbacks; `session.next.*` refresh | Real reducers |
| 14 | Pending-question retries and tombstones | Forms + rehydrate |
| 15 | Legacy route fallbacks | Deleted |
| 16 | Config-write deferral | No config writes |
| 17 | Hidden sessions for titles, file operations, quotas | Native titles; flagged write / host services; native usage / host connectors |
| 18 | Fake `__codewalk` agent for selection sync | Deleted |
| 19 | 25-turn diff scan | `GET /api/session/{id}/diff` |
| 20 | Heuristic child resolver (regex / positional) | `parentID` + metadata |
| 21 | Command directory scan via `/file` | `GET /api/command` |
| 22 | Archive cascade | Local hide |
| 23 | Three Android completion detectors | One attention monitor |
| 24 | Client-side context and cost math over resident messages | Server totals |
| 25 | Unknown part rendered as text | Typed `UnknownItem` |

Bounded caches, generation guards, notification batching, and reconnect backoff remain: they solve general client problems, not v1 gaps.

### 8.3 Test lifecycle: incremental triage and final retirement audit

Each port, replacement or removal includes triage of the **affected** tests, fixtures, fakes and helpers. Record the disposition in the owning Issue, not a separate progress file; this is not a repository-wide cleanup prerequisite for every unit.

| Disposition | Evidence and action |
|---|---|
| **Keep** | The protected behavior/contract remains valid. Keep the regression and ensure the appropriate active suite discovers it. |
| **Adapt / port** | The invariant remains useful but its protocol, ownership, imports or harness changes. Link the old test/case to its v2 replacement and prove the retained behavior on the new package/entry point. |
| **Remove** | The assertion protects only retired v1 behavior or duplicates accepted replacement coverage. Record the obsolete behavior or replacement, check remaining consumers, and retire it with the validated code replacement or final cutover. A failing test alone is not obsolescence evidence. |

For each affected family, name its path/cases, disposition, reason, replacement or intentionally removed behavior, and validation result. Remove orphan fixtures/helpers/imports only after their last required consumer is migrated. Preserve reusable scroll/rendering/data-preservation regressions; legitimate v1-to-v2 import fixtures may remain with explicit provenance and purpose. Required live contract recordings are not discarded merely because a newer version exists.

`V2-020C` makes the retained legacy-reference and active-v2 test targets explicit during coexistence. `V2-044C`, `V2-056B` and `V2-071A` own their incremental test ports/retirements; the same rule applies to other affected implementation units. If a legacy test/helper still serves retained reference code, record its remaining consumer and retirement owner in `V2-084` rather than deleting it early. Preserve the maintenance suite on `v1`; main-side retirement is not authorization to remove legacy coverage there.

`V2-084` audits all remaining main-side test families before GA: every retained test has an implemented-v2 or explicit migration purpose; all obsolete v1-only cases, orphan support files and transitional legacy test targets are retired. Its acceptance records the final test-discovery map, replacement/retirement evidence and passing aggregate package/app/Web checks. Do not make checks green through blanket skips, tags, import exclusions or coverage-budget reductions that hide still-required regressions.

---

## 9. Transition: legacy, versions, data, branches

### 9.1 Sequence

```mermaid
flowchart TD
  C["V1-03 reconcile legacy branch created from d1ed5ee9"] --> A["V1-01 update gate + exact-version handoff on v1"]
  A --> I["V1-05A shared contract + Linux acceptance"]
  I --> N["V1-02A published v1.266.0-native.N Android/Linux cohort"]
  N --> U["V2-077A native publication guards"]
  U --> F["Android/Linux v2.0.0-beta.N opt-in; G3/G4/provisional G5 + native evidence"]
  F --> M["V2-086 accepted usable MVP: freeze v1 maintenance"]
  A --> P["bounded legacy fixes during migration"]
  P -.-> M
  M --> W["post-MVP V1-05B/C Windows/macOS acceptance"]
  W --> B["V1-02 final stable v1.266.0: finite transition completion"]
  B --> D["V1-04 full Web production/preview split before v2 Web publication"]
  D --> G["v2.0.0 GA after remaining full-platform gates: stable/latest and Web move to v2"]
  M --> G
```

The branch cut is historical preparation, not a new checkout instruction. The split transition belongs on `v1`; `main` keeps reusable legacy references until validated replacement. Native-only publication before V1-04 requires independently verified V2-077A guards on every relevant push/tag/workflow path; no rewritten v2 Web deploy is authorized by the native path.

### 9.2 Last v1 minor and its update gate (D04)

- When the v1 updater finds a release with a **higher major version**, it does not show the usual update prompt. It shows a full explanation: CodeWalk 2 requires OpenCode 2 servers; v1 servers stop working; what changes; link to the migration notes. Choices: **Update to CodeWalk 2** · **Stay on CodeWalk 1** · **Remind me later**.
- "Stay on CodeWalk 1" persists and switches the updater to v1-only mode: it lists releases (GitHub releases API, paginated) and considers only tags `v1.*`; it never offers v2 again unless the user changes it in Settings.
- Desktop scripts MUST implement the equivalent contract below: V1-05A provides shared selection and Linux evidence for the native cohort; full V1-05 Windows/macOS acceptance remains a prerequisite of final stable v1.266.0, not of native MVP acceptance.
- **Split transition (2026-10-08):** V1-02A pins real v1.266 source and distributes an immutable `v1.266.0-native.N` Android/Linux cohort (`N` numeric) before MVP under separate release authorization. It uses `prerelease: true`, `make_latest: false` and an explicit cohort opt-in route; ordinary stable/v1 selection and the v2-only beta selector reject it. Current tooling/parsers must be investigated and corrected in the owning unit; suffixes alone are not channel protection.
- Record actual installed source/tag/commit/version, Android identity/signature/build code, digests and Linux architecture/artifact. Fixtures alone cannot prove the cohort. Final stable v1.266.0 and Windows/macOS acceptance follow MVP and precede GA; this finite completion is the only planned post-freeze v1 exception.
- v1.266.0 remains the last planned **minor**. Bounded legacy fixes continue only until accepted MVP; afterward the original transition's finite completion does not restart routine maintenance (§9.6).

#### 9.2.1 CodeWalk desktop installer contract

This applies to `install.sh` and `install.ps1`, which install **CodeWalk**. It is separate from managed installation of the OpenCode server (`V2-075`). Both scripts currently select `/releases/latest` unconditionally [V `install.sh:91–95`, `install.ps1:324–328`].

- **Selection:** provide the same documented `stable`, `v1`, and `beta` choices in both scripts, with an explicit target-version input for app-driven updates. Environment inputs such as `CODEWALK_CHANNEL` / `CODEWALK_VERSION` must work with the existing pipe-to-shell / PowerShell entry points. Fix the exact interface in `V1-05`; do not require an interactive terminal to express a choice.
- **Defaults and persistence:** new installs use stable. Existing installs retain their permitted major and saved channel; a v1 install never crosses to v2 implicitly when stable/latest changes. A missing or unreadable installed version must not be treated as a fresh install when an existing bundle is present. Persist an explicit v1 choice across update and reinstall, while allowing a deliberate change later.
- **Resolution:** stable excludes drafts and prereleases; beta is explicit opt-in for v2 prereleases. The v1 selector traverses release-list pagination and chooses the highest compatible stable `v1.*` version by semantic ordering, including after GA and after the freeze. `/releases/latest` is repository-wide, not a branch or major selector. An explicit target tag must satisfy the approved major/channel policy.
- **Native cohort boundary:** the separate V1-02A exact-tag opt-in route is limited to validated Android/Linux `v1.266.0-native.N` artifacts. It is neither ordinary stable/v1 nor the v2 beta channel; missing assets fail without substituting another target. Shared selection may be tested on Linux before MVP; Windows staging/apply and macOS acceptance remain mandatory after MVP for the full transition. No unvalidated deferred-platform asset is published by the cohort route.
- **Cross-major migration:** explain the OpenCode 2 requirement and require explicit consent before replacement. Without consent, non-interactive execution exits clearly and preserves the installation. The app passes the **exact approved release tag, channel, and migration choice** to the installer; showing a gate and then downloading a different latest release is not acceptable [V current desktop invocations omit these values in `settings_provider_update_install.dart:253,258`].
- **Deferred Windows apply:** preserve the approved version/channel through staging and restart; apply exactly the staged payload. `.pending-version` already records a target version, and `apply` currently bypasses release selection [V `install.ps1:247,298–319`]. Preserve that behavior. The restart/helper paths fetch the installer script again [V `install.ps1:290–295`, `settings_provider_update_install.dart:290–295`]; use a compatible pinned/local executor or enforce a stable staging contract so a later script cannot reinterpret the choice. Verify the actual `raw.githubusercontent.com` direct-script URL before relying on a branch or tag URL [U `V1-05`].
- **Failure and data preservation:** no compatible release/asset, malformed metadata, network failure, or incompatible staged state must stop before replacement or restore the prior usable bundle. Never fall back silently to another major/channel. Keep existing user-data preservation, executable links, desktop integration, and restart behavior; test failures as well as happy paths.
- **README and tests:** document the supported commands, defaults, beta opt-in, v1 pin, and migration behavior when implemented. Extend existing Linux installer tests and add executable Windows acceptance tests; exercise the shared selection contract on macOS too. Use offline release/asset fixtures and isolated temporary install directories, not live updates of the developer's installed app.

### 9.3 v2 versioning and updater

- **Owner-selected native parity follow-up (2026-11-04):** reproduce every relevant v1 updater functionality in v2, without requiring code reuse, and publish the authorized Flow Beta. This includes startup/hourly discovery, channel/dismissal policy, independent news and cumulative announcements, resumable verified downloads, global progress and Android/Linux install/restart behavior. This bounded native delivery does not accept full V2-077, deferred platforms or GA promotion.
- `pubspec.yaml` → `2.0.0+<epoch build code>`; never reset the build number (Android requires increasing version codes).
- v2 betas are tagged `v2.0.0-beta.N` and published with **`prerelease: true`, `make_latest: false`**. V2-077A owns the Android/Linux-only MVP tooling before any native beta; full V2-077 retains GA promotion and deferred-platform acceptance. A suffix or separate branch alone does not set these flags.
- The v2 updater uses true semver ordering including prereleases, offers stable/beta, rejects majors other than 2 and v1 native cohorts, and keeps the existing What's-new parser. MVP beta selection is limited to the explicit `v2.0.0-beta.N` family, actual v2 native artifacts and exact approved tags.
- During migration, stable v1 patches remain eligible for latest; freezing v1 at MVP leaves the last stable v1 release in place. Only GA publishes **exactly `v2.0.0`** with `prerelease: false`, `make_latest: true` and moves the public stable channel to v2. Do not use a major-increment command to promote a version already set to `2.0.0-beta.N` or `2.0.0`; it can produce `3.0.0` instead.
- After v2.0.0 GA, any explicitly authorized legacy release sets `make_latest: false`. Determine release policy from the tag/version and an explicit promotion decision, not from a presumed branch name in a tag-triggered job.
- Serialize publication across both lines and verify the shared highest published Android build code before each assignment. Ordering follows actual publication, including final stable v1.266.0 after an earlier v2 beta; do not impose a fixed semantic-major order. GA must upgrade every published compatible cohort/patch/beta; retain signatures and test ordering without resetting the epoch scheme.
- V2-077A must independently prove fail-closed safeguards for **every** relevant `main` source push, native tag and workflow side effect: suppress unsafe/mislabeled Web publication, latest promotion and legacy artifact overwrite. Tag-only guards are insufficient. Missing guards block native beta publication; V1-04 still precedes any rewritten v2 Web preview/deploy, cutover or GA.

### 9.4 Local data

- v2 writes only a new namespace (`cw2.*` keys, `cw2.schema` version, new file payload directory). It never deletes v1 keys for at least two minor releases; the Android pre-engine preference purge list in `CodeWalkApplication.kt` is updated in the same change.
- **No v1 import (owner amendment, 2026-10-23):** v2 does not read or import v1 settings, server profiles, credentials, drafts or caches. It starts clean and the user adds servers again. V2-076 and V2-076A are cancelled.
- **Rollback:** v1 keys remain intact, but Android install-over rollback also requires a compatible signature and a higher legacy build code; the frozen v1 artifact may not satisfy that. Document the limitation rather than promising rollback merely because data is preserved. The OpenCode server database is OpenCode's responsibility (back it up before a managed v1→v2 OpenCode upgrade; never run v1 and v2 binaries against the same database concurrently [H]).

### 9.5 Branches and Web deployment

- `v1` is the legacy line created from `d1ed5ee9`; its tip may advance with authorized bounded maintenance. Native v1.266 cohorts precede MVP; Windows/macOS and final stable v1.266.0 follow it. Routine maintenance freezes at accepted MVP with only finite original-transition completion excepted. The branch and downloads remain available.
- `main` is the v2 development line, but initially keeps the complete current v1 source, assets, tests, and build/release tooling alongside the plan. This preserves reusable UI/services and regression evidence, and avoids breaking the existing CI/Web setup before its replacement is ready. Do not turn `main` into a plan-only tree. Establish the v2 skeleton (`V2-020`), port selected pieces with tests (§8), and remove superseded code through validated implementation stages/final cutover (`V2-084`).
- Default v2 work stays on `main`; legacy fixes and the transition minor belong on `v1`. The request to select `v1` applied to the 2026-10-02 preparation, not to every later task. Confirm the active task and checkout before editing. Branch role, not the presence of the v2 plan or temporarily shared source, determines which version is being changed.
- *(Superseded by ADR-064 on 2026-11-28: production Web serves CodeWalk 2 from `main` and the v1 Web is retired; this line and the next are history.)* `web-pages.yml`: production deploy from `v1` until v2.0.0; `main` deploys to a preview alias. At GA: production from `main`, legacy Web kept at a stable alias (for example the `v1` Pages branch alias) [I: Cloudflare Pages branch aliases; verify].
- The line above is V1-04's target split, not an assertion that hosting is already configured. It is post-MVP but required before **any** rewritten v2 Web preview/deploy, cutover or GA. Native source pushes/publication beforehand need verified V2-077A safeguards suppressing unsafe Web and release side effects; this documentary amendment changes no hosting configuration.
- A temporary `lib/main_v2.dart` entry point MAY exist during development; at cutover (`V2-084`) the old v1 code is deleted from `main` and `main.dart` boots v2. Production never contains a v1/v2 runtime switch.

**Confirmed topology and initial-main decision.** The product owner selected A: `main` develops v2 and `v1` receives temporary legacy maintenance. No separate long-lived `v2` branch is needed. The orchestrator's delegated decision is to retain the current code in `main` as a temporary reference/reuse baseline: deleting it now would discard convenient test/reuse evidence and break the current build/deploy inputs before a v2 replacement exists. This does not approve further v1 product development on `main` or a runtime v1/v2 switch.

**Low-complexity working rule.** No recurring whole-branch merges between the rewritten v2 and v1. Port an applicable fix individually and validate it in each line. An optional **per-machine** Git worktree can keep v1 patch files/build outputs separate from daily v2 work; refs and external caches remain shared. Keep linked worktrees local rather than assuming their administrative paths are portable between synchronized machines.

### 9.6 Maintenance window and MVP freeze

- Before MVP, validate/install the real Android/Linux V1-02A cohort. Final stable v1.266.0 with full Windows/macOS transition acceptance follows MVP. Bounded legacy fixes remain possible until acceptance; new product work belongs to v2.
- `V2-086` is an explicit owner checkpoint: an installable opt-in **Android/Linux-only** beta proves connection/pairing, session/history, sending/streamed tools, permissions, stop/reconnect and preservation/import from the installed cohort. Agree flows, Android reference devices and Linux architectures before the run. The beta requires G3, G4 and the provisional G5; G1/G2/final G5 follow it (§11.6 phase 7). Web/Chrome/Safari, iOS, Windows and macOS are post-MVP.
- **Owner amendment, 2026-10-08:** native-only MVP supersedes the 2026-10-06 Chrome-in-MVP decision (retained in §17 history). Use V2-028D, V2-020CA, V1-02A, V2-076A, V2-077A and V2-078A without full cross-platform parent closure. Deferred targets remain pending for full GA; this is no fallback/tier approval or missing-check pass.
- Acceptance freezes routine v1 development/releases and records the last stable artifact plus the published native cohort. Preserve downloads and production Web. The sole finite planned exception completes Windows/macOS acceptance and final stable v1.266.0; any other later critical exception needs an explicit decision. Do not restart routine maintenance.
- The freeze does **not** waive G1–G5 (G1/G2/final G5 are §11.6 phase 7, right after the MVP), remaining v2.0 scope, platform gates, or the reviewer loop. Beta feedback and the remaining work continue in v2; only GA promotes stable/latest and production Web.

**Owner clarification, 2026-10-10.** The Android OS reference is **Android 12 / API 31** and Linux targets are **x64 and ARM64**. This declares targets, not installed evidence, and does not raise the application's minimum SDK. The orchestrator owns technical setup, implementation, checks, review, packaging and native smoke testing. The owner evaluates the experience only after receiving a usable application; code review, build troubleshooting or choosing an SDK are not owner prerequisites. `V2-020D` provides the first isolated native development preview before product feedback, independently of the full native matrix and public-beta checkpoint. It does not freeze v1 or accept the MVP.

**Owner device (2026-10-21).** The owner tests on a Galaxy S25 (Android 16), Linux x64 and Linux ARM64. Android 12/API 31 remains the reference floor, evidenced on an emulator; minSdk does not change.

---

## 10. Documentation and ADR plan

ADR work follows the project's ADR flow (`adrkeeper`); `BEHAVIOR.md` describes only implemented behavior and is updated as features land.

| Document | Action | When |
|---|---|---|
| ADR-058 "CodeWalk v2 architecture" | New: hybrid topology (D01 + clauses), ports and adapters, canonical model, capability model, contract-first per harness; scope the replacement of ADR-023's v1-specific invariants to v2, retaining its principle and the legacy reference contract | M0 (`V2-002`), before v2 code |
| ADR-059 "Permission modes in v2" | New: D05 semantics; supersedes EXC-001 (v1 `always` + remember); documents the exception "auto-approve ON by default" (official default is off, mechanism matches the official auto-accept) | M0 (`V2-003`) |
| ADR-060 "v1 → v2 transition" | D04 gate/installers, data namespace, split native cohort/final stable transition, Android/Linux-only MVP, fail-closed native publication before full Web split, finite post-freeze completion and separate GA | M0 (`V2-004`); owner amendment 2026-10-08; update at `V2-086` |
| ADR-061 "CodeWalk Host and CHP" | New: host responsibilities, security, CHP v1, approval responder, attention inbox | v2.1 (`V21-012`) |
| Existing ADRs | Review each against v2 and mark superseded/revised with a pointer: candidates ADR-002 (scoping key), ADR-003 (dual SSE), ADR-009 (hidden-session titles), ADR-016 (caches, keep), ADR-019 (config deferral), ADR-029 (quota shell probe), ADR-031 (v1 revert), ADR-033 (proxy auth: must compose with mandatory upstream Basic auth), ADR-041 (delta reconciliation), ADR-043 (shell-gated file writes), ADR-049 (attention overlay), ADR-055 (Android Auto). Verify each ADR's actual scope during the review [H list]. | M0 + as features land |
| `CONTRACT_MATRIX.md` | Rewrite per harness and operation (used × tested × stability), generated from `used-operations` lists | v2.0 |
| `ai-docs-for-opencode-v2/opencode_v2_*.md` | Maintain pinned, explicitly versioned `opencode_v2_server.md`, `opencode_v2_web.md`, `opencode_v2_models.md` anchors and provenance using the research sources. Route ADR/project references by implementation line; the OpenCode v1 documentation namespace (`ai-docs/`) lives on the `v1` branch and is no longer present on `main`. v1-only optimistic-ID and `prompt_async` rules never govern v2. Refresh the v2 anchors at release; the superseded main-side v1 anchors were removed on 2026-10-17 by owner decision and remain on `v1` | `V2-002`, revalidated by the relevant SP-01 child before consumers; release audit `V2-083` |
| `BEHAVIOR.md` | Reset for v2 and grow stage by stage | v2.0 onward |
| `README.md` | README explains client vs host vs harness setup and platform limits. Before the transition minor, document tested CodeWalk installer commands, stable/v1/beta selection and migration; update for GA and host setup as those ship | `V1-05`, v2.0, v2.1 |
| `CHANGELOG.md` | Keep machine-readable headings; v2.0.0 starts with an announcement line about the OpenCode 2 requirement | Releases |

---

## 11. Delivery plan: release train, gates, spikes

### 11.1 Release train

| Release | Scope | Ships when |
|---|---|---|
| **v1.266.0-native.N** (explicit native cohort) | Real installed Android/Linux v1.266 source, gate/shared Linux installer evidence; opt-in prerelease, never latest or ordinary stable/v1/v2-beta content | V1-02A before MVP; separately authorized immutable artifacts, signatures/build codes/digests and installation evidence |
| **v1.266.0** (last planned stable v1 minor) | D04 gate, full Windows/macOS installer/transition acceptance, approved announcement | V1-02 after MVP and before GA; finite exception to routine v1 freeze |
| **v1.266.x** (temporary maintenance) | Bounded fixes while migrating; no new v1 product work | Until the product owner accepts the v2 MVP |
| **v2.0.0-beta.N / MVP** | Opt-in usable OpenCode v2 subset on Android/Linux only; all other platforms post-MVP; freeze routine v1 maintenance | V2-086; G3, G4 and the provisional G5 (G1/G2/final G5 follow in §11.6 phase 7), native platform/flow evidence, V2-077A safeguards and explicit owner acceptance; never stable promotion |
| **v2.0** | Complete OpenCode v2 client on Android, Linux, macOS, Windows, Web; iOS per prerequisites; managed desktop install; local notifications + Android monitor | Gates G1–G5 pass; platform gates pass; review loop clean |
| **v2.1** | CodeWalk Host (desktop + headless npm); Codex via shared daemon; OpenCode observer (24/7 "Allow all", attention); push sinks (ntfy, UnifiedPush, webhook, Web Push); Android overlay and Android Auto return; experimental usage connectors | Host packaging proven on all desktop targets; Codex live-attach acceptance passes |
| **v2.2** | Host workspace services; Claude Code; Pi | Claude licensing/policy gate passes |
| **v2.3** | Grok Build (ACP + extensions); Muse Code | Muse distribution gate passes; extension fixtures pinned |
| **Experimental** | dsh; generic ACP agents | Upstream adds history replay / stabilizes |

**Development preview, not a release-train entry:** `V2-020D` delivers one usable, isolated native artifact for early visual feedback. It is not `v2.0.0-beta.N`, an updater/installer channel, a migration cohort or an MVP pass. Actual installation/extraction, launch and visual smoke must be evidenced before handoff; a compiler artifact alone is insufficient. G3, G4, the provisional G5 and native publication safeguards remain mandatory for the public beta (G1/G2/final G5 follow it, §11.6 phase 7), and V1-04 remains mandatory before any rewritten Web preview/deployment.

### 11.2 The five v2.0 gates (answer to "will v2.0 be OpenCode-shaped?")

The v2.0 release is **blocked** until all five pass. Each gate is a work item in §12. The opt-in Android/Linux MVP beta requires G3, G4 and the provisional G5 revision; G1, G2 and the final G5 are §11.6 phase 7, right after the MVP and before any other post-MVP feature, any v2.1 Host work and GA (owner amendment, 2026-10-21). Freezing v1 at the accepted MVP (§9.6) does not waive D02's safeguards or promote the beta to stable. GA additionally requires the remaining feature scope and platform/release gates.

| Gate | What must be true | Why it prevents rework | Work item |
|---|---|---|---|
| **G1** Real recordings | Recorded Codex and Claude sessions cover text, tools, approvals, questions, background work, usage and errors through the scenario matrix in §13.1; provenance and connected versions are recorded | The model is judged against reality, not against OpenCode alone; schema-derived examples cannot satisfy this gate | `V2-006`, `V2-007` |
| **G2** Two-adapter fit | Each recording maps to canonical expectations with frame-to-event traceability and reducer assertions for ownership, interactions, lifecycle and usage. Expectations validate against the canonical payload definitions; corresponding CHP frames validate against G5. Resolve missing concepts before the release revision freezes | Tests semantic fit, not just JSON shape; later adapters must reproduce these expectations without changing that release's model/schema | `V2-026` |
| **G3** Fake harness | A scripted fake adapter with a different capability set (no undo, no terminal, no queue, history-only external sessions, no forms) drives the same screens in widget tests | Proves the UI really follows capabilities | `V2-024` |
| **G4** Architecture rules in CI | Import boundaries, no harness-name branching in features, no `part of`, file-size limit on the explicitly governed new surface (§6.3); v2 cannot import retained legacy code | Stops coupling from creeping back without deleting the reference baseline prematurely | `V2-021` |
| **G5** Host protocol ready | CHP v1 JSON Schema, named canonical payload definitions and example frames exist and are validated by Dart tests; G2 and G5 refer to the same final schema revision | The v2.1 host adapter has an app-facing contract; server packaging remains a v2.1 gate, not an implicit v2.0 prerequisite | `V2-025` |

**Amendment, 2026-12-18 (product owner, ADR-073).** Direct Claude Code does not wait for the Host or the final CHP (#265). For Claude Code, G1 and G2 use the #246 recordings: mock-backed now, with a signed-in capture before GA. G3 and G4 are unchanged. G5 is not a prerequisite because the direct adapter speaks no CHP.

**Amendment, 2026-12-21 (product owner, ADR-074).** Direct Antigravity does not wait for the Host or the final CHP. For Antigravity, G1 and G2 use the agy 1.6.1 fixtures recorded signed in (2026-12-21). G3 and G4 are unchanged. G5 is not a prerequisite because the direct adapter speaks no CHP.

**Bandwidth checkpoint (G-BW, not a gate):** if `V2-005` measures that the unfiltered global event stream is too costly on cellular with several concurrent sessions, the OpenCode pass-through with coalescing moves to the top of v2.1.

### 11.3 Spikes (bounded investigations that produce evidence, fixtures, and a go/no-go)

| Spike | Question | Fallback if the answer is bad | Work item |
|---|---|---|---|
| SP-01 | OpenCode v2 live contract (pairing, stream, permissions, forms, children, revert, prompt and create retry guarantees, active list, durable log, physical fs-write containment, PDF, bandwidth, service credentials, CORS) | Downgrade the affected capability; use stable snapshots; uncertain non-idempotent mutations are reconciled rather than replayed; unavailable containment keeps write disabled | `V2-005` |
| SP-02 | Codex shared-daemon attach, TUI threads, approval replay, version skew; dedicated authenticated listener + explicit TUI `--remote`, auth/Origin and reconnect checks | Codex stays out until required live-attach acceptance passes; never present a dedicated listener as an attachment to the default daemon | `V2-006` |
| SP-03 | Claude SDK (stream capture, callbacks, external history, project trust before runtime activation, interrupt race, licensing question) | History-only external sessions; no runtime activation without project trust (superseded 2026-12-19, §17: no trust question); API-key mode; load the SDK from the user's install | `V2-007` |
| SP-04 | Web transport (fetch streaming with auth, CORS, mixed content, PTY ticket); Chrome and Safari acceptance after MVP, before full GA | Web limited to HTTPS endpoints; terminal hidden on Web, only with an explicit recorded decision | `V2-008`, post-MVP Chrome child `V2-008A` |
| SP-05 | iOS bring-up (project, plugins, build, ATS/local network, Keychain), after MVP and before full GA acceptance | iOS ships as a build-only target until prerequisites exist; deferral itself is not build-only acceptance | `V2-009` |
| SP-06 | macOS managed install vs sandbox and distribution | Connect-only macOS build; managed setup via the separate host (v2.1) | `V2-010` |
| SP-07 | Android monitor (foreground-service type, Android 15 `dataSync` timeout, battery) | Shorter monitoring windows; rely on host push in v2.1 | `V2-011` |
| SP-08 | Managed OpenCode lifecycle per OS (install, service registration, coexistence with v1/v2 installs) | Require a user-installed OpenCode on that OS; CodeWalk only pairs | `V2-012` |
| SP-09 | Host packaging (pinned Node runtime, SQLite, PTY, Unix socket/proxy on Windows, signing) | npm-only distribution with "requires Node 22"; drop PTY from first host release | `V21-001` |
| SP-10 | Muse distribution and licensing | Support user-installed Muse only, or defer | `V23-002` |
| SP-11 | Grok extensions and leader semantics | Expose only the verified ACP subset | `V23-001` |

### 11.4 Definition of done (every work item)

- Behavior matches this plan or the plan is updated first (§17).
- Relevant focused checks pass: Flutter analyze/tests for Dart/app code, host checks for host code, document/reference validation for static docs. Run `make check` at project validation gates, including stable code before its first commit; do not rerun automatically after reviewer micro-fixes unless they invalidate that check.
- Ports, replacements and removals include the affected test-family dispositions from §8.3, accepted replacement evidence and any justified retirement still owned by `V2-084`.
- Invariants in §4 hold; no new capability is claimed without a fixture.
- Docs touched by the change are updated (`BEHAVIOR.md` only for implemented behavior).
- The reviewer loop runs after each coherent code stage, before the stage is considered done; static docs-only work follows the project's exemption unless review was explicitly requested.
- Evidence names the commit/worktree state, tested package/entry point, fixture version/topology and required platforms. All applicable child outputs and parent criteria are accounted for; a prerequisite merely recorded as missing is not a passing check.

### 11.5 One-unit execution contract

**Unit and readiness.** The orchestrator executes one open, bounded unit at a time: the first open line of `ROADMAP.md`. A parent with children is an acceptance aggregate, not a multi-week execution unit. A line runs only when its dependencies have accepted evidence, its resources are available and its required human decision is settled. An `[U]` fact permits starting its owning investigation, not implementing its consumers as if the fact were verified.

**V2 advance commands.** `AGENTS.md` defines `avançar`, `continuar` and the other owner commands. The user need not select routine technical steps or repeat settled decisions.

**Required planning before execution.** Before executing each v2 unit, check the canonical planner triggers. When planning is requested or the unit needs independent planning because of architectural impact, broad cross-module scope, consequential tradeoffs or unresolved complexity, load `planner` and consult all eligible helpers before implementation. A recorded handoff may satisfy that prerequisite only while it covers the unit and its scope, assumptions and evidence remain valid; materially changed conditions or an explicit request for planning require a new planning round. `avançar`/`continuar` never waive necessary planning. Follow the skill's persistence/recovery rules and routine-work exemptions.

**Autonomy and quality.** The orchestrator owns preflight, investigation, implementation, applicable tests/checks, review and required re-review, documentation, Issue/Task Memory records, cleanup and a concise outcome/next-step report. Follow the canonical `reviewer` skill, including all eligible helpers and persistence/recovery. Review each coherent, verified code stage and resolve required corrections before completion or push; static docs-only changes retain their exemption unless review is requested. Ask only under **Human control** below and the applicable correctness/safety stop rules. When a row is blocked, follow §11.6: take the next row whose dependencies do not include the blocked one, or stop and report; preserve the blocker without bypassing acceptance criteria.

**Technical delivery versus product acceptance.** Complete and record technical QA as the orchestrator; do not ask the owner to accept code or unseen features. Choose and document a suitable available native test environment within existing permissions, provide the tested artifact and simple opening instructions, then request experience feedback. A missing owner phone model does not block preparation of a safe development preview; actual device gaps remain explicit before later installed/MVP acceptance. The owner's instruction to continue autonomously authorizes successive ready bounded units, preserving each unit's preflight, stage commit and permission boundaries; it does not turn planning into a release or installation authorization.

**Stage commit before transition.** Commit every completed v2 unit or coherent implementation stage before starting the next unit/stage. First complete applicable validation, reviewer corrections/re-review and documentation/records. The owner authorizes these stage-scoped commits. Stage only the unit's intended changes plus the current canonical `.task-memory/` snapshot, which this project's rules require in every commit, including `tm`-generated additions, updates and deletions. Preserve unrelated work and record the commit in the Issue/Task Memory. If there are no new changes, reference the existing commit rather than creating an empty one. Failed required checks, unresolved review corrections or inability to isolate the intended changes block the transition.

**Release-flow boundary.** `flow` is reserved for an explicitly requested release workflow. Ordinary v2 advancement does not inherit its mandatory release-decision question, announcement, commit-before-review sequence or default minor release. Stage commits follow the authorization above; push, installation/trust, costs and publication remain subject to existing authorization, and all beta, MVP and GA gates remain required. Mentioning a release item in this plan is not a request to run release `flow`.

Before starting, ensure the Issue contains:

| Field | Required content |
|---|---|
| Identity and intent | Stable plan/child ID, milestone, one observable output, relevant decisions/invariants |
| Inputs and scope | Accepted dependency artifacts, branch/implementation line, touched paths/interfaces, explicit exclusions |
| Resources and evidence | Required host/account/runner/device, connected version and topology, official anchors/fixtures, freshness check |
| Limits and validation | Time/cost budget for this unit, exact focused commands and working directories, required manual/platform checks, acceptance criteria |
| Recovery and authority | Stop conditions, permitted fallback, next resume action, user decisions/publication authorization still needed |

**Cycle.**

1. **Preflight:** reconcile the Issue and live branch/commit, existing changes and Git operations; confirm dependency outputs, resources and command scope. Never rewind a branch or overwrite another task's work to match a dated snapshot. If the unit is too broad for its budget or needs unlisted infrastructure, split it or repair its dependencies before editing.
2. **Execute:** produce only that output, following the inspected contract. Keep unrelated discoveries as follow-ups in Issues. Use the applicable research, URL, test, ADR, reviewer and publication workflows; do not introduce another progress-file system.
3. **Stop or accept:** validate the unit and review a coherent code stage. On missing resources, failed assumptions, essential-check failure, conflict with existing work or a required product/MUST decision, preserve evidence and stop that path. Replan before repeating a failed core approach; after three failed fixes, request a decision rather than looping. A time/cost limit stops the unit unless an already-authorized budget permits extension.
4. **Record and resume:** record artifacts, commands/results, revision, fixture provenance, review outcome, limitations and the next bounded action in the Issue and existing recovery mechanism. On resume, reconcile these with live files; do not repeat an installation, release or uncertain mutation merely because its previous result is unclear.
5. **Finish:** accept only the evidence-backed output and apply the stage-commit boundary above before any next unit/stage. A parent closes only when every child and parent criterion is accepted. Stop after this unit unless the user's active instruction authorizes executing the next §11.6 row. Issue closure and release/fix closure follow the project's tracker policy.

**Result states:** `accepted` (all applicable criteria passed), `delivered-awaiting-acceptance` (output ready, human/device/CI confirmation outstanding), `blocked` (named missing dependency/resource/decision), or `inconclusive` (experiment did not establish the fact). An approved capability downgrade/fallback is documented explicitly; it does not fabricate a passing test or waive a release gate. Use these distinctions in the Issue body, not a second tracker.

**Human control.** Ask only for a changed D-decision/MUST or ADR exception, consequential scope/platform/distribution tradeoff, risk/cost outside the agreed limits, trust/installation consent, required announcement/publication authorization, or MVP acceptance. Resolve reversible technical details inside the established contracts autonomously. Installation consent and project trust are product interactions; the orchestrator's publication authority is a separate execution boundary. An unavailable optional resource blocks its dependent unit, not independent documentary foundations.

### 11.6 Fixed MVP roadmap (completed)

The MVP roadmap (revision 1, 2026-10-21) finished when V2-086 (#321) was accepted on 2026-11-04. The table and its checkpoints remain in git: `git show d3226e12:v2-plan.md`. References to §11.6 elsewhere in this plan are historical. The next work is in `ROADMAP.md`.

---

## 12. Work breakdown

GitHub Issues are the source of each work item, with their scope and acceptance snapshots. This section duplicated them and was removed on 2026-11-05; the last copy remains in git: `git show d3226e12:v2-plan.md`.

---

## 13. Testing and validation

### 13.1 Fixture corpus

- `test/contract/fixtures/<harness>/<version>/` — recorded wire sessions (sanitized), a README with capture method and version, and expected canonical output. Fixtures record whether they are observed or schema-derived.
- `contracts/codewalk-host-v1/` — CHP schema and examples, validated by both Dart and host tests.
- `FakeOpenCodeV2Server` — replays fixtures with fault injection.

**G1 minimum observed scenario matrix (Codex and Claude separately).** Each fixture README links a capture, version/topology, frame ranges, canonical mapping and reducer assertions. One recording can cover several rows; every row requires real observed input, not an example generated from the schema.

| Scenario | Required observed evidence | G2 semantic assertion |
|---|---|---|
| Text/reasoning stream | Partial text and authoritative completion, with reasoning when emitted | Final content replaces the incomplete prefix; late deltas do not corrupt it |
| Tool lifecycle | Tool start/input/output/success or failure | Stable identity, structured status and preserved bounded detail |
| Permission interaction | Native choices, response and resolution, including another client when supported | Scope/ownership retained; automatic approval cannot become persistent |
| Question/input | Negotiated question, elicitation or input interaction, answer and resolution | Typed fields and required user input survive normalization; never automatic |
| Child/background work | Delegation and completion/stop with parent/child ownership | Parent idle does not imply child completion; capabilities match controllability |
| Usage | Token/cost observation and native quota/rate-limit signals when available | Preserve source, cumulative/partial flags and unknowns; never fabricate zero or double-count |
| Error/retry/interrupt | Actual recoverable error or controlled tool failure plus retry/stop outcome | Connection uncertainty and execution outcome remain separate |

Record attach/history ownership and reconnect/snapshot provenance across these scenarios. If a required scenario cannot be captured on the pinned version/topology, mark it pending/inconclusive and investigate its fallback; do not silently pass G1. Schema-derived malformed/unknown/ordering variants remain useful additional tests, labelled separately. A new upstream version/topology or model/schema revision invalidates the affected evidence and its dependent gates, not unrelated captures. G2 reviews loss and reducer behavior; G5 validates named canonical definitions and CHP envelopes at the same final revision.

### 13.2 Required cases

| Area | Cases |
|---|---|
| Framing | UTF-8 split across chunks; SSE comments and multi-line data; JSONL with Unicode line separators inside strings; oversize and truncated frames |
| Ordering | Delta before start; late delta after `ended`; duplicates; verified retry reusing an id; older snapshot/live events and inbox promotion races; CodeWalk sequence gaps vs allowed upstream per-aggregate skips |
| Admission | Same prompt twice; timeout before/after admission; verified same-id prompt retry; create replay/conflict tested separately; non-idempotent mutations stay uncertain and reconcile; queue cancel racing delivery; restart with an uncertain send |
| Permissions | Two clients answer; TUI answers first; reject also resolves other pending requests of the same session with/without note, preserving another session; child request in parent; Allow all never sends `always`; forms never auto-answered; Unrestricted concurrent removal |
| Forms | Every field type; conditional fields; custom answers; secret fields; global owner; resolved elsewhere |
| Children | Parent idle with running child; nested background early completion; synthetic continuation after parent idle; stop child vs stop parent; reconnect rebuilds links |
| External sessions | TUI-created session before/after connect; live vs history-only labels; busy owner |
| Multi-host | Same native id on two hosts and two harnesses: no cross-talk in caches, drafts, tabs, notifications |
| Remote files | Real symlink/junction escapes and concurrent path replacement; lexical validation is not a containment proof; write stays unavailable without a verified boundary |
| Host authority (v2.1) | Verified alias, current policy/activity signal, acknowledged mode change, expiry, observer crash/restart, CHP loss and native first reply; no invented OpenCode info field |
| Claude trust (v2.2; spike in v2.0) | History-only browsing never starts the runtime; no trust question since 2026-12-19 (§17), so a run activates project hooks/MCP as soon as it starts |
| Upgrade | v1.266 → v2 import; v1 keys intact; later legacy APK install-over keeps v1 data |
| CodeWalk installers | Both scripts: offline pagination and semver fixtures; fresh stable install; saved v1 pin after GA; beta opt-in; exact approved tag survives a newer release appearing; cross-major consent/non-interactive refusal; unknown installed version; missing asset/API failure preserves prior bundle/data; Windows stage/apply retains target and survives a changed remote script; macOS exercises the same selection contract |
| Release transition | Real installed native v1.266 cohort excluded from ordinary stable/v1/v2-beta selectors; native beta flags/opt-in/exact tag/actual v2 entry point; push/tag/workflow fail-closed Web/latest/legacy guards; routine freeze with finite original-transition completion; exact `2.0.0` GA promotion; Android codes above the shared actual published high-water mark across both lines |
| Web | CORS preflight with `Authorization`; rejected origin; mixed content; token never in URLs except tickets |
| iOS | Suspend/resume reconnect and hydrate; Local Network permission denied; no background promise |
| Accessibility | Semantics on cards and tray; 200% text; RTL; keyboard-only; throttled announcements |

### 13.3 Commands and gates

**Command map readiness.** The current root `make check` checks the retained v1 app; it does not prove packages or a v2 bootstrap that do not yet exist. V2-020A/C must add the package working-directory map, test discovery and explicit-v2 CI targets. Until those outputs exist, use only the exact commands for the current selected paths; do not call a legacy root pass a v2/package pass. The following package/host commands are templates for their implemented stage, not claims that those paths/scripts exist now.

**Test-target lifecycle.** During coexistence, label retained legacy-reference and active-v2 commands explicitly in the V2-020C map and record affected-family dispositions in each owning Issue (§8.3). Retire a test target only when its code/consumers are retired or its accepted replacement is covered. V2-084 removes the remaining obsolete main-side cases/support and transitional targets, then proves aggregate discovery of the retained v2/migration regressions; excluding failing required tests is not a retirement strategy.

```bash
# Pure-Dart package checks: process working directory = the selected package
# (for example packages/codewalk_core or packages/harness_opencode).
source ~/paths
export PATH="$HOME/flutter/bin:$PATH" && dart analyze
export PATH="$HOME/flutter/bin:$PATH" && dart test

# Flutter package checks: process working directory = that package.
export PATH="$HOME/flutter/bin:$PATH" && flutter analyze
export PATH="$HOME/flutter/bin:$PATH" && flutter test

# Focused app checks: process working directory = repository root.
export PATH="$HOME/flutter/bin:$PATH" && flutter analyze <touched paths>
export PATH="$HOME/flutter/bin:$PATH" && flutter test test/<touched area>

# CodeWalk installer changes (V1-05): existing Flutter-based shell fixtures
sh -n install.sh
export PATH="$HOME/flutter/bin:$PATH" && flutter test test/v2/updates/linux_installer_test.dart
# Run the added Windows/macOS acceptance cases on native runners;
# record their exact commands in V1-05 when the harness is implemented.

# Validation gates.
export PATH="$HOME/flutter/bin:$PATH" && make check
export PATH="$HOME/flutter/bin:$PATH" && make v2-native-check

# Host (v2.1+): process working directory = repository root, once scripts exist.
npm --prefix host run typecheck
npm --prefix host test
npm --prefix host run test:contract
```

- Android release APKs are built on GitHub Actions x64 runners (ARM64 Linux hosts are unreliable for APK builds). A testable APK for the product owner uses `HEY_CAPTION="<specific caption>" make android` on a supported host.
- iOS: `export PATH="$HOME/flutter/bin:$PATH" && flutter build ios --no-codesign` on a macOS runner; signed builds after the Apple prerequisite. V2-078 defines the explicit v2 build entry point for every target, including iOS.
- Desktop: build each OS on its own runner.
- Run the reviewer workflow after a coherent code stage and its targeted checks. Static docs-only edits follow the project's exemption. Run `make check` at project validation gates, including stable code before its first commit; focused checks suffice for reviewer micro-fixes unless they invalidate that full check. Record exact commands, working directories, entry point and results in the Issue. Never report skipped/pending checks as passing.

---

## 14. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| OpenCode v2 API churn (OpenAPI version `0.0.1`, near-daily releases) | Broken features after upgrades | Minimum + known-bad compatibility list (no tested window since #507), nightly drift job, tolerant decoding, experimental routes behind flags |
| Canonical model fits only OpenCode | Rework when adding harnesses | Gates G1–G5 block v2.0 |
| Users updated into v2 with v1 servers | Stranded users | Final v1 gate, early v1.266 release, v1 explainer with legacy link, announcement |
| Desktop installer discards the approved target/channel | User receives another version or unintended major | V1-05A before native cohort; full V1-05 before final stable transition; exact handoff and cohort/channel exclusion; persistent v1/beta choice, offline shared contract and post-MVP native Windows/macOS acceptance |
| MVP freeze confused with GA or automatic legacy maintenance | Stable users receive incomplete v2 or v1 work continues indefinitely | Separate V2-086 native acceptance/freeze from GA; preserve stable v1/downloads; only finite original Windows/macOS/final stable transition completion is planned after freeze |
| Native push/tag deploys Web or promotes/overwrites legacy assets | Deferred or mislabeled app reaches public users | V2-077A independently verified guards on every relevant push/tag/workflow path; fail closed; V1-04 before any rewritten v2 Web publication/cutover/GA |
| "Allow all" approves something the user would have refused in a terminal | Unwanted action | Product decision (D05); per-session Ask mode; agent deny rules preserved; never `always`; questions never automatic |
| Lost events after disconnect | Wrong or stuck state | Buffer + hydrate; authoritative `ended`; host replay (v2.1); explicit gaps |
| Global event stream bandwidth on cellular | Data and battery cost | SP-01 measurement; isolate batching; close stream when backgrounded and idle; host coalescing (G-BW) |
| Host packaging across OS/architectures | v2.1 delay | SP-09 first; npm-only fallback; PTY optional |
| Host as an attack surface | Remote code execution | Loopback default, pairing, hashed device tokens, Origin/Host checks, root allowlist, no generic shell |
| Anthropic policy or licensing changes | Claude integration blocked | V22-004 gate; API-key mode; never touch credentials; load the user's install instead of bundling |
| Codex protocol weekly drift; daemon/CLI skew | Broken Codex sessions | Negotiate against the daemon; regenerate fixtures per release; host updates via npm |
| macOS sandbox blocks managed install | Resolved (`#249`, 2026-12-29): sandbox removed with copy-not-move migration and `/usr/bin/security` login keychain (Developer ID still needed for stricter keychain isolation / notarization) | ADR-090; real-Mac SIP validation remains pending |
| iOS distribution prerequisites missing | iOS not shippable | SP-05; build-only target until the Apple account exists |
| Experimental OpenCode file write changes or is unconfined | Data loss outside the project | Off by default and unavailable without verified remote physical containment; lexical checks are additional validation only; host workspace service in v2.2 |
| Losing v1 polish (scroll anchoring, tabs) during the rewrite | UX regressions | Port invariants and their tests before deleting v1 code |
| Scope creep from seven harnesses | Late releases | Release train; each harness behind its own gates |

---

## 15. Assumptions, open questions, prerequisites

### 15.1 Assumptions (each has a verification and a fallback)

| Assumption | Verified by | If false |
|---|---|---|
| Client-minted OpenCode prompt ids have phase-specific same-payload replay | V2-005B observes 2.0.22 pending/promoted replay, cancel/re-enqueue and cross-session conflict | Preserve original payload/scope; reconcile uncertain sends; fence cancel requested/submitting/uncertain; never auto-resend cancelled or settled input. Other versions require their own proof |
| A supplied OpenCode session id has a separate create replay guarantee | V2-005B observes 2.0.22 same-ID create returning the original session, including after a controlled lost response; changed title/metadata ignored | Preserve exact original scope/payload and reconcile authoritative session/index first. Unsupported versions remain uncertain; never infer create safety from prompt replay |
| Remote OpenCode write is physically confined to the project | V2-005E | Keep write unavailable even if the experimental setting is on; retain read-only browsing |
| A CodeWalk Host observer's approval authority is verifiable and live | V21-004, V21-007 | No suppression from an unverified/stale signal; use the last acknowledged mode and reconciled no-host behavior |
| Claude history access can remain separate from runtime activation | V2-007, V22-002 | History-only without runtime activation; no trust question since 2026-12-19 (§17) |
| The TUI uses the shared OpenCode service by default | SP-01 (docs say yes) | Label TUI sessions "history only" when not shared |
| A pairing token can mint its successor | SP-01 | Re-pair every 30 days with a 7-day warning |
| Codex shared daemon reachable from Node on all OSes | SP-02, SP-09 | Use `codex app-server proxy`; Windows Codex waits |
| Claude `listSessions` includes TUI transcripts | SP-03 | History screen states its scope |
| A pinned Node runtime packages cleanly with SQLite and PTY | SP-09 | npm-only; PTY optional |
| Android foreground monitor fits platform limits | SP-07 | Shorter windows; host push in v2.1 |
| Web Push works for installed iOS web apps | V21-008 | ntfy app as the iOS path |
| macOS app can run a managed service | SP-06 | Connect-only macOS app + separate host |

### 15.2 Open questions for the product owner (not blocking v2.0 start)

1. **Apple Developer Program account:** available? It decides iOS TestFlight distribution and macOS notarization (needed for a non-sandboxed managed install).
2. **Cloudflare Access users:** is reverse-proxy authentication used enough to keep it in v2.0 (V2-081), or can it move to v2.1?
3. **Announcement texts** for v1.266.0 and v2.0.0 (required before each release).

The research pack and README are tracked under `plan/`; V2-001 reconciles this established location rather than reopening the initial question. Any unavailable account/runner/device affects the owning unit and its consumers, not unrelated foundation work.

### 15.3 Prerequisites

- A disposable machine running OpenCode 2.0.2x for SP-01 (never production data).
- Machines with Codex and Claude Code logged in by the product owner for SP-02/SP-03 (CodeWalk never handles those logins).
- CI runners: macOS (iOS/macOS), Windows, x64 Linux for Android APKs.

### 15.4 Platform and acceptance evidence matrix

This table specifies **required evidence**, not completed checks. Store each checkpoint's commit, v2 entry point, version/topology, runner/device, commands, result and links in V2-078 and the consuming Issue. Distinguish compilation, functional testing, signing and distribution; one does not establish another.

| Target | Compile/package evidence | Functional/device evidence | Signing/distribution and permitted tier |
|---|---|---|---|
| Android | Actual-v2 APK on x64 CI; global build-code/channel checks | Android 12 / API 31 reference on an emulator plus the owner's Galaxy S25 (Android 16); record actual device/emulator and ABI. Pairing/send/permissions/stop/reconnect/import; background budget separately V2-074/080 | Installable APK before owner acceptance; no local ARM64 APK claim; the reference does not raise minSdk |
| Linux | Native runner app/package builds for both x64 and ARM64 | Desktop flow and installer/service lifecycle on each declared architecture; one architecture's pass does not pass the other | Tested published artifacts; unsupported optional host/runtime capability explicitly labelled |
| macOS | Native macOS runner app/package build | Desktop flow, installer and managed-service procedure on declared architecture | Signing/notarization requires Apple prerequisites; approved connect-only fallback from SP-06 is explicit |
| Windows | Native Windows runner app/package build | Desktop flow and staged installer/recovery/service acceptance | Tested artifact and declared architectures; no Linux-only shell test substituted for Windows acceptance |
| Web | Post-MVP explicit-v2 build and browser target | Post-MVP Chrome/Safari auth/stream/mixed-content, responsive chat and suspend/reconnect; retained for full GA | V1-04 split verified before any rewritten v2 preview/publication; native MVP publishes no Web app; no closed-tab notification claim |
| iOS | No-codesign compile on macOS runner, deferred until after MVP | Plugin exclusions, permission-denial and suspend/resume on available simulator/device; real-device gaps explicit; retained for full GA | Signing/device/TestFlight require Apple resources; deferral is not a successful compile or approved tier; build-only tier stays build-only until those checks pass |

**Statuses:** `pass` with evidence; `pending-resource` naming the missing resource and next action; `fail` naming the failing check; `inconclusive` with the unresolved observation; or `approved-tier/fallback` linking the recorded platform/capability decision. The last status is not a successful missing test. Do not quietly downgrade a MUST, decision or required check; use §17.

**Early visual handoff:** V2-020D proves only its selected first target and tested surfaces; it is not the complete matrix. The orchestrator chooses and records the available reference environment and handles technical QA. Ask the owner for product feedback after usable delivery, not for abstract technical acceptance. Preserve separate compiler, launch, installed-device, migration and publication results. Known failed post-MVP browser checks remain visible; they neither become native start prerequisites nor permit a global-green/GA claim.

Before V2-086, agree Android/Linux-only flows, Android reference devices and Linux architectures. Record Web/Chrome/Safari, iOS, Windows and macOS as **deferred-post-MVP**, never `pass` or approved tiers. V2-028D feeds native feature consumers; V2-020CA/V2-028D → V2-078A and V1-02A/V2-077A/V2-078A → V2-086 are bounded native paths without full-parent closure. G3, G4 and the provisional G5 (G1/G2/final G5 follow in §11.6 phase 7), all native checklist checks and independently verified publication guards remain mandatory; explicit owner acceptance is separate. Before GA, complete the full six-platform matrix at approved tiers, final stable transition, V1-04, remaining code/feature checks, cutover and publication evidence. Missing optional signing/resources may retain an already permitted build-only tier; failed required checks/review corrections cannot be excused. Reuse evidence only while code/entry point, source/version, topology and platform assumptions remain valid.

---

## 16. Out of scope and deferred

- Web/Chrome, Safari, iOS, Windows and macOS are deferred until after the Android/Linux-only MVP (owner amendment, 2026-10-08). Full GA retains all six platform families and their required approved-tier evidence. The earlier Chrome-in-MVP decision remains history only.
- Final stable v1.266.0 and Windows/macOS legacy transition acceptance are post-MVP; the Android/Linux v1.266.0-native.N cohort precedes MVP and v1 data is not migrated (§9.4). Only finite completion of the original transition is excepted from routine v1 freeze.
- MVP feature deferrals (owner decision, 2026-10-21, amended 2026-10-24; labelled `after-mvp`, still v2.0 GA scope; the v1 behaviors each one owns are listed in ledger #446): the background-work tray (V2-049; sub-conversation open/return moved to Seq 5.4a), fork from a turn and the diff viewer (V2-050; undo/redo/rewind and compact moved to Seq 5.4c), files (V2-051), terminal (V2-052), commands/mentions/attachments (V2-053), usage/context meters and cost (rest of V2-055), canned answers (rest of V2-070), the Android background monitor (V2-011/V2-074), managed install (V2-075), voice (V2-072), exports (V2-073), accessibility/performance passes (V2-079/V2-080), reverse-proxy authentication (V2-081), embedded Tailscale (V2-082), and the v1 behaviors without an earlier owner: onboarding wizard and tour (#447, replaced by #766), cellular data saver (#448), tagged and performance diagnostics (#449), OpenCode-backed defaults (#450), project icons and tab colors (#451) and cache-first snapshots across restarts (#452).
- OpenCode v1 support in v2 (legacy only).
- A CodeWalk-hosted relay or push service (D07/D08).
- Live control of an already-running Claude Code or Pi terminal session (no official surface).
- Spoofing client identities or using private relay APIs (Codex remote-control, Claude Remote Control).
- ACP v2 (draft) and ACP remote transports (work in progress upstream).
- Universal gateway mode (preserved as BL-04).
- Items in §12.9 until their triggers occur.

---

## 17. Changing this plan

Implementation will contradict some details. When it does:

1. **Record the evidence** in the issue (fixture, log, link).
2. **Find the decision or rule** it affects (D-id, §4 invariant, §6 section).
3. **If only a detail changes and the intent holds,** update the section and add a dated line to the change log below.
4. **If a MUST or a decision changes,** discuss with the product owner first; then update this plan and the related ADR through the ADR flow; then update the affected issues.
5. **Never** change behavior silently in code while this document says otherwise.

### Decision change log

| Date | Change | Affects | Reason |
|---|---|---|---|
| 2026-12-28 | Add an Android `mediaPlayback` foreground service in both builds (GitHub APK and Play AAB) for card audio and read aloud, with unified app-owned audio focus, timer-based position ticks, bounded 10-min paused hold, and Android-only privacy-safe read-aloud controls (#756, ADR-087; amends ADR-086 decisions 5 and 7). App-local only; no core/capability change. | `android/`, `lib/shared/media`, `lib/platform/media`, `lib/features/voice`, `tool/release`, `BEHAVIOR.md`, `ADR.md` | Owner chose option 1A so audio and read aloud continue with the screen off or outside the app across Android 7–17 |
| 2026-12-28 | An agent offers a reply as code in square brackets, [`Text`], instead of code after a hidden U+2063, without backward compatibility (#754). No new capability. | `lib/shared/rendering/reply_code.dart`, `docs/agent-instructions.md` (revision 2), BEHAVIOR | Some harnesses drop or refuse hidden characters |
| 2026-12-28 | Add the optional, harness-neutral `Notice.summary` (`NoticeSummary`: topic, label, outcome, sources) in `packages/codewalk_core`: what a system or continuation notice says in few words, while its text stays whole. The OpenCode adapter fills it as the official client does; a harness without it shows the text as before (#753). No new capability. | `packages/codewalk_core/lib/src/timeline.dart`, `packages/harness_opencode`, BEHAVIOR (V2 light notices) | OpenCode's words for the model filled the conversation |
| 2026-12-25 | An MCP server's elicitation in Claude Code is a canonical form (`InteractionKind.form`), read by `mcpFormSpec` and `mcpLinkSpec` in `packages/codewalk_core`, which the Codex adapter now shares; no new capability. A `control_request` the app cannot show is refused at once (#722). The OpenCode adapter answers `true` for each external field when the form is sent (#656). | §7 Claude Code, `packages/codewalk_core`, `packages/harness_claude`, `packages/harness_codex`, `packages/harness_opencode` | Recorded with the real CLI 2.1.358: without an answer the turn waits for ever; OpenCode refuses a form whose external field is not acknowledged |
| 2026-12-23 | A conversation shows the requests of sub-agents at any depth, up to 8 levels (#679, its recommended option a), replacing "a sub-agent's own sub-agent is answered in its direct parent's conversation". The OpenCode adapter learns who is below whom only from `parentID`, in `session.created` and session records; the pending lists of a location only tell who asks, and each request is read by session as before. Bounds: 2048 links, 20 askers placed (each by at most 8 records) and 4 folders per read, 5 s. Requests keep `SessionOwner(asker, origin: shown)`, so there is no new core type or capability; the capsule, its counts and `WorkItem` stay with direct children (#286). Local auto-approve follows the whole chain (the local precedence between parent and child, extended to every session from the asker to the top) and stays manual while the chain is not known up to its root; the top conversation's rule still decides first (#495). Menu badge and notifications leave out what the conversation on screen shows of the sub-agents below it. Fallback: Codex keeps the request in the sub-agent's own thread; other adapters are unchanged | §5.7 Children; `packages/harness_opencode/lib/src/stream_owner_family.dart`, `lib/shared/sessions/permission_mode.dart`, `lib/platform/sessions/opencode_profile_slot.dart`, `lib/app/attention_controller.dart` | OpenCode lets sub-agents start sub-agents by default (depth 2, configurable, in v2.6.7), and its own clients show every descendant's request at the root; here the work stopped with no sign |
| 2026-12-23 | The project list marks every open project with a conversation that waits for the user, and the preview that waits (#687), replacing previews without marks. It reads the activity of #668 and the roll-up of #685 and nothing else: no capability, wire field or harness branch, and a harness that keeps no pending lists tells only through an open view. | BEHAVIOR (V2 project drawer, V2 session activity marks); `lib/features/sessions` | A question in another project waited without a sign in the list |
| 2026-12-23 | A main conversation inherits "running" and "needs you" from its sub-agents at any depth (#685), replacing "a child's request marks the child row, never its parent"; failure, unread and drafts stay the session's own. The roll-up is in one place, over the canonical `SessionLineage.parent` of the rows held and the new optional `SessionActivity.parents`, for a harness whose lists omit sub-agents (Codex fills it from the `thread/list` it already reads). No capability: a harness that names no parent stays as it was | `lib/shared/sessions/session_activity.dart`, `lib/features/sessions/session_waiting.dart`, `packages/harness_codex`, `BEHAVIOR.md` | A conversation whose sub-agents work in the background looked idle, and their requests showed in no list |
| 2026-12-23 | Archived sessions are in no list, count or menu badge until an archived screen exists: the app judges the canonical `SessionSummary.archivedAt` (`isListedSummary`), and the OpenCode adapter also asks its lists for `archived=false`, which servers before 2.1.0 ignore. Contract fact 13 corrected: OpenCode has a native archive since 2.1.0 (#673) | §4 contract facts, `lib/shared/sessions/session_visibility.dart`, `packages/harness_opencode`, `BEHAVIOR.md` | Sessions archived in another client showed among the active ones |
| 2026-12-19 | Claude Code no longer asks to trust a project before the first run (owner decision after v2.40.0): sending starts the run directly, as on Codex and OpenCode servers; the per-device trust state and its dialog were removed. Supersedes the Claude project activation rule (§6.13), its §7.2 row and ADR-073 point 6; ADR-059 decision 4 no longer lists project trust. | `lib/platform/sessions/claude`, `packages/harness_claude` | Owner wants the same first send as the other harnesses |
| 2026-12-18 | ADR-073 amended in place for the Claude Code implementation: "Continue in a copy" copies the transcript the way the official Agent SDK's fork does (new session id, conversation up to the chosen message, `umask 077`, exclusive create, no CLI process or model call, app-localized title) instead of `--fork-session`; a per-run `sh` watchdog, detached like the run, ends a run with TERM after 24 hours with both its input and output files unchanged (`CODEWALK_CLAUDE_WATCHDOG_MINUTES`, 60 s poll) and exits with it, the only CodeWalk process left on the server besides the CLI's own; scripts run under `sh -c` and only the `claude` lookup probes the login shell (`$SHELL -lc`, then `bash -lc`, then `sh -c` with common install directories added to PATH). | ADR-073 decisions 2 and 5; `packages/harness_claude` (`claude_fork*.dart`, `claude_scripts.dart`), `lib/platform/sessions/claude` | Implementation settled the transcript-and-uploads fork, the per-run watchdog and the login-shell lookup as amendments to ADR-073. |
| 2026-12-18 | Add `EndpointStatus.harnessSignedOut` and optional `EndpointAssessment.detail` (`EndpointDetail.unsupportedSystem`, `EndpointDetail.cannotKeepRunning`) in `packages/codewalk_core`: a harness installed on a server but signed out there is distinct from the SSH sign-in being refused, and an unsupported platform carries why. `EndpointProber.start` takes an optional `harnessKind` so the add-server probe routes Claude Code and Codex over SSH. | §6.5 canonical model, §7 Claude Code; `packages/codewalk_core`, `lib/platform`, `lib/features/hosts` | ADR-073 C4: Claude Code as a server kind, its probe and add-server option. |
| 2026-12-15 | Add optional `ProviderLogins.onServer` in `packages/codewalk_core`: services whose login stays on the server (OpenCode's Claude Agent, `claude-agent`, which hands out no token). For it the OpenCode adapter runs one fixed `claude -p /usage` command through `POST /api/shell` and reads only the usage report; the run is removed after reading. Amends D06 and ADR-066 item 1 (no shell) for this login only. | D06, ADR-066, #616 | Owner decision 2026-12-15: the Claude plan connected through Claude Agent showed "not connected"; no token is read, refreshed or sent. |
| 2026-12-07 | Add canonical `ComposerCapabilities.{commands,skills,mentionFiles,mentionAgents}` (`composer.commands`, `composer.skills`, `composer.mentions.files`, `composer.mentions.agents`), `MutationOperation.command` (default `ReplayPolicy.reconcileOnly`), and optional validated UTF-16 `MentionRef.start`/`end` in `packages/codewalk_core`, plus harness-neutral ports `SessionCommandPort` and `SessionComposerCatalog` (`lib/shared/sessions/`). OpenCode v2 advertises all four capabilities when `OpenCodeCompatibility.supportsV2` holds: `GET /api/command`, `GET /api/skill` (id/name/description only, never path/body), `GET /api/agent` (`subagent`/`all` for `@` mentions), `GET /api/fs/find` (`file://` URIs confined to project-relative entries), structured `files[]`/`agents[]`/`skills[]` on `POST /api/session/:id/prompt` (sealed replay preserved), and one-shot `POST /api/session/:id/command` bypassing `PromptOutbox` (uncertain outcomes never auto-replayed). Local CodeWalk `/` built-ins remain immediate and take precedence on name collisions; `@` mentions realign UTF-16 spans on edit, persist additively in New Chat drafts and outbox records, and carry across the New Chat create fence without creating a second session on failure. | §5.10, §6.5, §6.7, §7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/shared/sessions`, `lib/platform/sessions`, `lib/features/sessions`, `lib/shared/l10n`, `BEHAVIOR.md`; Issue #292 | Deliver #292 (`V2-053`) slash commands, skills, and `@` mentions across live sessions and New Chat while preserving ADR-058 harness diversity, sealed prompt outbox replay, and one-shot command safety. |
| 2026-12-02 | Add canonical `TerminalCapabilities.{pty,persistent,userShell}` (`terminal.pty`, `terminal.persistent`, `terminal.userShell`) in `packages/codewalk_core` and harness-neutral app ports `SessionTerminalPort` / `SessionShellRunPort` (leaving unused `WorkspaceFacet`/`TerminalHandle` unchanged because a PTY byte stream does not use per-keystroke `CommandReceipt`). OpenCode advertises all three when `OpenCodeCompatibility.supportsV2` holds: PTY via one-time ticket WebSocket (native IO + browser WebSocket when reach is not blocked; one CodeWalk-owned PTY per profile+directory, never adopting foreign `GET /api/pty` IDs; UTF-16 code-unit cursor after `0x00` control frame) and `!` composer shell mode via `POST /api/session/:id/shell` bypassing `PromptOutbox`. Non-persistent terminals (`persistent` unavailable) prompt before leaving/disposing. | §5.12, §6.7, §7; `packages/codewalk_core`, `packages/codewalk_net`, `packages/harness_opencode`, `lib/shared/sessions`, `lib/platform/{endpoints,sessions}`, `lib/features/{terminal,sessions}`, `lib/app`, `BEHAVIOR.md`; Issue #291 | Deliver #291 (`V2-052`) on desktop, Android, and Web while preserving ADR-058 harness diversity and keeping `WorkspaceFacet` clean for future host workspace services. |
| 2026-12-01 | Add canonical `FileCapabilities.write` (`files.write`) in `packages/codewalk_core` and a separate `ProjectFileWriter` port keeping `ProjectFiles` read-only. Under ADR-067, enable guarded experimental editing of existing UTF-8 project files (<= 64 KiB) behind **Settings → Experimental → File writes** (default ON, toggleable OFF with explicit OpenCode symlink/TOCTOU warning) using lexical confinement, confined `GET /api/fs/read/*` pre-check (64 KiB cap + baseline conflict detection/reconciliation), strict profile/lease/root binding, and returned-path lexical validation—without claiming server physical confinement and without shell emulation. Keep #353 (`BL-09` create/rename/delete) deferred. | §5.12, §6.7; `ADR.md` (ADR-067), `packages/codewalk_core`, `packages/harness_opencode`, `lib/shared/sessions`, `lib/platform/sessions`, `lib/app`, `lib/features/settings`, `lib/features/files`, `BEHAVIOR.md`; Issues #290, #353 | Owner decision (2026-12-01, Option A with default ON): upstream OpenCode `dev` still leaves `POST /api/experimental/fs/write` unconfined and has no create/rename/delete endpoints; owner approved client-guarded editing of existing files with explicit warning so the #290 micro editor works today on OpenCode while keeping #353 deferred. |
| 2026-11-27 | One add-server screen, the `/pair` route on every width (a page on compact windows, a dialog from 600 dp), replaces the separate Add and Pair entries: harness picker, Pairing link \| Manual switch (opening on the link), QR/image capture inside the link mode, no server version, and a close back to where it opened; in the Manual form one Save runs the check, and a failed check (never OpenCode 1) may be saved on purpose as an Offline server ("Save anyway") (#504, #506) | §6 compatibility flow on every new endpoint; `BEHAVIOR.md` endpoint profiles and pairing | Owner decisions Q3/Q5 (2026-11-27); the official app saves only healthy servers, but the owner wants servers that are down right now to be addable, as v1 allowed |
| 2026-11-27 | Server cards keep one status line (health dot, harness and version), the URL on one LTR line, a quiet metadata line (Default, sign-in, expiry) and a red reason only on failure, followed by upgrade instructions or the requested delay that holds Check connection; the separate status chip with version is gone and the active card takes the selected surface (#505) | `BEHAVIOR.md` endpoint profiles | Owner delegated the layout (2026-11-27: "priorizar a experiência do usuário e uma tela limpa e organizada"); the version stays visible as #505 requires |
| 2026-11-27 | Settings > Help keeps one Version and updates destination: version and update controls first, the release history below them in the same scroll; What's new Changelog and About's Release history open it at the history, the destination itself at the top (#519) | `BEHAVIOR.md` settings shell and release history | Owner request in #519 ("uma tela só, priorizando versão e atualização"); layout and entry points decided under the owner's delegation |
| 2026-11-27 | Add optional harness-neutral `EndpointProfile.harnessKind` (stored as `harness` in the profile item only; absent = saved before the choice and resolved to the app default) plus canonical `HarnessOptions`/`HarnessOption` (`HarnessAvailability`, `HarnessConnectMethod`); the concrete list (OpenCode available, Codex coming soon) lives in `lib/platform/endpoints/connect_options.dart`; the kind is fixed at creation and stays out of `sameBinding` and the creation/removal intents. Before any build may save a non-OpenCode profile, the storage must keep older builds from opening it as OpenCode (#530) (#504) | §6.5 canonical model, §6.7 capabilities; `BEHAVIOR.md` endpoint profiles | Owner decision Q4 (2026-11-27): a harness selector persisted per server, ready for Codex, without harness-name branching in features |
| 2026-11-27 | Drop the tested-version window: every valid stable OpenCode 2 version from `2.0.20` on is `compatible`; remove `EndpointStatus.untested` and the untested chip; endpoint health gains a neutral Checking state that turns Delayed only after a first check is unanswered for more than 5 s, while rechecks keep the last status (#507, #514) | §6 compatibility flow, Registry + compatibility table, Version policy; `BEHAVIOR.md` server health and endpoint profiles | Owner decisions Q1/Q2 (2026-11-27); the official OpenCode app has no untested or delayed-by-version state, and every newer server showed Delayed forever |
| 2026-11-24 | Harden large/long-lived OpenCode v2 sessions without CHP schema changes (#416, #424, #432): lower live hydration and older-history paging to `historyPageLimit = 20` with adaptive halving down to `1` on HTTP body (`bodyTooLarge`) or aggregate projection budget (`projectionBudget` / `OpenCodeHistoryBudgetException`) overflow and a bounded post-layout timeline fill probe (`_maxFillPages = 9`, up to 200 native messages while following a viewport `<= 220 px`); bound oversized tool inputs/outputs to 64 KiB JSON-escaped / 4,096 nodes / 128 output parts (retaining primary target keys first, redacting credentials against the full source text via `redactCredentialSlice`, flagging outputs with `OutputRef(truncated: true)` + `liveToolValueShortened`, and recording `inputTruncated` in adapter provenance), bound tool errors to 8 KiB via `openCodeToolErrorInfo` (`ErrorInfo.details` + `liveErrorShortened`), bound failed compaction errors, validate discarded streaming tool inputs up to transport ceilings (16 MiB SSE / 32 MiB history), remove `manifest()` double-charging, isolate routine child/manual refreshes from `watch.repairs`, reset the 3-strike repair counter after a 30s healthy cooldown or clean settled turn, preserve older prefix/cursor across overlapping tail re-hydrations (`openCodeReconcileTailSnapshot`), skip validated pre-hydration no-op tool input frames, and clear sticky `degraded` state on genuinely live snapshots. | §§5.8, 6.5, 7; `packages/harness_opencode`, `lib/platform/sessions`, `lib/features/sessions`, `lib/shared/l10n`, `BEHAVIOR.md`, `ROADMAP.md`; Issues #416, #424, #432 | Owner reported recurring false degradation ("Não foi possível manter esta sessão atualizada" + Reconectar) in large OpenCode v2 sessions on `mercury` (such as `ses_e161ef406ffeZZTRTJk6JflL02`) that stayed healthy in official OpenCode Web/TUI clients due to fixed 200-message reads hitting the 1 MiB page cap, atomic >64 KiB tool/error rejection, and permanent per-generation repair exhaustion. |
| 2026-11-23 | Restore the v2 visual session task list panel pinned at the top of live conversations from canonical `SessionState.plan` (`PlanSnapshot.anchor`, `ToolKind.plan`, `PlanCapabilities.observe`, `planProgress`, `planCurrentIndex`, `visiblePlan`, `isActivePlanUserInput`, `planSupersedingUserInput`, and `SessionPlanSource`/`SessionLivePlan`). Project OpenCode v2 structured plans from completed `todowrite` calls (input with sanitized metadata fallback) across live events, hydration, older-history loads, and staged/cleared/committed reverts without querying `GET /api/config` (`experimental.todo`), while omitting `ToolKind.plan` calls (`todowrite`/`todoread`) from timelines, activity stretches, composer status, history, and search. Show the latest current-turn plan persistently after turn end until the next active user prompt (no auto-hide timer), with distinct collapsed/expanded headers over a shared animated progress bar, mobile keyboard auto-collapse without mutating `taskListCollapsed`, and a persisted `showTaskList` toggle exclusively in the workspace Display sheet; harnesses without structured plans emit no `PlanSnapshot` and show no panel. | §§5.8, 5.15, 6.10, 7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/app`, `lib/shared/sessions`, `lib/platform/sessions`, `lib/features/sessions`, `BEHAVIOR.md`, `ROADMAP.md` | Owner requested restoring v1's top visual to-do panel aligned with official OpenCode v2 Web (`todowrite` derivation without config gate — decisions 1A, 2A, Display-menu-only toggle) while improving UI/UX and keeping `lib/` strictly harness-neutral. |
| 2026-11-22 | Add optional harness-neutral `ShellReport` (`Notice.shellReport`: command, outcome, exitCode, exitToken, timedOut, killed, truncated, opaque `shellId`) and `NoticeKind.skillActivated` in `packages/codewalk_core`; render shell reports as compact shell rows with details dialogs, activity-stretch compaction, user-shell echo deduplication, and robot-capsule enrichment; add external Markdown link opening (`parseExternalMarkdownLink` / `openExternalMarkdownLink`) across live and history timelines; align `packages/harness_opencode` event and history projection with official OpenCode v2.3+ clients (`<shell>` / `<background-result>` / `<system-update>` / `<fork-notice>` envelopes, `session.step.first-token`, `session.skill.activated`, `session.moved`, `session.archived`/`unarchived`, `worktree.*`, `integration.updated`/`config.updated`/`credential.*` catalog refreshes, `idle.error`, provider limit quota errors, `bash`/`apply_patch`/`task` aliases, `killed`/`signal`/interrupted shell facts, and open-tool resync on execution end). | §5.8, §6.5; `packages/codewalk_core`, `packages/harness_opencode`, `lib/shared/rendering`, `lib/features/sessions`, `lib/platform/sessions`, `BEHAVIOR.md` | Owner reported non-clickable Markdown links, raw background shell result XML in notices, and requested auditing and aligning OpenCode event handling with the official apps (especially the Web client). |
| 2026-11-21 | Add `UsageCapabilities` (`usage.tokens`, `usage.cost`, `usage.context`, `usage.quota`), optional harness-neutral `ContextMeter.modelId` / `modelProviderId`, canonical `resolveSessionUsage` (`SessionUsageView`), and cumulative-series retention in `SessionReducer.limitUsage`. Hydrate OpenCode `Session.Info` `cost`/`tokens` into `SessionSnapshot.usage` (`session-total`) only when real usage was reported (never emitting schema-default zeroes on untouched or in-flight sessions). Deliver the circular context-usage knob as a pinnable toolbar action left of `New Chat` (pin cap raised from 3 to 4 with atomic `{"v":1,"pins":[...]}` one-time migration), hidden from the toolbar when no live session is active or zero usage capabilities are available, with a shared details surface (anchored popover / overflow dialog / compact bottom sheet) including `Compact now` and a not-exposed quota footer. | §5.9, §6.5, §6.7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/shared/sessions`, `lib/platform/sessions`, `lib/features/sessions`, `lib/app`, `BEHAVIOR.md`; Issue #294 | Owner requested returning the v1 circular context knob and session details as a pinnable toolbar action left of New Chat (decisions 1B, 2B, 3B, 4A), keeping external vendor quota connectors separate in #334. |
| 2026-11-19 | Extend canonical `AttachmentRef` with optional harness-neutral `kind` (`AttachmentKind`), `width`, `height`, `location` (`GeoPoint`), and `availability` (`AttachmentAvailability`), rejecting path-like/URI `content.id`; add `AttachmentCapabilities` (`attachments.stageUpload`, `attachments.mediaRead`), `AttachmentMedia`, `AttachmentFacet`, and `SessionHandle.attachments`; populate `ModelEntry.inputModalities` from `GET /api/model` `capabilities.input`. Lift the prior OpenCode PDF-disabled policy when the active model declares `input.pdf == true`. Implement OpenCode inline `files[]` (PNG/JPEG/GIF/WebP, PDF, UTF-8 text <=256 KiB, <=20 MiB total), streamed `POST /api/experimental/fs/write` temp uploads (<=100 MiB, confined to `<tmp>/uploads/<uuid>/<sanitized>`), `experimental-media-uri` / `GET /api/experimental/media/:hash`, outbox schema v2 with out-of-band `PromptPayloadStore` blobs, composer `+` attach menu + staging strip, and timeline image lightbox, file card, inline audio player (`audioplayers`), and clickable location card (`geolocator` + manual fallback, allowlisted map URIs). | §3.2 item 15, §6.5, §6.7; `packages/codewalk_core`, `packages/codewalk_net`, `packages/harness_opencode`, `lib/shared/media`, `lib/shared/sessions`, `lib/platform/media`, `lib/platform/storage`, `lib/platform/sessions`, `lib/features/sessions`, `BEHAVIOR.md`, `ROADMAP.md`, `README.md`; Issues #473, #292 | Owner requested implementing attachments following official OpenCode v2 clients on the dedicated `+` composer button and rendering image, file/PDF, inline audio player, and clickable geographic location cards in the timeline while preserving harness diversity and capability gating. |
| 2026-11-19 | Add isolated canonical `ShellWork`, `ShellOutputPage`, `ShellChanged`, `SessionCollection.shells`, `SessionSnapshot.shells`, `SessionState.shells`, `ShellFacet`, optional `ShellRun.shellId`, `MutationOperation.shellStop`, and capabilities `shell.observe` / `shell.stop` (never mixing shells into subagent `WorkItem`/`WorkChanged`, and never storing host `file`/`cwd`/`pid`). Add OpenCode `/api/shell` client, `shell.*` SSE routing before empty-sessionID drops, `OpenCodeShellLane`, live cursor-paged redacted output dialog, and unified Active/Completed robot capsule with deduplication and capability-off fallbacks. | §6.5, §6.6, §6.7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/shared/sessions`, `lib/platform/sessions`, `lib/features/sessions`, `BEHAVIOR.md` | Owner requested extending the robot capsule to include running and completed shells alongside sub-agents, aligned with official OpenCode `/api/shell` and `shell.*` contracts while preserving harness diversity and sub-agent work isolation. |
| 2026-11-19 | Add optional harness-neutral `ToolCall.runFacts` (`ToolRunFacts`: exit code/token, shell status, timeout, interrupted, background, opaque `shellId`; no paths/cwd/pid) and optional part-scoped `Reasoning.started` / `Reasoning.completed` (`duration`). Classify OpenCode v2 built-in tool names in the adapter (`tool_metadata.dart`), render tool/shell/reasoning rows as single compact lines, preserve every intermediate `AssistantText` forever, and auto-compact non-text activity stretches into descriptive summaries in live and history views. No new capability. | §6.5; `packages/codewalk_core`, `packages/harness_opencode`, `lib/features/sessions`, `BEHAVIOR.md` | Owner requested compact single-line tool/reasoning rows, descriptive automatic compaction on answer arrival (live + history), and keeping intermediate assistant text permanently visible like official OpenCode clients. |
| 2026-11-17 | Add optional subagent report details to canonical notices (agent, task description and reported outcome). Reuse the related session for verified child navigation. Adapters without report evidence keep ordinary notices. | §6.5; conversation timeline | Keep asynchronous replies compact and their bodies available on demand. |
| 2026-11-16 | Only root sessions are listed, counted, previewed and tabbed, using canonical parent lineage. Child conversations remain accessible through the robot capsule and tool-call cards, retain warm views, and return to their parent with Back or `mod+W`. Restored child tabs are excluded when catalog or direct-read evidence identifies them. Agent pickers continue to exclude hidden and subagent-only agents. No wire request, canonical-model or capability change; adapters without parent lineage keep their sessions visible | §5.3; §5.7; `BEHAVIOR.md`; session navigation | Owner requested primary-only navigation and preserved the robot capsule as child access |
| 2026-11-16 | Add optional canonical `ProjectInfo.icon` outside `ProjectRef`; share the selected server's project images across project rows, picker results and session tabs, preserving custom session icons and attention marks. Adapters normalize their image source; absent or unreadable images keep the themed glyph, without a new capability or editing control. Metadata and bounded image caches remain ephemeral | §6.5; ADR-058; `packages/codewalk_core`, `packages/harness_opencode`; icon-only slice of #451 | Owner requested the project icon, including tabs. Official OpenCode project listings provide image metadata; the location identity does not. Project tab colors remain pending |
| 2026-11-15 | Float the robot capsule over the timeline instead of reserving a footer row; preserve the selected theme in its pop-in and place navigation alongside it in short viewports | §5.7; presentation only, canonical model and capabilities unchanged | Owner reported a full-width black strip and theme mismatch; timeline keeps its viewport and content can scroll clear of the robot |
| 2026-11-14 | Replace the subagent header chip/sheet/pane with a bottom-end robot capsule and anchored Active/Completed pop-in; retain child outcomes for history and surface child question forms alongside child permissions in the parent | §5.7; #286 bounded UI slice; canonical WorkItem and interaction ownership unchanged | Owner specified placement above composer/status, persistent completed access, full child navigation with Back, and human requests in the principal conversation; approved flow and beta notes. Background shells, move-all, stop-all and permission-policy redesign #495 remain separate |
| 2026-10-02 | Initial plan; D01, D02, D04, D05 decided with the product owner; D07, D15 decided by the orchestrator (delegated) | All | Planning round with 16 independent plans and local verification |
| 2026-10-02 | Require both CodeWalk installer updates and executable acceptance tests (V1-05); distinguish last v1 minor, temporary patches, accepted-MVP freeze (V2-086), and GA; reopen branch topology for confirmation without changing the baseline | D03/D04; §§9–13, 17, 20 | Product-owner follow-up; verified latest-only installer selection and missing app handoff; focused planner consultation (12 results, four Claude helpers unavailable after one retry each) |
| 2026-10-02 | Confirm option A; create/select legacy `v1` now before the final minor; retain current v1 code/tests/tooling in `main` as a temporary reuse/reference baseline; move the transition-minor work to `v1` | D03; §§9, 12, 20; `AGENTS.md` | Product owner selected A and requested immediate legacy checkout; initial-main contents delegated to orchestrator. Retaining the baseline preserves reuse/test evidence and current build inputs until validated replacement |
| 2026-10-03 | Clarify Codex's native authenticated app-server, daemon/proxy, TUI `--remote`, WebSocket limits, and distinct remote-control/exec-server roles; extend SP-02 to verify a dedicated listener with an explicitly attached TUI | D01 rationale; §§1, 3, 6.13, 11.3, 12, 19 | CLI 0.160.0 help plus official docs/pinned source confirm native server support; product owner reaffirmed the Host. Keep D01/D02 and Codex-through-Host delivery while correcting overly broad server/session-sharing claims |
| 2026-10-03 | Add one-unit execution/preflight/budgets/recovery, stable child outputs and dependency graph, internal vertical slice, semantic gate/fixture and platform evidence matrices, transitional G4/package checks and early versioned official anchors; clarify rejection, per-operation retry, physical write containment, Host authority, Claude trust and G-BW | §§0, 2, 5–6, 9–15, 17–20; historical notices in `plan/README.md` and `plan/02-decisions.md` | Product owner authorized the documentary hardening after the twelve-helper readiness assessment and local source judgment; preserve D01/D02/D04/D05, G1–G5 for public beta and the release train |
| 2026-10-03 | Make affected-test keep/adapt-port/remove triage incremental and the final obsolete-test/support/target audit explicit; preserve reusable regressions, migration evidence and legacy maintenance coverage | §§8.3, 11.4, 12 (V2-020C/044C/056/056B/071A/084), 13.3; corresponding GitHub Issues | Product owner approved explicit test-retirement scope after identifying that code cutover and mock replacement alone did not specify the obsolete-test audit; IDs, dependencies and release gates are unchanged |
| 2026-10-06 | Defer only Safari browser validation and native iOS until after MVP; retain Web/Chrome in MVP; add bounded V2-008A, V2-020CA and V2-078A checkpoints so full-platform parent dependencies do not reintroduce Apple blockers | §§9.6, 11–12, 15.4, 16, 20; ADR-060; affected GitHub Issues | Product owner selected literal A. Preserve non-Apple Chrome criteria, agreed native target selection, macOS desktop scope, G1–G5 and full GA obligations; no missing observation is accepted by this decision |
| 2026-10-06 | Define v2 `avançar`/`continuar` as autonomous execution of the next ready, bounded unit; reserve explicit `flow` for releases; require the pre-execution planner check and a stage commit before transition, with Task Memory included | §§0, 11.5, 20; `AGENTS.md` | Product owner approved the v2-specific execution clarification, reinforced necessary planning and authorized stage commits. Every project commit includes canonical `.task-memory/`; preserve planner/reviewer requirements, necessary human decisions, unrelated work, other permissions and all release gates |
| 2026-10-08 | Supersede Chrome-in-MVP with Android/Linux-only MVP; defer Web/Chrome/Safari, iOS, Windows/macOS; split real v1.266.0-native.N installed-source cohort before MVP from full final stable transition after MVP; add V2-028D, V1-02A, V2-076A and V2-077A and retarget V2-020CA/078A | D02/D04/D09; §§1–2, 5–6, 9–17, 20; ADR-060; `AGENTS.md`; GitHub contracts/native dependencies | Owner requested all remaining platforms post-MVP and chose divided transition. Preserve installed migration, G1–G5, native target/owner acceptance and full GA obligations; native guards must fail closed on every relevant push/tag path before publication without full V1-04. No missing check is passed and no runtime/release/hosting change is made by this documentary recut |
| 2026-10-10 | Declare Android 12/API 31 and Linux x64/ARM64; distinguish orchestrator-owned technical delivery from product feedback; add bounded V2-020D (#363) for an isolated native visual preview | §§9.6, 11.1, 11.5, 12.3, 15.4, 20; #356/#357/#321/#362/#255; `AGENTS.md` | Owner does not code and evaluates experience only after receiving a usable app. First preview may use one verified native target; full MVP matrix, public-beta G1–G5, publication guards and installed migration remain required. No minSdk, runtime, production identity or publication-policy change. Autonomous continuation retains bounded units and existing permissions |
| 2026-10-21 | Fixed MVP roadmap revision 1 (§11.6) becomes the only scheduling authority until V2-086; the MVP beta requires G3, G4 and the provisional G5, while G1, G2 and the final G5 move to the first post-MVP phase, required before any other post-MVP feature, v2.1 Host work and GA; MVP scope adds readable tool results (V2-044D), execution truth (V2-046B), model/agent selection (V2-054A), typed errors (V2-055A), the v1-parity workspace (V2-070A–C), session activity (V2-043J), device reliability evidence (V2-042C) and a re-proof on the new shell (V2-060C), and defers the features listed in §16; the owner's Galaxy S25 (Android 16) joins Linux x64/ARM64, with Android 12/API 31 kept as the emulator reference floor | D02/D09; §§0–2, 9.6, 11.1–11.6, 12, 15.4, 16, 20; ADR-058, ADR-060; `AGENTS.md`; GitHub milestone, tracking Issue and roadmap Issues | The owner asked for a fixed, hard path to the MVP that a lower-effort executor follows without drift, after many polish units ran while MVP blockers stayed untouched. Eight helpers planned it independently; the orchestrator judged their proposals. At CP0 the owner chose the post-MVP gate placement, no extra scope, rule alignment, and declared the test devices |
| 2026-10-23 | Abandon v1 → v2 data migration for the MVP and GA: v2 starts clean and users add servers again; cancel V2-076 and V2-076A, remove Seq 5.2 (#361) and CP4, drop the install requirement from Seq 4.3 (V1-02A), and make Seq 5.4 depend on 5.1 and 5.3 | D04; §§0, 9.1, 9.4, 9.6, 10, 11.6, 12, 15.4; ADR-060; `AGENTS.md`; Issues #398, #359, #361, #311, #357 | The owner judged migration unnecessary because few users run v1; what matters is that v2 looks like v1 and keeps its features (Seq 5.5 and the feature rows, unchanged). The v1 update gate, the cohort and the final stable v1.266.0 remain; v1 keys stay untouched |
| 2026-10-24 | Approve the Linux x64 functional cell of V2-078A (Seq 5.4) as `approved-tier`, not `pass`: the owner skipped the on-device send → stop → permission → reconnect run on x64 | §15.4; `test/contract/fixtures/native-builds/platform-078a/matrix.json`; Issue #357 | The owner chose to skip it after the Galaxy S25 cells passed. The x64 release tarball launched its window on CI, the same Dart code passed the full flow on ARM64 (V2-060C) and x64 passed drop/background/restart with the owner in V2-042C; the untested x64 flow stays visible as approved-tier and is no evidence of a pass |
| 2026-10-24 | Insert Seq 5.4a (V2-071E, #453), 5.4b (V2-071F, #454) and 5.4c (V2-071G, #455) before 5.5, which now depends on 5.4c; move sub-conversation navigation (V2-049), model favorites/recents (V2-054) and undo/redo/rewind plus compact (V2-050) into them; adopt v1 behavior parity with ledger #446 and new `after-mvp` Issues #447–#452 for v1 behaviors that had no owner | §§11.6, 12 (V2-071, V2-086), 16; Issues #398, #302, #286, #287, #293, #446–#455 | CP5 (Seq 5.5): the owner found nothing but Settings comparable to v1 and approved fixing every user-experience and visual gap before the beta, plus undo, leaving complex subsystems such as the terminal for later; v1's behaviors took a lot of work and must be imported into v2 rather than abandoned. OpenCode 2.0.22 has no share, archive or todo surface, so those v1 behaviors are recorded as not applicable instead of promised |
| 2026-10-27 | Insert bounded CI-G4 correction Seq 5.4a.0 (#422) before acceptance of Seq 5.4a; optimize the architecture guard while preserving rule semantics, fixtures and existing 40-minute job budgets | §§11.6, 17; Issues #422, #398, #453 | The S6 native-check job at `ed557452` exceeded 40 minutes after the guard consumed 37m47s. The owner explicitly chose A: fix performance now with fresh planning/review, instead of increasing the timeout. No gate weakening, skips, publication permission or unrelated post-MVP scope is added; the corrected exact head must re-prove the integrated S6/S7 state, and the old timed-out revision is never recorded as passed |
| 2026-11-02 | Insert Seq 5.6 (V2-071H, #458) right after 5.5 as the single CP5 correction row; 5.6 depends on 5.4c; 5.5 keeps its gate and is re-evaluated on the 5.6 candidate; 6.1 depends on 5.5 and 5.6; remove the v2 classic/refined visual-style split (setting, classic style code and its l10n keys) while keeping the CodeWalk Clássico / Presets OpenCode palette selector; the execution plan lives in #458 and replaces `plan/cp5-visual-parity-workhorse.md` | §§11.6, 12 (V2-071, V2-086), 17; Issues #458, #398, #302, #321, #453, #455 | CP5 (Seq 5.5): on 2026-11-01 the owner tested on the phone, found the chat working but the visual robotic, and named the main screen, side panel, context menus, tabs and composer as the surfaces that must look like v1, without adding complexity; the owner kept only the refined style with no classic code. The owner approved the plan on 2026-11-02 after a four-helper planning round. 5.5 does not depend on 5.6, because 5.6 is accepted together with the CP5 signature |
| 2026-11-04 | CP7 accepted the MVP beta `v2.0.0-beta.1` (owner-tested on the Galaxy S25; Linux x64 tested and approved on 2026-11-04; Linux ARM64 accepted before testing, recorded as residual risk); routine v1 maintenance frozen with last stable `v1.265.1` @ `a046da26`, cohort `v1.266.0-native.1` @ `2db66940` and `v1` tip `2db66940`; phase 7, deferred platforms, V1-02/V1-04 and GA remain unwaived | §9.6; §11.6 Seq 6.2; ADR-060; Issues #321, #398, #320 | Owner decision: "Aceito no S25, no linux testo amanha mas pode marcar como aceito" |
| 2026-12-31 | `HarnessOption` gains the optional, harness-neutral `runsProjectHooks` (default false), true for Claude Code and Antigravity, whose project hooks run without anyone being asked. The add form and the assistant say it from that field alone. | `codewalk_core`, `lib/platform/endpoints/connect_options.dart`, add form, assistant | ADR-074 decision 7 asks to disclose it on the server screen (#643) |

| 2026-11-04 | Select full native updater parity with v1 and authorize Flow Beta after planning: automatic checks/notices, independent dismissals/news, accumulated announcements, resume/progress/errors and Android/Linux installation/restart; copy functionality rather than requiring identical code | §9.3; V2-077; Issues #312, #471; `BEHAVIOR.md` | Owner: "Todos são relevantes, absolutamente todos. Copie as funcionalidades, não necessariamente o código. Envie para planejamento e ative o Flow Beta." Preserve beta opt-in, exact tags/assets, data isolation, signing/build-code guards and all remaining deferred-platform/GA gates |
| 2026-11-05 | Confirm the plan's removals after the v1→v2 parity audit: drop v1's OpenCode-backed defaults editor, its provenance labels and the permission provenance card (ledger #446 sections 193–195; #450 closed as not planned) and keep workspace-symbol search out of `@` mentions (section 53) | §§5.10, 5.15; Issues #446, #450, #292; `ROADMAP.md` | Owner: "1b, 2a". OpenCode 2 has no general config write (`PATCH /config` removed; `PATCH /api/experimental/config` accepts only `shell`) and no symbol search (`GET /find/symbol` removed) |
| 2026-11-05 | Reorganize planning: `ROADMAP.md` is the single ordered queue; §11.6 and §12 leave this plan; UI/UX runs before G1/G2/G5, replacing §20.4; v1 code and tests leave `main` ahead of V2-084 (#319), which keeps the rest of the cutover; `BEHAVIOR.md` covers v2 only; v1 is a UX reference on its branch; pixel-level visual parity is no longer a goal; 85% coverage floor for v2; agents do not watch CI, and betas are published only on explicit `beta` order | §§0, 8, 9.5, 11, 12, 20; V2-084; `AGENTS.md`; `BEHAVIOR.md`; `ROADMAP.md` | Owner: "pode organizar, beta só quando eu pedir". Planning had spread across files and Issues; the owner needs clear orders without routine decisions |
| 2026-11-12 | Canonical `Notice.selection` (optional `Selection`) for `NoticeKind.selectionChanged`: what a mid-session model or agent switch changed, so the conversation shows it (#426). The OpenCode adapter fills it from history `agent-switched`/`model-switched` messages and live `session.agent.selected`/`session.model.selected` events, with one item id for both (`evt_` → `msg_`, as the official client); a harness without switch reports never produces it | §6.5; `packages/codewalk_core`, `packages/harness_opencode`; Issue #426 | Harness-neutral field instead of UI branching on OpenCode message types (AGENTS.md, Harness diversity) |
| 2026-11-12 | Voice (#307) is split: the composer's mic first dictates through the platform's own speech recognizer only (`speech_to_text` 7.3.0, the version v1 built with AGP 8.11; 7.5.0 needs AGP 9 built-in Kotlin). Android, iOS, macOS and Web use it; Linux and Windows keep the mic off with a reason (native Windows recognition stayed off in v1 for stability). On-device models, Linux capture and TTS stay in #307 | §12.3–12.8; `lib/shared/voice`, `lib/features/sessions/composer_voice_button.dart`; Issue #307 | Owner order 2026-11-12: ship the native slice now; local feature, no harness capability involved |
| 2026-11-13 | The session's permission control is one switch synchronized with the server (#494, amends ADR-059 decisions 1, 3 and 7): where the harness exposes readable session rules (capability `supportsUnrestricted`), ON is the trailing allow-everything rule and OFF removes it whoever added it; decided rules alone decide automatic `once` replies, by the rules of the session that asked (an unread child is never answered); unread or re-read rules hold replies; a harness without rules, or rules that cannot be read, keeps the local Ask / Allow all mode. Sessions CodeWalk creates get the rule before the first prompt while the default is on. The top chip and the confirmation dialog are removed; a switch for sub-conversations is #495 | §7 capability matrix; `lib/platform/sessions/opencode_profile_slot.dart`, `lib/features/sessions/session_selection_chip.dart`, `workspace_first_prompt.dart`; ADR-059 amendment; Issues #494, #495 | Owner decision 2026-11-13 (option B): one control with the same state on every client; the capability gate keeps the local fallback for harnesses without rules |
| 2026-11-19 | Graduate `main` directly from beta (`v2.0.0-beta.31`) to the first stable release `v2.0.0` (`prerelease=false`, `make_latest=true`) shipping Android arm64 plus all three desktop platforms (Linux x64/ARM64, Windows x64, macOS Apple Silicon arm64) from `lib/main_v2.dart` ahead of full GA cutover (#319), Web/iOS, macOS Intel x64, Windows ARM64, notarization, and Windows/macOS in-app updaters; desktop scripts (`install.sh`, `install.ps1`) prioritize v2 with no automatic v1 fallback, keep `CODEWALK_CHANNEL=v1` and `CODEWALK_MIGRATION=accept-v2`, and graduate saved beta installs to stable | §9.6; `.github/workflows/release.yml`, `Makefile`, `tool/release/*`, `install.sh`, `install.ps1`, `macos/*`, `README.md`, `BEHAVIOR.md`; Issues #459, #313, #320 | Owner order 2026-11-19: "Vamos sair do beta e levar para o primeiro release real, como está... Adiciona build para todos os 3 desktop, e sem fallback pra v1, podendo ter flag para forçar a v1 mas a v2 agora é prioridade com ou sem bug" |
| 2026-11-25 | Canonical `Notice.compaction` (optional `CompactionInfo` carrying `OpenValue<CompactionTrigger>? trigger` and `TokenBreakdown? usage`) for `NoticeKind.compaction` (#520). The OpenCode adapter populates it from live `session.compaction.{started,ended,failed}` and history `compaction` records; harnesses that omit it fall back cleanly to the same unified centered hairline compaction divider without trigger or usage badges | §6.5; `packages/codewalk_core`, `packages/harness_opencode`, `lib/features/sessions/session_compaction_note.dart`; Issue #520 | Harness-neutral optional field per AGENTS.md Harness diversity; owner Q1=A selected unified centered divider with collapsed summary and optional token counts |
| 2026-11-25 | Optional harness-neutral `MessageContext.firstToken` / `streamed` and `StepInfo.firstTokenAt` / `streamedAt`, plus pure core `computeTurnTokensPerSecond` and `resolveTurnTokensPerSecondByAnswer(trailingTurnClosed:)` (#499). The OpenCode adapter fills them from live `session.step.first-token` / `session.step.streamed` (frame `created`) and history `time.firstToken` / `time.streamed`; a retried step clears them. The app shows the official turn-level rate on each completed turn's final answer behind a Display-only `showTokensPerSecond` switch (default off); harnesses without streaming times show no rate, never one derived from completion time | §6.5; `packages/codewalk_core`, `packages/harness_opencode`, `lib/app`, `lib/features/sessions`; Issue #499 | Owner Q2=A (official OpenCode formula on the final answer beside the elapsed chip) and Q3=B (default off, Display menu only) |
| 2026-11-25 | A prompt the harness admitted but has not delivered (`UserInput.delivery` accepted or queued, or a `PendingInput` with no resident row) is pinned after the conversation in the live timeline until delivered, and the core reducer moves a `UserInput` that turns from accepted/queued to delivered to its delivery stream position, the order history uses (the official client's reference reducer moves a delivered inbox row to the end the same way). No new canonical field; a harness without a queue reports none and shows none (#502) | §6.5; `packages/codewalk_core` reducer, `lib/features/sessions` timeline and composer; Issue #502 | Owner: a waiting prompt shows as sent but pinned last, fainter and breathing, with no Cancel (deliberate); live order matches history order |
| 2026-11-25 | Resume grace (#503): `SseRecoveryPolicy.resumeQuiet` (optional, null keeps reconnecting on every resume) and `RecoveringSseConnection.wake({resumed})` let a return from the background keep a ready stream heard from within the harness's bound (OpenCode `openCodeResumeQuiet` = 20 s over its 15 s heartbeat, the official client's foreground rule), with its watchdog shortened to that bound; network route changes still reconnect at once. One 7 s `liveResumeGrace` masks a reconnecting view that was live before the background (status bar, composer, selection picks deferred until live) and replaces the 5 s hamburger grace. | `packages/codewalk_net` recovery policy, `packages/harness_opencode` stream owner, `lib/app` wake and chrome, `lib/features/sessions` live controller, composer and status bar; Issue #503 | Owner: the official clients make a resume feel uninterrupted; mask a reconnect for up to 7 s without blocking anything, the model picker included, and show the real state after it |
| 2026-11-27 | Optional harness-neutral `ModelEntry.family`, `released` (UTC), `deprecated` (default false) and `providerRank` (lower first) order and thin the model pick (#515), as OpenCode's own clients do. The OpenCode adapter fills them from `Model.Info.family`, `time.released` (epoch ms), `status == deprecated` and the Web client's provider order (opencode-go, opencode, anthropic, github-copilot, openai, google, openrouter, vercel); an unreadable fact is unstated and never fails the row. Each null field is its own fallback: no family or date keeps the model listed, no rank sorts the provider by name after ranked ones, no status is not deprecated. No CHP schema change | §6.5, §6.7; `packages/codewalk_core`, `packages/harness_opencode`, model pick | Owner choice A for #515: relevance of the official TUI and Web pickers without harness-name branches |
| 2026-11-27 | The variant menu's level icons (#526) are app presentation read from the variant id (none/minimal, low, medium, high, xhigh, max, ultra, ignoring case), like CodeWalk's agent colors: no canonical field, since `ModelEntry.variants` already carries the id every harness names its efforts by; an id outside that vocabulary shows no icon, and an optional canonical level field remains the path if a harness names efforts otherwise | §6.5, §6.7; model pick | Owner request #526; review round of the group 4 (#527) |
| 2026-11-28 | Owner decision: the production Web (`codewalk.verseles.com`, `codewalk.pages.dev`) serves CodeWalk 2 from `main` now, before the browser transport (#247), and the v1 Web is retired with no legacy alias. `web-pages.yml` deploys the newest `main` push whose CI passed under the Pages production label `production`. Supersedes the V1-04 split and the GA-time switch (ADR-060 decision 7; ADR-064). |
| 2026-11-28 | The Web connects from the browser (#247, #358; ADR-065): one transport seam picks Dart IO or Fetch, so every factory is shared; plain HTTP from the HTTPS site goes only to loopback or, with Chromium Local Network Access, private address literals, and anything else is refused before sending; a server the browser cannot reach shows `opencode service set cors <site>`; pairing checks reach before spending the code; events parse on the page; credentials are AES-GCM encrypted with a non-extractable WebCrypto key in IndexedDB; profile changes are serialized across tabs with Web Locks; `make v2-web-check` runs in CI | ADR-065, §17 |
| 2026-11-29 | Owner decision (#558, ADR-066): provider quotas without the host. The OpenCode adapter reads `GET /api/credential` (official; lists secret values, legacy `auth.json` included) and the app asks each provider from the device; opt-in per provider, Claude behind a policy warning, tokens in memory only, no shell or file reading, no refresh; shown with the context screen and as a bar in the model selector; on the Web, providers that refuse cross-origin requests show "unavailable in the browser" | §D06 | Owner request #558 |
| 2026-11-29 | #558 delivered (ADR-066): the OpenCode adapter reads `GET /api/credential` for the enabled services only; ChatGPT, GitHub Copilot, OpenRouter, DeepSeek and Anthropic are asked from the device with per-service states and no invented numbers; consent is per server (void after an address change); 60 s cache, 5 s refresh gap, 20 min refresh while a wide popover or dialog is open; no pinned pane; Gemini deferred | §D06, §6.7 | Owner request #558 |
| 2026-12-01 | Owner decisions on #558 (ADR-066 amended): detected logins on by default with a persistent off per server; choices survive an address edit (the wipe was a bug); no Claude warning; no plain-HTTP confirmation; OpenCode Go (official `inference/go/v1/usage`) and OpenCode Zen (unofficial Console `billing/status`) added. Canonical additions: `QuotaProvider.openCodeGo`/`openCodeZen`, `ProviderDetection`, `ProviderQuotaSource.detect()` (a harness without detection turns nothing on by itself); `ProviderQuotaDescriptor.policyWarning` removed | §D06, §6.5, §6.7 | Owner request #558 |
| 2026-11-29 | Owner decision (#289, option A): Quick Open searches file names only, as OpenCode's `GET api/fs/find` does; v1's content search (v1 BEHAVIOR section 50) moves to #568 until OpenCode offers a content-search route, never through hidden shell commands | §11.6 parity ledger #446; #289 | Owner answer to the Quick Open question |
| 2026-12-11 | Optional harness-neutral `WorkItem.startedAt`/`completedAt` (#580), `ShellRun.startedAt`/`completedAt` (#557) and `ToolCall.label` (#605) in `packages/codewalk_core`. The OpenCode adapter fills a child's start from its execution events' `created` (kept across a resume) and its end from the terminal event, or, on a reopened session, from the child record's `time.created` and last `time.idle` (only while finished); a user shell's times come from its live `session.shell` frames' `time.started`/`completed` or its history record's `time.created`/`completed`, so the five-second rule measures the run, not when an update arrived; `ToolCall.label` is the loaded skill's own name from the tool's terminal `metadata.name`, bounded and redacted, never its folder. A harness without them lists rows in reverse order, times shells from when they are seen, and names a skill by its input `id`. No per-tool timing field: #598 sums model-step times, which already span each step's calls and thoughts | §6.5 canonical model; robot pop-in order; compact tool rows | Newest-first sub-agents need times the list order cannot give after a reopen; a skill `id` may only alias the skill, and the official clients prefer `metadata.name` |
| 2026-12-11 | Owner decisions on the UX 2 roadmap (#602, group 9): a task list superseded by a newer message stays while it has an open task, replacing the "until the next active prompt" rule (#606; canonical `planHasOpenTasks`); idle tabs still close on their own after three hours, in every open project (#608); a reopened project lists only its last opened tab and its sessions of the last hour, and archived sessions are never tabs (#609); the sidebar's Recent section, removed by #534, returns above the projects, on by default, with its switch only in the Display menu (#610) | §11 session tabs and sidebar; `BEHAVIOR.md` V2 session task list, V2 session tabs | Owner answers of 2026-12-11 recorded in #602 |
| 2026-12-13 | Add canonical `SessionQuery.search`, `SessionListCapabilities.search` (`sessions.search`) and local-only `PromptDraft.forwarded` / outbox forwarded provenance for combined forwarding (#555). OpenCode uses `search + parentID=null` with scoped cursors and client title/project/root/archive revalidation; harnesses without it keep open-project search with a visible fallback. Attachments are re-staged from real bytes as local digests with temporary dated pins and explicit omissions, never invented remote paths or metadata. Android read aloud (#554, ADR-063 amended) is an opt-in native offline TextToSpeech bridge with installed voices only, sentence resume and no silent provider fallback; no harness capability is involved, and other platforms hide it | §6.5, §6.7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/{features,platform,shared}`, `BEHAVIOR.md`, `ADR.md`; Issues #555, #554 | Harness-neutral whole-server forwarding and client-owned Android voice without weakening capability gates, attachment safety, outbox replay or Edge's default |
| 2026-12-15 | A sub-conversation follows the switch of the conversation at the top of its tree (#495, amends the #494 row above): where the harness exposes readable session rules, a child's `once` request is answered while the top conversation's rule is in effect, opened or not, and stays manual while it is off; the child's own rule decides only while the top conversation's rules are not known (no view of it, or unreadable), and nothing is answered while a top conversation held here is not live and current or its rules are unread or being read again. A sub-conversation gets no control of its own. A request the harness marks as needing a person (OpenCode `metadata.required`) is never automatic: the adapter projects it with `autoApprovable: false`, an existing canonical field | §7 capability matrix; `lib/platform/sessions/opencode_slot_requests.dart` (`openCodeRulesAnswer`), `opencode_profile_slot.dart`, `packages/harness_opencode/lib/src/interaction_projection.dart`; Issue #495 | Owner decision 2026-12-15 (option B), matching the official client, whose auto-accept is per project and covers sub-agents (`anomalyco/opencode@6b214183`, `features/timeline-extras/src/auto_accept.rs`); capability `supportsUnrestricted`, and a harness without readable rules keeps the local precedence unchanged |
| 2026-12-15 | Quick replies return as a client-local feature (#620, slice of V2-070): saved texts in the composer's + panel, with an optional agent, model and variant kept in the canonical terms of `Selection`, never in a harness package. No core, adapter or protocol change: the switch is the session one the harness already offers, confirmed before an automatic send, and the session keeps it (owner, option A). Capability `supportsSelection` gates the advanced part; without it, or in a sub-conversation, such a reply only inserts its text | §5 composer; §7 capability matrix; `lib/shared/sessions/quick_reply.dart`, `lib/platform/sessions/quick_reply_store.dart`, `lib/features/sessions/quick_reply_runner.dart`, `composer_extras.dart`; Issue #620 | Owner decisions 2026-12-15. OpenCode takes no agent or model per prompt, so a per-message override is not possible; the + menu is no longer a route, which closed the phone keyboard |
| 2026-12-15 | Local speech-to-text on Linux and Windows (#625, ADR-069): `sherpa_onnx` 2.0.4 with Parakeet TDT 0.6B v3 int8 downloaded on demand from Settings > Voice input (pinned SHA-256), one decode on stop, Linux capture through `pw-record`/`parecord`/`arecord`, Windows through a WASAPI runner plugin untested on hardware; other platforms keep `speech_to_text`. Also: side questions use OpenCode `POST /api/session/:id/generate` (#617, `composer.sideQuestion`). |
| 2026-12-16 | Add optional canonical `ProviderQuotaReport.accountSource` (`connectedLogin` by default, `codexCli` for a reading owned by the server's Codex CLI). OpenCode's `chatgpt-token-sharing` login, which has no app-readable usage endpoint, uses one bounded fixed `codex app-server` JSON-RPC `account/rateLimits/read` through `POST /api/shell`; every quota surface names `Codex CLI`, never implying it is the OpenCode account. CodeWalk reads no token or credential file and performs no refresh/write-back; the CLI owns its own credentials and normal renewal behavior. Legacy ChatGPT logins keep the direct `wham/usage` path, and CLI absence/failure keeps a truthful state (#637, ADR-066 amendment). | D06, ADR-066, §6.5; `packages/codewalk_core`, `packages/harness_opencode`, provider quota source/widgets, `BEHAVIOR.md`; Issue #637 | Owner decision 2026-12-16 (option A): restore actual Codex readings through the official Codex app-server, with explicit source attribution, cleanup and disposable-environment protocol evidence rather than unsafe client-side OAuth renewal. |
| 2026-12-16 | Local speech-to-text also on Android and macOS (#637, ADR-069 amendment): optional there, it replaces the platform recognizer once the model is downloaded; audio through `record_android` and `record_macos` (pinned, without the umbrella `record` package), the model leaves memory a minute after a dictation on Android, and phones under about 6 GB offer no download. iOS and the Web keep the platform recognizer. |
| 2026-12-17 | Second local engine, tinyasr (#640, ADR-070): the GPL-3.0-or-later Rust crate vendored in `third_party/tinyasr` and built by a Dart hook for the five shipped targets (building from source now needs Rust), words while the user speaks, one model of about 32 to 39 MB per language group pinned to the library's commit, one language per dictation. Parakeet stays as the more accurate option; Settings > Voice input holds one explicit choice of recognizer (system, tinyasr, Parakeet), tinyasr's language (78) and the user's dictionary of replacements for any recognizer. No harness capability is involved. |
| 2026-12-17 | The event stream is live at once on every (re)connect and each conversation catches up by itself (#567): its own read start, snapshot and replay, published once; the shown one never waits for another, and no permission or form is answered before its conversation caught up. Replaces the all-sessions gate of #562. An admitted prompt that a later complete pending list omits becomes `DeliveryState.uncertain` in place when the partial history cannot show it (#611). Passing read failures retry by themselves with bounded waits that honor `Retry-After` (#482). New capability `work.moveToBackground` (`WorkCapabilities`): after an admitted steer the shells blocking the turn move to the background; a harness without it delivers as before (#638) | §6.5, §6.7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/platform/sessions` | Owner request #567, #611, #482, #638 |
| 2026-12-17 | Dictation through a speech-to-text service (#639, ADR-071): OpenAI, Groq, NVIDIA's hosted Parakeet and an OpenAI-compatible server as a fourth explicit choice in Settings > Voice input; `http2` is the one new dependency (NVIDIA answers only gRPC). Client-local: no canonical type, capability or harness change; Web and iOS stay out | §12.3; `lib/shared/voice`, `lib/platform/voice` | Owner request #639 |
| 2026-12-17 | Gemini quota through the server's Antigravity CLI, `agy usage --json` (#566), and ChatGPT and Anthropic quotas in a browser through the server's Codex CLI and Claude Code (#565), ADR-066 amended. Canonical additions: `QuotaProvider.gemini`, `ProviderQuotaDescriptor.serverReadable`/`readableInBrowser`, `ProviderQuotaAccountSource.claudeCode`/`antigravityCli`; a harness without a machine-side route keeps reporting the service as unavailable | §D06, §6.7; `packages/codewalk_core`, `packages/harness_opencode`, `lib/platform/quotas` | Owner requests #565, #566 |
| 2026-12-17 | Conversations and lists show at once after a restart (#452): the adapter keeps the newest history page and the head list page as the endpoint answered them (bounded, native only, own folder out of backups) and projects them again on open, under the version that answered. The result is a stale view beside the live one, never the store's state, so no canonical type is serialized, nothing can be answered from it and the first read replaces it whole. Optional seams `SessionSnapshotSource` and `SessionCatalogSnapshotSource`: a harness without them opens as before. On the Web, staged attachments and large prompts persist in IndexedDB (#559) | §6.5, V2-027; `lib/platform/sessions`, `packages/harness_opencode` | Owner requests #452, #559 |
| 2026-12-17 | Session goals (#641), harness-neutral: canonical `SessionGoal`, `GoalStatus` (active, paused, blocked, limited, complete) and `GoalObservation` in `SessionState.goal` (null = unread or a harness without goals), event `GoalChanged`, `GoalCapabilities` with start, pause, resume and clear apart, because a harness may lack any of them; optional `UserInput.createdAt` and `UserInput.automatic` (sent by the harness in the user's place). OpenCode maps its `opencode.goal` plugin RPC, event and `/goal` commands; Codex's `thread/goal/*` needs only the same event and port. | §6.5, §6.7, §7, BEHAVIOR | Observed on OpenCode 2.5.1 with a free model: set, rounds, met, pause, resume, replace, interrupt, clear, fork, child, files; source `packages/core/src/plugin/goal.ts` |
| 2026-12-17 | Codex goes straight from the app over SSH (ADR-072), before the Host and without waiting for #246 or #265; G1 and G2 mean OpenCode and Codex for it. "Allow all" starts on. What a harness lacks is hidden, not shown disabled. Build order: decisions, permanent recordings (#245), old builds (#530), SSH, mapping, read, live, approvals, selector, enable; then quotas, subagents, thread actions, files, terminal. | D01, D02, §3.3, §6.12, §6.13, §7 | Owner decision after ten independent plans and tests on Codex 0.166, 0.173 and 0.178 |
| 2026-12-18 | Claude Code goes straight from the app over SSH (ADR-073). CodeWalk re-attaches to its own detached runs; terminal sessions are history-level. G1 and G2 use #246, with a signed-in capture before GA; the Host and G5 are not prerequisites. The direct adapter excludes the Web. | D01, D02, D13, §6.12, §6.13, §7, §7.2, §11.2 | Owner decision (option A) after mock-backed observations on Claude Code 2.1.322 and 2.1.350 |
| 2026-12-17 | Harness-neutral additions for Codex: `CatalogKind.mode` and `SessionSelectionState.modes`, picked where agents would be (an adapter without agents says so and nothing of them shows); `HarnessAvailability.notInBrowser`; a conversation shared live carries no ownership remark. Unrestricted stays hidden on Codex: there it would also drop the sandbox. §7.1 says what each feature became. |
| 2026-12-17 | Codex Unrestricted is a separate switch with an explicit warning and confirmation (owner decision, option B). `SessionUnrestrictedControl` lets the UI distinguish a separate sandbox bypass from OpenCode's existing Auto-approve control. The separate switch is hidden without `supportsUnrestricted`, leaving local Auto-approve available. | §7.1, BEHAVIOR | Owner decision 2026-12-17 |
| 2026-12-21 | Antigravity CLI over SSH as a direct adapter (ADR-074, #643; owner decisions Q1=A 24 h watchdog, Q2=B both quota groups also on OpenCode servers — ADR-066 amended, Q3=A hooks without a trust dialog and read-only external sessions with copy). Adds §7.3 and the Antigravity matrix column; amends D01, §6.12 and the external-sessions rule for Antigravity only. | packages/harness_antigravity, lib/platform/sessions/antigravity, lib/platform/quotas | Owner wants Antigravity from the app without installing anything on the server |
| 2026-12-22 | Harness-neutral additions for pairing (#652): `PairingCandidate.endpoints` (every address one server was offered at, `at` picks one), `PairingResult.endpoint` (the address that took the code) `HarnessOption.pairingCommand` (what to run on the server; null hides the hint) and `EndpointAssessment.fromHarness` (a refused password worded as the harness words it, set by the OpenCode probe; with several addresses only such an answer may take the code). | packages/codewalk_core, packages/harness_opencode, lib/platform/endpoints | The QR code of `opencode pair` carries one code and several addresses since OpenCode 2.0.25 |
| 2026-12-23 | Add canonical `SessionActionCapabilities.{rename, delete, countChildren, deleteRunning}` (`history.*`) in `packages/codewalk_core`, and `SessionActionSource.actionCapabilities`, fixed by each adapter and known before any probe. An action the harness lacks is left out of the session menu; `countChildren` makes the delete confirmation wait for the number of child sessions, and `deleteRunning` says a running turn is stopped instead of the delete being refused. OpenCode and Codex have all four, Claude Code has rename and delete, Antigravity none. | §6.7, §7, `packages/codewalk_core`, `lib/shared/sessions`, `lib/platform/sessions`, `lib/features/sessions` | Claude Code's Delete waited forever for a count it does not have, and Antigravity offered a rename and a delete it cannot run (#672) |
| 2026-12-23 | Provider quotas are named after the plan each reading measures: `Codex` (was `ChatGPT`) and `Claude Code` (was `Anthropic`) in `providerQuotaDescriptors`; `QuotaProvider` values and stored choices stay. The context details and Settings show the name once, without the account source, which only the model picker still names. ADR-066 amended. | D06, ADR-066, #663; `packages/codewalk_core`, `lib/features/quotas` | Owner decision 2026-12-23: "Anthropic" can mean the API, and the source beside the name repeated it |
| 2026-12-23 | Recent rows (#666, owner decisions of 2026-12-22 and 2026-12-23), amending #610: the open session stays in Recent, never the one cut, and is highlighted there and in its project; a row is at least 48 dp tall on phones and 40 dp beside the chat; Recent offers the whole session menu for a session of any open project, by long press or secondary click. A command now runs on a row of the shown list or on one read in this run for another open project (`SessionsController.rowCurrent`), whose rows are read again after it, a refusal included. No new capability or model field. | BEHAVIOR (V2 project drawer, V2 session row actions); `lib/features/sessions` | Recent is what the owner uses most with more than two projects open, and its rows were short, without a highlight and without a menu |
| 2026-12-23 | `ErrorInfo.retryAt`, already canonical, now also says when a reached limit is released, and the error card shows it for any kind and harness that fills it (#683). OpenCode fills it for its limits, from `resetsAt` or a paused Go plan's `resumesAt` in a Console refusal's body, else from `retryAfterMs` counted from the failure's record; nothing else of a body is read. Codex, Claude Code and Antigravity leave it null on a failed turn: no recording of a reached limit shows a structured time. No new field or capability | §6.5; `packages/codewalk_core`, `packages/harness_opencode`, `lib/features/sessions/session_error_card.dart` | Request #683; OpenCode v2.6.7 source, whose own client reads the same fields |
| 2026-12-23 | OpenCode Go quota for who connected with the OpenCode account (#681, ADR-066 amended): the OpenCode server is asked first through its experimental usage-limits route, a stored Go key is the fallback, and Go turns on by itself where the server runs its models on the account. Canonical addition: optional `ProviderDetection.undetermined`, the services whose own check could not tell, which keep their previous state. No new capability: `ProviderQuotaSource` stays the gate, and a harness without provider logins is unaffected | D06, ADR-066; `packages/codewalk_core`, `packages/harness_opencode`, `lib/platform/quotas`, `lib/features/quotas` | Request #681; OpenCode v2.6.7 source and a disposable server without an account |
| 2026-12-23 | Session tabs and waiting sessions (#668, owner decisions of 2026-12-22 and 2026-12-23), replacing the automatic tabs of #608 and #609 and amending #610 and #618: a tab is only what the user opened or pinned; an app start brings back, per server, the last tab, at most one more opened within the hour and the pinned ones; an idle tab closes after 24 h instead of 3 h; there is no setting. Waiting for the user is read for every open project: the port becomes `SessionCatalogSource.activity({Set<String> directories})` and `SessionActivity.directories` names the locations that answered, so one that failed stays unknown. `SessionsController.waitsForUser` is the one rule Recent and the hamburger share. No capability is added: OpenCode reads each project's pending lists, Codex its threads' status; Claude Code and Antigravity report nobody waiting, so no mark shows there for a session without an open view. | lib/shared/sessions, lib/platform/sessions, lib/features/sessions, lib/app | Too many tabs came back at each start, and a session of another project could wait for an answer unseen. |
| 2026-12-23 | Files opens, shows and hands over project files (#689, #690, #692). Add canonical `FileCapabilities.export` (`files.export`): a project file copied out of the server in pieces, without holding it whole; native on OpenCode (`fs/read` stream), Claude Code and Antigravity (SFTP), absent on Codex, whose files come in one message, and replaced there by a whole read of at most 32 MiB. A separate `ProjectFileExporter` port keeps `ProjectFiles` read-only and small. A copy checks its lease only when it starts, so a reconnect does not end it. `SessionMentionFilesSource` splits the `@` suggestions from the Files listing, which now shows the whole project on Claude Code and Antigravity. A project file is untrusted: opening one contacts no host it names, and desktops open only an allow list of types. No new package. | §5.12, §6.7, §7 |
| 2026-12-23 | Files opens, shows and hands over project files (#689, #690, #692). Add canonical `FileCapabilities.export` (`files.export`): a project file copied out of the server in pieces, without holding it whole; native on OpenCode (`fs/read` stream), Claude Code and Antigravity (SFTP), absent on Codex, whose files come in one message, and replaced there by a whole read of at most 32 MiB. A separate `ProjectFileExporter` port keeps `ProjectFiles` read-only and small. A copy checks its lease only when it starts, so a reconnect does not end it. `SessionMentionFilesSource` splits the `@` suggestions from the Files listing, which now shows the whole project on Claude Code and Antigravity. A project file is untrusted: opening one contacts no host it names, and desktops open only an allow list of types. New packages: only the desktop parts of `file_selector` (flutter.dev, BSD-3), whose save dialog returns a path and writes nothing, while `file_picker` empties the chosen file. | §5.12, §6.7, §7 |
| 2026-12-23 | Files opens, shows and hands over project files (#689, #690, #692). Add canonical `FileCapabilities.export` (`files.export`): a project file copied out of the server in pieces, without holding it whole; native on OpenCode (`fs/read` stream), Claude Code and Antigravity (SFTP), absent on Codex, whose files come in one message, and replaced there by a whole read of at most 32 MiB. A separate `ProjectFileExporter` port keeps `ProjectFiles` read-only and small. A copy checks its lease only when it starts, so a reconnect does not end it. `SessionMentionFilesSource` splits the `@` suggestions from the Files listing, which now shows the whole project on Claude Code and Antigravity. A project file is untrusted: opening one contacts no host it names, and desktops open only an allow list of types. New packages: only the desktop parts of `file_selector` (flutter.dev, BSD-3), whose save dialog returns a path and writes nothing, while `file_picker` empties the chosen file; resolving packages now needs Flutter 3.47 or newer. | §5.12, §6.7, §7 |
| 2026-12-23 | Titles written by the harness (#670, ADR-075, owner decisions of 2026-12-22 and 2026-12-23), replacing v1's hidden generator: `SessionTitleCapabilities.{regenerate, origin}` (`sessions.title.*`), the optional `SessionInfo.titleMark` (`SessionTitleMark`: whether the title still renews, the last automatic one, the one before, the replies counted) and `SessionActionSource.titleSource`. OpenCode has both capabilities and keeps the mark in the session's `metadata.codewalk.title`; Codex only regenerates, when asked; Claude Code and Antigravity have none and offer nothing. Without `origin` no title is renewed by itself. Adapters clean the titles they project with `sessionTitleText`. | ADR-075, BEHAVIOR (V2 session titles), §6.7, §7; `packages/codewalk_core`, `packages/harness_opencode`, `packages/harness_codex`, `lib/platform/sessions`, `lib/features/sessions` | OpenCode titles a session from its first message alone, so the title does not follow the conversation |
| 2026-12-23 | The live timeline unloads old messages as a view window (#658). `SessionState` and its 500-item limit do not change: nothing is evicted from the reducer, so every harness, Antigravity included, takes unloaded messages back from memory before it pages, and search, tasks, turn actions and prompt recall keep the whole resident conversation. The unit is a message (a user prompt or an answer with text, never a `MessageRef`), 20 at a time and unloaded above 40, or 120 and 240 items for a few messages with much work. Only the turns from the prompt of the first loaded message on are projected and compared. No capability, setting or wire change. | §6.5, `lib/features/sessions`, BEHAVIOR | Evicting state needs a cursor for rows that arrived live, which no harness gives, and Antigravity cannot page at all |
| 2026-12-23 | Document the optional keys of `InteractionRequest.subject` (`tool`, `command`, `input`, `resources`, `reason`, `plan`, `partial`) and add `approvalInput`/`approvalText` in `packages/codewalk_core`, the one way an adapter redacts and bounds what a person approves: no argument or target loses its name, a long value keeps both ends, and a cut sets `partial`. OpenCode takes the command from the shell call in the timeline, cuts an oversized request instead of refusing it, and projects `message` as `reason` and an MCP tool's `metadata.input`. No capability flag: a request without a key shows a card without that part. | §6.5 canonical model, `packages/codewalk_core`, `packages/harness_*`, `lib/features/sessions` | Permission cards cut each command to one line and never showed the arguments of MCP tools or a Claude Code command (#678) |
| 2026-12-23 | Document the optional keys of `InteractionRequest.subject` (`tool`, `command`, `input`, `resources`, `reason`, `plan`, `partial`) and add `approvalInput`/`approvalText` in `packages/codewalk_core`, the one way an adapter redacts (`redactApprovalText`: only what is a secret by its form, in doubt the text shows, unlike the timeline's `redactCredentialText`) and bounds what a person approves: no argument or target loses its name, a long value keeps both ends, and a cut sets `partial`. OpenCode takes the command from the shell call in the timeline, cuts an oversized request instead of refusing it, and projects `message` as `reason` and an MCP tool's `metadata.input`. No capability flag: a request without a key shows a card without that part. | §6.5 canonical model, `packages/codewalk_core`, `packages/harness_*`, `lib/features/sessions` | Permission cards cut each command to one line and never showed the arguments of MCP tools or a Claude Code command (#678) |
| 2026-12-23 | Notifications while a client runs (#309, ADR-076): approval, question, failed and finished, held while their cause holds, for the selected server. The activity read also says what each waiting session asks: `SessionActivity.asks`, by session, with `SessionAsk` (kind, the canonical `InteractionRequest` when the harness lists it, and the location that told). OpenCode fills the requests, Codex only the kind; Claude Code and Antigravity leave it null and notify from open views alone. No capability is added: what is not reported does not notify. The endpoint's view command now needs the focus, not only a visible window. Not delivered by this unit and still open in #309, neither moved nor dropped: the Android background monitor with its catch-up and battery criteria, auto-approval from it, the persistent notification, the battery prompt, the desktop tray and Android Auto messaging. §5.13's "background work needs attention" is not built: a child's request raises under its root. v1's own alert and click tones are not ported: the system's sound plays | §5.13; `lib/shared/attention`, `lib/features/attention`, `lib/app/attention_controller.dart`, `lib/platform/notifications`, `lib/shared/sessions`, `packages/harness_opencode` | A conversation could wait for the user unseen while the app was behind another window |
| 2026-12-23 | What a notification reveals (#700), amending §5.13, which allowed no content and a title only by opt-in: one raised by the client shows the conversation's title and what its open view already shows, with secrets removed before the cut, so that it can be judged at a glance and later answered (#691). Android marks every one private; a local setting, Hide content, leaves only the app's name and the kind and never buttons. The rule for push payloads stays as it was. Local preference, no capability. | §5.13; `lib/features/attention`, `lib/platform/notifications`, `lib/features/settings` | Titles and commands on a locked or shared screen are private, and a notification without them says too little |
| 2026-12-23 | A conversation can be muted (#701, its recommended options): all four kinds, its sub-agents included, on this device, until it is unmuted. A local preference by full session identity (`SessionMuteStore`), so it is the same on every harness and needs no capability; the server's own bell of OpenCode's push is mirrored from it only when push arrives (#688) | §5.13; `lib/platform/sessions/session_mute_store.dart`, `lib/features/sessions`, `lib/app/attention_controller.dart` | One noisy conversation should not cost the notifications of the others |
| 2026-12-23 | A prompt stopped before its answer goes back to the field (#682). Add the optional turn-port capability `SessionConversationRevert.stageConversation`: it takes a message and what follows out of the conversation with the project's files untouched, and refuses when that would take an earlier prompt of the user along. OpenCode implements it as a staged revert with `files: false`, Codex as `thread/revert` of a turn with that one prompt. Claude Code, whose undo restores files, and Antigravity do not implement it: there the message stays and the field gets a copy. The canonical model does not change: the rule reads `TurnOutcome`, `turnId` and message anchors. | §6.9, `lib/shared/sessions/session_turn_actions.dart`, OpenCode and Codex turn ports, BEHAVIOR | An argument on `stage` would let a port that ignores it restore files; committing the cut at once, as the OpenCode TUI does, would leave no Redo |
| 2026-12-23 | Car mode, or voice mode on a computer (#667, owner decisions of 2026-12-22 and 2026-12-23), one global switch kept on the device. The agent is told in plain prompt text, appended to the user's next prompt or steered alone into the open conversation, and recognized later by its exact wording in the app's languages; no capability, wire field or harness branch. A turn's final answer is what follows its last tool, prompt or command once a `TurnOutcome` succeeded, a queued prompt was delivered or the session rests, so a harness that only queues (Claude Code) is read too. A harness without steer runs the instruction as its next turn. | ADR-063 (amended), BEHAVIOR (V2 car and voice mode), §6.5; `lib/features/voice`, `lib/features/sessions`, `lib/shared/voice` | A marker in the message would be text the user cannot explain, and a system prompt exists in no harness-neutral form |
| 2026-12-23 | An Android phone notices a trip and shows the car mode's button (#667, ADR-077, owner decisions of 2026-12-22 and 2026-12-23): Android Auto and a chosen Bluetooth audio device without a permission, physical activity after an explanation, GPS only by choice, all only while the app shows. It offers and never turns the mode on. Local to the device: no capability, wire field or harness branch. | ADR-077, BEHAVIOR (V2 car and voice mode); `lib/shared/voice/driving_*.dart`, `lib/features/voice/driving_detector.dart`, `DrivingBridge.kt` | Cell towers were dropped with the network method; the transition API was not used, since nothing says that it reports a trip already under way |
| 2026-12-23 | Changes lists the uncommitted files and those of the branch, with the diff of each (#694). Add canonical `ChangeCapabilities.read` (`changes.read`): native on OpenCode (`GET /api/vcs`, `vcs/base`, `vcs/status`, `vcs/diff`), absent on Codex, Claude Code and Antigravity and never emulated through a shell. Core types: `ChangeScope`, `ChangeSet`, `FileChange` and the unified diff parser `FileDiff`, which know no harness; `ProjectChanges` is a port of its own beside `ProjectFiles`. Uncommitted is listed from `status`, without diffs, because no route gives the diff of one file; the diffs (`context=3`, 16 MiB decoded at most) are read when a file is first opened. A `FileChange` knows no scope, so #287 shows a turn's files with the same widgets. | §5.12, §6.7, §7 |
| 2026-12-24 | A script that calls tools shows what it called and what failed (#686, its recommended option: one line, the list in the details). Add the optional, harness-neutral `ToolCall.nested` (`NestedCalls`, `NestedCall`), filled by the OpenCode adapter from the metadata of `execute`; its `error: true` becomes `ItemStatus.failed`. No capability: without inner calls the row stays as it was | §6.5, BEHAVIOR; `packages/codewalk_core/lib/src/timeline.dart`, `packages/harness_opencode/lib/src/script_calls.dart`, `lib/features/sessions/session_script_details.dart` | OpenCode offers MCP tools through scripts by default, and a failed one looked done |
| 2026-12-24 | The pictures and videos of the agent's work show in the conversation (#695). Add canonical `MediaCapabilities.output` (`media.output`), `ToolCall.media`, `ToolCall.generatedMedia` and `Notice.media`; native on OpenCode (tool images and the files a generation saved), Codex (generated images, MCP and dynamic tool images) and Claude Code (tool images); absent elsewhere, where the row stays as it was. **Changed from the approved option:** a generated file outside the session's project is read only on a tap, since OpenCode then lists its folder as a project and starts the MCP servers configured there; no real generation, Codex image or Claude image result was recorded, so the tests use source-shaped data | §6.7, BEHAVIOR; `packages/codewalk_core/lib/src/{timeline,capabilities}.dart`, `packages/harness_opencode/lib/src/{tool_media,generated_media}.dart`, `packages/harness_codex/lib/src/codex_media.dart`, `packages/harness_claude/lib/src/claude_images.dart`, `lib/features/sessions/session_output_media.dart` | A screenshot read as `image/png`, and a generated file could not be seen or saved |
| 2026-12-24 | The model picker shows what the catalog states about a model (#693, its recommended option A: an info button, the long press stays the favorite's). Add the optional, harness-neutral `ModelEntry.tools`, null when not stated; only OpenCode fills it. No capability: a model with nothing stated has no button | BEHAVIOR; `packages/codewalk_core/lib/src/catalog.dart`, `lib/features/sessions/session_model_details.dart` | Context size, accepted files and tool use could not be compared before picking |
| 2026-12-24 | The usage details show the share of the input from the cache and the sub-agents' cost (#696, options A and A). Add `TokenBreakdown.cacheReadPercent`, `ContextMeter.tokens` (Codex: the last request, recorded beside its totals), `SessionSummary.cost` (a session's own spending) and the optional `SessionSubagentCostSource`, only on OpenCode; a meter without tokens takes those of the newest turn. `UsageScope.sessionTree` stays unused, as an observation in it would enter the session's own cost | BEHAVIOR; `packages/codewalk_core/lib/src/{usage,usage_view,session}.dart`, `packages/harness_opencode/lib/src/subagent_cost.dart`, `lib/features/sessions/session_context_usage.dart` | The cache's effect and the sub-agents' spending could not be seen |
| 2026-12-24 | My messages: every prompt of a conversation, and a jump to any of them (#675, its recommended option A). Add canonical `HistoryCapabilities.promptIndex` (`history.promptIndex`), experimental on OpenCode and absent elsewhere, where the loaded prompts are listed; the stretch around an old prompt is a second window beside the live state | §6.7, BEHAVIOR, ADR-079; `packages/harness_opencode/lib/src/prompt_index.dart`, `lib/features/sessions/session_prompt_{jump,list}.dart`, `lib/features/sessions/session_past_timeline.dart` | An old message could be reached only by scrolling, and beyond 500 items not at all |
| 2026-12-23 | The approvals saved for a project can be seen and revoked (#680, its recommended option: all of them, since the server does not say who saved one). Add canonical `ManageCapabilities.savedApprovals` (`approval.saved`) and `SavedApproval`: native on OpenCode (`GET` and `DELETE /api/permission/saved`), absent on Codex, Claude Code and Antigravity. `ServerManage` is a new port for what a server keeps outside a conversation, chosen by the version last seen and never by trying a route; its screens open from the project's menu and share one list controller that sends an action once and lets the next read decide. | §6.7, §7, BEHAVIOR; `lib/features/manage`, `lib/shared/manage`, `lib/platform/manage` | A hub in Settings would lose the project these belong to; #697 and #698 use the same base |
| 2026-12-23 | The automations of a server can be seen, paused, resumed, started and deleted (#697, its recommended options: delete with a question, the whole server grouped by project). Add canonical `ManageCapabilities.automations` (`automations.manage`), experimental on OpenCode from 2.4.0, where they are on by default (the routes exist since 2.3.1 behind an opt-in), and `Automation` with `canRunNow` per item, since only OpenCode 2.4.5 and later starts one on request, and `runHeld`, for a run that lasts only as long as its request. Programs keep Run now with a request held for up to 6 hours: a shorter deadline would kill the run halfway. Absent on Codex, Claude Code and Antigravity. Not built: creating and editing, the approval that creates one, and the note of a conversation that one woke. | §6.7, §6.14, §7, BEHAVIOR; `lib/features/manage`, `packages/codewalk_core/lib/src/automation.dart` | A key of its own for Run now would have no second consumer |
| 2026-12-23 | The MCP servers of a project can be seen, connected, disconnected, signed in to and signed out of (#698, its recommended options), which delivers the MCP part of BL-07 (#351); worktrees and provider logins stay there. Add canonical `ManageCapabilities.mcp` (`mcp.manage`), `McpServer`, `McpAccount` and `McpSignInAttempt`, native on OpenCode, with the experimental routes for connecting; absent on Claude Code and Antigravity, and on Codex until its adapter proves its own routes. Amend invariant 4 with one exception: the return address the user pasted goes once to the server. A sign-in through an identity shared with other services, a form, a command or a key is left to the server's computer. The lifecycle feed gains `McpServersChanged`, from OpenCode's `mcp.status.changed`, so the clock only asks without a live stream. | §4, §6.7, §6.14, §6.16, §7, ADR-078, BEHAVIOR; `lib/features/manage`, `packages/codewalk_core/lib/src/mcp_server.dart`, `packages/harness_opencode/lib/src/mcp_client.dart` | A shared identity's sign-in would replace its account for every service that uses it, beyond MCP |
| 2026-12-25 | Move a conversation to another folder (#677, its recommended option A: only while idle with nothing pending). Add canonical `SessionMoveCapabilities.move` (`sessions.move`), native on OpenCode through `POST /api/session/{id}/move` with `delivery: queue`, and absent elsewhere, where no control shows. The session's own record, never the receipt, proves the move. |
| 2026-12-25 | Conversations in Git worktrees (#699, its recommended options 1A and 2A: inside the origin project with a mark; list and remove with confirmation), which delivers the worktree part of BL-07 (#351). Add canonical `WorktreeCapabilities.manage` (`worktrees.manage`), `CheckoutInfo`, `Worktree`, `BranchChoices`, `WorktreeUse` and the optional `SessionQuery.family`, native on OpenCode and absent elsewhere, where no control shows and the lists read as before (ADR-080). |
| 2026-12-25 | Answer from the notification on Android (#691): Refuse, Allow once and simple questions. Add canonical `InteractionRequest.oneTimeAllow` and `refusal`, from which `automaticChoice` now derives; no new capability, since a request without those choices shows no button (ADR-076 amended). |
| 2026-12-25 | Notifications while the app is closed (#688, its recommended options 1A and 2A), ahead of the Host in D07. Add canonical `AttentionPush` (`AttentionPushNotice`, `AttentionPushClear`) and the capability `attention.push`: OpenCode 2.4.5 or later with its experimental route; the other harnesses notify only while the app runs and show no control. ADR-081. |
| 2026-12-25 | The microphone's dictionary shared between the user's devices (#703, ADR-082), off by default, through the public store `kv.helio.me` with a random key. It is data of the app, not of a harness: no capability, and no harness data goes there. |
| 2026-12-25 | NVIDIA with a key alone (#706): dictation picks among its hosted models, and Read aloud uses its hosted Magpie voices by default. Data of the app, not of a harness: no capability. |
| 2026-12-25 | Google Gemini for dictation and Read aloud (#707), with a key alone and its own list of models. Data of the app, not of a harness: no capability. |
| 2026-12-25 | OpenRouter for dictation and Read aloud (#708), free models first, each showing only what its catalog says it takes. Data of the app, not of a harness: no capability. |
| 2026-12-25 | The lines that name uploaded files in a prompt are read back as attachments, by one reader in `codewalk_core` used by the Claude and Antigravity adapters (#710). No new capability. |
| 2026-12-25 | A new conversation names the model the harness would start with, through the existing `DraftDefaults.model` (#709). Claude Code reads it from its settings on the server; a harness that cannot tell keeps "Default". No new capability. |
| 2026-12-25 | Adding a server over SSH can use the access of one saved for another harness (#711), offered wherever the harness connects by `HarnessConnectMethod.ssh`. Each server keeps its own copy. No new capability. |
| 2026-12-25 | A saved server records the origins it left (`formerOrigins` in its item and in the removal intent), so removing it also forgets their credentials on native backends (#712). Kept until removal, not erased on edit, since a return to the earlier address still finds its sign-in. No capability. |
| 2026-12-25 | `agy server` prototyped and not adopted (#646): it works, but it and `agy acp` lose each other's messages on one conversation, it refuses permission presets, its restart cancels turns, and it is undocumented. Antigravity stays on `agy acp`; §6.12 condition 3 stays waived. | ADR-074; `tool/antigravity/agy_server_probe.py` | Judge again when Google documents it or `agy acp` respects it |
| 2026-12-25 | A Claude Code conversation that is not open tells that it waits, works, ended or failed (#729), while the app is open and for the runs CodeWalk started: a script reads the end of each run's log and prints request ids, kinds and turn ends, no text. A live process no longer counts as running by itself. Add the optional `SessionActivity.ends` (the last end seen of a session whose row does not tell it), which the attention model reads before the row. With the app closed nothing changes: that needs a service on the server (#337, ADR-073, ADR-081); hooks in the user's settings were rejected, since they would need an address to send to. No new capability. | §6.14, BEHAVIOR; `claude_run_work.dart`, `claude_slot.dart` | Conversations of a terminal keep only what `claude agents` says |
| 2026-12-25 | Undo on Claude Code takes the message out of the conversation too, and gets a redo of the conversation (#724, ADR-073 amendment). The cut is a staged `RevertState` this app keeps in memory; the next prompt relaunches the run with `--resume-session-at <entry>`, a CLI option left out of `--help` and documented as the Agent SDK's `resumeSessionAt`, recorded with 2.1.358: nothing is written before the prompt, whose `parentUuid` leaves the old branch out of the chain. The adapter implements `SessionConversationRevert` (#682) and the new optional `SessionFilesUndo`, by which a harness whose undo of files is final says whether a message also leaves the conversation. No new capability. | §7, §11.2, ADR-073, BEHAVIOR; `claude_session_cut.dart`, `claude_turn_port.dart` | `resumeDropsTurn` was not used: it takes one turn, and the app checks the prompts itself before the launch |
| 2026-12-25 | The MCP servers of a Claude Code project show in the screen of #698 (#725), native part of `mcp.manage` without sign-in. State needs a live `claude`, so the screen has one without a prompt, by `mcp_status`, `mcp_toggle` and `mcp_reconnect`: methods of the Agent SDK whose wire names are not documented, recorded with 2.1.358 (no tokens, no session file, the choice kept in the project's `disabledMcpServers`). Rejected: editing `.claude.json` or `.mcp.json`, and the run of a conversation, which exists only while one works. Risk: the names change; then the list says that it is not offered. Rollback: drop the two capabilities. Add `ManageCapabilities.mcpEvents` (the stream tells changes, OpenCode) and `mcpKept` (the choice outlives the server's restart, Claude Code). | §6.7, §7, BEHAVIOR; `claude_mcp.dart`, `lib/platform/manage` | A process per read would restart every MCP server every 3 s |
| 2026-12-25 | What a Claude Code background command prints is read from its `tasks/<id>.output` file by byte offset (#730). The file is in the documented tool result and `task_notification`; the `get_task_output` control request also answers in 2.1.358 but is not documented, so it is not used. A harness offers it with the optional neutral `SessionWorkOutputSource`, whose port goes by work ids; the others show no output for such work. `shell.observe` stays unset, since Claude Code lists no foreground shells. No new capability. |
| 2026-12-25 | Claude Code fills `composer.sideQuestion` (#728) with a forked, unpersisted `-p` resume, without tools, MCP or hooks (recorded with 2.1.358: 1.5 s, the transcript untouched, also mid-turn). Without tools its prompt cache differs from the conversation's, so the first question of a while counts the whole context again; keeping the tools would let the copy act. No new capability. |
| 2026-12-25 | Claude Code's `rate_limit_event` (told when it changes; `unifiedWindows.five_hour` and `seven_day` with `utilization` 0 to 1 and `resetsAt`, seen in 2.1.358, the windows not documented) brings the quota read with `/usage` up to date and never stands in for it (#726). `ProviderQuotaSource` gains the optional `LiveProviderQuotaSource`; sources without it work as before. A failed turn after a rejected event carries `ErrorKind.quota` and `retryAt`. No new capability. |
| 2026-12-25 | The effort of a Claude Code run changes live with `apply_flag_settings` and is confirmed with `get_settings` (`applied.effort`, `applied.ultracode`, 2.1.358); without that confirmation it waits for the next launch as before (#727). `ultracode` is offered among a model's levels where `xhigh` is. That answer is also the first signal of ultracode in a run, so "no documented signal" (#713) no longer holds for a live one; it is not shown for runs started elsewhere. No new capability. |
| 2026-12-25 | Claude Code's `permission_suggestions` become choices picked by hand (#723): its allow rule (`allow-always`, `updatedPermissions`) and `acceptEdits`; a plan may be approved into `acceptEdits` or an offered `auto`. `ApprovalChoice` gains the optional neutral `permissionPolicy`, the mode a choice also sets. Automatic answers stay `once` and never answer a plan (ADR-059). Harnesses that leave it empty look as before; no new capability. |
| 2026-12-25 | `ToolCall` gains the optional neutral `proposal` (`ProposedPlan`: text, decision, note), which tells a plan put to the person from a task list update; the timeline keeps a row for an answered one (#657). Harnesses that leave it empty show none; no new capability. |
| 2026-12-25 | An untitled Claude Code conversation is named by its first message instead of its last one, unlike the Agent SDK's own listing, so its title does not change at each message (#716). No capability. |
| 2026-12-25 | The model, effort and agent chosen in a Claude Code conversation are kept on the device (`cw2.claude.choices.<profile>`, 200 per server), and dropped when another model answered there since; the permission mode is not kept, so a restore never widens it, since Claude Code records no effort with a conversation (#717). A full model id is shown as the catalog entry whose `resolvedModel` it is. No new capability. |
| 2026-12-25 | A Claude Code sub-agent's permission request is answered in the conversation it works for (#715): owned by the sub-agent, with that conversation as `origin`, and sent on the same run. `permission.reply` as before; no new capability. |
| 2026-12-25 | Allow all runs Claude Code in its own `bypassPermissions` mode, except in Plan (#719, ADR-073 amended). It follows the existing local policy, is not a mode the user picks, and falls back to the app's answers where refused. Harnesses without an equivalent keep those answers. No new capability. |
| 2026-12-25 | Claude Code sub-agents are listed and read from `subagents/agent-*.jsonl` and `.meta.json`, with their lineage (#713). `WorkItem` gains the optional neutral `kind` and `tool`; harnesses that leave them empty look as before. A roster may open a sub-agent of a sub-agent, checked through its ancestors. Ultracode has no documented signal and is not shown. |
| 2026-12-26 | Conversations draw text in Roboto Flex, with its optical size, and code in Monaspace Neon NF, both bundled (OFL 1.1), and Appearance chooses each apart or the system's (#714). It is a local display preference with no capability, so every harness shows it alike. They are plain assets registered at run time: before the first frame on native platforms, and on the Web after it and only the chosen ones (about 2.6 MB compressed), with the system's meanwhile. |
| 2026-12-26 | Conversations draw text in Roboto Flex, with its optical size, and code in Monaspace Neon NF, both bundled (OFL 1.1), and Appearance chooses each apart or the system's (#714). It is a local display preference with no capability, so every harness shows it alike. The Web loads the bundled fonts, about 4.1 MB compressed, before its first frame. |
| 2026-12-26 | CodeWalk's own colors are nine fixed pairs of light and dark schemes instead of ones generated from a seed (#705): the renewed Classic, Jade, Ocean, Coral, Amber, Aurora, Graphite, and Claude and Codex, inspired by those apps. `customColorSeed` stays the stored key and older values show the nearest palette. A new install starts on Classic with wallpaper colors off, instead of the GitHub preset of #553; existing installs keep what they had. It is a local display preference with no capability, so every harness shows it alike; the look never follows the harness in use. |
| 2026-12-26 | Read aloud with NVIDIA lists its models and voices and says why it failed (#733). NVIDIA hosts two speech models, Magpie (HTTP) and Chatterbox (documented over gRPC only, on the transport of ADR-071); its documented voices stand in when its list cannot be read. A key it does not know gets the same 403 as an account without access, so one message names both. Data of the app, not of a harness: no capability. |
| 2026-12-26 | Audio links in messages become a player (#732), for project files, through the same neutral file reading as Files, and for web addresses, fetched by the device without credentials. No new capability: a harness that reads no files keeps local links as they are, and web addresses play on every harness; the Web, which has no player, keeps links. |
| 2026-12-26 | A ```svg block may use `stroke-dasharray` (#734), which #619 refused because the parser expands every dash into a command, without end for a tiny interval. The app reads the drawing once with solid lines, off the UI isolate, sums the length of its final stroked paths (`<use>` copies included) and raises every interval to at least 1/50,000 of it, so the total is bounded whatever the text says; it also folds `stroke-dashoffset`, which the parser ignores, into the pattern. Solid lines are the fallback, not a refused drawing. Before that it weighs the drawing, dashed or not, and refuses one past 500,000: an upper bound of the commands, characters and gradient colors the parser writes, with references copied out, clipped parts repeated for each path of their clip, and inherited gradients and fonts counted per thing drawn, since a small block could expand into millions of commands. A test compares it with the parser's real output on random drawings, so a new parser version that multiplies something else fails there. Project icons load the same way. Local rendering, the same for every harness; `vector_graphics_compiler` and `xml`, already used by `flutter_svg`, become direct dependencies. |
| 2026-12-26 | Video links in messages, videos in Files and generated videos play in the app (#736), with the audio player's parsing, identity and turns. `video_player` (Flutter team, BSD-3) covers Android, macOS and the Web, and `video_player_win` (BSD-3, Media Foundation, one small DLL, no codec) Windows; its build downloads Microsoft's WIL headers with NuGet. Linux keeps the device's player: `media_kit` needs a system libmpv, `fvp` brings a closed library, and GStreamer has no H.264 decoder unless the user installs one. The native players follow redirects to any address, so they only get a copy fetched under the audio's guard, up to 100 MB. No new capability: files come through the neutral export port, and a harness that reads none keeps local links. |
| 2026-12-26 | Android gets a second distribution, an App Bundle for Google Play without the self-updater (#737, ADR-083), beside the unchanged GitHub APK. It is a property of the build, not of a harness: no capability. |
| 2026-12-26 | Files dragged from other apps go into the composer (#738, ADR-084), through small bridges in the runners instead of a package. No new capability and no field in `codewalk_core`: one value of each composer says whether files go in, for +, a drop and, with #739, a paste. All four adapters take attachments; a harness that takes none would turn that value off, with no target and no control. Audio follows the **File** choice of +. |
| 2026-12-26 | A configured color no longer hides the project image (#741, owner decision), a deliberate difference from the official client, whose avatar puts the color above the image; an override still replaces it. See `BEHAVIOR.md`, V2 project icons. `ProjectInfo.icon` is unchanged: no new capability, and harnesses without project images are not affected. |
| 2026-12-26 | Files and pictures are pasted into the composer (#739, ADR-084), by the readers of #738 and the same value that opens + and the drop. Real text wins; the clipboard is read only at a paste. No new capability: a harness that takes no attachments would paste text only. |
| 2026-12-27 | On the Web an attachment is prepared in bounded memory (#740, ADR-084): pieces of 1 MiB in IndexedDB with an incremental SHA-256, published and pinned in one transaction. Same limits, messages, digests and drafts; stored files are not migrated. Sending still holds the file whole, as Fetch needs it. No capability: it is the browser's storage, common to all harnesses. |
| 2026-12-27 | CodeWalk invites the user to teach their agent its rules, and to update them (#744, ADR-085). `codewalk_core` gains the neutral `LightModel`, `LightModelRule` and `pickLightModel`; each harness package keeps its own ordered list, and `DraftDefaults.lightModel` carries the result, so no screen looks at the harness. Fallback: without a match a tap uses the server's default model, named on the card, and nothing runs by itself; a server that takes no new conversation gets no invite, and About keeps Copy request. The invite's gate (`AgentRulesController.blocked`) is neutral, and the tour of #447 should use it, so that the two never show together. |
| 2026-12-27 | Allow all is the harness's own bypass on Codex (`never` with full access, per thread) and Antigravity (`--dangerously-skip-permissions`, per run) too, except in Plan (#745, ADR-072 and ADR-074 amended; changes the Unrestricted row of D05 and the Codex line of §6.13, whose separate switch is gone). No field in `codewalk_core` and no new capability: the optional app port `SessionAccessSource` tells when the harness does not follow the switch yet or cannot, and one without it shows the switch alone. |
| 2026-12-28 | Codex, Claude Code and Antigravity share a refcounted `SshConnectionPool` in `packages/codewalk_ssh` (3-min foreground linger, 20-s background cap, bounded `verify(8 s)`, single-flight dial coalescing, reactive overflow retry up to 3 on pre-command refusal, `retain()` revocation, fresh-dial manual verification, non-destructive `_adopt`) plus default-off `SshObserver` / App Logs timing and contention telemetry (ADR-088, #760; amends ADR-042, ADR-072, ADR-073, ADR-074). No new harness capability and no change to `#711` credential schema; Web uses a no-SSH stub. Option B (channel semaphore) stays deferred until owner real-device Track C logs justify it. |
| 2026-12-28 | This computer is a way to connect (`HarnessConnectMethod.local`, declared per harness and platform), for Linux (#763); macOS is pending and follows in the next version, when its app leaves the sandbox (#249), by one entry in `_localSystems`. `HostConnection` in `packages/codewalk_ssh` is the machine a harness runs on, with an SSH and a local implementation; the pool stays SSH-only. The profile is `local://computer/` in a third catalog, `cw2.localProfiles`, that older builds never read. `HarnessOption` gains the minimum version and the vendor's install and update commands; `EndpointDetail` gains `notStarted` and `serviceDisabled`, and `EndpointAssessment` a redacted `message`. Harnesses without the method show no control; Antigravity stays Linux only when macOS joins. Its scripts take their state root and the way out of the app's control group from `CODEWALK_STATE_HOME`, `CODEWALK_LOCAL` and `CODEWALK_SCOPE`, removed before an agent starts. OpenCode on this computer is one `EndpointHttpTransport` whose address stays `local://computer/` while the registered service moves; it only starts the official service, never stops or configures it. |
| 2026-12-28 | macOS leaves the App Sandbox (#249), as local agents (#763) need processes, sockets and files outside it. `ContainerMigration.swift` copies the container's preferences and support files before any storage is read, never over newer data and never deleting the source; a failure holds the app at a localized screen (Try again, or Start without old data, which Settings > Version and updates offers again). Measured on macOS 15 (Intel runner) with v2.120.0's own entitlements: its ad hoc signature is refused the data protection keychain (-34018), so no shipped macOS build ever stored a secret and there is none to migrate. macOS secrets now live in the login keychain behind `SecretStorage`, through `/usr/bin/security` (values on standard input): an ad hoc build is a new identity at every update, and macOS asked for the keychain password at each item another build had made, even with an open access list (measured on macOS 15 and 26). The cost is that any program of the same user can read them while the keychain is unlocked; a Developer ID signature would allow a stricter store. The macOS release build is a reusable workflow, `macos-15` first and `macos-26` when that one does not succeed. No canonical model or capability change. |
| 2026-12-29 | Oh My Pi (`omp` >= 19.8.15) added as an SSH and Linux-local adapter (#761, ADR-091) in `packages/harness_omp` and `lib/platform/sessions/omp/`, reusing shared `codewalk_ssh` detached-run helpers and `lib/platform/sessions/host/`. Listing and history scan session JSONL files directly without starting `omp` (which would write `session_activation` and claim the write lease). Detached runs use `--mode rpc-ui --config approval.yml` with lease verification before and after launch, optional `HostAttachments` refusal hook (PDFs and undecodable images decoded via `package:image` in an isolate), optional `HostOutbox` fate hook (`returned` / `refused` without timeline echo), and client-side `brokenFormRule` validation in `SessionFormCard` (plus Dismiss-only unsupported forms). No canonical model change; `brokenFormRule` stays in `codewalk_core/src/forms.dart`. |
| 2026-12-29 | Dedicated Cache ring, independent cache lines, and per-turn cache suffix (#762), plus one-per-service quota rings and uncapped downgrade-safe toolbar pins (#764). `codewalk_core` adds `TokenBreakdown.cacheReadPercentWith`, `SessionUsageView.{sessionTokens,cacheObserved,latestCachePercent,sessionCachePercent}` (decoupled from `usage.context`, gated strictly on `usage.tokens`, ignoring cumulative `meterObs.tokens`), `TurnStats`/`computeTurnCacheReadPercent`/`resolveTurnStatsByAnswer`, `ProviderQuotaDescriptor.hasPercentWindows` (`false` for DeepSeek and OpenCode Zen), `ProviderQuotaWindow.ownService` (fail-safe in `readAntigravityUsage` so only `Gemini Models` and non-`3p-` buckets count for Gemini's ring; details still show all groups), and `selectTightestQuotaWindow` (past-reset stays eligible and renders stale until refreshed; ties break by known/latest `resetsAt`, longer `length`, source order). OMP's `sum()` keeps missing parts `null`. Toolbar pins remove the 4-pin cap with `cw2.settings.appBarActionsV2` + pure v1 mirrors (`appBarPins` <=4 legacy, `appBarOrder` legacy) + pending-write reconciliation; `app_shell.dart` supplies a finite `pinBudget`, overflowing excess pins into the ordered menu without rewriting prefs. One `ProviderQuotaLeaseDriver` holds a non-`keepFresh` lease when any quota is pinned and upgrades to `keepFresh: true` (20-min foreground polling, mobile included) once any pinned quota is enabled. | §5.9, §6.5, §6.7, §7, BEHAVIOR; `usage.dart`, `usage_view.dart`, `tokens_per_second.dart`, `provider_quota.dart`, `app_bar_actions_codec.dart`, `usage_ring.dart`, `provider_quota_ring.dart` | Past-reset stays stale max rather than dropping to a lower unexpired window; error rings stay neutral (`lastOk` dimmed only in panel); wide overflow opens a bounded popover anchored to `workspace-actions` for Cache and Quota |
| 2026-12-29 | Setup guidance and the first in-app installation (#765, ADR-092). `HarnessOption` gains `loginCommand` and `setupHelpUrl`; the vendor's commands are shown and copied, never run. `codewalk_core` gains the neutral `HarnessInstaller` port with `HarnessInstallPlan`; a harness, system or build without one falls back to the manual guidance, and no screen looks at the harness name. Qualified so far: a fresh OpenCode on Linux, from the vendor's published file. Its arm64 program was run in a sandbox; the x64 one was checked by digest and structure only, and each installation runs the program on the user's computer before putting it in place. Updates, other agents, macOS, Windows and SSH servers stay manual until each is qualified. #766 uses the same port. |
| 2026-12-29 | First-run assistant and optional tour (#766, which replaces #447; ADR-093), with the seven recommended product options. The assistant reads `HarnessOption.methods`: a harness without `local` or `ssh` is not looked for there and keeps the add form; without a `HarnessInstaller` it keeps the vendor's command; without a target on the screen a tour step is passed over. A look for agents starts no service, so `harness_codex` gains a version-only check for SSH. No canonical type changed. Still pending the owner's approval in ledger #446: dropping v1's extra tour entries, its setup-debug screen, the separate guided path, and the health sweep. |
| 2026-12-30 | Updates inside the app on Windows (#770, ADR-094), the Windows slice of #312. `LinuxUpdate*` became `DesktopUpdate*`, one contract, controller and panel with a Linux and a Windows installer; the app's own update has no harness capability. An installation that cannot update itself keeps the exact-tag command. macOS stays with its script. |
| 2026-12-31 | The bar of a message shows when it was written, and the Cache ring its share with a color (owner request). `codewalk_core` gains two optional, harness-neutral facts: `ItemMeta.writtenAt`, for a harness that dates each item (Claude Code, live and from the transcript, and Codex, whose message is the whole turn), and `SessionUsageView.firstMeasurement`, told from what each harness measures: a request beside the sum of them all (Codex), each message (OpenCode, OMP) or whole turns (Claude Code, Antigravity). No capability: without a time there is no label, as in Antigravity's answers, and without a measurement the ring stays neutral. |
| 2027-01-01 | The quota rings show one arc per kind of window, with the old single arc as an option (#781, owner decision). `codewalk_core` adds `QuotaRingSlot` and `selectQuotaRingWindows`, which reads only the kind and the length of each window; no harness or service name decides a color. |
| 2027-01-01 | The Claude quota is read with the control request `get_usage` and `skip_behaviors`, no longer with `claude -p /usage`, which reads a week of transcripts first and passed the deadline of a busy server (#779, ADR-066 amended). A screen that stays open asks again 1 and 5 minutes after a failure that may pass, for every service. No canonical change. |
| 2027-01-01 | Codex runs under This computer on Windows (#763, ADR-095 amended), over its own daemon and `app-server proxy`. `HarnessOption` gains the optional, harness-neutral `localInstallCommand` and `localUpdateCommand`, for a harness whose commands on the app's computer differ from those of a server reached from it. Claude Code there comes next; the owner does not want it to require Git for Windows if that can be avoided. |

---

## 18. Glossary

- **Harness:** a coding agent runtime (OpenCode, Codex, Claude Code, Pi, Muse, Grok Build, dsh).
- **CodeWalk Host:** CodeWalk's TypeScript/Node service on the user's machine that owns harness processes and translates their protocols (v2.1+).
- **CHP:** CodeWalk Host Protocol, the single protocol between the app and the host.
- **Adapter:** code that translates one protocol into the canonical model (OpenCode adapter in Dart; others in the host).
- **Canonical model:** CodeWalk's own vocabulary of sessions, timeline items, events, interactions, usage, and capabilities.
- **Capability:** a declared, versioned statement of what a harness/session can do and with what semantics.
- **Steer / queue:** sending a message into the running turn (steer) or for the next turn (queue).
- **Live shared vs history resume:** joining a running session together with other clients vs continuing a stored transcript in a new process.
- **Allow all:** CodeWalk automatically approves each request once; "Unrestricted" is the harness's own bypass.
- **Gate (G1–G5):** release blockers that keep v2.0 harness-neutral.
- **Spike (SP-xx):** a bounded investigation producing evidence and a go/no-go.
- **Fixture:** a recorded or schema-derived protocol session used as test input.

---

## 19. Evidence index

**Research pack (`plan/`).** `00-codewalk-v1-inventory.md` · `01-codewalk-v1-opencode-contract.md` · `02-decisions.md` · `03-planner-brief.md` · `10-opencode-v2-overview.md` · `11-opencode-v2-server-api.md` · `12-opencode-v2-events-and-schemas.md` · `13-opencode-v2-vs-v1-diff.md` · `20-codex.md` · `21-claude-code.md` · `22-pi.md` · `23-muse-code.md` · `24-grok-build.md` · `25-deepseek-dsh.md` · `30-acp-and-unifying-protocols.md` · `31-multi-harness-clients.md` · raw folders `opencode-v2-docs/`, `opencode-v2-src/`, `codex-src/`, `claude-code-src/`, `harness-src/`, `acp-src/`.

**Independent plans (`plan/helper-plans/`).** Claude opus-medium, opus-xhigh, sonnet-medium, sonnet-xhigh; Codex astra-medium, astra-xhigh, luna-max, luna-max-2, luna-max-3, sol-high, sol-max, sol-xhigh; Gemini flash-high, flash-medium, flash-low; Grok medium. Most influential: opus-medium (updater and allow-all hazards), opus-xhigh (two-adapter gate, legacy updater, licensing), sonnet-xhigh (Web deploy, workspace packages, sensitive requests), astra-xhigh (attention inbox, permission dimensions), sol-high / sol-xhigh (OpenCode pass-through, host as sole responder), sol-max (universal-gateway alternative), luna-max-2 (managed service isolation).

**Decisive verified sources.** `plan/opencode-v2-src/protocol-groups/session.ts:358–410, 531–564` · `plan/opencode-v2-src/protocol-groups/fs.ts:75–89` · `plan/opencode-v2-docs/docs-attachments.md:69–72` · `plan/opencode-v2-docs/docs-install-script.md:10, 637` · `plan/12-opencode-v2-events-and-schemas.md` §7.2–7.6 · `plan/opencode-v2-src/client-solid-data.reference-reducer.ts:593–640` · `lib/presentation/services/update_check_service.dart` · `Makefile:10,21–25` · `.github/workflows/web-pages.yml`, `release.yml` · `macos/Runner/Release.entitlements` · `ADR.md`.

**Official upstream references (recheck before use).** OpenCode v2 docs https://opencode.ai/v2/docs/ and source `anomalyco/opencode` (tag v2.0.21) · official mobile apps `anomalyco/opencode-mobile` · Codex `openai/codex` (rust-v0.160.0) and app-server docs · Claude Agent SDK docs and Anthropic legal/compliance page · Pi `earendil-works/pi` · Muse SDK `meta-models/muse-code-sdk` · Grok Build `xai-org/grok-build` · DeepSeek Harness `deepseek-ai/deepseek-harness` · ACP `agentclientprotocol/agent-client-protocol` · OpenChamber `openchamber/openchamber` (secondary reference only, commit `fc012ae0…`).

**Transition references (2026-10-02 follow-up).** GitHub Releases API https://docs.github.com/en/rest/releases/releases (latest excludes drafts/prereleases; release metadata and paginated listing) · Git worktree manual https://git-scm.com/docs/git-worktree (separate working trees, shared repository data). Local anchors: `install.sh:91–95`, `install.ps1:247,290–328`, `lib/presentation/providers/settings_provider_update_install.dart:238–305`, `test/unit/scripts/linux_installer_test.dart`, `.github/workflows/ci.yml:6–9,69,124`.

**Codex server/transport recheck (2026-10-03).** Installed `codex-cli 0.160.0`: `codex --help`, `codex app-server --help`, daemon/proxy/remote-control/exec-server help. Official [app-server guide](https://developers.openai.com/codex/app-server) (includes the listener + TUI `--remote` example) and [CLI reference](https://developers.openai.com/codex/cli/reference). Version-specific anchors: [CLI command definitions](https://github.com/openai/codex/blob/rust-v0.160.0/codex-rs/cli/src/main.rs), [daemon README](https://github.com/openai/codex/blob/rust-v0.160.0/codex-rs/app-server-daemon/README.md), [WebSocket transport](https://github.com/openai/codex/blob/rust-v0.160.0/codex-rs/app-server-transport/src/transport/websocket.rs) (non-loopback auth requirement and `Origin` rejection), [WebSocket auth](https://github.com/openai/codex/blob/rust-v0.160.0/codex-rs/websocket-auth/src/lib.rs), [Remote Control command](https://github.com/openai/codex/blob/rust-v0.160.0/codex-rs/cli/src/remote_control_cmd.rs), and [exec-server README](https://github.com/openai/codex/blob/rust-v0.160.0/codex-rs/exec-server/README.md). Help/docs/source establish available interfaces; SP-02 still owns live sharing, approval, and reconnect acceptance.

---

## 20. Execution start

See `AGENTS.md` for owner commands and `ROADMAP.md` for the queue. The order of §20 (gates first after the MVP) was replaced by the owner on 2026-11-05: UI/UX first, then the Codex gates, then the features that touch the domain model.
