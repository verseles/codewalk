# Architecture Decision Records (Current State)

This document contains active architectural decisions for the current implementation and approved decisions whose implementation is pending; each ADR states its implementation status.

## Index

- ADR-001: Multi-Server Orchestration, Scoped Persistence, and Secure Credential Storage
- ADR-002: Context Isolation with `serverId::directory` and Workspace/Worktree Orchestration
- ADR-003: Realtime-First Sync Lifecycle with Degraded Fallback and Platform-Aware Background Policy
- ADR-004: Chat Architecture with Slim Orchestrators and Decomposed Clusters
- ADR-005: Composer Pipeline for Multimodal Input, Prompt Triggers, and Send/Stop Semantics
- ADR-006: Speech Input Architecture with `SpeechInputService` and Platform Policy
- ADR-007: Modular Settings Architecture for Experience, Notifications, Sounds, and Shortcuts
- ADR-008: Context-Scoped File Explorer and Viewer with Quick Open and Diff-Aware Refresh
- ADR-009: Native Session Title Generation via Internal `title` Agent
- ADR-010: Delivery Pipeline Split for CI Quality, Tagged Releases, and Minor-Tag Smoke Checks
- ADR-011: Unified Server Setup Wizard (Onboarding and Settings)
- ADR-012: Material Symbols Migration via `material_symbols_icons`
- ADR-013: MD3 WindowSizeClass Responsive Breakpoint Strategy
- ADR-014: Centralized MD3 Design Tokens for Shapes and Brand Colors
- ADR-015: Platform-Specific Icon Asset Pipeline for Tray, Android Notifications, and macOS Launcher Masking
- ADR-016: Hybrid File-Backed Cache for Large Chat Payloads
- ADR-017: Android Foreground Service for Reliable Background Monitoring
- ADR-018: Dedicated SSE Dio Instance for Connection Pool Isolation
- ADR-019: Defer Config-Mutating API Calls During Active Server Processing
- ADR-020: Session-Level SWR Cache with Persisted LRU Snapshots
- ADR-021: Context-Scoped Draft State for Project-Switch SWR
- ADR-022: Unified Project Context Controls with Sidebar Session Previews
- ADR-023: Official OpenCode Contract-First Compatibility Policy
- ADR-024: Modal Enter Keyboard Policy for Safe Dialogs
- ADR-025: Settled Assistant-Work Disclosure Ownership
- ADR-026: Cross-Platform Terminal Workspace with Local PTY Shell ⚠️ SUPERSEDED by ADR-027
- ADR-027: Server-Hosted PTY Terminal with Embedded Client Rendering
- ADR-028: Unified Scroll Ownership Model for Chat Timeline
- ADR-029: Host-Discovered Quota and Rate-Limit Monitoring for OpenChamber Parity
- ADR-030: OpenChamber-Driven Realtime Hardening and Permission Continuity
- ADR-031: Historical Inline Revert via OpenCode Session Revert Endpoint
- ADR-032: LaTeX Math Rendering with flutter_math_fork and Custom Markdown Delimiters
- ADR-033: Cloudflare Access OAuth as Optional Desktop Reverse-Proxy Auth (ADR-023 Exception)
- ADR-034: Density-Aware Spacing Tokens via `AppDensitySpacing` Static Helper
- ADR-035: Message-Derived Selection Fallback with Explicit-Override Precedence
- ADR-036: Userspace Tailscale Transport with Profile-Scoped Activation
- ADR-037: Chat Viewport and Scroll/Follow Synchronization Revamp
- ADR-038: Disable On-Device STT Engines on Windows Desktop
- ADR-039: Real Windows STT Fix — Actionable Settings Links and Typed Microphone Preflight
- ADR-040: Client-Owned Per-Project Icon Discovery
- ADR-041: Chat Stability Invariants for Delta Reconciliation and Final Reveal
- ADR-042: Global App Logs Toggle with Default-Off and Lazy Performance Instrumentation (amended by ADR-088)
- ADR-043: Files as a Shell-Gated Micro File Manager with Capability-Probed Mutations (ADR-023 Exception)
- ADR-044: Windows STT Final Fix — Runner-Owned WASAPI Microphone Backend and Re-Enabled On-Device Engines
- ADR-045: CodeWalk Refined Visual Layer Over Material Stack
- ADR-046: Client-Side Cloud TTS Provider Architecture ⚠️ SUPERSEDED by ADR-047
- ADR-047: Experimental Direct Microsoft Edge/Bing Read Aloud TTS via Client WebSocket
- ADR-048: Adaptive First-Run Read-Aloud TTS Defaults
- ADR-049: Cross-Platform Attention Surfaces and Secure Background Continuity
- ADR-052: Bounded Default-Off Autosave Addendum for the Focused File Editor
- ADR-053: Client-Owned Configurable API Speech-to-Text (OpenAI / Groq / Custom OpenAI-Compatible)
- ADR-054: Experimental Test-Only Android Auto Notification Messaging ⚠️ SUPERSEDED by ADR-055
- ADR-055: Production Android Auto Notification Messaging for Sideloaded APK Distribution
- ADR-056: Bounded Desktop Indeterminate Motion Policy ⚠️ SUPERSEDED by ADR-062
- ADR-057: Interaction-Frame Budget for Session Switching
- ADR-058: CodeWalk v2 Harness-Neutral Architecture
- ADR-059: Permission Modes in CodeWalk v2
- ADR-060: CodeWalk v1 to v2 Transition
- ADR-061: (Reserved for CodeWalk Host and CHP — V21-012 / #335)
- ADR-062: Native Continuous Indeterminate Motion on All Platforms
- ADR-063: CodeWalk v2 Read Aloud with Microsoft Edge as the Keyless Default
- ADR-064: CodeWalk 2 Web Takes the Production Domain; v1 Web Retired
- ADR-068: File-Type Logos from `simple_icons` Beside Material Symbols
- ADR-069: Local Speech-to-Text on Linux and Windows with sherpa-onnx and Parakeet
- ADR-070: Local Dictation with tinyasr, Live Words and a Choice of Models
- ADR-071: Dictation Through a Speech-to-Text Service
- ADR-072: Codex over SSH, Straight from the App (amended by ADR-088)
- ADR-075: Session Titles Renewed by the Server, with Their Origin Kept on the Session
- ADR-076: System Notifications from Observed Evidence, Behind a Neutral Port

- ADR-077: Noticing a Trip on Android to Offer the Car Mode
- ADR-078: MCP Sign-In Finished with a Pasted Return Address
- ADR-079: Reading Around an Old Prompt with a Typed Cursor
- ADR-080: Worktree Conversations inside the Project They Came From
- ADR-081: Notifications while the App Is Closed, through OpenCode's Push and UnifiedPush
- ADR-082: The Microphone's Dictionary Shared between Devices through a Public Store
- ADR-083: A Google Play Bundle without the Self-Updater, from One Define
- ADR-084: Files from Other Apps through Small Bridges in the Runners
- ADR-085: An Invite that Sends, and a Standing Consent to Renew the Agent's Rules
- ADR-086: The System's Media Controls through Small Bridges, without an Android Foreground Service (amended by ADR-087)
- ADR-087: A `mediaPlayback` Foreground Service for Audio and Read Aloud in Both Android Builds
- ADR-088: Shared SSH Connection Pool and Default-Off SSH/Switch Diagnostics
- ADR-092: Installing a Harness from the App, from the Vendor's Published File
- ADR-093: A First-Run Assistant that Looks without Starting or Saving
- ADR-094: Windows Updates Swap Two Folders after the App Closes
- ADR-095: This Computer on Windows, for OpenCode Alone, through Windows' Own Calls

---



## ADR-001: Multi-Server Orchestration, Scoped Persistence, and Secure Credential Storage (2026-02-19)

**Status**: Accepted

### Context

CodeWalk must support multiple OpenCode servers with deterministic active/default routing, isolated runtime state, and secure storage for credentials. Flat global persistence causes cross-server leakage and plaintext secrets create unnecessary risk.

### Decision

Adopt a server-profile architecture with active/default selection, health-aware activation, server/context-scoped persistence keys, and secure credential storage migration to `flutter_secure_storage`.

### Rationale

- Multi-environment usage (local/dev/staging/prod) requires first-class server profiles.
- Scoped persistence avoids cache/model/session contamination across server boundaries.
- Credentials must be isolated from plaintext preference payloads.

### Consequences

- ✅ Enables deterministic multi-server operation with isolated state.
- ✅ Reduces credential exposure by moving auth secrets to secure storage.
- ⚠ Adds migration and hydration complexity between secure and non-secure stores.
- ❌ Legacy flat-key paths remain unsupported as a long-term architecture.

### Key Files

- `lib/presentation/providers/app_provider.dart`
- `lib/data/datasources/app_local_datasource.dart`
- `lib/core/constants/app_constants.dart`
- `lib/domain/entities/server_profile.dart`
- `lib/presentation/pages/server_settings_page.dart`

---

## ADR-002: Context Isolation with `serverId::directory` and Workspace/Worktree Orchestration (2026-02-19)

**Status**: Accepted

**Implementation-line scope (2026-10-03):** The `serverId::scopeId` key and `_runProjectScopeTransition` implementation detail remain the accepted v1/retained-legacy identity and transition contract, including copies on `main`. The broader isolation and workspace intent remains valid where applicable, but these v1 details do not define authored v2 identity or context transitions; use ADR-058 for that line. The historical decision remains valid for v1.

### Context

Session, selection, and file state must remain isolated per server and per workspace directory. Users also require explicit workspace/worktree operations without losing context integrity.

### Decision

Standardize context identity as `serverId::scopeId` (directory-first, project fallback), and orchestrate project/worktree lifecycle through context-aware provider flows. Project scope transitions (project switches, workspace create/delete, project close/reopen) are serialized through a single-flight queue (`_runProjectScopeTransition`) with `Completer`-based tracking to prevent race conditions from rapid user actions.

### Rationale

- A canonical context key is required for deterministic caching and reconciliation.
- Directory-level isolation matches how OpenCode sessions are scoped in practice.
- Worktree operations are part of active workspace lifecycle, not an external side flow.

### Consequences

- ✅ Prevents cross-context bleed in session/model/selection state.
- ✅ Supports explicit project switching and worktree lifecycle management.
- ⚠ Increases coordination between project and chat providers.
- ⚠ All scope-changing operations must flow through the serialization queue; bypassing it risks concurrent state corruption.
- ❌ Invalid scope keys are rejected instead of silently merged.

**Note** (commits `cb324c4`, `785eee8`): Scope transition serialization queue added.

### Key Files

- `lib/presentation/providers/project_provider.dart`
- `lib/presentation/providers/chat_provider/chat_provider_context_state_ops.dart`
- `lib/presentation/pages/chat_page/chat_page_workspace_controller.dart`
- `lib/data/datasources/project_remote_datasource.dart`
- `lib/domain/repositories/project_repository.dart`

---

## ADR-003: Realtime-First Sync Lifecycle with Degraded Fallback and Platform-Aware Background Policy (2026-02-19)

**Status**: Accepted

**Implementation-line scope (2026-10-03):** This lifecycle and its implementation details remain accepted for v1 and retained legacy code, including copies on `main`. They are not a template for authored v2 stream count, send lifecycle, event model, or retry/reconciliation semantics; those follow ADR-058 and the versioned v2 contract anchors. The historical decision remains valid for v1.

### Context

The app requires realtime-first behavior for session/message coherence, but it must tolerate stream instability and honor platform-specific background constraints.

### Decision

Use realtime streams as the primary sync mechanism, automatically enter degraded polling when signals fail/stale, and apply platform-aware background policies (desktop tray continuity, mobile hold/fallback strategy). Active message-response streams are preserved (not cancelled) during session navigation to maintain in-flight response continuity. Preserved streams are tracked in a dedicated set and drained on every context switch to prevent connection leaks. A generation counter (`_messageStreamGeneration`) invalidates stale preserved-stream callbacks, preventing cross-session state mutation. Session lifecycle remains server-authoritative: follow-up prompts ride the standard async send path, and the client does not invent local queued/batched send phases.

### Rationale

- Realtime provides best UX for active conversations and event-driven prompts.
- Degraded polling prevents hard desync when streams degrade.
- Desktop and mobile need distinct background lifecycle behavior.

### Consequences

- ✅ Maintains near-live UX under normal connectivity.
- ✅ Preserves functional sync under stream degradation.
- ✅ Preserves in-flight AI responses during session navigation, matching OpenCode Web continuity behavior.
- ✅ Keeps busy/idle/send lifecycle aligned with upstream server events instead of local queue orchestration.
- ⚠ Lifecycle orchestration becomes more stateful and timing-sensitive.
- ⚠ Generation-based invalidation is required to prevent stale preserved streams from mutating current session state; all preserved subscriptions must be drained on context switches.
- ❌ Continuous background streaming is not guaranteed on mobile.

**Note** (commits `acce617`, `9dcd773`, `37f0397`): Preserved stream lifecycle, drain-on-context-switch, and generation invalidation added.

**Note** (commit `77592fa`): Fixed stale-persisted-session-ID race condition where `loadSessions()` triggered by global events could read a stale session ID from disk and revert an in-memory session switch. Three defensive guards added: `selectSession()` now invalidates `_sessionsFetchId`, `loadLastSession()` prioritizes in-memory `_currentSession?.id` over persisted ID, and `_restoreLastSessionSnapshotFromCache()` guards against overwriting an already-switched session.

**Note** (commit `1fcf33e`): SSE streams are now served by a dedicated Dio instance (`_sseDio`) with an isolated connection pool, preventing Android HTTP client from evicting SSE connections when regular HTTP requests compete for TCP connections during session switches. See ADR-018.

**Note**: In polling-only background monitoring (when push notifications are unavailable), added a 5-minute tail probe after active sessions end to reduce missed notifications. Implementation uses `kBackgroundTailProbeInterval` (5 minutes) as the constant and `shouldScheduleBackgroundTailProbe()` to determine eligibility based on session state and platform support.

**Note** (commit `161b9ce`): Tightened current-session active-turn detection — incomplete `assistant`/`current` sending state remains active even if idle status arrives early, preventing premature turn completion detection. Also narrowed unsupported global `message.*` fallback reconcile — only the visible current session can trigger active-session refresh when no active local stream/compaction guard is in effect.

**Note** (issue #83): Per-session event-scope policy — the realtime stream remains authoritative, but event application is now scoped by whether the session is the current one. The **active session keeps full realtime** behavior (full messages, diffs, todos applied as they arrive). **Non-current sessions do not fetch or apply full message payloads, message diffs, or todos from SSE**; their status signals are summarized/deduped by event type rather than expanded into per-message work, keeping background contexts cheap to track. The following categories remain **alertable/indicator-producing across all sessions** (including non-current): permission/question requests (v1 and v2), `session.error`, and `session.idle` / final-completion transitions. **Inactive context snapshots now receive `session.error` and permission/question state**, so background context indicators stay coherent when the user returns. **Re-entering a session relies on cache-first SWR plus active revalidation** — see ADR-020. This is a pure client-side routing/filtering layer over existing OpenCode SSE events: no server contract changes, no new endpoints, no semantic drift from the official event stream (ADR-023 compliant).

**Note** (issue #98): ADR-049 permits the sole exception to the non-current full-message-fetch rule: after an authoritative `session.idle`, a bounded, directory-scoped final message fetch may run only for the matching root session on the active server, identified by the exact `serverId`, directory, and session ID. It is for secure attention display/speech snapshots only; it does not apply diffs, fetch child sessions, or broaden background sync.

**Note** (2026-08-17): Foreground reconciliation is now coalesced and visible-state-preserving. Android-only forced resume handles the mobile short-hold case; standard data-saver reconciliation skips stale last-session snapshot hydration; and disposal guards prevent subscription recreation. No OpenCode protocol or SSE contract semantics changed, and no ADR-023 exception is required.

**Note** (2026-08-21): Android background lifecycle boundary — see ADR-017's anti-regression rule: while background alerts are enabled, `CodeWalkForegroundService` must keep running during backgrounding so the process retains foreground-service priority; paused mode and mobile-hold expiry re-run `_applyForegroundPolicy` instead of unconditionally disabling the monitor.

### Key Files

- `lib/presentation/providers/chat_provider.dart`
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_global_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_lifecycle_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_realtime_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_realtime_aux_ops.dart`
- `lib/presentation/pages/chat_page.dart`
- `lib/presentation/pages/chat_page/chat_page_lifecycle.dart`
- `lib/presentation/pages/app_shell_page.dart`
- `lib/presentation/services/desktop_tray_service.dart`
- `lib/presentation/services/android_background_alert_worker.dart`
- `lib/presentation/providers/chat_provider/chat_provider_session_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_cache_persistence_ops.dart`

---

## ADR-004: Chat Architecture with Slim Orchestrators and Decomposed Clusters (2026-02-19)

**Status**: Accepted

### Context

Core chat surfaces were previously oversized and difficult to evolve safely. The active architecture requires stable orchestrator entry points with decomposed implementation clusters.

### Decision

Keep `chat_page.dart`, `chat_provider.dart`, and `chat_input_widget.dart` as slim orchestrators and move operational concerns into focused part files and clustered subfolders.

### Rationale

- Orchestrator shells preserve clear ownership boundaries.
- Decomposition reduces regression risk and review overhead.
- Clustered parts improve local reasoning and targeted testing.

### Consequences

- ✅ Better maintainability for high-change chat surfaces.
- ✅ Faster iteration on isolated subsystems.
- ⚠ More files and indirection require stronger naming discipline.
- ❌ Monolithic single-file workflows are no longer supported.

### Key Files

- `lib/presentation/pages/chat_page.dart`
- `lib/presentation/pages/chat_page/`
- `lib/presentation/providers/chat_provider.dart`
- `lib/presentation/providers/chat_provider/`
- `lib/presentation/widgets/chat_input_widget.dart`
- `lib/presentation/widgets/chat_input/`

**Note** (commit `8759defc`): Aggressive `part`/`part of` file split extended to four more large files beyond the original chat cluster. The five target files were reduced from 14,087 to 12,534 lines (−1,553). The split is purely mechanical refactoring to keep private members library-scoped — no new architectural pattern introduced, same part-file decomposition precedent as above.

**Note** (plan `ca14f6af`, commits `76b5de49`, `e0cd8048`, `bbcc2e71`): Second pass split three more chat-surface files: `chat_page_timeline_builder.dart` (2,436→1,158 + 2 part files), `chat_page.dart` (2,646→2,168 + 1 part file), `chat_provider.dart` (4,206→3,788 + 1 part file). **Boundary condition**: `lib/data/datasources/chat_remote_datasource.dart` (2,401 lines) could NOT be split because it `implements ChatRemoteDataSource` (22 abstract methods); Dart extensions cannot satisfy abstract class overrides, so part/extension decomposition is inapplicable when the file's primary class must honor an interface contract. This limitation applies to any class whose public API is defined by an `abstract class` or `interface` — those files must stay monolithic or use a different decomposition strategy (e.g., delegation/mixin, separate impl classes).

---

## ADR-005: Composer Pipeline for Multimodal Input, Prompt Triggers, and Send/Stop Semantics (2026-02-19)

**Status**: Accepted

### Context

The composer must combine text and attachments, support power triggers (`@`, `!`, `/`), and provide explicit response-stop behavior without breaking input continuity.

### Decision

Implement a state-driven composer pipeline with multimodal submission contracts, mention/slash trigger controllers, shell-mode trigger (`!`), and guarded send/stop interactions. Busy-session follow-up prompts use the same direct async send path as normal turns; the composer does not maintain a client-side queued/send-now subsystem, and `Stop` remains a separate explicit abort action when no draft is ready to send.

### Rationale

- Multimodal composition is a core chat capability, not an optional extension.
- Triggered flows reduce friction for file/agent/command actions.
- Stop semantics must be intentional to avoid accidental aborts.

### Consequences

- ✅ Supports rich prompt composition in a single interaction surface.
- ✅ Improves power-user speed via trigger-based flows.
- ✅ Allows direct follow-up sends during active responses without coupling them to implicit aborts or local batching.
- ⚠ State transitions are denser and require strict event handling.
- ❌ Shell mode and attachments are intentionally mutually exclusive at send time.

### Key Files

- `lib/presentation/widgets/chat_input_widget.dart`
- `lib/presentation/widgets/chat_input/chat_input_state_machine.dart`
- `lib/presentation/widgets/chat_input/chat_input_mentions_controller.dart`
- `lib/presentation/widgets/chat_input/chat_input_commands_controller.dart`
- `lib/presentation/widgets/chat_input/chat_input_attachment_controller.dart`
- `lib/presentation/widgets/chat_input/chat_input_send_controller.dart`

---

## ADR-006: Speech Input Architecture with `SpeechInputService` and Platform Policy (2026-02-19)

**Status**: Accepted

### Context

Speech input must remain pluggable while respecting platform constraints: Linux favors downloadable on-device engines, desktop can expose Moonshine, Parakeet V3 (sherpa_onnx offline NeMo transducer), or SenseVoice (sherpa_onnx offline recognition) through the existing sherpa_onnx stack, while Android uses native STT in slim builds. Linux now defaults to Parakeet for new installs; existing native selections are migrated to Parakeet because native STT is disabled on Linux.

### Decision

Use `SpeechInputService` as the abstraction contract, register native, Sherpa, desktop Moonshine, desktop Parakeet (offline NeMo transducer via sherpa_onnx), and desktop SenseVoice (sherpa_onnx offline recognition) implementations behind DI, enforce platform policy in settings/runtime selection (Linux defaults to Parakeet with automatic migration from native), and keep Android artifacts slim by excluding sherpa_onnx native libs from Android builds.

### Rationale

- A stable service interface isolates UI from backend engine specifics.
- Linux and Android have different practical/runtime constraints.
- Build-size policy must be codified in architecture, not left to manual process.

### Consequences

- ✅ Keeps speech UX stable while allowing backend specialization.
- ✅ Enforces deterministic engine policy per platform.
- ✅ SenseVoice adds a strong desktop option for Chinese, Cantonese, Japanese, Korean, and English via sherpa_onnx offline recognition.
- ✅ Linux default to Parakeet with automatic migration prevents broken native-engine state on new installs.
- ⚠ Feature parity between engines is not guaranteed at all times.
- ❌ (Historical, 2026-02-19) Sherpa/Moonshine/Parakeet/SenseVoice were unavailable in the Android slim build profile (sherpa_onnx native libs excluded). See Addendum 2026-09-24 below.

### Addendum (2026-09-24): Android arm64 ships sherpa_onnx runtime with optional on-device engines

- Original 2026-02-19 decision context is preserved above as history; only the Android slim-exclusion clause is amended.
- Android arm64 builds now include the sherpa_onnx runtime and expose five optional on-device engines: Sherpa, Moonshine, Parakeet, SenseVoice, Nemotron. Model weights remain on-demand downloads, not bundled.
- Native STT remains the Android default; on-device engines are opt-in.
- `lib/presentation/services/stt_model_archive_installer_io.dart` streams large archives to disk and extracts off the UI isolate with staging.
- Rationale: on-device STT gives offline/private transcription on capable arm64 devices; on-demand weights keep the base install lean; shared streaming installer avoids OOM on large archives.
- Tradeoffs: APK grows by ~25MB of runtime; model downloads and disk use are user-driven and sizable; on-device inference raises RAM/CPU use vs native STT.
- Rollback: restore the sherpa_onnx exclusion in `android/app/build.gradle.kts` and re-gate engine registration/selection to native-only on Android.
- Regression tests: engine selection policy tests per platform, on-demand model install/extraction tests (streaming, staging, off-isolate), Android default-native assertion.
- ADR-023 alignment: fully client-local speech input; no server protocol change.

### Addendum (v1.254.0): STT on-device model retention — lazy default-on single resident recognizer

- Previous Android runtime addendum (2026-09-24) remains in force; this addendum only documents retention/lifecycle policy.
- Lazy default-on single resident recognizer across Sherpa/Moonshine/Parakeet/SenseVoice/Nemotron: the last-used on-device engine stays resident in memory so repeat recordings skip model reload.
- Persisted Settings opt-out: users who prefer minimum RAM can disable retention; eviction then happens after each recording.
- Lifecycle coordinator: serialized owner/model file mutations plus fresh audio streams per recording, so engine switches and model-file replacement cannot race an active transcription.
- Resident retention with no TTL: the resident recognizer is retained indefinitely while the process lives until the memory-pressure callback, explicit opt-out, or engine/model switch/files mutate; if currently busy, eviction is deferred until finalization.
- Safe model replacement: downloading or deleting a model evicts the resident instance first, then reloads lazily on next use; no stale weights are reused.
- User RAM tradeoff: retention trades faster repeat-record start for resident native memory; opt-out restores per-recording load/release at the cost of slower start.
- ADR-023 compliance: client-only lifecycle change; no server contract, endpoint, or event-semantics change.

### Key Files

- `lib/presentation/services/speech_input_service.dart`
- `lib/presentation/services/speech_input_service_stt.dart`
- `lib/presentation/services/speech_input_service_sherpa.dart`
- `lib/presentation/services/speech_input_service_sherpa_io.dart`
- `lib/presentation/services/speech_input_service_moonshine_io.dart`
- `lib/presentation/services/speech_input_service_parakeet.dart`
- `lib/presentation/services/speech_input_service_parakeet_io.dart`
- `lib/presentation/services/speech_input_service_sensevoice.dart`
- `lib/presentation/services/speech_input_service_sensevoice_io.dart`
- `lib/presentation/services/speech_input_service_sensevoice_stub.dart`
- `lib/presentation/services/moonshine_model_manager_io.dart`
- `lib/presentation/services/parakeet_model_manager.dart`
- `lib/presentation/services/parakeet_model_manager_io.dart`
- `lib/presentation/services/sensevoice_model_manager_io.dart`
- `lib/presentation/widgets/sensevoice_model_download_dialog.dart`
- `lib/presentation/providers/settings_provider.dart`
- `lib/presentation/pages/settings/sections/speech_settings_section.dart`
- `lib/core/di/injection_container.dart`
- `android/app/build.gradle.kts`

---

## ADR-007: Modular Settings Architecture for Experience, Notifications, Sounds, and Shortcuts (2026-02-19)

**Status**: Accepted

### Context

Settings include cross-cutting concerns (visual density, notifications, sounds, shortcuts, speech, platform behavior) and require a coherent state/persistence model.

### Decision

Adopt `SettingsProvider` as the orchestration layer over a typed `ExperienceSettings` contract, with modular settings sections and integrated notification/sound/shortcut policies.

### Rationale

- Strongly typed settings reduce drift and migration errors.
- Provider orchestration centralizes persistence and side-effect handling.
- Modular sections keep UX scalable as settings grow.

### Consequences

- ✅ Unified settings lifecycle across desktop/mobile.
- ✅ Predictable persistence and policy application.
- ⚠ Provider complexity grows with cross-cutting preferences.
- ❌ Ad hoc local setting storage outside `ExperienceSettings` is disallowed.

### Key Files

- `lib/presentation/providers/settings_provider.dart`
- `lib/domain/entities/experience_settings.dart`
- `lib/presentation/pages/settings_page.dart`
- `lib/presentation/pages/settings/sections/notifications_settings_section.dart`
- `lib/presentation/pages/settings/sections/shortcuts_settings_section.dart`
- `lib/presentation/services/notification_service.dart`
- `lib/presentation/services/sound_service.dart`

---

## ADR-008: Context-Scoped File Explorer and Viewer with Quick Open and Diff-Aware Refresh (2026-02-19)

**Status**: Accepted

### Context

File browsing and viewing must stay scoped to the active context, support tabbed navigation, offer fast quick-open discovery, and refresh affected nodes when session diffs change.

### Decision

Implement a context-scoped file state model in chat runtime, with tree cache + tab state, ranked quick-open search, and diff-signature-based selective refresh.

### Rationale

- File UX is tightly coupled to active workspace context.
- Quick-open requires deterministic ranking to be useful at scale.
- Diff-aware invalidation avoids full refresh churn.

### Consequences

- ✅ Faster file navigation with scoped caches and quick-open.
- ✅ Reduced unnecessary reloads through selective invalidation.
- ⚠ Requires careful synchronization between file state and chat diff data.
- ❌ Global cross-context file tabs are intentionally not supported.

### Key Files

- `lib/presentation/pages/chat_page/chat_page_file_explorer_controller.dart`
- `lib/presentation/pages/chat_page/chat_page_file_viewer.dart`
- `lib/presentation/pages/chat_page/chat_page_file_runtime.dart`
- `lib/presentation/utils/file_explorer_logic.dart`
- `lib/presentation/providers/project_provider.dart`
- `lib/domain/repositories/project_repository.dart`

---

## ADR-009: Native Session Title Generation via Internal `title` Agent (2026-02-19)

**Status**: Superseded by ADR-075 for CodeWalk 2; describes the frozen `v1` line only.

### Context

Session title generation must be server-native and event-safe, without relying on external title services. The flow must avoid polluting user-visible session history while still participating in runtime event streams, keep requests scoped to the active directory, and avoid polling for completion.

### Decision

Generate titles through a native ephemeral session titled `_title_gen` using OpenCode agent `title`, with directory-scoped create/prompt/GET/DELETE requests. `session.idle` from the official local and global SSE streams acts only as a completion trigger and is forwarded to the generator before ephemeral event filtering. After the SSE trigger, perform exactly one authoritative message GET; if the trigger is missed, wait on a bounded 15s timeout and then issue the same single GET. The title is never derived from event parts. Context switch/dispose cancel pending waiters and skip the GET, but still DELETE the ephemeral session and keep the trailing-event prune; realtime/data-saver stream teardown without background suppression may fall back to the timeout path. Ephemeral lifecycle events are filtered from chat state, and title updates are applied only after contextual safety checks.

### Rationale

- Internal agent flow removes external dependency and alignment risk.
- Directory-scoped requests keep generation tied to the active workspace.
- `session.idle` as the sole trigger plus a single authoritative GET replaces polling and avoids event-part-derived titles.
- Ephemeral session filtering prevents UI/state contamination.
- Context safety checks prevent stale or cross-context title writes.
- Cancellation on context switch/dispose avoids wasted GETs while preserving ephemeral session cleanup.

### Consequences

- ✅ Title generation is now fully native to server capabilities.
- ✅ Eliminates external service coupling for title synthesis.
- ✅ Reduces request/byte volume versus polling: one authoritative message GET per title.
- ⚠ Adds bounded waiter/ephemeral-session complexity (waiter map, 15s timeout fallback, cancellation paths).
- ❌ External title providers are not part of the active architecture.

**Note** (issue #139): Title generation reworked from polling to an SSE-triggered flow — `session.idle` from local/global SSE (forwarded before ephemeral filtering) completes a bounded waiter with a 15s timeout fallback, followed by exactly one authoritative message GET; requests are directory-scoped; context switch/dispose cancel pending waiters and skip the GET while still deleting the ephemeral session and pruning trailing events.

### Key Files

- `lib/presentation/services/chat_title_generator.dart`
- `lib/presentation/providers/chat_provider/chat_provider_auto_title_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_realtime_aux_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_session_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_global_ops.dart`
- `lib/presentation/pages/onboarding_wizard_page.dart`

---

## ADR-010: Delivery Pipeline Split for CI Quality, Tagged Releases, and Minor-Tag Smoke Checks (2026-02-19)

**Status**: Accepted

### Context

The project needs fast quality validation on normal development events, full artifact builds only for tagged releases, and targeted smoke validation for minor release tags.

### Decision

Separate workflows by intent: quality-only CI on push/PR, multi-platform release builds on version tags, and OpenCode smoke checks on minor-tag pushes.

### Rationale

- Quality checks should remain fast and always-on for iteration velocity.
- Release artifact generation is expensive and should be tag-triggered.
- Minor-tag smoke runs provide an additional operational safety net.

### Consequences

- ✅ Faster default CI feedback loop for daily development.
- ✅ Deterministic release pipeline with tag-driven artifact generation.
- ⚠ Requires disciplined tag/version management.
- ❌ Full release builds are intentionally not executed on every push/PR.

### Key Files

- `.github/workflows/ci.yml`
- `.github/workflows/release.yml`
- `.github/workflows/opencode-smoke.yml`
- `Makefile`
- `tool/ci/check_analyze_budget.sh`
- `tool/ci/check_coverage.sh`

---

## ADR-011: Unified Server Setup Wizard (Onboarding and Settings) (2026-02-19)

**Status**: Accepted

### Context

The app had no first-run experience; it opened directly to ChatPage with connection errors when no server was configured, leaving new users without guidance.

### Decision

Gate the main shell in `AppShellPage` via `Consumer2` checks on `serverProfiles` and `skipOnboardingWizard` flag. Introduce `OnboardingWizardPage` with a 3-step flow (Welcome, Server Setup, Ready). Persist the skip flag in `ExperienceSettings`. The wizard is also surfaced at the top of Server Settings as the canonical server setup entry point, consolidating the previously separate inline setup form into the same wizard flow used during onboarding.

### Rationale

- New users need guided setup to configure at least one server before using the app.
- Gating at the shell level ensures no partial UI is shown before configuration is complete.
- A persistent flag allows existing users to bypass the wizard entirely.

### Consequences

- ✅ New users see a guided setup flow that prevents unconfigured-state errors.
- ✅ Existing users are unaffected; the wizard is skipped when profiles already exist.
- ✅ "Reset app" in About allows returning to the wizard state for re-onboarding.
- ⚠ Adds a gating layer in `AppShellPage` that must stay synchronized with profile state.
- ✅ Server setup consolidated into a single wizard flow, reducing code duplication and ensuring consistent setup UX across first-run and settings contexts.
- ❌ The wizard flow is intentionally linear; non-linear onboarding is not supported.

### Key Files

- `lib/presentation/pages/app_shell_page.dart`
- `lib/presentation/pages/onboarding_wizard_page.dart`
- `lib/domain/entities/experience_settings.dart`
- `lib/presentation/providers/settings_provider.dart`
- `lib/presentation/pages/settings/sections/servers_settings_section.dart`

**Note** (commit `bd12170`): The wizard was unified to serve both first-run onboarding and settings-page server setup. The previous inline server setup form in `servers_settings_section.dart` was replaced with the wizard flow, consolidating 613 lines of duplicated setup logic.

---

## ADR-012: Material Symbols Migration via `material_symbols_icons` (2026-02-20)

**Status**: Accepted

### Context

The codebase used Flutter `Icons.*` references broadly, but feature requirements introduced symbols that are only available in Material Symbols (for example, panel-specific close icons). The project also needs broader icon coverage and a future-proof path aligned with Google's current design direction.

Related: historical `featM` workstream (commit `e05d2fb`).

### Decision

Standardize icon usage on `Symbols.*` from `material_symbols_icons` and migrate existing `Icons.*` references to symbol equivalents, keeping static symbol constants in code paths to preserve Flutter tree-shaking behavior.

### Rationale

- Material Symbols provides broader coverage than legacy Material Icons and unblocks missing-icon cases.
- The package tracks Material Symbols updates and aligns with the ecosystem direction, reducing migration risk later.
- Static references keep icon fonts optimizable during build, avoiding unnecessary asset growth from dynamic lookups.

### Consequences

- ✅ Access to the Material Symbols catalog and consistent icon language across mobile and desktop.
- ✅ Future-friendly alignment with Google's symbol-first direction for new UI work.
- ⚠ Naming adjustments are required (`Icons.*` to `Symbols.*`), including variant suffix differences in some cases.
- ⚠ Visual style parity must be reviewed case-by-case where Symbols metrics/appearance differ from previous Icons usage.
- ❌ Dynamic or computed icon indirection is intentionally discouraged to preserve static references and tree-shaking efficiency.

### Key Files

- `pubspec.yaml`
- `lib/`

---

## ADR-013: MD3 WindowSizeClass Responsive Breakpoint Strategy (2026-02-20)

**Status**: Accepted

### Context

The UI layer relied on hardcoded pixel breakpoints (e.g. `_isMobileViewport` checks against arbitrary widths) scattered across multiple widgets and pages. This made responsive behavior inconsistent and difficult to reason about, especially when distinguishing phone, tablet, and desktop layouts. The `featN` Material You revamp required a systematic approach aligned with MD3 guidelines.

Related: historical `featN` workstream.

### Decision

Introduce a `WindowSizeClass` enum with five tiers matching MD3 Window Size Classes: Compact (<600dp), Medium (600–839dp), Expanded (840–1199dp), Large (1200–1599dp), ExtraLarge (≥1600dp). Provide convenience getters (`isCompact`, `isAtLeastExpanded`, etc.) and use `WindowSizeClass.fromWidth()` as the single source of truth for responsive decisions. Replace all hardcoded breakpoint checks with `WindowSizeClass` queries.

Additionally, redefine the mobile-viewport guard: the previous `_isMobileViewport` (which only checked `isCompact`) was replaced with `!isAtLeastExpanded` to ensure mobile-oriented gestures and layouts also apply on Medium/tablet breakpoints, not just phone-sized screens.

### Rationale

- MD3 Window Size Classes are the canonical responsive framework for Material-based apps.
- A single enum centralizes all breakpoint logic, eliminating scattered magic numbers.
- The `!isAtLeastExpanded` guard correctly captures the intent: mobile gestures should work on any viewport smaller than desktop-class, including tablets in the Medium range.
- Convenience getters improve readability and reduce error-prone raw comparisons.

### Consequences

- ✅ Consistent responsive behavior across all UI surfaces via a single canonical breakpoint model.
- ✅ Mobile gesture/layout guard (`!isAtLeastExpanded`) correctly includes tablet/medium viewports.
- ✅ Aligns with MD3 specification, reducing drift as Material guidelines evolve.
- ⚠ All existing breakpoint checks must be migrated to `WindowSizeClass` queries.
- ❌ Arbitrary per-widget breakpoint overrides are intentionally discouraged; deviations must use `WindowSizeClass` tiers.

**Note** (commit `f9efd1b`): A RenderFlex overflow in the medium-breakpoint directory selector was fixed as a direct consequence of this breakpoint model — constrained Medium-width layouts require explicit flex/overflow handling that Compact and Expanded layouts did not expose.

### Key Files

- `lib/presentation/utils/window_size_class.dart`
- `lib/presentation/pages/chat_page.dart`
- `lib/presentation/pages/home_page.dart`
- `lib/presentation/pages/settings_page.dart`
- `lib/presentation/pages/chat_page/chat_page_file_explorer_controller.dart`
- `lib/presentation/widgets/chat_message_widget.dart`

---

## ADR-014: Centralized MD3 Design Tokens for Shapes and Brand Colors (2026-02-20)

**Status**: Accepted

### Context

Shape values (border radii) were scattered across 15+ widgets as magic `BorderRadius.circular(...)` literals with no consistent scale. Color seed selection for non-dynamic-color scenarios had no structured fallback. The `featN` Material You revamp required centralizing these design tokens to align with MD3 specifications.

Related: historical `featN` workstream.

### Decision

1. **AppShapes**: Introduce a centralized shape constants class implementing the MD3 shape scale — None (0), ExtraSmall (4), Small (8), Medium (12), Large (16), ExtraLarge (28), Full (999) — as static `BorderRadius` constants. Replace all scattered magic border-radius values with `AppShapes.*` references.

2. **BrandColor**: Introduce an enum providing 5 curated seed colors as a deterministic fallback palette when dynamic color (`DynamicColorBuilder`) is unavailable or disabled by the user.

3. **Touch target policy**: Global `materialTapTargetSize: MaterialTapTargetSize.padded` was evaluated and rejected because it caused cascading Row overflow issues in tight layouts. Touch target enforcement is scoped only to specific widgets that need it (e.g., model selector), rather than applied globally via theme.

### Rationale

- MD3 defines a canonical shape scale; centralizing it eliminates visual inconsistency and makes future scale adjustments atomic.
- A brand-color enum provides predictable theming when platform dynamic color is absent, without hardcoding hex values at call sites.
- Scoped tap-target enforcement avoids layout regressions while still meeting accessibility goals where they matter most.

### Consequences

- ✅ Single source of truth for shape tokens; changing the scale updates all surfaces atomically.
- ✅ Brand color fallback is explicit and testable, decoupled from dynamic color availability.
- ✅ Avoids global tap-target padding regressions in constrained layouts.
- ⚠ All existing `BorderRadius.circular(...)` literals must be migrated to `AppShapes.*` references.
- ⚠ Adding new shape tiers requires updating `AppShapes` and verifying downstream usage.
- ❌ Global `materialTapTargetSize: padded` is intentionally rejected; per-widget scoping is the accepted pattern.

**Note** (commit `f9efd1b`): Dynamic color availability detection was upgraded from a static platform heuristic (`_supportsDynamicColor()`) to runtime detection via `DynamicColorBuilder`, propagated through `SettingsProvider.dynamicColorAvailable`. As a consequence, the contrast slider is now disabled when dynamic color is active, since contrast adjustment only applies to `ColorScheme.fromSeed` (seed-based) themes.

### Key Files

- `lib/presentation/theme/app_shapes.dart`
- `lib/presentation/theme/brand_colors.dart`
- `lib/presentation/theme/app_theme.dart`
- `lib/presentation/pages/settings/sections/appearance_settings_section.dart`
- `lib/presentation/widgets/chat_input_widget.dart`
- `lib/presentation/widgets/chat_message_widget.dart`

---

## ADR-015: Platform-Specific Icon Asset Pipeline for Tray, Android Notifications, and macOS Launcher Masking (2026-02-20)

**Status**: Accepted

### Context

The app now relies on platform-specific icon constraints for desktop tray rendering and Android notification visibility. A single generic source icon does not produce consistent results across Linux/macOS/Windows tray surfaces, and Android status-bar notifications require a dedicated monochrome small icon resource. macOS launcher icons also need rounded-corner masking in generation to match expected platform appearance.

### Decision

Standardize `make icons` as the canonical image pipeline using ImageMagick to generate:

- OS-specific tray assets (`tray_icon_linux.png`, `tray_icon_macos_template.png`, `tray_icon_windows.ico`) from a shared monochrome master.
- Android notification small icons as `ic_stat_codewalk` in `android/app/src/main/res/drawable-*`.
- macOS launcher source with rounded-corner mask before generating app icon sizes.

Enforce runtime usage through platform services: Android notifications use `@drawable/ic_stat_codewalk` in `AndroidNotificationDetails`, and desktop tray service loads OS-specific tray assets.

### Rationale

- Platform-specific icon rendering rules differ and require explicit per-target outputs.
- A generated pipeline prevents manual asset drift and keeps outputs reproducible.
- Dedicated Android small-icon resources improve status-bar legibility and consistency.
- Rounded macOS launcher source aligns generated icons with native visual expectations.

### Consequences

- ✅ Predictable, reproducible icon generation for tray, notification, and launcher targets.
- ✅ Better notification icon clarity on Android via dedicated `ic_stat_codewalk` resources.
- ✅ Correct tray appearance per desktop OS using target-specific assets.
- ⚠ `make icons` now depends on ImageMagick availability in contributor/build environments.
- ❌ Ad hoc manual replacement of generated icon outputs is intentionally discouraged.

### Key Files

- `Makefile`
- `lib/presentation/services/notification_service.dart`
- `lib/presentation/services/desktop_tray_service_io.dart`
- `android/app/src/main/res/drawable-*/ic_stat_codewalk.png`
- `assets/images/tray_icon_*.png`, `assets/images/tray_icon_windows.ico`
- `assets/images/macos_appicon_source.png`

---

## ADR-016: Hybrid File-Backed Cache for Large Chat Payloads (2026-02-20, updated 2026-08-21)

**Status**: Accepted

**Related**: ADR-020 (Session-Level SWR Cache with Persisted LRU Snapshots), ADR-018 (Dedicated SSE Dio Instance)

### Context

CodeWalk caches session lists, last-session snapshots, and per-session message snapshots so project/session switching can restore a useful chat view before remote revalidation finishes. Payloads must stay scoped by server and project context, and the implementation must remain simple enough to preserve reliably across mobile and desktop targets.

The 2026-06-15 revision replaced the file-backed store with a SharedPreferences-only path. While that removed a stale abstraction, native IO targets (Windows, macOS, Linux, Android) hit the platform preference-store payload limits and suffered a measurable Windows/desktop performance regression when storing large chat payloads. Legacy snapshots from before that revision may also still be sitting in the preference store, acting as a latent compatibility risk that needs to be drained on first access.

Hot metadata paths have a separate performance and ordering risk: on Linux and Windows, the SharedPreferences plugin rewrites the whole preferences file synchronously for each `set*` or `remove`. Session-tab reconciliation can receive bursts of SSE-driven updates, and a delayed write can race an awaited load, cleanup, or provider disposal unless the pending state is flushed and ordered. Issue #152 establishes this as an anti-regression boundary for local persistence.

### Decision

Adopt a **hybrid file-backed cache** for chat payloads on native IO platforms, with SharedPreferences reserved for cache metadata, the existing SharedPreferences fallback when no file store exists, and proactive migration of any legacy large payload out of SharedPreferences into the file-backed store.

1. **File-backed store on all native IO platforms** — re-enable `ChatCachePayloadStore` (and the `_readLargeCachePayload` / `_writeLargeCachePayload` helpers) for **every** native IO target — Windows, macOS, Linux, and Android. The store writes payload bytes to app support storage under the same server/context-scoped key scheme used by `AppLocalDataSource`. The fix is intentionally not Android-only: scoping file-backed storage to a single platform would re-introduce the same regression on the others.
2. **SharedPreferences metadata only** — keep snapshot timestamps, LRU lists, and other small cache metadata in `SharedPreferences`. These values are small, rarely change, and ride the existing preference-store infrastructure.
3. **No-file-store fallback** — on targets without a `ChatCachePayloadStore` implementation, the helpers keep the existing SharedPreferences read/write fallback. This preserves current web/test behavior while the Windows/desktop fix moves native IO payloads out of the preference store.
4. **Best-effort migration of known large-payload preference keys** — at the start of `loadSessions()`, schedule a background sweep of `SharedPreferences` entries matching the known large-payload key families (`cached_sessions*`, `last_session_snapshot*`, `session_messages_snapshot::*`, defined by `AppConstants.cachedSessionsKey`, `lastSessionSnapshotKey`, and `sessionMessagesSnapshotKey`). The read path returns a legacy preference payload immediately, treats it as the newest source when a file-backed copy also exists, and queues the file write/preference removal in the background. Per-key mutation queues prevent background migration from overwriting newer cache writes; a per-process in-memory set (`_migratedLargeCacheKeys`) tracks keys cleared during the current run. There is no versioned persisted migration marker.
5. **Conditional export boundary** — the file-backed store is exposed via the existing conditional export pattern (`chat_cache_payload_store_io.dart` / `chat_cache_payload_store_stub.dart`) so web builds stay green without runtime platform checks.
6. **Guard hot-path metadata writes (issue #152)** — `AppLocalDataSource` routes `setString`, `setInt`, `setBool`, and `remove` through `_GuardedSharedPreferences`. Equality/existence checks return before calling the plugin for no-op operations. Any new metadata persistence must use the same guard or an equivalent guard at its storage boundary.
7. **Coalesce bursty metadata with explicit ordering** — session-tab state remains server-scoped under `session_tabs_state::<serverId>`. `ChatProvider` uses a trailing 750 ms debounce with latest-wins pending payloads, serializes writes per server, explicitly flushes before awaited tab-load/context-cleanup paths, and drains pending state into the write queue during provider disposal. Any future debounced metadata persistence must preserve equivalent flush and ordering guarantees.
8. **Keep write instrumentation opt-in and lazy** — the `shared_preferences_write` performance task is invoked through `AppLogger.runPerformanceTask`, and UTF-8 byte sizing is evaluated only while performance logging is enabled.
9. **Lifecycle boundaries must flush coalesced state** — pending debounced payloads are dequeued and enqueued when the app backgrounds (`flushAllSessionTabsPersistence` from `didChangeAppLifecycleState`). Enqueue-all precedes awaiting completion so one slow server write cannot expose other servers' state to process death.
10. **Retried writes require ordering guards** — failed coalesced writes are re-staged only under a per-server generation guard (retry allowed solely when no newer payload was staged or queued), preventing a stale retry from overwriting newer persisted state; completed queue entries are removed under an identity check.

**Update** (2026-08-21, commits `249eea77..8e0f6140`, v1.213.0): Rules 9–10 harden debounced session-tab persistence against process death on backgrounding (rule 9) and stale-retry overwrites of newer persisted state (rule 10).

**Update** (2026-09-07, commits `1678f033..a49d2556`): composer selection state (provider/model/agent, recent models, usage counts, per-model variant map, per-agent memory, session overrides) is persisted as one coalesced `selection_blob_v1` payload through the same hybrid file-backed store instead of 8 sequential `SharedPreferences` writes, eliminating whole-prefs-file rewrite storms on the desktop interaction frame. Frozen schedule-time snapshots preserve scope identity across context switches, per-scope versions plus latest-wins supersede/skip rules prevent stale overwrites, immediate retries are bounded with disposal guard, and the remote `/config` sync runs write-behind. Legacy per-field keys are drained best-effort after the first blob write and remain read fallbacks until then.

**Update** (2026-09-10, commits `dbb37f4f`, `76b8c959`, `140f41f1`): startup-OOM hardening. A ~140MB string in SharedPreferences crossed `StandardMessageCodec.encodeMessage` on every launch (foreground + WorkManager), OOMing the engine where Dart cannot catch; proven by on-device forensics (dropbox stacks, dexdump IDs codec + shared_preferences plugin). Decisions: (1) `CodeWalkApplication` purges oversized legacy cache keys natively in `Application.onCreate` before any Flutter engine (covers all processes); manifest `android:name=.CodeWalkApplication`. (2) Shared size policy `ChatCachePayloadLimits`: 2MB payload ceiling, 1MB prefs-fallback ceiling, 2M-char (~4MB) aggregate memory budget with 512K-char per-entry bypass; oversized snapshots dropped and regenerated via SWR; selection blobs preserve legacy fallback on refusal. (3) Provider preflights skip oversized snapshot/blob writes (BEHAVIOR window intact). (4) 10MB bounded clipboard reads in `MainActivity`. Poisoned installs self-heal on next update with no wipe; no server/ADR-023 impact.

**Update** (2026-09-10, v1.229.1): follow-up after the first hardening shipped in 1.229.0 — a ~76MB base64 attachment in a composer draft (`session_composer_draft::*`) was outside the cured families and kept crashing startup in background workers. (1) `session_composer_draft` joins both large-payload key lists: Dart `_isLargeCachePayloadPreferenceKey` and the Kotlin `CodeWalkApplication.LARGE_KEY_BASES`; drafts now persist through the hybrid file-backed store (`getSessionComposerDraftJson` / `saveSessionComposerDraftJson`) under the shared 2MB payload ceiling, so a large draft can no longer poison SharedPreferences. (2) The pre-existing `AppConstants.maxFileSize` (10MB) is now enforced in the attachment pipeline (`composerFileFromBytes` for pasted/dropped files and `_resolveAttachmentUrl` for picked files) — it had never been applied, which allowed the 76MB data URL draft. (3) The native cure now logs a scan summary (`entries/candidates/quarantined`) on every process start so logcat silence is distinguishable from a skipped scan.

**Update** (2026-09-11, v1.230.0): device-verified root cause follow-up. Provider catalog caches (16 scopes, ~4.7MB each, ~75MB total) were written directly to SharedPreferences; the startup `getAll` encode OOM'ed. `provider_catalog_cache` now joins both large-payload key lists and catalog get/save routes through the capped hybrid store (oversized catalogs dropped and refetched). `canned_answers` (user data) also routes through the hybrid store under the same ceiling. The native cure additionally quarantines ANY String above 2MB in `FlutterSharedPreferences` regardless of key family (logging key + length, never values); known families keep per-family ceilings (2MB for draft/user-data families, 1MB for regenerable caches). `_GuardedSharedPreferences.setString` now refuses any value above the payload ceiling, making the no-oversized-prefs invariant platform-independent; the legacy migration only removes the preference copy after the file store actually holds the value. Verified on device: boot A quarantined the poisoned catalog, boot B scanned clean, app stayed alive with no OOM.

This is an addendum to ADR-016, which owns the local persistence boundary. ADR-020 remains the related session-level SWR consumer of these helpers; it does not need a duplicate decision or a new ADR.

### Rationale

- Large chat payloads exceed the practical limit of every native platform's preference store and were the root cause of the Windows/desktop regression; restoring the file-backed store resolves this without changing the cache contract.
- Re-enabling file-backed storage on **all** native IO platforms — not Android only — matches the original architecture and ensures the fix is portable; isolating it to a single platform would have left the regression live on the others.
- Keeping small metadata in `SharedPreferences` preserves the contract that cache state is durable across app restarts and avoids file I/O on every read for the hot path.
- The no-file-store fallback keeps the code path uniform without breaking web builds or tests that inject no store; the Windows regression is addressed by ensuring all native IO targets have a real file-backed store.
- Best-effort background migration of the known large-payload key families out of `SharedPreferences` prevents the preference store from staying bloated by oversized entries written before the fix without blocking the first cache restore on Windows; the read path treats any residual `SharedPreferences` copy as newer than file-backed data and queues it for draining.
- Generic equality/existence guards prevent redundant whole-preferences-file rewrites on hot paths without changing the public local-data-source contract.
- Trailing latest-wins coalescing bounds burst cost while per-server queues and explicit flushes prevent a delayed write from being overtaken by an awaited read or cleanup operation.
- Lazy, opt-in instrumentation preserves the diagnostic signal when requested without computing payload sizes or creating performance-task overhead when logging is disabled.
- Lifecycle-boundary flushes ensure coalesced state survives process death: enqueue-all before awaiting keeps per-server write latency from serializing exposure of other servers' persisted state.
- Generation-guarded retries prevent a stale failed write from overwriting newer persisted state, preserving latest-wins semantics across failure paths.
- Keeping this rule in ADR-016 avoids duplicating the persistence boundary in ADR-020 or creating a separate ADR for an implementation constraint that applies to the same storage decision.

### Consequences

- ✅ Windows/desktop performance regression is resolved by moving large payloads off the preference store on all native IO platforms.
- ✅ The cache contract (server/context-scoped keys, metadata layout) is unchanged; only the payload backend becomes hybrid.
- ✅ Legacy chat payloads under the known large-payload keys (`cached_sessions*`, `last_session_snapshot*`, `session_messages_snapshot::*`) are drained from `SharedPreferences` in the background after `loadSessions()` starts, preventing silent loss and preference-store bloat without blocking the first restore; residual `SharedPreferences` copies win over file-backed copies and are migrated forward.
- ✅ Web/test configurations without a file store keep the existing SharedPreferences fallback semantics.
- ✅ No-op SharedPreferences metadata writes are skipped, and bursty session-tab updates are coalesced without losing the latest server-scoped state.
- ✅ Explicit flushes and per-server ordering preserve persistence visibility across awaited load/cleanup paths; provider disposal drains pending state into the same ordered write queue.
- ✅ App-backgrounding flushes coalesced session-tab state before process death can drop it, and generation-guarded retries prevent stale writes from overwriting newer persisted state (2026-08-21 hardening).
- ✅ The change is client-local persistence only: it does not change the OpenCode wire protocol, server event semantics, documented visual behavior, or ADR-023 compatibility.
- ⚠ Debouncing intentionally delays ordinary session-tab persistence by up to 750 ms; lifecycle boundaries must flush before relying on the durable value.
- ✅ Session-id persistence on session switch is write-behind with lifecycle flush (same rule as project switching above): the tap never awaits storage; in-memory `_currentSession` stays the read authority and the per-scope queue preserves write order.
- ✅ Oversized regenerable provider-catalog legacies that the file store refuses are drained from SharedPreferences instead of kept: the server refetches them on next miss, and keeping multi-MB strings poisons every prefs rewrite.
- ⚠ Future metadata persistence must use the guarded/coalesced boundary rather than introducing an unguarded direct SharedPreferences hot path.
- ⚠ Requires the conditional import boundary (`ChatCachePayloadStore` IO vs. stub) to keep web builds green — same pattern already used by the Tailscale adapter (ADR-036) and the SSE adapter (ADR-018).
- ⚠ The migration key list is explicit; adding a new large-payload key family requires updating BOTH `_isLargeCachePayloadPreferenceKey` and the Kotlin `LARGE_KEY_BASES` list so the Dart sweep and the native pre-engine purge stay complete.
- ❌ Web can still persist large chat snapshots through its preference fallback; a true web no-store or IndexedDB-backed cache is a separate decision.
- ❌ Direct SharedPreferences consumers outside this boundary are not automatically coalesced; if they become hot-path metadata persistence, they must adopt an equivalent guard and ordering policy.

### Key Files

- `lib/data/datasources/app_local_datasource.dart` — `_GuardedSharedPreferences`, `AppLocalDataSourceImpl`
- `lib/data/datasources/app_local_datasource_storage_helpers.dart` — large-payload file-store/fallback helpers
- `lib/data/cache/chat_cache_payload_store_io.dart` — file-backed store implementation for native IO targets
- `lib/data/cache/chat_cache_payload_store_stub.dart` — no-file-store fallback for web/tests
- `lib/data/cache/chat_cache_payload_store_base.dart` — `ChatCachePayloadLimits` shared size policy
- `lib/presentation/providers/chat_provider.dart` — per-server debounce state and `dispose`
- `lib/presentation/providers/chat_provider/chat_provider_session_tab_ops.dart` — `_scheduleSessionTabsPersistence`, `flushSessionTabsPersistence`, `_enqueueSessionTabsPersistenceOperation`
- `lib/core/logging/app_logger.dart` — `runPerformanceTask`
- `test/unit/datasources/app_local_datasource_impl_test.dart`
- `test/unit/providers/chat_provider_session_tabs_test.dart` — burst coalescing coverage
- `android/app/src/main/kotlin/com/verseles/codewalk/CodeWalkApplication.kt` — native pre-engine purge of oversized cache keys
- `android/app/src/main/kotlin/com/verseles/codewalk/MainActivity.kt` — bounded clipboard reads

---

## ADR-017: Android Foreground Service for Reliable Background Monitoring (2026-02-20, updated 2026-08-21)

**Status**: Accepted

### Context

Android aggressively kills background processes and restricts background execution. The app's background alert monitoring requires a reliable mechanism to survive Android process management and deliver timely notifications even when the app is not in the foreground.

### Decision

Implement a native Kotlin foreground service (`CodeWalkForegroundService`) with `START_STICKY` restart policy, bridged to Dart via `MethodChannel('codewalk/system')`. The Dart-side orchestrator (`AndroidForegroundMonitorService`) provides idempotent `sync()` calls that always invoke the native bridge without count-based deduplication, ensuring the service is restarted if Android killed it while Dart statics were stale. The service uses a dedicated low-priority notification channel (`codewalk_background_monitor_v2`, `IMPORTANCE_MIN`) for the persistent monitoring notification, separate from the alert notification channel which uses default importance for audible alerts.

**Update** (2026-08-21, commits `249eea77..8e0f6140`, v1.213.0) — anti-regression boundary: v1.199–v1.212 shipped a regression where the app stopped `CodeWalkForegroundService` on backgrounding (immediately in paused mode, or after the 3-minute mobile-hold expired). Without the FGS the process became a cached process and aggressive Android/OEM process management killed it within seconds-to-minutes; users saw the app restart from scratch every time they switched windows and returned.

**Rule (anti-regression boundary)**: While Android background alerts are enabled and the app is backgrounded, the foreground monitor service MUST keep running so the process retains foreground-service priority. Do not stop the FGS as a battery optimization while alerts are enabled. Paused mode and mobile-hold expiry must re-run the foreground policy (`_applyForegroundPolicy`) instead of unconditionally disabling the monitor; the policy decides enabled/disabled from `shouldRunAndroidBackgroundAlerts`. The service stops only when:

- The app returns to foreground (mode = active).
- Background alerts are disabled (`_syncAndroidBackgroundAlertRuntime`).
- Cellular Data Saver disables background network.

The persistent `IMPORTANCE_MIN` notification staying visible during backgrounding with alerts enabled is intentional, documented UX (see BEHAVIOR.md), not a bug.

### Rationale

- `START_STICKY` ensures Android restarts the service after process death, maintaining monitoring continuity.
- Idempotent sync (always calling the native bridge) avoids stale Dart state from masking a killed native service.
- A dedicated low-priority notification channel keeps the mandatory foreground notification silent and non-intrusive.
- Separate alert and monitor channels allow users to configure notification preferences independently.
- `@Volatile` on the companion `instance` field ensures thread-safe access from the MethodChannel handler.

### Consequences

- ✅ Background monitoring survives Android process management via `START_STICKY`.
- ✅ Idempotent sync prevents stale-state gaps between Dart and native service lifecycle.
- ✅ Silent monitor notification with separate alert channel preserves notification UX quality.
- ✅ Foreground policy (`_applyForegroundPolicy`) keeps the FGS alive while background alerts are enabled, preserving foreground-service priority against OEM process management (2026-08-21 anti-regression rule).
- ⚠ Requires maintaining native Kotlin code alongside the Dart implementation.
- ⚠ `START_STICKY` restart is not guaranteed on all OEM Android variants with aggressive battery optimization.
- ⚠ Lifecycle changes (paused mode, mobile-hold expiry) must route through the foreground policy, never unconditionally stop the monitor — see the anti-regression boundary in Decision.
- ❌ The foreground notification is mandatory while monitoring is active (Android OS requirement); it remains visible while backgrounding with alerts enabled by design (documented in BEHAVIOR.md).

### Key Files

- `android/app/src/main/kotlin/com/verseles/codewalk/CodeWalkForegroundService.kt`
- `lib/presentation/services/android_foreground_monitor_service.dart`
- `lib/presentation/services/android_background_alert_worker.dart`
- `lib/presentation/pages/chat_page/chat_page_lifecycle.dart`
- `lib/presentation/providers/settings_provider.dart`

---

## ADR-018: Dedicated SSE Dio Instance for Connection Pool Isolation (2026-02-22)

**Status**: Accepted

**Related**: ADR-003 (Realtime-First Sync Lifecycle)

### Context

The shared Dio singleton's HTTP connection pool on Android drops per-send SSE long-lived connections when `selectSession` triggers regular HTTP requests (`loadMessages`, selection sync). The Android HTTP client aggressively reuses TCP connections; when the shared pool needs a connection for a regular request, it closes the least-recently-used connection — which is the SSE stream. The server detects the disconnection and sends `MessageAbortedError`, causing a false abort visible to the user.

Confirmed via `curl` that the server does NOT abort concurrent sessions when SSE connections stay alive — the problem is 100% client-side connection pool eviction.

### Decision

Create a second Dio instance (`_sseDio`) in `DioClient` with its own `IOHttpClientAdapter` and `HttpClient`, dedicated exclusively to SSE streams. Use conditional imports (`dio_sse_adapter.dart` → `dio_sse_adapter_io.dart` / `dio_sse_adapter_stub.dart`) for IO/web platform compatibility. The SSE `HttpClient` is configured with `idleTimeout: 2h` and `maxConnectionsPerHost: 4`.

`ChatRemoteDataSourceImpl` accepts an optional `sseDio` parameter with fallback to the regular `dio` (for tests and web). Provider-level SSE connections (`/event`, `/global/event`) route through `sseDio`. `baseUrl` and auth configuration are mirrored to both Dio instances in `updateBaseUrl()`, `setBasicAuth()`, and `clearAuth()`.

**Update (commit `61934e9`)**: Per-send SSE connections were removed entirely from the `prompt_async` path. The server monitors per-send SSE connections and aborts the AI agent when it detects disconnection (e.g. half-open TCP after background resume). Without per-send SSE, `prompt_async` processes fully async — message delivery relies on immediate polling (`startFallbackCompletionWatch` with zero delay) plus provider-level SSE. Some recent servers (e.g., OpenChamber or newer OpenCode builds) may return the completed assistant payload directly in the `200 OK` response; CodeWalk accepts this authoritative payload immediately, bypassing the fallback polling path. The dedicated SSE Dio remains in use for provider-level SSE streams.

### Rationale

- A separate `HttpClient` with its own connection pool eliminates TCP connection contention between regular HTTP requests and long-lived SSE streams entirely.
- Conditional imports provide a no-op stub on web where browsers manage connections natively.
- Optional `sseDio` injection maintains backward compatibility with all existing tests without requiring mock changes.
- Mirroring auth/baseUrl in both instances keeps configuration synchronized without requiring a shared interceptor chain.

### Consequences

- ✅ Eliminates false abort on concurrent session switch caused by connection pool eviction.
- ✅ SSE streams are never evicted by regular HTTP requests competing for connections.
- ✅ Eliminates server-side abort triggered by dead per-send SSE connections after background resume.
- ✅ Web platform is unaffected (no-op stub; browser manages connections natively).
- ⚠ Two Dio instances must stay synchronized for `baseUrl` and auth changes — all config methods in `DioClient` must update both.
- ⚠ No `dispose()` exists for either Dio instance; acceptable since `DioClient` is a `registerLazySingleton` with app-lifetime scope.
- ✅ Selection sync deferral during abort suppression eliminates server-side Instance disposal during active multi-step processing.
- ⚠ The 8s abort suppression window must be longer than typical inter-step gaps; very long tool executions may need the SSE busy-status fallback.
- ❌ Slightly higher memory footprint from the second connection pool (negligible for mobile/desktop).

**Note**: The app's selection sync (`PATCH /config`) triggers `Config.update()` on the OpenCode server, which calls `Instance.dispose()`. Instance disposal runs cleanup handlers that abort ALL active session `AbortController`s — killing any multi-step processing in progress. This was the root cause of false aborts on complex prompts (tool-calls with multiple steps). Fix: defer selection sync during the 8-second abort suppression window post-send, so `PATCH /config` never arrives while the server is still processing multi-step loops. After the window, the existing `hasBusyStatus` check (based on SSE session status) prevents premature sync. See ADR-019 for the full decision on config-mutating call deferral.

### Key Files

- `lib/core/network/dio_client.dart`
- `lib/core/network/dio_sse_adapter.dart`
- `lib/core/network/dio_sse_adapter_io.dart`
- `lib/core/network/dio_sse_adapter_stub.dart`
- `lib/data/datasources/chat_remote_datasource.dart`
- `lib/core/di/injection_container.dart`

---

## ADR-019: Defer Config-Mutating API Calls During Active Server Processing (2026-02-22)

**Status**: Accepted

**Related**: ADR-018 (Dedicated SSE Dio Instance), ADR-003 (Realtime-First Sync Lifecycle)

### Context

The app syncs user selections (model, provider, system prompt) to the OpenCode server via `PATCH /config`. On the server side, `Config.update()` calls `Instance.dispose()`, which runs cleanup handlers that abort ALL active session `AbortController`s. When the user sends a complex prompt that triggers multi-step processing (tool-calls with multiple steps), a selection sync fired during processing would kill the in-flight session — causing false aborts that appeared as server-side failures but were actually client-initiated lifecycle disruption.

This was confirmed as the root cause of false aborts on complex prompts: the client's selection sync arrived while the server was between tool-call steps, triggering Instance disposal and aborting the entire session.

### Decision

Defer all config-mutating API calls (`PATCH /config`) during the post-send abort suppression window (8 seconds). The deferral uses two complementary guards:

1. **Abort suppression window (time-based)**: For the first 8 seconds after `prompt_async` send, selection sync is suppressed entirely. This covers the critical startup phase where SSE session status may not yet reflect "busy" state.
2. **SSE busy-status check (state-based)**: After the 8s window expires, the existing `hasBusyStatus` check (derived from SSE session status events) prevents sync while the server reports an active session. This covers long-running tool executions that extend beyond the initial window.

Selection changes made during suppression are not lost — they are applied on the next eligible sync cycle once both guards clear.

### Rationale

- `PATCH /config` is the only client-initiated API call that triggers server-side `Instance.dispose()`, making it the sole vector for client-caused session abortion.
- The 8s time-based guard is necessary because SSE status events have propagation delay — the server may be processing before the client receives a "busy" status update.
- The state-based `hasBusyStatus` fallback ensures protection extends beyond the fixed window for long-running operations.
- Two-layer deferral (time + state) provides defense-in-depth without requiring server-side changes.

### Consequences

- ✅ Eliminates client-caused false aborts during multi-step server processing (tool-calls, complex prompts).
- ✅ Selection changes are preserved and applied after processing completes — no user input is lost.
- ✅ No server-side changes required; fix is entirely client-side.
- ⚠ The 8s abort suppression window must be longer than typical inter-step gaps; if the server takes longer than 8s between steps AND SSE status has not yet propagated, a race condition is theoretically possible (mitigated by the SSE busy-status fallback).
- ⚠ Selection sync latency increases by up to 8s after sending a prompt — user sees the old selection on the server briefly.
- ❌ Immediate selection sync during active processing is intentionally prohibited; this is a correctness tradeoff over responsiveness.

### Key Files

- `lib/presentation/providers/chat_provider/chat_provider_send_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_realtime_ops.dart`
- `lib/data/datasources/chat_remote_datasource.dart`

---

## ADR-020: Session-Level SWR Cache with Persisted LRU Snapshots (2026-02-26)

**Status**: Accepted

**Related**: ADR-016 (Hybrid File-Backed Cache), ADR-003 (Realtime-First Sync Lifecycle)

### Context

Long conversations were reloading from scratch on every session switch. The provider cleared `_messages` before loading remote data, so switching to a large session frequently showed a blank/loading state and caused perceived stutter. Existing durable cache only restored a single "last session snapshot", which did not help when moving between multiple active sessions.

The "project-switch fast cache-first SWR path" (commits `f432a33`, `facd736`) optimizes the workspace transition by allowing immediate UI restoration from the per-session cache while revalidation occurs in the background.

Server APIs currently expose full message list reads (with optional `limit`) and single-message fetch, but no dedicated delta cursor/etag endpoint for historical chat synchronization.

### Decision

Adopt a cache-first SWR policy per session:

1. Add an in-memory per-session LRU message cache in `ChatProvider` (20 entries).
2. Persist recent per-session message snapshots through ADR-016 local storage helpers plus SharedPreferences metadata for recency and timestamps.
3. On `selectSession`, restore cached messages immediately when available and trigger background `loadMessages(...preserveVisibleState: true)` revalidation.
4. Project Switch Fast-Path: During workspace/project transitions (`serverId::directory`), prioritize restoring the last known session snapshot for that context from cache immediately, bypassing the full "loading" state if valid data exists.
5. Defer non-current session message payloads — full message bodies, diffs, and todos from SSE are NOT fetched or applied for non-current sessions. While a session is non-current, the realtime stream is scoped to summarized status and alertable event categories only (see ADR-003); full message payload work is deferred until the session becomes current again, at which point the cache-first SWR restore (point 3) and active revalidation take over.
6. Virtual History Loading: Implement top-scroll pagination by plumbing optional `limit` through the message read stack and adding a `loadOlderMessages()` flow. The UI maintains scroll anchor position across history injections to prevent layout shifts.

### Rationale

- Cache-first restore removes unnecessary blank reloads for recently visited long sessions.
- SWR keeps correctness by still revalidating against server state.
- Project-switch fast-path specifically targets the latency-sensitive workspace transition, where waiting for network before showing *any* chat history creates high friction.
- Per-session persistence extends ADR-016 beyond one snapshot and keeps cache useful across app restarts.
- Deferring non-current session message work keeps background contexts cheap to track; freshness for non-current sessions comes from alertable/summarized status only, with full reconciliation deferred to the next SWR restore on session re-entry (ADR-003 owns the event-scope policy).
- Top-scroll pagination enables browsing long histories without high initial memory/latency costs.
- Anchor restoration ensures a smooth reading experience when prepending messages.

### Consequences

- ✅ Session switching is significantly faster and more stable for long conversations.
- ✅ Background revalidation keeps data fresh without forcing full UI reset.
- ✅ Cache durability now covers multiple recent sessions, not only the last one.
- ✅ Support for seamless top-scroll pagination with stable scroll anchoring.
- ✅ Workspace transitions (project switches) feel instantaneous when cached session data exists.
- ⚠ Cache metadata/key management is more complex (LRU list + per-session timestamps).
- ⚠ Scroll anchor restoration logic adds complexity to the ChatPage list controller.
- ❌ No true server-side delta endpoint yet; full-fetch fallback remains necessary for correctness.

**Note** (issue #83): Per-session event-scope policy interaction — re-entering a session restores the persisted snapshot immediately (cache-first SWR) and reconciles against the server through active revalidation. While a session is non-current, the realtime stream feeds only summarized status and alertable event categories (permission/question v1/v2, `session.error`, `session.idle` / final completion); full message payloads, diffs, and todos are deferred until the session becomes current again, at which point this SWR path takes over. See ADR-003 for the full event-scope policy.

**Note** (issue #160): Virtual History Loading refinement (commit `0c70d0e8`) — decision point 6 is refined under the same official-API ceiling (`limit`-only tail reads, no cursor). Cold open of any session now fetches only a sentinel probe of the newest ~50 messages (window+1) instead of full history, with the extra message making `hasMoreOldMessages` exact at/below the window; top-reach pagination requests resident+chunk(50)+1 and prepends only the slice strictly older than the oldest resident message, falling back to the existing reconciliation merge on anchor miss; unbounded correctness-recovery fetches commit at most the newest 500 resident messages with `hasMoreOldMessages=true` when truncated. Per-session LRU entries and persisted snapshots are capped to the newest initial window (~50 plus pending optimistic messages), and legacy oversized snapshots are bounded on read. The SWR delta tail stays at 200 with unchanged semantics — it may top the resident window up to that tail after revalidation — preserving the delta-tail fallback correctness guarantee; jump-to-first pulls exactly one archived chunk and lands on the new top.

### Key Files

- `lib/presentation/providers/chat_provider.dart`
- `lib/presentation/providers/chat_provider/chat_provider_cache_persistence_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_helpers.dart`
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_session_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_global_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_message_merge_ops.dart`
- `lib/presentation/pages/chat_page/chat_page_scroll_coordinator.dart`
- `lib/data/datasources/app_local_datasource.dart`
- `lib/data/datasources/chat_remote_datasource.dart`
- `lib/domain/usecases/get_chat_messages.dart`
- `lib/presentation/providers/chat_provider/chat_provider_context_state_ops.dart`

---

## ADR-021: Context-Scoped Draft State for Project-Switch SWR (2026-02-28)

**Status**: Accepted

**Related**: ADR-002 (Context Isolation), ADR-020 (Session-Level SWR Cache)

### Context

After adopting draft-first New Chat with lazy session bootstrap, project-switch fast-path (`waitForRevalidation: false`) could carry draft-only state into another `serverId::directory` context. In this leaked state, `loadLastSession()` could incorrectly short-circuit for the target context, leaving it in an empty draft flow instead of restoring that context's session/snapshot via SWR.

### Decision

Treat draft-related composer/session bootstrap state as context-scoped snapshot data:

1. `_ChatContextSnapshot` now includes `isNewChatDraftActive`, `activeSendDraft`, and `rejectedDraft`.
2. `_storeCurrentContextSnapshot()` persists this draft state per active context key.
3. `_restoreContextSnapshot()` restores draft state for known contexts and resets to non-draft for new contexts.
4. `_switchContext()` clears transient `_lazySessionBootstrapTask` to avoid in-flight bootstrap futures crossing context boundaries.
5. `createNewSession()` guards against post-await context changes and discards stale results from old contexts.

### Rationale

- Project scope in CodeWalk is `serverId::directory`; draft state must follow the same isolation boundary as sessions and selections.
- Fast project switching must remain cache-first and non-blocking without letting ephemeral draft flags block target-context restore.
- Async session bootstrap must not write stale results after a context switch.

### Consequences

- ✅ Prevents cross-project draft leakage during fast project switches.
- ✅ Preserves draft-first UX inside the originating context while restoring normal SWR behavior in other contexts.
- ✅ Adds regression coverage for project-switch + draft round-trip behavior.
- ⚠ Snapshot payload grows slightly with draft-related fields.
- ❌ Draft bootstrap tasks are intentionally not resumed across context switches.

### Key Files

- `lib/presentation/providers/chat_provider_types_part.dart`
- `lib/presentation/providers/chat_provider/chat_provider_preference_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_session_ops.dart`
- `lib/presentation/providers/chat_provider.dart`
- `test/unit/providers/chat_provider_project_test.dart`

---

## ADR-022: Unified Project Context Controls with Sidebar Session Previews (2026-03-01)

**Status**: Accepted

**Related**: ADR-002 (Context Isolation), ADR-020 (Session-Level SWR Cache), ADR-021 (Context-Scoped Draft State)

### Context

Project context controls and conversations navigation were split across separate UI surfaces (project selector in the app bar and sessions in the sidebar). This separation increased navigation friction, especially on mobile. Users needed a unified navigation point that keeps project switching and conversation access together while preserving strict context isolation.

### Decision

1. Merge project context controls into the conversations sidebar for both mobile drawer and desktop sidebar layouts.
2. Add per-project conversation previews in the sidebar using active context sessions plus cached snapshots from previously visited contexts.
3. Keep session ownership and active state strictly scoped by `serverId::scopeId`; selecting a conversation from another project always triggers context switch first.
4. Reuse existing context-switch fast path and background revalidation strategy; no change to server API contracts.

### Rationale

- A single navigation surface reduces context-switch cognitive overhead.
- Snapshot-backed previews improve perceived speed when moving between projects.
- Preserving `serverId::scopeId` ownership avoids cross-project state leakage and protects existing invariants.
- Reusing existing SWR/cache behavior minimizes migration risk.

### Consequences

- ✅ Faster project/session navigation from one sidebar workflow.
- ✅ Better mobile/desktop consistency for context controls.
- ✅ No architectural break in context isolation semantics.
- ⚠ Sidebar UI/state management becomes more complex (project rows + previews + actions).
- ⚠ Preview availability depends on existing snapshots for non-active contexts.

### Key Files

- `lib/presentation/pages/chat_page/chat_page_scaffold.dart`
- `lib/presentation/providers/chat_provider.dart`
- `lib/presentation/pages/chat_page/chat_page_workspace_controller.dart`
- `test/widget/chat_page_test.dart`

---

## ADR-023: Official OpenCode Contract-First Compatibility Policy (2026-03-02)

**Status**: Accepted

**Implementation-line scope (2026-10-04):** ADR-023 remains the accepted contract-first principle for both v1 and authored v2, and continues to govern the retained legacy implementation on `main`. Its v1-specific routes and invariants—including `local_user_*`, `prompt_async`, `/provider.connected`, and legacy realtime/SSE behavior—apply only to v1/retained legacy paths; they are not v2 constraints. Authored v2 follows ADR-058 and the versioned `ai-docs-for-opencode-v2/opencode_v2_*.md` anchors. EXC-001 remains accepted historical v1 behavior and is superseded only for authored v2 by ADR-059, which records the default-on exception and the native one-time approval mechanism.

### Context

CodeWalk's behavior must stay synchronized with official OpenCode server API and event semantics to prevent regressions and fragmentation. Lifecycle drift in areas like `prompt_async`, session state (`idle`/`busy`), and configuration mutation timing often causes subtle bugs that are difficult to debug when the client deviates from standard server expectations.

### Decision

1. **Contract First**: CodeWalk must follow official OpenCode server API/event semantics as the primary development constraint.
2. **Core Compatibility**: Client behavior must remain compatible with official OpenCode CLI and Web for core chat lifecycle semantics before adding app-specific behavior.
3. **Explicit Divergence**: Any intentional divergence from official semantics requires an explicit ADR exception including rationale, risk analysis, feature flag/rollback plan, and comprehensive tests.
4. **CI Enforcement**: Contract-breaking changes must be blocked in CI (hard fail) unless a documented ADR exception is approved.
5. **Evolution Policy**: Prefer additive and non-breaking evolution of the contract. Any removals or breaking semantic changes require a coordinated migration plan.

### Rationale

- **Regression Prevention**: Standardizing on the official contract reduces regressions caused by client/server lifecycle drift (e.g., `prompt_async` handling, session status transitions).
- **Ecosystem Alignment**: Ensures CodeWalk remains a first-class citizen in the OpenCode ecosystem, supporting features like cross-client session continuity.
- **Predictability**: Developers can rely on documented server behavior instead of guessing app-specific side effects.
- **Stability**: Hard-failing CI for contract breaks prevents accidental drift in high-velocity development.

### Consequences

- ✅ Significantly reduces regressions stemming from client-side lifecycle assumptions.
- ✅ Ensures long-term compatibility with official OpenCode server updates.
- ✅ Simplifies debugging by aligning client state transitions with server-authoritative events.
- ⚠️ May introduce friction when implementing app-specific optimizations that require non-standard API usage.
- ❌ Increases maintenance overhead for contract validation and CI enforcement.

### Reference Sources

These references are the first source of truth before implementing client behavior changes.

- **Local Docs**:
  - `ai-docs/opencode_server.md`
  - `ai-docs/opencode_web.md`
  - `ai-docs/opencode_models.md`

  **Implementation-line scope (2026-10-17):** From 2026-10-17, by owner decision, the OpenCode v1 documentation anchors `ai-docs/opencode_server.md`, `ai-docs/opencode_web.md`, and `ai-docs/opencode_models.md` live on the `v1` branch and are no longer present on `main`; ADR-023's contract-first principle is unchanged, and v1 maintenance reads those anchors from the `v1` line.
- **Official Docs**:
  - https://opencode.ai/docs/server/
  - https://opencode.ai/docs/web/
  - https://opencode.ai/docs/cli/
- **GitHub Sources (Canonical Behavior)**:
  - https://github.com/anomalyco/opencode
  - https://github.com/anomalyco/opencode/tree/dev/packages/opencode
  - https://github.com/anomalyco/opencode/tree/dev/packages/opencode/src/cli
  - https://github.com/anomalyco/opencode/blob/dev/packages/opencode/src/server/server.ts
  - https://github.com/anomalyco/opencode/tree/dev/packages/app
  - https://github.com/anomalyco/opencode/tree/dev/packages/opencode/src/cli/cmd/tui
- **Community / Non-Official Reference**:
  - https://github.com/openchamber/openchamber — community project, NOT an official OpenCode resource. Must never override official OpenCode docs/source. May be investigated as a secondary source for implementation details, working patterns, and bug/feature investigation ideas.

Related: ADR-003, ADR-018, ADR-019, ADR-022.

### Composer Model Selection Contract

**Note**: Composer model selection follows the official OpenCode connected/free model contract — no CodeWalk-specific model allowlist.

- **Source of truth**: User-selectable models come from `/provider.connected`, filtered to models that are neither hidden nor deprecated.
- **Dynamic free Zen models**: In addition, dynamic free Zen models are pulled from provider id `opencode` where `cost.input == 0`. These are included regardless of the connected model list, since free Zen availability is a server-discovered property, not a CodeWalk policy.
- **No hardcoded allowlist**: CodeWalk intentionally does not hardcode any model allowlist. Selection is driven entirely by the server's authoritative provider/model responses, keeping the client aligned with whatever the connected OpenCode server exposes.
- **`opencode-go` is not auto-classified as Zen**: The `opencode-go` provider is treated as Zen only when it is connected (i.e., appears in `/provider.connected`). Otherwise, it is excluded from free Zen selection even if its cost matches, since unconnected providers must not be offered to the user.

This contract is a direct application of the ADR-023 contract-first policy: the composer never invents or restricts model availability beyond what the official OpenCode server reports.

### Known Pitfalls

#### Pitfall P-001: Optimistic user message ID format (regression `b0660a2`, 2026-03-02)

**Summary**: Using a server-format ID (e.g. `msg_*`) for the optimistic user bubble, or forwarding `messageId` in the `prompt_async` send payload, breaks SSE event stream reconciliation for all conversation turns after the first — the UI update is silently discarded even though audio/notifications fire normally.

**Status (g4 update)**: g4 delivery maintains the provider-side `local_user_*` optimistic ID contract and does not forward `messageId` in `prompt_async`. This is the ADR-023-compliant baseline for CodeWalk until/unless a future ADR exception or upstream proof justifies official provider-side ID parity. Commits `5cabcf0` and `a066026` added regression coverage protecting refresh/reconcile from hiding active tool/work UI during optimistic echo replay.

**Symptom**: The app plays the "response completed" sound and notification for turns 2+, but the UI stays stuck on the previous state (e.g. "Reasoning...") — the new assistant response is received by the SSE stream but the UI update is silently discarded during merge. The session recovers only after a manual switch and return.

**Root cause**: The SSE merge logic uses the `local_user_*` prefix to identify optimistic bubbles that are candidates for duplicate-echo suppression. When the optimistic ID looks like a server message (`msg_*`), the prefix check short-circuits to `false` and the bubble is treated as a confirmed server message. On the next server event, the merge finds a conflict between the retained "server-looking" local message and the real server echo, causing the UI update for subsequent turns to be silently discarded.

**Invariant — do not violate**:
1. Optimistic user message IDs MUST use the `local_user_<timestamp>_<seq>` format.
2. The `messageId` field MUST NOT be forwarded in the `prompt_async` send payload.
3. Duplicate detection MUST use content-signature matching gated by the `local_user_` prefix check.

**Code locations** (see comments in source for details):
- `lib/presentation/providers/chat_provider.dart`:
  - `_nextLocalUserMessageId()`
  - `sendMessage()` → `ChatInput` construction (no `messageId` field)
- `lib/presentation/providers/chat_provider/chat_provider_message_merge_ops.dart` → `_shouldSkipLocalUserAppendAsDuplicateEcho()`

**See also**: BEHAVIOR.md § "Optimistic user message ID uses local prefix — never server format".

#### Pitfall P-002: Final assistant message flicker after session.idle (regression `f8d6c3c6c`, fixed 2026-05-29)

**Summary**: After `session.idle` fires, the final assistant message appears complete, then reverts to an incomplete/"still receiving" appearance, then comes back — in a visible loop. The regression was introduced by commit `f8d6c3c6c` which unconditionally nulled `_activeMessageStreamSessionId` on `session.idle` and immediately marked incomplete assistant messages as completed, without guarding against late incomplete events from the still-draining send stream.

**Status**: Fixed by monotonic completion guard in `_updateOrAddMessage` and debounced timer cleanup on `session.idle`.

**Symptom**: The final assistant message flickers between complete and incomplete appearance in a loop after `session.idle`. The user sees the response finish, then briefly revert to "still receiving", then complete again, repeatedly.

**Root cause**: `_updateOrAddMessage` performed a blind `_messages[index] = message` replacement. When `session.idle` stamped `completedTime` on the assistant message, late incomplete events from the draining send stream or stale fallback fetches could overwrite the completed message with an incomplete version, causing the visible flicker loop.

**Invariant — do not violate**: Once an `AssistantMessage` has `completedTime != null` (marked completed by `session.idle` or authoritative `message.updated`), no incomplete version of the same message may overwrite it. The guard lifts when the incoming message is also completed, allowing server-authoritative updates.

**Code locations**:
- `lib/presentation/providers/chat_provider/chat_provider_message_state_ops.dart` → `_updateOrAddMessage()` monotonic completion guard
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_session_ops.dart` → `session.idle` handler debounced timer cleanup
- `test/unit/providers/chat_provider_realtime_test.dart` → regression tests

**See also**: BEHAVIOR.md § "Post-completion reading remains stable", ADR-028 (scroll ownership).

### Exception EXC-001: Composer Permission Auto-Approve Toggle

**Status**: Approved ADR-023 exception for v1 and retained legacy implementation, including legacy paths on `main`. **Superseded for authored v2 by ADR-059**; this historical body continues to describe the legacy `always` / `remember: true` implementation and does not define v2 project-wide permission semantics.

**Summary**: CodeWalk exposes a fixed footer item inside the agent selector menu (opened from the agent chip), with the pending-permission badge on the agent chip that defaults to enabled, persists user opt-out, and auto-approves permission requests with `always` semantics unconditionally, sending `remember: true` to create durable session-scoped grants. Question prompts remain manual. The auto-approve behavior extends to the Android background worker continuity path, enabling pending permission resolution when the app resumes from background.

**Deviation from official behavior**: Official OpenCode currently keeps runtime permission-mode controls outside the composer and does not inherit permissive behavior across subagents/subsessions. CodeWalk intentionally extends auto-approval to the visible thread, including mirrored descendant/subsession permission requests surfaced in the root session, and always replies `always` to create durable session-scoped grants. The Android background worker continuity path further extends this to background-collected permission requests when the app is resumed.

**Rationale**:
- Reduce repeated approval friction during active coding sessions.
- Keep the user in the root conversation while descendant permission prompts are mirrored there.
- Prefer `always` for durable permission grants unconditionally; every auto-approved permission creates a session-scoped grant via `remember: true`.
- Question prompts intentionally remain manual to preserve user control over non-permission decisions.
- Android background worker continuity: when the app returns from background, pending permissions collected during background status probes can be auto-approved without requiring the user to manually revisit each session, always using `always` with `remember: true` and the same cooldown logic.
- Background auto-approve uses the same drain coordinator semantics as foreground, ensuring consistent behavior across both paths.

**Risk analysis**:
- Medium UX/safety risk (foreground): mirrored descendant prompts can be approved without a second explicit tap in the child session.
- Medium UX/safety risk (background): the background worker may approve permissions for sessions that were active when the app entered background, even if the user has since switched contexts — mitigated by scoping the auto-approve context to the exact session/thread hierarchy present at prime time and requiring the same `composerAutoApprovePermissions` toggle.
- Low contract risk: the server still receives a normal permission reply payload (`always` or `once`), and question prompts keep the official manual path in both foreground and background paths.
- Low data-risk: the background context is cleared when the chat screen is left, when the toggle is disabled, or when the device switches away from the active server.

**Rollback / feature-flag plan**:
- Immediate rollback (foreground): user disables the composer toggle locally.
- Immediate rollback (background): user disables the composer toggle locally — the background context is cleared on the next lifecycle event.
- Product rollback: revert the composer toggle and drain coordinator commits; the background context key (`codewalk.android.background.permission_auto_approve.v1`) is removed from SharedPreferences on clear.
- Safe fallback: existing inline permission cards remain available as the manual approval path in both foreground and background flows.

**`remember: true` with `always` permission replies**: When CodeWalk auto-approves a permission request, it always sends `always` with `remember: true` in the permission reply body per the documented OpenCode permission reply contract. This ensures the server persists the grant so that future identical permission requests from the same session hierarchy are automatically approved server-side, reducing repeated auto-approve round-trips. `'always'` grants are session-scoped and do not survive OpenCode process restarts — this is the safety guarantee.

**Regression coverage**:
- Widget coverage verifies default-on behavior, persisted opt-out, mirrored subsession auto-approval, and non-regression for question prompts.
- The drain coordinator always uses `always` with `remember: true`, and cools down requests that throw during auto-approval.
- Background worker tests verify that auto-approve is scoped to primed session IDs, respects 404 as success (already resolved), and correctly clears context on lifecycle changes.

**Code locations**:
- `lib/domain/entities/experience_settings.dart` — `composerAutoApprovePermissions` toggle entity
- `lib/presentation/providers/settings_provider.dart` — toggle state and persistence
- `lib/presentation/services/permission_auto_approve_runtime.dart` — shared `permissionAutoApproveReplyForAlwaysPatterns`, `PermissionAutoApproveBackgroundContext`, `collectThreadSessionIds`, `resolveThreadSessionIdsForBackgroundContext`
- `lib/presentation/services/android_background_alert_worker.dart` — background auto-approve execution via `_runPermissionAutoApproveDrain`; context prime/clear via `primePermissionAutoApproveContext`/`clearPermissionAutoApproveContext`; feature flag key `codewalk.android.background.permission_auto_approve.v1`
- `lib/presentation/pages/chat_page/chat_page_model_selector_runtime.dart` — toggle UI widget
- `lib/presentation/pages/chat_page/chat_page_lifecycle.dart` — `_backgroundPermissionAutoApproveContextSignature` lifecycle management, `_scheduleAutoApprovePermissionDrain` coordinator

---

## ADR-024: Modal Enter Keyboard Policy (2026-03-25)

**Status**: Accepted

### Context

Users expect to confirm simple, non-destructive dialogs with the Enter key
without reaching for the mouse or tapping the primary button. CodeWalk already
implements this pattern locally in Quick Open, but the behavior was not
consistent across other safe dialogs.

The app also includes modal surfaces where Enter-confirmation is inappropriate:

- destructive confirmations should require deliberate confirmation;
- shortcut-capture dialogs must receive raw Enter keystrokes;
- multiline canned-answer editing needs Enter for line breaks; and
- picker/search/selector bottom sheets use Enter for navigation or selection.

### Decision

Non-destructive dialogs with **a single, unambiguous primary action** may
respond to `Enter` and `NumpadEnter` to trigger that action.

The following modal categories are explicitly excluded from this policy:

- **Destructive confirmations** — delete/reset/eject style dialogs must not map
  Enter to the irreversible action by default.
- **Shortcut-capture dialogs** — dialogs that record keyboard shortcuts must not
  intercept Enter before capture is completed intentionally.
- **Multiline canned-answer editing** — dialogs where Enter is part of text
  editing must preserve newline behavior.
- **Picker/search/selector bottom sheets** — sheets that use Enter for item
  navigation or selection remain manual unless redesigned for keyboard-first
  confirmation.

### Key Files

- `lib/presentation/widgets/modal_primary_action_shortcuts.dart`

### Rationale

- **Ergonomics**: desktop and external-keyboard users can confirm safe dialogs
  faster.
- **Clarity**: the rule is easy to apply - safe single-action dialogs may opt
  in, excluded categories stay manual.
- **Consistency**: the reusable wrapper keeps the keyboard behavior explicit and
  centralized.
- **Safety**: the exclusion list prevents accidental destructive confirmations
  or conflicts with text editing and key capture.

### Consequences

- Eligible dialogs can opt into Enter/NumpadEnter confirmation with a single
  reusable wrapper.
- New modal surfaces must be evaluated against the exclusion list before adding
  Enter support.
- Destructive confirmations, shortcut capture, multiline canned-answer editing,
  and picker/search/selector bottom sheets remain manual until a future ADR
  changes the policy.

### ADR-023 Compatibility

This policy is additive and local to Flutter keyboard routing. It does not
change OpenCode server behavior, API contracts, realtime lifecycle, or model
semantics, so no ADR-023 exception is required.

### Code Locations

- `lib/presentation/widgets/modal_primary_action_shortcuts.dart`
- `lib/presentation/pages/chat_page/chat_page_workspace_controller.dart`
- `lib/presentation/widgets/chat_session_list.dart`
- `lib/presentation/pages/onboarding_wizard_page.dart`
- `lib/presentation/widgets/moonshine_model_download_dialog.dart`
- `lib/presentation/widgets/sherpa_model_download_dialog.dart`

## ADR-025: Settled Assistant-Work Disclosure Ownership (2026-04-01)

### Status

Accepted

### Context

Repeated regressions have shown that BEHAVIOR.md invariants alone are insufficient to prevent open/close thrash of the latest assistant-work group. Repeated scroll jumps and final-message unreadability on both mobile and desktop indicate a need for architectural ownership of disclosure state — not just behavioral documentation.

Scope is limited to **client-side disclosure ownership** for the latest settled assistant-work group in chat.

### Decision

1. **Settled disclosure ownership** belongs to the latest assistant-work group that has been explicitly revealed or collapsed by the user or by a structural visibility change.

2. **Passive data inputs only**: `session.status`, background refresh, and revalidation are data inputs only. They must **not** by themselves reopen or re-collapse a settled latest assistant-work group.

3. **On session return**, settled disclosure ownership must be **reconstructed from the currently visible message structure** before any passive busy pulse can influence viewport or collapse policy.

4. **Only the following may clear settled ownership**:
   - A newer revealable assistant message
   - A newer user turn
   - A structural visibility change that removes the group

### Rationale

- Prevents repeated open/close thrash during passive refresh cycles.
- Ensures final-message readability by stabilizing the latest group state.
- Eliminates scroll jumps on both mobile and desktop during session return.
- Architectural ownership is more robust than invariant documentation for this class of regression.

### Consequences

- ✅ Positive: Stable disclosure behavior across session return, background refresh, and revalidation cycles.
- ✅ Positive: Eliminates thrash and scroll jumps for the latest assistant-work group.
- ⚠️ Warning: Any new passive data pipeline that influences viewport must be audited against this rule.
- ⚠️ Warning: Structural visibility changes (e.g., group removal) must explicitly clear ownership — no implicit side effects.
- ❌ Trade-off: Older groups do not receive this protection; only the latest settled group is scoped.

### ADR-023 Compatibility

This ADR is fully compatible with ADR-023 and official OpenCode lifecycle semantics. It introduces no server contract change, no custom busy protocol, and no deviation from the OpenCode message lifecycle. All state is client-side reconstruction from existing message structure.

**Note** (commit `9284223`): Session return and app-resume restore behavior refined for cached sessions:
1. **Cached settled session switch/return** — reveals the latest assistant response (disclosure ownership preserved, viewport positioned on final message).
2. **Cached active session switch/return** — lands at bottom to follow ongoing streaming activity.
3. **App-resume restore waits for refresh completion** — scroll/restore consumption is deferred until background refresh finishes, preventing stale viewport reconstruction.
4. **Passive refresh callbacks promote queued latest-response restore** — instead of defaulting to bottom-following, the passive refresh callback promotes the previously queued latest-response reveal, ensuring the user sees the most recent settled content.

---

## ADR-026: Cross-Platform Terminal Workspace with Local PTY Shell (2026-04-03) ⚠️ SUPERSEDED by ADR-027

**Status**: Superseded

### Context

CodeWalk provides a chat-based UI for interacting with OpenCode servers, but some workflows benefit from direct shell access in the active project directory. Users on both desktop and mobile need a way to open a local PTY terminal without leaving the chat workspace. The feature must preserve ADR-023 parity by remaining entirely client-side — no server contract changes, no new endpoints, and no deviation from OpenCode lifecycle semantics.

### Decision

1. **Cross-platform local PTY shell**: On all supported platforms (Linux, macOS, Windows, Android), CodeWalk spawns a local PTY shell process rooted in the active project directory, displayed in an embedded terminal panel within the chat workspace.
2. **No server API changes**: The terminal is a purely local shell — it does not invoke `opencode attach` or any OpenCode CLI command. No new endpoints, events, or server-side behavior changes are required.
3. **Project directory integration**: The shell launches in the active project's working directory (the `scopeId` from the current `serverId::scopeId` context), giving users immediate access to the files and tools relevant to their conversation.
4. **Panel lifecycle with explicit actions**:
   - **Stop**: fully closes the terminal panel and terminates the running PTY process.
   - **Hide**: minimizes the panel without stopping the shell — the session persists and can be restored.
   - **Maximize/Restore**: toggles the terminal between a compact inline panel and a maximized full-workspace view.
5. **Composer visibility on compact/mobile**: On compact and mobile layouts, the composer input area is hidden while the terminal panel is open, freeing vertical space for the embedded shell. The composer reappears when the terminal is hidden or stopped.
6. **Local shell prerequisite**: The terminal uses the platform's default shell (`$SHELL` on Unix, PowerShell/CMD on Windows). No external command path configuration is required.

### Rationale

- Direct shell access in the project directory supports workflows like git operations, build commands, file inspection, and quick edits that complement the AI-driven chat conversation.
- Launching from within the chat workspace keeps the terminal discoverable and close to the conversation that is driving the work.
- A local PTY shell is simpler and more general-purpose than `opencode attach` — it works without requiring the OpenCode CLI to be installed locally and gives users full shell capability.
- No server API changes means zero contract risk and full ADR-023 compliance.
- Keeping the terminal panel client-owned preserves a simple boundary: CodeWalk manages PTY lifecycle locally while the OpenCode server remains the source of truth for shared sessions and state.
- Extending to mobile/compact layouts follows the project's mobile-first UX principle — users deserve the same embedded shell capability regardless of device, with layout-adaptive behavior (composer hide, maximize/restore) to fit smaller viewports.
- Explicit stop vs. hide semantics prevent ambiguity: users know whether they are closing the session or just minimizing it.

### Consequences

- ✅ All platforms (desktop + Android) get a local shell in the active project directory without leaving CodeWalk.
- ✅ Zero server API changes — fully compatible with ADR-023 contract-first policy.
- ✅ No external CLI dependency — uses the platform's default shell.
- ✅ Hide/restore preserves the current shell session during the active chat screen lifetime.
- ✅ Stop provides a clean, unambiguous way to fully close the panel and kill the process.
- ✅ Maximize/restore gives flexible viewport control on all screen sizes.
- ✅ Composer auto-hide on compact/mobile layouts prevents cramped UX and maximizes terminal space.
- ⚠ The shell runs with the user's local environment and permissions — CodeWalk does not sandbox or restrict shell access.
- ⚠ Long-running background processes in the shell are not managed by CodeWalk lifecycle and may outlive the chat session.
- ⚠ Mobile/compact layouts sacrifice composer visibility while the terminal is open — users must hide/stop the terminal to resume chat composition.
- ❌ None — previous mobile informational fallback has been replaced with full embedded terminal support.

### Key Files

- `lib/presentation/services/codewalk_terminal_controller.dart`
- `lib/presentation/services/codewalk_terminal_process.dart`
- `lib/presentation/services/codewalk_terminal_process_io.dart`
- `lib/presentation/widgets/codewalk_terminal_panel.dart`
- `lib/presentation/pages/chat_page/chat_page_terminal_runtime.dart`
- `lib/presentation/providers/project_provider.dart` (active project directory access)

### ADR-023 Compatibility

This feature is fully compatible with ADR-023. It introduces no server contract changes, no new API endpoints, and no deviation from OpenCode lifecycle semantics. It is a purely client-side terminal surface that spawns a local PTY shell in the active project directory, leaving session/state ownership entirely with the official OpenCode server.

---

## ADR-027: Server-Hosted PTY Terminal with Embedded Client Rendering (2026-04-03)

**Status**: Accepted

**Supersedes**: ADR-026 (Cross-Platform Terminal Workspace with Local PTY Shell)

### Context

ADR-026 specified a local PTY shell spawned on the client device using `flutter_pty`. This approach has fundamental limitations: it requires native PTY libraries on every platform (including Android), ties terminal availability to the client's local environment, and cannot leverage the OpenCode server's project directory context. The architecture has been rewritten to use a server-hosted PTY that runs on the OpenCode host in the active project directory, with the client rendering terminal output via an embedded terminal panel over a streaming transport.

### Decision

1. **Server-hosted PTY**: The PTY shell process runs on the OpenCode server host, rooted in the active project directory. The client no longer spawns local shell processes.
2. **Client rendering via embedded terminal panel**: The Flutter client renders terminal output using an embedded terminal panel (xterm.js-compatible rendering), receiving streaming data from the server over WebSocket/SSE transport.
3. **Local `flutter_pty` shell removed**: All `flutter_pty` dependencies, platform-specific PTY spawning code, and local shell lifecycle management are removed from the client codebase.
4. **Panel lifecycle semantics preserved**:
   - **Close**: terminates the server-side PTY session and removes the panel.
   - **Minimize**: hides the panel without terminating the server-side session — can be restored.
   - **Maximize**: toggles between compact inline panel and full-workspace view.
5. **Composer auto-hide on compact/mobile**: On compact and mobile layouts, the composer input area is hidden while the terminal panel is open. The composer reappears when the terminal is minimized or closed.
6. **Project directory integration**: The server-side PTY launches in the active project's working directory (the `scopeId` from the current `serverId::scopeId` context), ensuring the shell operates in the same workspace the chat conversation is about.
7. **No server API contract changes**: The terminal transport reuses existing OpenCode streaming infrastructure (WebSocket or SSE). No new dedicated terminal endpoints are introduced — the server exposes PTY data through the established event stream contract.
8. **Windows printable hardware-key fallback and AltGr support**: The vendored `xterm` `TerminalView` includes a Windows-only fallback that handles printable hardware-key events (raw scan codes) and AltGr key composition. This guards against input regression on international keyboard layouts where AltGr produces alternate characters (e.g. European layouts). The fallback is gated behind `TargetPlatform.windows` (Flutter platform gate) and does not affect other platforms.

### Rationale

- **Server-hosted PTY matches the OpenCode model**: The server already owns the project directory context, environment, and toolchain. Running the shell there eliminates client-side environment variability and ensures the terminal operates in the same context as the AI agent.
- **Removes native dependency burden**: `flutter_pty` requires platform-specific native compilation (C libraries, NDK for Android, etc.). Server-hosted PTY shifts this complexity to the server, which already has a full POSIX environment.
- **Unified experience across all clients**: Desktop, mobile, and web clients all get the same terminal capability without platform-specific code paths or feature parity gaps.
- **Preserves UX semantics**: Close/minimize/maximize and composer auto-hide behaviors from ADR-026 are retained — only the execution location changes.
- **ADR-023 alignment**: By reusing existing OpenCode streaming transport rather than introducing new endpoints, this decision stays within the contract-first policy. The server's PTY is an extension of its existing workspace management, not a new API surface.

### Consequences

- ✅ Terminal works identically on all client platforms (desktop, mobile, web) with no platform-specific native dependencies. Windows AltGr and hardware-key fallback preserves input parity for international keyboard layouts.
- ✅ Server-side PTY runs in the correct project environment with full toolchain access.
- ✅ Removes `flutter_pty` native compilation complexity from the client build pipeline.
- ✅ Close/minimize/maximize semantics and composer auto-hide on compact/mobile are preserved.
- ✅ No new server API endpoints — reuses existing streaming transport, maintaining ADR-023 compliance.
- ⚠ Terminal availability depends on the OpenCode server supporting PTY sessions — clients connecting to servers without this capability must show a graceful fallback.
- ⚠ Network latency affects terminal responsiveness compared to local PTY — acceptable for interactive use but may feel less snappy than ADR-026's local shell.
- ⚠ Server resource usage increases (one PTY process per active terminal session per client).
- ❌ Offline terminal access is no longer possible — the terminal requires an active server connection.

### Key Files

- `lib/presentation/services/codewalk_terminal_controller.dart` — client-side terminal lifecycle and state orchestration
- `lib/data/datasources/terminal_remote_datasource.dart` — remote PTY session API calls
- `lib/data/models/pty_session_model.dart` — PTY session data model and serialization
- `lib/presentation/services/codewalk_terminal_socket.dart` — WebSocket transport contract
- `lib/presentation/services/codewalk_terminal_socket_io.dart` — IO platform WebSocket implementation
- `lib/presentation/services/codewalk_terminal_socket_stub.dart` — web/no-op stub
- `lib/presentation/services/codewalk_terminal_url.dart` — terminal endpoint URL resolution
- `lib/presentation/widgets/codewalk_terminal_panel.dart` — embedded terminal panel UI
- `lib/presentation/pages/chat_page/chat_page_terminal_runtime.dart` — chat page terminal integration
- `lib/presentation/providers/project_provider.dart` (active project directory access)

### ADR-023 Compatibility

This feature is fully compatible with ADR-023. It reuses existing OpenCode streaming transport (WebSocket/SSE) for terminal I/O rather than introducing new API endpoints or contract changes. The server-side PTY is an extension of the server's workspace management, and the client acts purely as a rendering surface — session/state ownership remains entirely with the official OpenCode server. No divergence from official OpenCode CLI/Web lifecycle semantics is introduced.

---

## ADR-028: Unified Scroll Ownership Model for Chat Timeline (2026-04-04)

**Status**: Accepted

### Context

The chat timeline experienced recurrent scroll jumping across three trigger scenarios: user sending a message, app returning from background, and scrolling to load older messages. Multiple targeted fixes over time addressed individual scroll paths but the bug kept returning because each fix addressed one scroll owner without coordinating across all competing scroll sources. Five concurrent scroll owners (`_handleScrollMetricsChanged` snap, `_runScrollToBottom`, `_revealLatestMessageReturnReveal`, `_loadOlderMessagesAndRestoreAnchor`, and provider `_scheduleScrollToBottom`) raced against each other without a unified priority system.

### Decision

1. **Unified scroll ownership via `_ScrollOwner` enum** — `none`, `userDrag`, `paginationRestore`, `newMessage`, `streaming`, `returnReveal`, `contentShrinkSnap` replacing scattered boolean coordination
2. **Hardened `_handleScrollMetricsChanged` content-shrink snap gates** — blocks on return reveal in-flight, pagination restore in-flight, and any non-none scroll owner
3. **Serialized background resume scroll actions** — `_handleReturnToChat` defers reveal via `addPostFrameCallback` with mounted guard to avoid racing with provider-triggered scrolls
4. **`_runScrollToBottom` gates on `_currentScrollOwner == userDrag`** for non-force scrolls, preventing scroll hijacking during user drag
5. **`_lastKnownMaxScrollExtent` update moved to end of handler** to avoid false "content grew" detection during transitions
6. **Timeline cache invalidation logging** for future diagnosis of unnecessary repaints

### Rationale

- A single source of truth for scroll ownership eliminates race conditions between competing scroll sources
- The enum approach is more maintainable than scattered boolean flags because it makes the ownership model explicit and prevents future regressions from new scroll paths being added without coordination
- PostFrameCallback deferral ensures the widget tree is stable before initiating scroll animations on background resume
- Force scrolls (user message send, FAB tap) bypass all gates to maintain responsiveness for explicit user actions

### Consequences

- ✅ Scroll jumping eliminated across all three trigger scenarios (send message, return from background, load older messages)
- ✅ Unified `_ScrollOwner` enum replaces scattered boolean coordination
- ✅ User drag always takes priority — programmatic scrolls defer until user releases
- ✅ Force scrolls (user message send, FAB tap) bypass all gates
- ✅ Timeline cache survives passive refresh pulses without invalidation
- ✅ Widget regression tests cover all identified race conditions
- ⚠ `_isProgrammaticScrollInFlight` and `_isReturnRevealInFlight` booleans kept for backward compatibility with final assistant reveal path — should be migrated to enum in future cleanup
- ⚠ Debug logging for owner transitions not yet added — would help trace ownership handoffs during scroll races

**Note** (commits `d1cb997`, `1395955`, `042705a`): Practical guardrails tightened around four scroll-race surfaces without changing the architectural contract:
1. **Passive provider scroll suppression** — provider-triggered scroll-to-bottom requests are now suppressed when the user is actively reading near the bottom edge, preventing viewport jumps from background SSE pulses.
2. **Manual follow pause near bottom** — when the user manually scrolls near the bottom (within a small threshold), auto-follow is paused to avoid fighting intentional user positioning.
3. **Response-settle shrink-snap suppression** — content-shrink snap is suppressed during the response-settle window after a streaming response completes, preventing the viewport from jumping when the message bubble collapses from streaming to settled layout.
4. **Duplicate return-to-chat debounce scoping** (`042705a`) — the return-to-chat debounce was narrowed to deduplicate only identical signatures (same trigger source + same timestamp window), preventing unrelated return-to-chat calls from being incorrectly coalesced.

**Note** (commit `9284223`): Cached session restore now uses a single queued restore target instead of an unconditional reopen bottom snap:
1. **Settled cached restore reveals the latest assistant response** — cached session switch/return restores directly to the latest revealable assistant response instead of always snapping to bottom.
2. **Active cached restore still lands at bottom** — cached sessions that are still processing keep bottom-follow behavior.
3. **Resume restore waits for refresh completion** — app-resume restore consumption is deferred until resume revalidation finishes, so refreshed settled content is revealed once instead of bottom-snapping before the newer tail appears.
4. **Passive refresh promotion respects queued latest-response restore** — passive refresh callbacks promote a queued latest-response restore for that same session instead of requesting a competing bottom-follow scroll.

**Note** (commit `161b9ce`): Passive background reconcile now keeps the active-turn lock and scopes unsupported message fallback more narrowly:
1. **Current-session active-turn detection resists transient idle pulses** — a current-session send in progress or incomplete assistant message keeps the session in responding mode even if `session.status` briefly reports `idle` first.
2. **Unsupported global `message.*` fallback only refreshes the visible session when explicitly targeted** — active-context fallback reconcile for unsupported message events is now scoped to the current session id, and it is suppressed while a local stream or compaction guard is active.
3. **Passive latest-message signal remains semantic, not a settle override** — settled passive refreshes may still report a latest-message change for unread/latest affordances, but they no longer depend on transient idle status to unlock final reveal or collapse.

**Note** (commits `81edb30`, `4aa9a00`): Active-turn follow and final reveal were simplified for the remaining live-turn jitter/reveal bugs:
1. **Passive provider re-entry is suppressed during active response while still preserving unread/latest affordances after manual follow pause** — active turns no longer perform visible per-tool-call bottom corrections when the user is already passively following.
2. **Growth-time bottom snap keeps active turns visually pinned** — streamed tool/reasoning/text growth uses a runtime bottom snap while actively responding instead of repeated animated correction churn.
3. **Final assistant reveal uses a single reading-mode reveal** — the extra corrective final reveal pass was removed, and long final answers now enter reading mode instead of remaining pinned to bottom.
4. **Final reveal skips when the whole answer already fits and otherwise targets the clarified mid-screen contract** — the viewport math only runs when the full final message would not already be fully visible.
5. **Final reveal viewport math is guarded by mounted/hasSize checks** (`4aa9a00`) — fast navigation/unmount races now reschedule instead of touching invalid render contexts.

**Note** (2026-06-17): Reading-mode final reveal now separates "not pinned to bottom" from "unread below":
1. **Revealed final responses are read** — once the start of the latest completed assistant response is shown, `reading` mode does not show `Go to latest` merely because the answer is taller than the viewport.
2. **Passive pulses preserve settled reading** — status/revalidation events for that same latest completed assistant response keep the settled work ownership and do not re-enter active collapse deferral or mark the response unread.
3. **Manual pause remains distinct** — user-initiated scrolling still moves the viewport to `pausedByUser`, where new content below the visible position may surface the unread/latest affordance.

**Note** (commits `80ad3a5`, `49c0f7d`): Active-turn assistant work rendering now defers synthetic tool-only merge until settlement:
1. **Raw tool-call bubbles remain visible during the active turn** — consecutive tool-only assistant messages are rendered as separate entries while the current run is still responding.
2. **Synthetic tool-only merge now happens only after settlement** — merged tool-run bubbles remain a settled/history presentation and are no longer used as a live-turn optimization.
3. **Active-turn assistant entrance animation suppression is scoped to tool-only bubbles** (`49c0f7d`) — the final assistant text response may still animate normally once the turn settles.
4. **Active-turn structural shrink is treated as a forbidden regression source** — live tool-only merge/replacement during the active run is no longer allowed because it can shorten the rendered list above the viewport, create a temporary bottom vacuum, and amplify typing/repaint churn.

**Note** (commit `0b1e5a6`): Active-turn shrink healing now closes the remaining bottom-vacuum gap without fighting manual reading:
1. **Passive-follow active turns may heal shrink immediately** — when the user is still passively following the active turn, a non-animated bottom-anchor heal may run on content shrink to remove a temporary blank vacuum.
2. **Manual scroll-away still wins** — the active-turn shrink heal is gated behind auto-follow/manual-pause state so it does not yank the viewport back after the user leaves the bottom.
3. **Active-turn tool-chain size animation is disabled** — the tool-chain body no longer uses `AnimatedSize` while the session is actively responding, reducing shrink/reflow churn and typing lag.

### Key Files

- `lib/presentation/pages/chat_page.dart` — `_ScrollOwner` enum definition, `_currentScrollOwner` state field, `_setScrollOwner()` helper
- `lib/presentation/pages/chat_page/chat_page_runtime_support.dart` — `_handleScrollMetricsChanged` hardened gates, `_runLatestMessageReturnReveal` owner integration
- `lib/presentation/pages/chat_page/chat_page_scroll_coordinator.dart` — `_handleScrollChanged` user drag detection, `_runScrollToBottom` owner gates, `_loadOlderMessagesAndRestoreAnchor` owner integration
- `lib/presentation/pages/chat_page/chat_page_lifecycle.dart` — `_handleReturnToChat` PostFrameCallback deferral with mounted guard
- `lib/presentation/pages/chat_page/chat_page_timeline_builder.dart` — cache invalidation logging
- `test/widget/chat_page_test.dart` — 2 new regression tests for scroll stability and cache reuse

---

## ADR-029: Host-Discovered Quota and Rate-Limit Monitoring for OpenChamber Parity (2026-04-09, updated 2026-09-26)

**Status**: Accepted

**Related**: ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-001 (Multi-Server Orchestration, Scoped Persistence, and Secure Credential Storage). Ref: issue #96.

### Context

CodeWalk requires visibility into model quotas and rate-limits to prevent silent task failures due to exhausted provider balances. Official OpenCode (ADR-023) still does not expose a unified real-time quota/rate-limit API for all backend providers; OpenChamber, as a community-driven server implementation, provides extended REST endpoints for this purpose. CodeWalk aims for functional parity with OpenChamber's monitoring capabilities while maintaining strict adherence to official OpenCode contracts as the primary source of truth. Since issue #96, OpenCode Go quota is read using the host's own `auth.json` API key against the OpenCode Go usage API (`GET https://opencode.ai/zen/go/v1/usage`, Bearer auth) — not client workspace IDs, auth cookies, or HTML scraping. That endpoint is not part of the official OpenCode API contract; it is consumed as an OpenChamber-parity surface and recorded here for historical clarity without being presented as official.

### Decision

1. **Server-Host-Only Quota Ownership** — The app never manages or stores provider credentials for quota checking. It relies entirely on the connected host's environment and discovered provider configurations.
2. **Strategy-Chain Transport** — Quota data is fetched using a tiered discovery strategy:
    - **OpenChamber REST** — Use `GET /api/quota/providers` and then `GET /api/quota/{providerId}` when those endpoints are available.
    - **Hidden Shell Fallback** — Create a hidden ephemeral OpenCode session, execute a Base64-encoded Node.js probe through `POST /session/:id/shell`, parse the final `CW_QUOTA_JSON:` line, and delete the probe session after completion. Bind each probe to the selected host/base-URL chain; if the selected server changes before cleanup, skip cleanup rather than sending the old session ID to the newly selected host, following the existing host-bound file-operations pattern.
3. **Popup, Full Desktop Utility-Pane Mirror, and Polling Lifecycle** — Compact/mobile layouts stay popup-only: the monitoring interface is restricted to the "Context usage" popup, hidden by default to preserve composer real-estate, appearing on open or explicit manual refresh; the popup never auto-polls and shares the normal `QuotaProvider` snapshot/cache. On large desktop only, the utility pane mirrors the **full Context usage section**: metrics grid, compaction explanation, safely gated compact action (hidden unless eligible and never calls `Navigator.pop`), and quota/rate-limit section, reusing the same `QuotaProvider`/TTL as the popup (no second fetch). Only the visible desktop utility pane auto-polls, at a 20-minute interval, while its route is current, the app is resumed or inactive, an active server is selected, and the pane is visible and not covered by a maximized terminal. Stop polling when the route or pane is hidden, the app is hidden/paused/detached, or the section is disposed. The pane's eager bounded-scroll mounting is not pixel visibility. Revealing it performs a normal TTL-governed load (60-second shared TTL); manual refresh may force a load.
4. **Grouped Providers with Provider-Specific Window Semantics** — UI displays providers grouped by parent organization (OpenAI, Anthropic, etc.) using progress bars for usage and remaining quota. For Codex, use actual window durations to label REST and shell results and preserve credits as credits; when duration is unknown, show a neutral unknown label and do not infer duration or Pace. Other providers retain existing recognized-label mapping and inference. xAI Pace is available only when a valid current-period start/end pair establishes both duration and reset at the same end. If an explicit current period is invalid, do not synthesize a reset or Pace; legacy/incomplete metadata may show usage only with unknown/neutral period semantics.
5. **Auth Key Register** — `_supportedAuthKeys` is the single Dart-side register for shell fallback provider aliases and the `unsupportedConfigured` diagnostic filter. Adding a new shell probe requires updating both the dispatcher and this register.
6. **Explicit Feature-by-Feature Parity Opt-in** — Future OpenChamber features will not be auto-adopted. Each parity addition must be explicitly evaluated, documented via ADR, and gated behind feature-specific capability checks.
7. **Host-Owned OpenCode Go Usage Probe** — OpenCode Go quota is fetched inside the host-side shell probe using the host's `auth.json` `opencode-go` entry (accepting `key`, `access`, or `token` fields) against `GET https://opencode.ai/zen/go/v1/usage` with an `Authorization: Bearer` header, `Accept: application/json`, and a 15-second timeout. The probe parses the `usage` object's `rolling`, `weekly`, and `monthly` windows (`percent` used, optional `resetsAt`). No client workspace ID, no dashboard auth cookie, and no HTML scraping. Failures are classified as `authentication` (HTTP 401/403), `request_failed` (other non-OK HTTP status or transport errors), or `invalid_response` (unparseable payload or zero usable windows). Partial windows are tolerated: unparseable window entries are skipped, `resetsAt` is applied only when parseable, and only a payload with no usable windows is classified `invalid_response`. The Context usage popup shows a failure card keyed by this classification.
8. **One-Time Best-Effort Legacy Credential Purge** — At the start of quota loading, purge all legacy OpenCode Go dashboard credential keys (`opencode_go_workspace_id`, `opencode_go_auth_cookie`) from secure storage once per `QuotaProvider` instance. Matching covers exact keys and prefix matches (`<namespace>::<key>` and `<namespace>::<key>::...`), so serverId-scoped and orphaned profile keys are removed as well. The purge is best-effort (secure-storage errors are swallowed), gated by an in-memory instance flag, and never blocks quota fetching.

**Amendment** (issues #166/#165, commit `dde3d05`): decision 3 large-desktop mirror and `chat_page_scaffold.dart` key file constitute the documented parity addition required by decision 6.

**Amendment** (issue #199, commits `8bdbf89` + `7f95449`): decision 3 large-desktop mirror extended from the read-only `QuotaPopupSection` to the FULL context-usage section (metrics grid, compaction explanation, safely-gated compact action hidden unless eligible, never `Navigator.pop`).

**Amendment** (G1 v1.256.0, 2026-09-26; code commits `b20ea173` and `bbe22e2c`; release commit `f470921b`): records the desktop-only bounded polling lifecycle and evidence-bounded Codex/xAI window semantics above. xAI's public descriptor and official grok-build documentation are secondary provider-API references, not part of the official OpenCode protocol. No new OpenCode server API or client-owned provider credentials are introduced.

### Rationale

- **ADR-023 Priority** — Official OpenCode remains the primary contract. OpenChamber parity is additive and must never conflict with official lifecycle or API semantics.
- **Security** — By enforcing server-host ownership, the client avoids the risk of credential leakage and maintains the security boundaries established in ADR-001.
- **Resilience** — The strategy-chain ensures monitoring works across both official servers (via hidden shell fallback) and OpenChamber-enhanced servers (via REST).
- **UX** — Grouping and Pace semantics provide actionable insights rather than just raw numbers, helping users manage long-running agent tasks.
- **Evidence-bounded Pace** — Codex uses reported duration when available and does not infer Pace for unknown-duration windows; xAI Pace requires valid current-period bounds. Other providers retain their existing recognized-label inference.
- **Host-owned OpenCode Go key (issue #96)** — The host's `auth.json` already carries the OpenCode Go API key that authorizes the usage API; probing with it keeps the client at zero provider credentials instead of reintroducing a dashboard cookie/workspace-ID opt-in.
- **Legacy purge** — The previous dashboard credential set is no longer used anywhere; a one-time best-effort purge removes it (including orphaned profile variants via prefix matching) without blocking quota loading.
- **Historical clarity** — `https://opencode.ai/zen/go/v1/usage` is consumed directly by the probe but is not part of the official OpenCode API contract; it is documented as an OpenChamber-parity surface so future readers do not mistake it for an official endpoint.

### Consequences

- ✅ Real-time visibility into provider limits prevents unexpected agent stalls.
- ✅ Near-zero-credential client: no provider credentials are stored; the `opencode-go` dashboard cookie/workspace-ID opt-in was removed (issue #96).
- ✅ OpenCode Go monitoring works on any host whose `auth.json` carries an `opencode-go` API key — no client workspace ID, auth cookie, or HTML scraping.
- ✅ One-time best-effort purge removes all legacy `opencode_go_workspace_id` / `opencode_go_auth_cookie` secure-storage keys via exact and prefix matching, including orphaned profile keys.
- ✅ Failure classification (`authentication` / `request_failed` / `invalid_response`) plus tolerated partial windows keeps OpenCode Go failures diagnosable without over-reporting.
- ✅ Graceful degradation between OpenChamber REST and official shell-only hosts.
- ⚠️ Potential performance impact when using shell fallback (process spawn overhead on server).
- ⚠️ UI density in the Context popup increases; requires careful MD3/Material You spacing.
- ⚠️ The OpenCode Go usage endpoint is not part of the official OpenCode API contract and may change or disappear without notice; it is an OpenChamber-parity surface only.
- ❌ No offline quota visibility; requires active server connection.

### Key Files

- `lib/data/datasources/quota_remote_datasource.dart` — Strategy-chain implementation (OpenChamber REST → shell fallback)
- `lib/data/datasources/quota_remote_datasource.part.js.dart` — Base64-encoded Node.js one-liner payload for shell-fallback quota probing (minified multi-provider JS encoded at compile time, decoded at runtime via `node -e "eval(Buffer.from('BASE64_PAYLOAD','base64').toString())"`); includes the host-owned OpenCode Go probe against `GET https://opencode.ai/zen/go/v1/usage`, the xAI probe (`parseXaiUsage` + `fXai`), the DeepSeek probe (`fDeepseek`), and the ClinePass probe (`fClinePass`)
- `lib/data/datasources/app_local_datasource.dart` — `clearOpenCodeGoDashboardCredentials()` legacy credential purge (exact + prefix matching)
- `lib/domain/entities/quota.dart` — Domain entities: `QuotaSnapshot`, `UsageWindow`, `PaceInfo`, `QuotaEntry`, `QuotaProviderGroup`
- `lib/presentation/providers/quota_provider.dart` — Polling, TTL cache, server-scoped state, provider grouping, Codex `providerId` guard that prevents single-window label collapse for Codex entries by preserving per-window granularity in grouped display, and the one-time legacy purge gate (`_clearLegacyOpenCodeGoCredentials`)
- `lib/presentation/utils/quota_pace_utils.dart` — Pure Dart pace calculation, window label inference, and formatting
- `lib/presentation/widgets/quota/quota_popup_section.dart` — Root quota widget embedded in the Context usage popup; owns popup load/manual-refresh behavior and desktop utility-pane polling lifecycle
- `lib/presentation/widgets/quota/quota_provider_group_row.dart` — Grouped provider expand/collapse row
- `lib/presentation/widgets/quota/quota_entry_row.dart` — Individual quota entry with severity color progress bar
- `lib/presentation/widgets/quota/pace_label.dart` — Desktop tooltip / mobile snackbar pace explanation
- `lib/presentation/pages/chat_page/chat_page_status_presenter.dart` — Hosts `_buildContextUsagePopover` which includes `QuotaPopupSection`
- `lib/presentation/pages/chat_page/chat_page_scaffold.dart` — Hosts `_buildDesktopUtilityPane` (large-desktop only) mirroring the same read-only `QuotaPopupSection`
- `lib/core/di/injection_container.dart` — DI wiring for `QuotaRemoteDataSource` and `QuotaProvider`

### Provider Register

The following shell fallback probes are implemented by the strategy-chain. REST can return any provider supported by an OpenChamber-compatible host; the shell fallback covers the providers below from the host's `auth.json`, environment, or provider-specific local files as noted in code.

| # | Provider Key | Description | Group |
|---|-------------|-------------|-------|
| 1 | `anthropic` / `claude` | Anthropic Claude OAuth usage windows | Anthropic |
| 2 | `openrouter` | OpenRouter credit usage | OpenRouter |
| 3 | `openai` / `codex` / `chatgpt` | Codex / ChatGPT usage windows and credits | OpenAI |
| 4 | `google` / `google.oauth` | Gemini and Antigravity quota windows | Google |
| 5 | `github-copilot` / `copilot` | GitHub Copilot quota | GitHub |
| 6 | `github-copilot-addon` | GitHub Copilot add-on quota | GitHub |
| 7 | `opencode-go` | OpenCode Go rolling, weekly, and monthly usage via host `auth.json` API key against the OpenCode Go usage API (no client dashboard credentials) | OpenCode |
| 8 | `nano-gpt` | NanoGPT API usage and rate-limits | NanoGPT |
| 9 | `wafer` | Wafer API usage and rate-limits | Wafer |
| 10 | `kimi-for-coding` | Kimi for Coding API usage | Moonshot |
| 11 | `zhipuai-coding-plan` | ZhipuAI coding plan quota | ZhipuAI |
| 12 | `minimax-coding-plan` | MiniMax coding plan quota (international) | MiniMax |
| 13 | `minimax-cn-coding-plan` | MiniMax coding plan quota (China domestic, inverted remains semantics) | MiniMax |
| 14 | `zai-coding-plan` | ZAI coding plan quota | ZAI |
| 15 | `cursor` | Cursor usage, plan limits, and credits | Cursor |
| 16 | `ollama-cloud` | Ollama Cloud hosted model usage | Ollama |
| 17 | `xai` / `grok` / `x-ai` | xAI Grok billing-cycle usage via host OAuth against grok.com GetGrokCreditsConfig (API-key entries skipped) | xAI |
| 18 | `deepseek` | DeepSeek credits balance via GET https://api.deepseek.com/user/balance (USD then CNY) | DeepSeek |
| 19 | `cline-pass` | ClinePass 5h/weekly/monthly usage via GET https://api.cline.bot/api/v1/users/me/plan/usage-limits | Cline |

`_supportedAuthKeys` also recognizes aliases for recent OpenCode provider additions (`snowflake-cortex` and `cohere-north`) so they are not misreported as unknown configuration. Dedicated shell probes for those providers are not yet implemented; they become visible through REST only when the connected host supplies them. xAI now has a dedicated shell probe: host-owned OAuth in `auth.json` against grok.com gRPC-web `GetGrokCreditsConfig` (billing-cycle `usedPercent`/`resetAt`); API-key xAI entries are skipped, and OAuth refresh may persist tokens back to host `auth.json` (same class as Cursor persist).

### OpenCode Go Usage Probe (issue #96) — Host-Owned, Not Client Dashboard Credentials

Earlier revisions of this ADR carried a narrow opt-in exception that stored an OpenCode Go dashboard workspace ID and auth cookie client-side for quota probing. That exception is **removed**: since issue #96, the probe uses the host's own `auth.json` `opencode-go` API key (`key`, `access`, or `token` fields) against `GET https://opencode.ai/zen/go/v1/usage` with `Authorization: Bearer`. No client workspace ID, no auth cookie, and no HTML scraping of the dashboard.

**One-Time Best-Effort Legacy Purge** — To retire the previous design safely, quota loading performs a one-time, best-effort purge of all legacy secure-storage keys for the dashboard credential set:

- Key families removed: `opencode_go_workspace_id` and `opencode_go_auth_cookie` under the secure-storage namespace.
- Matching is exact plus prefix-based (`<namespace>::<key>` and `<namespace>::<key>::...`), which also covers serverId-scoped variants and orphaned profile keys left behind by deleted server profiles.
- Best-effort by design: secure-storage read/write failures are swallowed so quota loading stays functional; an in-memory flag ensures the purge runs at most once per `QuotaProvider` instance and never blocks fetching.

**Failure Classification** — The probe reports failures as `authentication` (HTTP 401/403), `request_failed` (other non-OK HTTP status or transport errors), or `invalid_response` (unparseable payload or zero usable windows). Partial windows are optional: entries that cannot be parsed are skipped, `resetsAt` is used only when parseable, and only a payload with no usable windows is classified `invalid_response`. The Context usage popup renders a failure card keyed by this classification.

**Unofficial Endpoint** — `https://opencode.ai/zen/go/v1/usage` is not part of the official OpenCode API contract (ADR-023). It is consumed directly by the host-side probe purely as an OpenChamber-parity surface; it may change or disappear without notice and must not be treated as a supported OpenCode endpoint.

### ADR-023 Compatibility

This feature is compliant with ADR-023. Official OpenCode remains the primary source for all agent contracts and core app behavior. OpenChamber is used exclusively as an optional parity source for the quota/rate-limit feature. In the absence of OpenChamber REST endpoints, the app falls back to a hidden ephemeral shell probe without PTY process lifecycle changes, ensuring no divergence from official server capabilities. The xAI descriptor and official grok-build documentation are secondary public provider-API references only; they do not extend or redefine the official OpenCode protocol. Provider credentials remain host-owned, and this amendment adds no OpenCode endpoint or server API.

**OpenCode Go (issue #96)**: Official OpenCode still lacks a unified quota API. The OpenCode Go probe consumes the unofficial `https://opencode.ai/zen/go/v1/usage` endpoint from the host side using the host's own `auth.json` key — no client credential storage, no cookie exception, and no change to any official agent contract, lifecycle, or API semantic. This remains an isolated OpenChamber-parity surface under ADR-023, not an endorsed official endpoint.

### Post-Mortem: Shell Transport Truncation & API Proxying

During the implementation of the shell fallback, a critical flaw was discovered in the OpenCode `POST /session/:id/shell` endpoint. When multiline scripts using bash heredocs (`node <<'NODE' ... NODE`) or conditional blocks (`if ... fi`) were sent, the shell evaluation engine prematurely truncated the payload. This resulted in `unexpected end of file` or `SyntaxError` failures.

**Evolution of the Solution:**
1. **Initial Approach:** A full Node.js script was sent as a heredoc script to read `auth.json` and make `fetch()` HTTP calls to provider APIs (Anthropic, OpenRouter). Result: The script was truncated mid-way through.
2. **First Attempted Fix (Minimal JS):** The JavaScript was aggressively minimized into a one-liner without any `fetch()` logic, simply parsing `auth.json` and returning `usage: null` to prove the transport worked. Result: The transport worked (returned 5 raw results), but `QuotaProviderResult.hasVisibleData` relies on the `usage` object to group and display the providers. Because all providers returned `usage: null`, the interface showed "0 visible groups" and rendered nothing.
3. **Final Solution (Base64 One-Liner):** To restore the critical API-fetching logic without triggering the shell truncation bug, the full multi-provider JavaScript implementation was retained but minified aggressively. The entire JS string is now encoded into Base64 within Dart at compile time. The executed shell command is a strict one-liner:
   `node -e "eval(Buffer.from('BASE64_PAYLOAD','base64').toString())"`
   Result: The payload executes reliably on the host, properly queries remote provider APIs, formats the `hasVisibleData` structure, and bypasses the shell's AST parsing constraints entirely.

---

## ADR-030: OpenChamber-Driven Realtime Hardening and Permission Continuity (2026-04-18)

**Status**: Accepted

**Related**: ADR-003 (Realtime-First Sync), ADR-023 (OpenCode Contract), EXC-001 (Permission Auto-Approve)

### Context

High-latency or unstable connections during OpenChamber-driven sessions revealed edge cases in permission handling and session synchronization. Specifically, pending question/permission refreshes could race with active streams, user mutations (sends/deletes) were possible during confirmed realtime reconnect failures (risking state divergence), and pinned-session pruning occurred before authoritative session lists were fully loaded.

### Decision

1. **Safe Refresh Consolidation**: Merge pending question and permission refreshes into a single atomic lifecycle step that respects the active turn lock.
2. **Mutation Guard during Reconnect Failures**: Block user-initiated state mutations (send message, delete session, rename) when the realtime transport is in a confirmed `reconnecting` or `failed` state and the fallback polling path has not yet established a verified authoritative bridge.
3. **Authoritative Pruning Delay**: Delay the pruning of pinned or cached session references until the `loadSessions()` authoritative response is fully processed.
4. **Bounded One-Shot Reconnect Helpers**: Bounded the set of one-shot reconnect helpers to prevent memory growth during extended disconnection periods.

### Rationale

- Atomic refreshes prevent UI flickering and race conditions between competing permission/question events.
- Blocking mutations during confirmed disconnects prevents "ghost" state where the client accepts a change that the server never receives, protecting ADR-023 contract integrity.
- Authoritative pruning prevents "flickering" sessions where a pinned item disappears and reappears because the local cache was cleaned before the server confirmation arrived.
- Bounded helper sets ensure long-term stability in degraded network conditions.

### Consequences

- ✅ Improved stability during OpenChamber-driven high-latency sessions.
- ✅ Stronger ADR-023 compliance by preventing un-syncable local mutations.
- ✅ Eliminates UI flickering of pinned sessions during revalidation.
- ⚠️ Users see explicit "Connection unstable - actions disabled" state during reconnect failures.
- ❌ Mutation-only offline mode is intentionally not supported to preserve contract parity.

### Key Files

- `lib/presentation/providers/chat_provider/chat_provider_realtime_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_session_ops.dart`
- `lib/presentation/providers/chat_provider/chat_provider_message_merge_ops.dart`

### ADR-023 Compatibility

This hardening is fully compliant with ADR-023. It enforces server-authoritative state by blocking local mutations when transport integrity is lost and ensures the client waits for authoritative server lists before modifying local visibility of pinned items.

---

## ADR-031: Historical Inline Revert via OpenCode Session Revert Endpoint (2026-05-21)

**Status**: Accepted

**Related**: ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-020 (Session-Level SWR Cache), ADR-028 (Unified Scroll Ownership)

### Context

Users need the ability to rewind a conversation to a specific historical user message — undoing all subsequent turns (assistant responses, tool calls, follow-ups) and restoring the session state as it existed at that point. Without this capability, the only way to "undo" a conversation branch is to create a new session and re-prompt, losing all prior context and work.

OpenCode provides `POST /session/:id/revert` with a `messageID` body field. CodeWalk already used that endpoint for latest-turn Undo. Historical inline rewind extends the same official endpoint to any older server-confirmed user message, keeping the server authoritative for the revert boundary while reusing the existing refresh/reconcile path.

Key challenges:
- **In-flight operation protection**: Repeated rewind taps must not dispatch overlapping revert requests.
- **Local optimistic message guard**: Messages with `local_user_*` IDs are client-only artifacts that the server does not know about. They must not be exposed as rewind targets or sent to the server.
- **Composer draft restoration**: After a revert, the composer should restore the text that was present at the reverted-to user turn, enabling the user to continue from that point.
- **ADR-023 compliance**: The revert uses the official session revert endpoint; local visibility updates are an immediate reflection of the server revert boundary, not a replacement protocol.

### Decision

1. **Server-authoritative revert via `revertToTurn(messageId)`**: `ChatProvider.revertToTurn(String messageId)` calls the existing `RevertChatMessage` use case, which sends `POST /session/:id/revert` with the selected server-confirmed user `messageID`. The provider then applies `SessionRevert(messageId: messageId)`, queues composer draft restoration, refreshes the active session view, and reloads session insights.

2. **Inline historical user-message rewind trigger**: Each historical, server-confirmed user message in the chat timeline exposes a dedicated inline rewind action. The latest revertible user message keeps the existing inline Undo action. Assistant messages, non-user messages, and optimistic local user messages do not expose historical rewind.

3. **`_historyRevertInFlight` guard**: A boolean flag `_historyRevertInFlight` serializes calls to `revertToTurn`. While one revert call is in flight, subsequent `revertToTurn` requests return `false` without dispatching another server request. This narrowly prevents repeated-tap duplicate reverts without changing unrelated send, realtime, or revalidation behavior.

4. **`local_user_*` message guard**: The timeline builder only wires `onInlineRevertToHere` when the message is a `UserMessage`, is not the latest revertible message, and does not start with `local_user_`. The provider also rejects `local_user_*` IDs at the `revertToTurn` entry point so future callers cannot bypass the UI guard.

5. **Composer draft restoration**: After a successful revert, the provider restores the selected user message into the pending history composer sync via `_buildComposerDraftFromUserMessage`. The composer can then show the reverted prompt so the user can edit and resend from that point.

6. **Widget ownership**: `ChatMessageWidget` exposes an optional `onInlineRevertToHere` callback, includes that callback in its build-skip cache invalidation, and renders a distinct `settings_backup_restore` action labeled `Rewind and edit from here` when the callback is present and the latest Undo action is not shown.

7. **Permission remember companion fix**: For permission replies using `always`, CodeWalk sends `remember: true` in both the documented session-scoped reply body and the existing top-level legacy fallback. This implements ADR-023 EXC-001's durable-grant intent without changing question flows or non-`always` permission semantics.

### Rationale

- **Server-authoritative revert** follows ADR-023 contract-first policy by reusing `POST /session/:id/revert` instead of inventing client-only history truncation.
- **`_historyRevertInFlight`** prevents duplicate requests from repeated taps while keeping the change narrow and low risk.
- **`local_user_*` guard** is necessary because optimistic IDs are client-only artifacts. Sending them to the server would violate ADR-023 Pitfall P-001's ownership boundary.
- **Composer draft restoration** is a natural UX expectation: after rewinding, the user wants to continue from that point, not start from an empty composer.
- **Distinct inline action** avoids conflating latest-turn Undo with historical branch/rewind semantics.

### Consequences

- ✅ Users can rewind conversations to historical server-confirmed user messages through the official session revert endpoint.
- ✅ ADR-023 compliance maintained: the server owns the revert boundary and the client refreshes from that authoritative state.
- ✅ `_historyRevertInFlight` guard prevents duplicate historical revert requests.
- ✅ `local_user_*` messages are excluded in both UI wiring and provider entry-point validation.
- ✅ Composer draft restoration enables seamless continuation after rewind.
- ⚠ The revert operation is network-dependent; offline or disconnected sessions cannot be rewound until connectivity is restored.
- ⚠ `_historyRevertInFlight` adds another state flag to the chat provider; it must remain tightly scoped to revert dispatch unless a future ADR expands history-action serialization.
- ❌ Local-only message truncation (client-side rewind without server) is intentionally not supported to preserve ADR-023 contract integrity.

### ADR-023 Compatibility

This feature is fully compliant with ADR-023. The revert uses the official OpenCode `POST /session/:id/revert` endpoint as the server-authoritative history operation. The client never introduces a separate local-only rewind protocol. The `local_user_*` ID guard (Pitfall P-001) is respected in both timeline wiring and provider validation. No new API endpoints or contract deviations are introduced.

### Key Files

- `lib/presentation/providers/chat_provider.dart` — `revertToTurn`, `_historyRevertInFlight`, `local_user_*` guard, composer draft restoration, and refresh/insights reload after revert
- `lib/domain/usecases/revert_chat_message.dart` — use case boundary for `POST /session/:id/revert`
- `lib/data/datasources/chat_remote_datasource.dart` — session revert API call and permission `remember: true` reply payloads
- `lib/presentation/pages/chat_page/chat_page_timeline_builder.dart` — historical server-confirmed user-message callback wiring
- `lib/presentation/widgets/chat_message_widget.dart` — optional `onInlineRevertToHere` callback and rebuild cache invalidation
- `lib/presentation/widgets/chat_message/chat_message_content.dart` — inline rewind action rendering

---

## ADR-032: LaTeX Math Rendering with flutter_math_fork and Custom Markdown Delimiters (2026-05-26)

**Status**: Accepted

**Related**: ADR-007 (Modular Settings Architecture), ADR-004 (Chat Architecture with Slim Orchestrators and Decomposed Clusters)

### Context

CodeWalk v1.83.0 introduced LaTeX math rendering so that mathematical expressions in chat messages render as properly typeset formulas instead of raw LaTeX source text. This is essential for users working with LLMs on math-heavy topics (physics, engineering, statistics, formal methods).

Key challenges:
- **Library selection**: Most Dart math rendering libraries are either unmaintained, platform-dependent (WebView-based), or have limited LaTeX coverage. A pure-Dart solution is preferred to avoid WebView overhead and ensure consistent behavior across desktop and mobile.
- **Markdown delimiter integration**: Chat messages are parsed as Markdown. Math delimiters (`$...$` for inline, `$$...$$` for display) must be recognized before or alongside standard Markdown parsing without conflicting with existing syntax (code spans, emphasis, etc.).
- **Graceful fallback**: When rendering fails (unsupported LaTeX command, malformed input), the user should see a styled fallback rather than a broken widget or crash.
- **User toggle**: Math rendering is a visual preference. Some users prefer raw LaTeX for copy-paste or screen-reader compatibility. A toggle must exist in experience settings.
- **Performance**: Math rendering is computationally heavier than plain text. It must not block the chat timeline scroll or cause jank on long sessions with many expressions.

### Decision

1. **`flutter_math_fork` as the rendering engine**: Use the `flutter_math_fork` package — a pure-Dart port of KaTeX — for all LaTeX math rendering. This avoids WebView dependencies, works identically on all Flutter platforms, and provides broad LaTeX coverage aligned with KaTeX's well-tested subset.

2. **Custom Markdown delimiters**: Extend the Markdown parser to recognize `$...$` (inline math) and `$$...$$` (display/block math) as custom syntax elements. These delimiters are extracted before standard Markdown processing to prevent conflicts with code spans (`` ` ``) and emphasis (`*`/`_`). Inline math renders within the text flow; display math renders as a centered block.

3. **`MathExpressionWidget` with styled fallback**: A dedicated `MathExpressionWidget` wraps the `flutter_math_fork` render call. On successful parse, it renders the typeset formula. On parse failure, it displays the raw LaTeX source in a monospaced, subtly styled container (e.g., with a light background tint) so the user can still read and copy the expression without UI breakage.

4. **`showMathRendering` toggle in `ExperienceSettings`**: Add a boolean `showMathRendering` field to `ExperienceSettings` (ADR-007). When disabled, math delimiters are not parsed and `$...$` / `$$...$$` content renders as plain text. This gives users control over rendering overhead and raw-LaTeX visibility. The toggle persists via the existing `SettingsProvider` infrastructure.

### Rationale

- **`flutter_math_fork` over WebView-based solutions**: Pure-Dart rendering avoids the memory and latency overhead of embedding a WebView per math expression. It also works offline and on all Flutter targets (Android, iOS, macOS, Linux, Windows) without requiring an embedded browser engine.
- **Pre-extraction of delimiters**: Parsing math delimiters before standard Markdown prevents ambiguity (e.g., `$a_b$` must not trigger emphasis parsing on the underscore). This is the same strategy used by GitHub and MathJax integrations.
- **Styled fallback over silent failure**: Showing raw LaTeX in a styled container is better than a blank space, a red error box, or a crash. It preserves the information while signaling that rendering was not possible.
- **Toggle as experience setting**: Math rendering is a display preference (like font size or theme), not a data-layer concern. `ExperienceSettings` (ADR-007) is the natural home for this toggle.

### Consequences

- ✅ Users see properly typeset LaTeX math in chat messages, improving readability for math-heavy conversations.
- ✅ Pure-Dart rendering works on all Flutter platforms without WebView or network dependencies.
- ✅ Styled fallback ensures malformed LaTeX degrades gracefully instead of breaking the UI.
- ✅ `showMathRendering` toggle gives users control over rendering behavior and raw-LaTeX visibility.
- ⚠ `flutter_math_fork` is a community-maintained fork; if it becomes unmaintained, a migration path to another KaTeX/MathJax port or a WebView fallback may be needed.
- ⚠ Complex LaTeX expressions (e.g., TikZ, chemfig) outside KaTeX's subset will fall back to raw source. Users expecting full LaTeX coverage will see limitations.
- ⚠ Math rendering adds CPU cost per expression; on very long sessions with hundreds of formulas, scroll performance may need monitoring and possible lazy-render optimization.
- ❌ Does not support LaTeX rendering in code blocks or file previews — only in chat message Markdown content.

### Key Files

- `lib/presentation/widgets/math_expression_widget.dart` — `MathExpressionWidget` with `flutter_math_fork` rendering and styled fallback
- `lib/presentation/widgets/chat_message/` — integration of math delimiter parsing into chat message Markdown pipeline
- `lib/domain/settings/experience_settings.dart` — `showMathRendering` toggle field
- `lib/presentation/providers/settings_provider.dart` — toggle persistence and access via `SettingsProvider`

---

## ADR-033: Cloudflare Managed OAuth as Optional Desktop Reverse-Proxy Auth (ADR-023 Exception) (2026-05-27)

**Status**: Accepted

**Related**: ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-001 (Multi-Server Orchestration and Secure Credential Storage), ADR-007 (Modular Settings Architecture)

### Context

Some CodeWalk desktop users deploy OpenCode behind a Cloudflare Access reverse proxy that requires Cloudflare Managed OAuth identity verification before any traffic reaches the OpenCode server. This is a deployment-specific authentication layer that is invisible to the OpenCode server itself — the server only sees the standard `Authorization: Basic <creds>` header after the reverse proxy has already validated the user's identity.

Currently, CodeWalk only supports official OpenCode Basic Auth (username/password via `Authorization: Basic` header). Users behind Cloudflare Access receive HTTP 401/403 responses from the proxy before reaching the server, with no mechanism in the app to complete the OAuth dance. This blocks them from using CodeWalk entirely unless they pre-authenticate in a browser and somehow transfer session tokens — a fragile, unsupported workflow.

Official OpenCode does not define a reverse-proxy authentication mechanism. The server is unaware of any upstream proxy auth; it only expects Basic Auth. Adding Cloudflare Managed OAuth support is therefore a client-side concern that does not modify any server API contract, but it does introduce a secondary auth layer that is not part of the official OpenCode specification — triggering ADR-023 review.

### Decision

1. **Optional Cloudflare Managed OAuth flow**: Add an opt-in Cloudflare Managed OAuth authentication capability for desktop and Android platforms. Before DCR or browser launch, both platforms bind a real ephemeral `HttpServer` on `127.0.0.1`; the effective bound port defines one exact `http://127.0.0.1:<port>/oauth/callback` redirect URI that is reused unchanged for DCR, authorization, callback validation, and token exchange. Desktop opens the system browser with `LaunchMode.externalApplication`. Android asks `MainActivity` to open a browser-owned native AndroidX Custom Tab and falls back only to an `ACTION_VIEW` external browser; it never uses `OAuthWebViewPage` or another embedded WebView. The browser performs the real loopback network request to the app-owned server on both platforms. When enabled per server profile, CodeWalk performs the Cloudflare Managed OAuth authorization code flow with PKCE S256. The resulting access token is sent as `Authorization: Bearer <access_token>` on requests whose origin matches the OAuth-enabled profile only. When a `registration_endpoint` is available, Dynamic Client Registration (DCR) is performed to obtain client credentials automatically.

2. **Profile-scoped configuration**: Each `ServerProfile` (ADR-001) gains an `oauthEnabled` (bool, default `false`) field. This single toggle controls whether the profile uses Cloudflare Managed OAuth or standard Basic Auth — the two modes are mutually exclusive within a profile. This preserves OpenCode Basic Auth for non-OAuth profiles without interference.

3. **Conditional export architecture**: The `OAuthService` is implemented via Dart conditional exports: `oauth_service_io.dart` provides the IO implementation used by desktop and Android (browser launch, real local redirect server, token exchange), and `oauth_service_stub.dart` provides the unsupported implementation for non-IO targets. The conditional export pattern selects the implementation at compile time; separate capability gating prevents unsupported platforms such as iOS from exposing the flow.

4. **Platform gating**: The Cloudflare Managed OAuth flow is gated behind `AppProvider.supportsCloudflareAccessOAuth`. On desktop (macOS/Windows/Linux) and Android, the flow is enabled and uses the same app-owned loopback `HttpServer`; desktop launches an external application and Android launches a native Custom Tab with external-browser fallback. iOS remains unsupported and the UI must not expose OAuth configuration there. Rationale: reverse-proxy deployments target desktop/server and Android environments; iOS Safari app-bound domain restrictions prevent the loopback redirect pattern.

5. **Secure credential storage and diagnostic redaction**: Access and refresh tokens are stored through `OAuthTokenStorage` backed by `flutter_secure_storage`, with keys scoped by `profileId + serverUrl`. No OAuth credentials are written to SharedPreferences, log output, or debug surfaces. Callback queries, authorization codes, PKCE verifiers, provider error descriptions, OAuth endpoint URLs, raw token/DCR bodies, access or refresh tokens, client secrets, and raw exception text must not appear in logs or user-facing errors. `OAuthCredential` encapsulates the token pair and expiry.

6. **Bearer token propagation**: Requests to the OAuth-enabled profile's origin include `Authorization: Bearer <access_token>` via the Dio interceptor. The interceptor matches the request origin against the OAuth profile's server URL — only matching requests receive the Bearer header. On profile switch or when `oauthEnabled` is false, the interceptor is removed. Cross-origin requests never include the OAuth token.

7. **OAuth callback flow**: The callback accepts only an exact `GET` request using HTTP, host `127.0.0.1`, the effective port of the bound server, raw path `/oauth/callback`, exactly one non-empty matching `state`, and exactly one non-empty authorization `code` xor one non-empty provider `error`. Unrelated raw paths are non-terminal and receive 404. The first valid or invalid callback on the expected path completes the flow exactly once; later callbacks receive 409. An accepted code is exchanged with the same redirect URI and PKCE verifier. On failure, the user sees a redacted error and can retry or disable `oauthEnabled` for that profile.

8. **Health checks and OAuth challenge detection**: Health check requests load cached OAuth tokens and record OAuth challenges (e.g., 401/403 from the proxy) to trigger re-authentication when needed.

9. **Mutual exclusivity of auth modes**: OAuth and Basic Auth are mutually exclusive profile modes in this PR. An OAuth-enabled profile uses Bearer token auth exclusively; a non-OAuth profile uses standard Basic Auth. This prevents auth-header conflicts and keeps each profile's auth boundary clean.

### ADR-023 Exception Declaration

This ADR constitutes an explicit ADR-023 exception per section 3 ("Explicit Divergence") of ADR-023.

**Deviation from official behavior**: Official OpenCode defines only Basic Auth for server authentication. Cloudflare Managed OAuth introduces a secondary, pre-Basic-Auth authentication layer that is not part of the official OpenCode API contract. The client sends a Bearer token for matching-origin requests that is consumed by an upstream reverse proxy, transparent to the OpenCode server.

**Why this is acceptable**:
- The OpenCode server contract is unchanged — CodeWalk still sends the standard `Authorization: Basic` header on non-OAuth profiles and follows all server API semantics.
- The OAuth Bearer token is consumed by an upstream reverse proxy, transparent to the OpenCode server.
- No new server endpoints, no modified request/response schemas, no altered lifecycle semantics.
- The feature is opt-in and profile-scoped; servers without Cloudflare Managed OAuth are completely unaffected.
- OAuth and Basic Auth are mutually exclusive per profile — no auth-header conflicts.

### Rationale

- **Reverse-proxy auth is a deployment reality**: Enterprise and self-hosted users commonly place services behind Cloudflare Access. CodeWalk must support this to be usable in those environments.
- **Cloudflare Managed OAuth (authorization code + PKCE S256)**: This is the standard Cloudflare Access OAuth mechanism — not cookie-based auth. Authorization code flow with PKCE S256 provides the strongest security guarantees for native/desktop applications (no client secret in the app, code verifier prevents interception).
- **DCR when available**: Dynamic Client Registration automates client credential provisioning when the Cloudflare IdP exposes a `registration_endpoint`, removing manual client ID entry.
- **Conditional export pattern**: Using Dart's conditional export (`oauth_service_io.dart` / `oauth_service_stub.dart`) provides compile-time platform resolution — cleaner than runtime platform checks scattered across call sites.
- **Platform scoping via `AppProvider`**: `AppProvider.supportsCloudflareAccessOAuth` centralizes platform capability detection, consistent with the app's provider architecture. Desktop platforms (macOS/Windows/Linux) and Android are supported; iOS remains gated out.
- **Profile-scoped mutual exclusivity**: Tying the feature to `oauthEnabled` on the server profile (ADR-001) and making OAuth/Basic Auth mutually exclusive prevents accidental activation and keeps the auth boundary clean per-server.
- **Secure storage alignment**: `OAuthTokenStorage` following ADR-001's `flutter_secure_storage` pattern with `profileId + serverUrl` scoped keys prevents the same class of credential-exposure issues that ADR-001 solved for Basic Auth.

### Consequences

- ✅ Desktop and Android share one loopback transport design: bind first, derive one redirect URI from the effective port, and reuse it through DCR, authorization, validation, and token exchange.
- ✅ Android authorization is browser-owned through a native AndroidX Custom Tab or `ACTION_VIEW` external-browser fallback; the OAuth path has no embedded WebView.
- ✅ No impact on servers without Cloudflare Managed OAuth — feature is fully opt-in and profile-scoped.
- ✅ OpenCode server contract is fully preserved on non-OAuth profiles — Basic Auth is always sent.
- ✅ Secure storage via `OAuthTokenStorage` prevents OAuth credential leakage via plaintext persistence.
- ✅ Platform gating via `AppProvider.supportsCloudflareAccessOAuth` exposes the real loopback flow on desktop and Android while keeping iOS unsupported.
- ✅ Mutual exclusivity of OAuth/Basic Auth per profile prevents auth-header conflicts.
- ✅ PKCE S256 protects against authorization code interception attacks.
- ⚠ Adds a second auth layer to the connection flow for OAuth-enabled profiles, increasing time-to-first-message (browser redirect + code exchange).
- ⚠ Requires maintaining a real local HTTP redirect server for `/oauth/callback` on desktop and Android; bind failures and device/browser policies that block loopback redirects must surface as retryable, redacted errors.
- ⚠ Automated CI and contributor real-device Android validation remain required; this ADR records the implemented design and does not claim successful Android runtime validation.
- ⚠ OAuth access token expiration requires re-authentication; health checks detect proxy challenges and re-trigger the flow gracefully.
- ❌ iOS does not support Cloudflare Managed OAuth (Safari app-bound domain restrictions prevent loopback redirect); users on iOS must use VPN or switch platforms.
- ❌ Cloudflare Managed OAuth configuration is specific to Cloudflare — other reverse-proxy solutions (Authelia, Tailscale, etc.) are not covered by this ADR and would require separate exceptions if needed.

### Risk Analysis

- **Medium auth-layer risk**: If the OAuth access token expires mid-session, requests will fail with 401/403 from the proxy. Mitigation: health checks load cached OAuth tokens and record OAuth challenges; the app detects proxy 401/403 responses (distinct from OpenCode 401), re-triggers the OAuth flow with a user-visible prompt, and replays the failed request after re-auth.
- **Low contract risk**: The OpenCode server API is unmodified. The Dio interceptor adds a Bearer token for matching-origin requests only, consumed upstream. Non-OAuth profiles are completely unaffected. If a future OpenCode version adds its own Bearer-based auth, the OAuth interceptor is scoped to the profile origin and will not conflict.
- **Low data-risk**: OAuth tokens are stored in `flutter_secure_storage` with keys scoped by `profileId + serverUrl`. Clearing a server profile removes all associated OAuth credentials.
- **Medium Android integration risk**: Custom Tab provider selection, `ACTION_VIEW` fallback, browser-to-app loopback routing, and Android network policy vary by device and browser. Mitigation: retain CI coverage for the Android build and callback contract, and require contributor validation on a real Android device before claiming runtime success; never fall back to an embedded WebView.
- **Low loopback bind risk**: The callback server binds to `127.0.0.1` on an ephemeral port before DCR or browser launch, so ordinary port collisions are avoided. Bind failures or loopback-blocking device/browser policies produce retryable, redacted errors.
- **Low callback-confusion risk**: An unrelated path must not terminate the flow, while malformed requests on the expected raw path are terminal. Exact method/scheme/host/effective-port/path checks, one matching state, code/error xor validation, and a single-use completion guard limit callback spoofing and races; post-completion requests receive 409.
- **Low diagnostic-disclosure risk**: OAuth failures can carry credentials and provider details. Mitigation: logs and errors retain only coarse step/status information and omit callback queries, codes, verifiers, provider descriptions, endpoint URLs, raw token/DCR bodies, tokens, client secrets, and raw exceptions. The credential-bearing `tool/qa/oauth_loopback_probe.dart` is not retained.

### Rollback / Feature-Flag Plan

- **Immediate user rollback**: Disable `oauthEnabled` in the server profile settings. The app immediately falls back to Basic Auth only for that profile. Clear stored OAuth credentials for the profile.
- **Product rollback**: Remove `oauthEnabled` from `ServerProfile`, the Dio Bearer interceptor, and the OAuth flow code. `OAuthTokenStorage` keys are cleaned up on next profile load when `oauthEnabled` is absent.
- **Feature flag**: `oauthEnabled` per-profile IS the feature flag. There is no global toggle — each server profile controls its own OAuth state independently.

### Regression Tests

- **Basic Auth non-regression**: Existing Basic Auth connection tests under `test/unit/network` must pass unchanged when `oauthEnabled` is `false` (default).
- **Profile isolation**: Enabling OAuth on profile A must not affect profile B's connection or credential state.
- **Interceptor scoping**: The Bearer token interceptor must only attach `Authorization: Bearer` to requests matching the OAuth profile's origin; cross-origin requests must not include the OAuth token.
- **Secure storage boundary**: OAuth credentials must not appear in SharedPreferences, log output, or debug surfaces. Keys must be scoped by `profileId + serverUrl`.
- **Platform gating**: `AppProvider.supportsCloudflareAccessOAuth` must return false for iOS and the UI must not expose OAuth configuration there. Android must return true and use the IO implementation with a real `127.0.0.1` callback server and browser-owned authorization, never an embedded WebView.
- **Redirect URI continuity**: Tests must verify that the server is bound before DCR and browser launch and that the exact redirect URI derived from its effective port is reused for DCR, authorization, callback validation, and token exchange.
- **Callback validation matrix**: Tests must require exact `GET`, HTTP, `127.0.0.1`, effective port, raw `/oauth/callback`, exactly one non-empty matching `state`, and exactly one non-empty `code` xor provider `error`. Encoded or unrelated paths must be non-terminal 404s; malformed expected-path callbacks must terminate; completion must be single-use and later callbacks must receive 409.
- **Diagnostic confidentiality**: Tests must ensure logs and errors omit callback queries, codes, PKCE verifiers, provider descriptions, endpoint URLs, raw token/DCR bodies, tokens, client secrets, and raw exceptions. Credential-bearing QA probes must not be added to the repository.
- **Android browser ownership**: Android build/tests must cover the `MainActivity` method-channel launch contract, native AndroidX Custom Tab selection, and `ACTION_VIEW`-only fallback with no WebView path. CI and contributor real-device Android validation are both required; passing unit tests alone is not runtime proof.
- **Health check OAuth awareness**: Health checks must load cached OAuth tokens and record OAuth challenges for re-auth triggering.
- **Profile deletion cleanup**: Deleting a server profile must remove all associated OAuth credentials from `OAuthTokenStorage`.
- **Mutual exclusivity**: An OAuth-enabled profile must not send Basic Auth headers, and a non-OAuth profile must not send Bearer OAuth tokens.

### Key Files

- `lib/core/auth/oauth_service.dart` — `OAuthService` public API with conditional export
- `lib/core/auth/oauth_service_io.dart` — shared desktop + Android IO implementation: binds the ephemeral `127.0.0.1` `HttpServer` before DCR/browser launch, reuses the exact redirect URI throughout the PKCE flow, launches desktop with `externalApplication`, invokes Android browser launch through the platform channel, validates callbacks, enforces single-use completion, redacts diagnostics, and exchanges the code
- `lib/core/auth/oauth_service_stub.dart` — unsupported implementation for non-IO targets
- `lib/core/auth/oauth_service_result.dart` — `OAuthServiceResult` type for flow outcomes
- `lib/core/auth/oauth_token_storage.dart` — `OAuthTokenStorage` backed by `flutter_secure_storage`, keys scoped by `profileId + serverUrl`
- `lib/core/auth/oauth_credential.dart` — `OAuthCredential` encapsulating access/refresh tokens and expiry
- `lib/core/network/dio_client.dart` — Bearer token interceptor management for matching OAuth profile origin, proxy-401/403 detection
- `lib/presentation/providers/app_provider.dart` — `supportsCloudflareAccessOAuth` desktop + Android gating with iOS excluded
- `android/app/src/main/kotlin/com/verseles/codewalk/MainActivity.kt` — native Android OAuth launcher using AndroidX Custom Tabs with `ACTION_VIEW` external-browser fallback only
- `android/app/build.gradle.kts` — AndroidX Browser dependency for native Custom Tabs
- Onboarding and settings pages — `oauthEnabled` toggle and configuration UI
- `test/unit/auth/oauth_service_io_test.dart` — exact callback-origin/path/query validation, single-use completion guard, redacted token-exchange errors, trusted Cloudflare host checks, HTTPS-only OAuth endpoint trust, and metadata-origin trust for the exact configured HTTPS origin or a trusted Cloudflare Access HTTPS origin
- `test/unit/auth/oauth_token_storage_test.dart` — secure OAuth credential storage and scoping
- Tests under `test/unit/network` — Bearer interceptor scoping, health check OAuth challenge detection, Basic Auth non-regression

---

## ADR-034: Density-Aware Spacing Tokens via `AppDensitySpacing` Static Helper (2026-05-30)

**Status**: Accepted

**Related**: ADR-014 (Centralized MD3 Design Tokens for Shapes and Brand Colors), ADR-007 (Modular Settings Architecture)

### Context

Spacing values (horizontal/vertical padding, gaps, content insets) for chrome and composer surfaces were hardcoded as magic `EdgeInsets`/`SizedBox` constants scattered across `chat_page_chrome.dart` and `chat_input_widget.dart`. These values did not respond to the user's `AppDensity` preference (`extraDense`/`dense`/`normal`/`spacious`/`extraSpacious`), meaning compact users saw the same spacing as default users and spacious users got no extra breathing room.

ADR-014 centralized **shape** tokens (`AppShapes`) and **brand color** tokens (`BrandColor`) as static constants, but these are density-agnostic — `AppShapes.extraSmall` is always `BorderRadius.circular(4)` regardless of user preference. Spacing is a fundamentally different token category because it must vary per density tier, making static constants insufficient.

### Decision

1. **`AppDensitySpacing` static helper class**: Introduce a private-constructor static class in `app_theme.dart` (alongside `AppTheme`) that provides density-parameterized spacing methods. Every method accepts `AppDensity density` and returns a `double` or `EdgeInsets` via Dart 3 switch expressions over the 5-tier `AppDensity` enum.

2. **Token categories**:
   - **Horizontal padding**: `horizontalPadding(density)` — composer rows, chrome edges
   - **Vertical padding**: `chipRowVerticalPadding(density)`, `inputRowVerticalPadding(density)` — composer chip/input rows
   - **Gaps**: `itemGap(density)`, `smallGap(density)`, `mediumGap(density)` — element spacing
   - **Content padding**: `textFieldContentPadding(density)`, `listTileContentPadding(density)` — inner widget insets
   - **Chrome-specific**: `appBarTitleSpacing(density)`, `syncChipRightPadding(density)`, `searchResultLabelPadding(density)`, `sectionHeaderPadding(density)`, `headerChipPadding(density)`, `overlayCardPadding(density)`
   - **Composer-specific**: `blockReasonInnerPadding(density)`
   - **Convenience builders**: `composerChipRowPadding(density)`, `composerPopoverRowPadding(density)`, `composerInputRowPadding(density)` — composed from primitive tokens

3. **Replace hardcoded constants**: All `EdgeInsets.fromLTRB(...)` and `SizedBox(width: ...)` magic numbers in chrome and composer surfaces must reference `AppDensitySpacing.*` methods instead.

4. **No `AppShapes`/`BrandColor` extension**: `AppDensitySpacing` is a separate class, not an extension of `AppShapes` or `BrandColor`, because shape and color tokens are density-agnostic constants while spacing tokens are density-parameterized functions.

### Rationale

- **Density-aware spacing is a user preference**: The `AppDensity` enum in `ExperienceSettings` (ADR-007) expresses the user's visual density preference. Spacing tokens must respond to it — static constants cannot.
- **Eliminates magic numbers**: ~25 hardcoded `EdgeInsets`/`SizedBox` literals across chrome and composer surfaces are replaced with named, density-aware references, making the spacing contract explicit and auditable.
- **Atomic scale adjustments**: Changing a spacing tier value (e.g., normal horizontal padding from 12 to 14) propagates automatically to all surfaces using that token.
- **Separate from ADR-014 shapes/colors**: Shapes (border radii) and brand colors are fixed design constants. Spacing is a density-responsive design variable. Combining them would create a class with conflicting semantics (some static, some parameterized).
- **Static helper over instance**: A private-constructor static class follows the same pattern as `AppShapes` and keeps the API simple — call sites pass `appDensity` from their build context or provider, with no DI or instantiation overhead.

### Consequences

- ✅ All chrome and composer spacing responds to the user's `AppDensity` preference — compact layouts are tighter, spacious layouts breathe more.
- ✅ Magic `EdgeInsets`/`SizedBox` constants eliminated from chrome and composer surfaces.
- ✅ Named spacing tokens make the design contract explicit and auditable.
- ✅ Atomic scale adjustments propagate to all consumers automatically.
- ✅ Follows the same centralized-token philosophy as ADR-014 for a new token category.
- ⚠ Every new density-sensitive surface must use `AppDensitySpacing` methods instead of inline constants; enforcement is by convention, not compiler-checked.
- ⚠ Adding new spacing tokens requires updating `AppDensitySpacing` with all 5 tiers and verifying downstream usage.
- ❌ Static helper cannot be hot-replaced by theme extensions or DI; density must always be passed as a parameter.

### Key Files

- `lib/presentation/theme/app_theme.dart` — `AppDensitySpacing` class definition
- `lib/presentation/pages/chat_page/chat_page_chrome.dart` — chrome surface spacing consumers
- `lib/presentation/widgets/chat_input_widget.dart` — composer surface spacing consumers
- `lib/domain/entities/experience_settings.dart` — `AppDensity` enum definition

---

## ADR-035: Message-Derived Selection Fallback with Explicit-Override Precedence (2026-05-30)

**Status**: Accepted

Related: historical Feature 7 workstream; `ROADMAP.md` is intentionally removed and current implemented behavior is tracked in `BEHAVIOR.md`.

### Context

When a user reopens an existing session, CodeWalk must restore the agent, model, and variant that were last active in that session. The existing `_sessionSelectionOverridesByKey` map only stores overrides created by explicit user actions — sessions without an explicit override fall back to global defaults, which may not reflect what was actually used. OpenChamber solves this with `restoreSessionStateFromMessages()` which reads `providerID`, `modelID`, and `agent` from the last assistant message metadata. Without a similar mechanism, reopening a session shows incorrect provider/model/agent until the server sends the first assistant message, creating a confusing UX mismatch.

### Decision

Implement a three-tier selection restoration hierarchy with explicit-override precedence:

1. **Explicit override** (highest priority): user-initiated selection changes stored in `_sessionSelectionOverridesByKey` with `isExplicit: true`. Never overridden by the fallback.
2. **Message-derived fallback** (middle priority): `_restoreSelectionFromMessages()` scans the LRU session message cache backwards for the last `AssistantMessage` with valid `providerId`/`modelId`/`mode`/`variant` metadata. Activated when:
   - No override exists for the session.
   - The existing override is stale (provider/model no longer in catalog, agent unresolvable).
   - The existing override was set non-explicitly (e.g. from config sync or session-switch continuity).
3. **Global defaults** (lowest priority): when both override and message scan fail, the current global selection remains unchanged.

Key design decisions:
- **LRU cache-first scanning**: `_restoreSelectionFromMessages` reads from `_cachedSessionMessages(sessionId)` (the SWR LRU cache, ADR-020), not from `_messages` directly, because during `selectSession()` the `_messages` list may still hold the previous session's data while `_currentSession` has already switched.
- **Neutral-message filtering**: `_isSelectionNeutralAssistantMessage` excludes summary and compaction assistant messages from the scan, since these are internal bookkeeping artifacts that do not represent real user-facing model/agent selections.
- **Override promotion**: when the message fallback successfully restores a selection, it persists the result as an explicit override (`_storeCurrentSessionSelectionOverride(isExplicit: true)`), so subsequent opens are cache-first without needing to rescan messages.
- **Non-explicit override demotion**: when `_applySessionSelectionOverride` encounters an `isExplicit: false` override (from config sync or continuity), it runs the message fallback which may supersede the non-explicit value.

### Rationale

- Without message-derived fallback, session reopen always shows global defaults instead of the last-used provider/model — a UX regression vs OpenChamber parity.
- The `isExplicit` flag prevents the fallback from undoing deliberate user choices while still recovering accurate state for non-explicit overrides.
- LRU cache-first scanning avoids a race condition where `_messages` still holds the previous session's data during the `selectSession()` transition.
- Override promotion makes the fallback a one-time cost: after the first successful scan, subsequent opens read the persisted override directly.
- Neutral-message filtering prevents summary/compaction artifacts from polluting the selection — these messages carry the model metadata of the compaction agent, not the user's chosen model.

### Consequences

- ✅ Reopened sessions show the correct agent/model/provider without waiting for the first server assistant message.
- ✅ OpenChamber parity for `restoreSessionStateFromMessages()`.
- ✅ Explicit user selections are never overridden by the fallback mechanism.
- ✅ Override promotion makes the message scan a one-time cost per session.
- ⚠ The LRU cache may be empty on first visit (cold start) — the fallback silently returns `false` and global defaults apply until the first assistant message arrives.
- ✅ Variant is now parsed from the server assistant message `variant` metadata field, enabling accurate model-variant restoration alongside provider/model/mode.
- ❌ The fallback scans backwards through all cached messages — for very long sessions with no metadata-bearing messages, this is O(n) with no early exit beyond the first match.

### Key Files

- `lib/presentation/providers/chat_provider/chat_provider_context_state_ops.dart` — `_applySessionSelectionOverride` with explicit-override precedence and fallback dispatch
- `lib/presentation/providers/chat_provider/chat_provider_selection_helpers.dart` — `_restoreSelectionFromMessages` (LRU cache-first backward scan), `_storeCurrentSessionSelectionOverride` (override promotion), `_isSelectionNeutralAssistantMessage`
- `lib/presentation/providers/chat_provider/chat_provider_message_state_ops.dart` — `_adoptSelectionFromAssistantMessage` (realtime adoption from streaming messages), `_isSelectionNeutralAssistantMessage` definition

## ADR-036: Userspace Tailscale Transport with Profile-Scoped Activation (2026-05-31)

**Status**: Accepted

### Context

Users operating behind restrictive firewalls or in zero-trust networks often cannot reach their OpenCode server directly. Tailscale provides secure overlay networking, but the standard approach requires a system-level Tailscale daemon (`tailscaled`) with root privileges — unsuitable for desktop GUI apps and impossible on Android without root. The app needs a built-in, per-profile transport option that works without system-level installation, integrates cleanly with the existing Dio HTTP stack (including SSE streaming and request cancellation), and does not interfere with regular HTTP connections for non-Tailscale profiles.

### Decision

Embed a `package:tailscale` userspace Tailscale node directly in the app process:

1. **One node per process**: a singleton `TailscaleNode` is initialized on first use and shared across the app lifecycle. Only one active Tailscale identity runs at a time.
2. **Profile-scoped activation**: `ServerProfile.tailscaleEnabled` (boolean, per-profile) controls whether the Tailscale transport is active for that profile. Only the currently active profile's Tailscale setting takes effect — switching profiles reconfigures the transport.
3. **Custom Dio `HttpClientAdapter`**: a dedicated adapter routes HTTP requests through the userspace Tailscale node when the feature is enabled. The adapter preserves SSE streaming (chunked transfer) and respects Dio `CancelToken` for request cancellation — critical for the chat SSE stream (ADR-018).
4. **Inactive Tailscale health returns unknown**: when `tailscaleEnabled` is `false`, the Tailscale health check does not report "unhealthy" — it returns an "unknown" status so the health dashboard does not show a false-negative for profiles that intentionally skip Tailscale.
5. **Unsupported platforms**: Web and Windows are excluded (no userspace networking support). On these platforms, `tailscaleEnabled` is ignored and standard HTTP is used unconditionally.
6. **Interactive auth UX**: `AppProvider` exposes reactive Tailscale auth state so the UI can respond to login and machine-authorization requirements without surprising the user:
   - `tailscaleNeedsLogin` — the node has no identity; user must authenticate.
   - `tailscaleNeedsMachineAuth` — the node is registered but the tailnet admin has not yet approved it.
   - `tailscaleAuthUrl` — the URL to present to the user for login/approval.
   - `tailscaleMessage` — human-readable status text from the Tailscale node.
   - `authenticateTailscale()` is the single entry point for manual auth: if the node is not running, it starts the transport first (`_applyTailscaleTransport`) then launches the auth URL; if already running, it launches the auth URL directly.
   - `_applyTailscaleTransport` no longer auto-launches auth URLs — the previous auto-launch caused double browser tabs when both the transport setup and the auth listener fired. Auth URL launch is now exclusively in `authenticateTailscale()` or the auth panel.
   - The onboarding wizard (`onboarding_wizard_page.dart`) and server settings (`servers_settings_section.dart`) include Tailscale auth panels that show per-state UI (needs-login prompt, machine-auth wait, connected confirmation).

### Rationale

- Userspace networking avoids the need for root/system-level `tailscaled` — essential for Android and sandboxed desktop environments.
- One node per process keeps memory and auth-state footprint minimal; multiple simultaneous Tailscale identities would require complex routing and credential isolation for no proven use case.
- Profile-scoped activation mirrors the existing pattern (ADR-001, ADR-033) and prevents cross-server credential leakage.
- A custom `HttpClientAdapter` integrates at Dio's transport layer without touching higher-level SSE/streaming logic — minimal blast radius.
- Returning "unknown" health for inactive Tailscale avoids misleading the user into thinking Tailscale is broken when it is simply not enabled for that profile.

### Consequences

- ✅ Secure overlay connectivity without system-level Tailscale installation.
- ✅ Per-profile opt-in matches existing credential-isolation patterns (ADR-001, ADR-033).
- ✅ SSE streaming and cancellation semantics preserved through the custom adapter.
- ✅ No false health alerts for profiles that do not use Tailscale.
- ✅ Vendored `package:tailscale` under `third_party/tailscale` isolates the dependency from pub ecosystem churn and gives full control over native-asset build hooks.
- ✅ Windows release builds succeed — `hook/build.dart` no-ops on Windows (where the Tailscale stub is used) so native-assets hooks cannot break the Windows toolchain.
- ⚠ Only one Tailscale identity is active at a time — switching profiles requires re-authentication if the new profile targets a different tailnet.
- ⚠ Vendored package requires manual updates when upstream `package:tailscale` changes.
- ❌ No Web or Windows support — userspace networking is unavailable on these platforms; Windows uses the stub only.
- ❌ Cannot coexist with a system-level `tailscaled` on the same machine (port/auth conflicts) — the user must choose one or the other.
- ⚠️ Re-authentication requires explicit user action via the auth panel (onboarding or settings); the app no longer auto-redirects to the browser, so a disconnected Tailscale node will stay disconnected until the user initiates auth.

**Addendum** (as-implemented, device-validated):

- Single shared device identity: all profiles share one state directory (`tailscale_node`) and one stable hostname (`codewalk-<os>`); login once covers every profile and switching profiles never restarts a connected node. A sole legacy per-profile identity is adopted once when it is the only credential holder.
- Interactive login without auth keys: the preflight rejection blocking `NeedsLogin` was removed; explicit user-action auth is preserved with no auto-launch.
- Transport-first health: health is unknown (never unhealthy) while not connected; the custom Dio adapter applies a bounded head timeout (Dio does not time out custom adapters) and handles bodyless-request EOF.
- Android login via Custom Tab with external fallback (no WebView), auto-return to foreground on connect, and explicit logout clearing credentials (reset also drops identity).
- No ADR-023 exception needed: transport-only, no OpenCode contract changes.

### Key Files

- `lib/data/services/tailscale_service.dart` — `TailscaleNode` singleton, lifecycle, and health check
- `lib/data/models/server_profile.dart` — `tailscaleEnabled` field on `ServerProfile`
- `lib/data/network/tailscale_http_adapter.dart` — custom `HttpClientAdapter` with SSE streaming and cancellation support
- `lib/data/services/server_health_service.dart` — Tailscale health integration (unknown status when inactive)
- `third_party/tailscale/` — vendored `package:tailscale` with patched `hook/build.dart` (no-op on Windows)
- `lib/presentation/pages/onboarding/onboarding_wizard_page.dart` — Tailscale auth panel in onboarding flow
- `lib/presentation/pages/settings/servers_settings_section.dart` — Tailscale auth panel in server settings

---

## ADR-037: Chat Viewport and Scroll/Follow Synchronization Revamp (2026-06-05)

**Status**: Accepted

### Context

The chat viewport experienced race conditions where the screen bounced or jumped during streaming updates and SWR/REST status refreshes. The synchronization state was fragmented across ~12 boolean/enum flags, side-effects were executed inside the timeline builder, and transient REST status refreshes temporarily reported `busy` after `session.idle` completed, resetting settled states and re-triggering auto-scroll adjustments.

### Decision

Consolidate the viewport state and scroll follow behavior to stabilize synchronization:

1. **_ScrollFollowMode Enum**: Define `following`, `pausedByUser`, and `reading` modes in a single enum to coordinate scroll tracking.
2. **Turn-Scoped Reveal Guard**: Add `_lastRevealedAssistantMessageId` to `_ChatPageState` to lock the final assistant message of a turn from being re-revealed on subsequent status updates.
3. **Time-Windowed REST Status Guard**: Replace the one-shot `_sseSettledToIdleSessionIds` set with a time-windowed `_sseSettledAtBySessionId` map to suppress transient REST status busy pulses for 4 seconds after SSE completion.
4. **Move Sync Concerns out of Build**: Extract the synchronization calls (`_syncSessionScrollState`, `_syncResponseViewportPolicy`, etc.) from the timeline build phase and call them sequentially inside `_handleChatProviderChanged` listener.
5. **Robust Metric Snaps and Restores**: Simplify `_handleScrollMetricsChanged` to snap only during active responding updates, and add retry loops to `_consumeQueuedCachedViewportRestore` when scroll clients or layout are not yet ready.
6. **No Entrance Motion on Timeline Entries**: Remove entrance animation from main timeline entries to prevent layout-phase animation side-effects from conflicting with scroll synchronization. Passive auto-follow uses non-animated `jumpTo` with bounded retry instead of animated scrolls, ensuring immediate viewport positioning without animation-induced metric drift.

### Rationale

- Consolidating states into `_ScrollFollowMode` replaces fragmented boolean flags with a single state machine, preventing conflicting viewport states.
- Monotonic Turn-Scoped Reveal Guard blocks redundant scroll jumps once a turn has settled.
- Time-Windowed status merging provides defense-in-depth against transient SWR updates.
- Moving sync logic out of build phase prevents layout-phase rebuild races.
- Removing entrance animation from timeline entries eliminates a class of scroll metric drift where animation-driven size changes conflict with scroll snap/restore logic during streaming and passive auto-follow.

### Consequences

- ✅ Viewport and scroll synchronization remains stable during active stream updates and SWR refreshes.
- ✅ No layout shifts or scroll bounces occur on background resume or session switches.
- ✅ Pagination, search navigation, and file explorer viewport ownership are fully preserved.
- ✅ Main timeline entries render without entrance animation, eliminating animation-triggered scroll metric drift.
- ⚠ Deferring `setState` to post-frame callback is required when scroll changes trigger state updates during layout.

**Note** (commits `6bda4ac`, `89aef8e`): Reader-owned viewport state is now preserved when active incoming response updates arrive below the visible reading position:
1. **Passive auto-follow respects reading-mode viewport** — streaming response content that grows below the user's visible reading position no longer yanks the viewport downward; auto-follow only engages when the user is already at or near the bottom.
2. **Reader-owned scroll position is stable across active-turn content growth** — the viewport anchor is maintained while the user is reading earlier content, even as new tokens or tool-call bubbles append below.

### Key Files

- `lib/presentation/pages/chat_page.dart`
- `lib/presentation/pages/chat_page/chat_page_runtime_support.dart`
- `lib/presentation/pages/chat_page/chat_page_scroll_coordinator.dart`
- `lib/presentation/pages/chat_page/chat_page_timeline_builder.dart`
- `lib/presentation/pages/chat_page/chat_page_lifecycle.dart`
- `lib/presentation/providers/chat_provider.dart`
- Ref: e8ff8a78

---

## ADR-038: Disable On-Device STT Engines on Windows Desktop (2026-06-07)

**Status**: Superseded by ADR-044 for Windows runtime behavior; retained as historical mitigation context.

**Related**: ADR-006 (Speech Input Architecture with `SpeechInputService` and Platform Policy)

### Context

The Windows desktop build of CodeWalk is unusable for speech-to-text. Issue #43 reports that **all** STT engines close the application automatically when the user activates voice input:

> "Whenever I try to use the speech-to-text function on Windows, the application closes automatically. This happens whether I use the native option or other models like Whisper or ParaKeet."

The user-visible behavior is a hard crash with no error dialog, so the cause must be a native-side segfault that bypasses Dart's exception handling. Two distinct crash surfaces are in play:

1. **`record: ^6.0.0` → `record_windows: 1.0.7` (MediaFoundation).** All on-device engines (Sherpa, Moonshine, Parakeet, SenseVoice) use the `AudioRecorder` API for microphone capture. The upstream issue `llfbandit/record#453` documents an `EXCEPTION_ACCESS_VIOLATION_READ / 0x0` in `mtx_do_lock` (MediaFoundation mutex init) that takes down the host process. `record_windows 1.0.7` ships the most recent fix ("Crashes (on Flutter 3.35.1 only ?)"), but the issue is not fully closed across all Windows + Flutter + driver combinations.
2. **`speech_to_text: 7.3.0` (Native) on Windows.** The Windows implementation is documented as **beta** and uses the UWP Speech Recognition APIs. Failures during `speech.initialize()` or `speech.listen()` (privacy settings disabled, missing language pack, online speech recognition off) can segfault the process through the same COM/MediaFoundation surface.

Because the crash is in native code, **Dart `try/catch` cannot catch it** — the only safe mitigation is to prevent the buggy code path from being invoked on Windows.

### Decision

Disable the on-device STT engines (Sherpa, Moonshine, Parakeet, SenseVoice) on Windows desktop. The Native engine (UWP speech recognition) remains available; the chat input and settings UI must surface that the on-device engines are intentionally disabled on Windows and explain why.

1. **Centralized platform support table** — introduce `lib/presentation/utils/speech_engine_platform_support.dart` as the single source of truth for which engine works on which platform. Chat input (`_ChatInputWidgetState`) and the speech settings section (`_SpeechSettingsSectionState`) both delegate to this class instead of duplicating the platform check, so they cannot drift.
2. **Exclusions on Windows** — every engine that depends on `record` is reported as unsupported on Windows (`isMoonshineSupported`, `isParakeetSupported`, `isSenseVoiceSupported` → `false`; `isSherpaSupported` → `false` for the same reason, even though `sherpa_onnx` does ship a Windows build). Linux and macOS keep the full on-device engine set. Web still uses the Native path only.
3. **Auto-migrate existing Windows selections** — `SettingsProvider.initialize()` checks the persisted `speechToTextEngine`. If a Windows user has Sherpa/Moonshine/Parakeet/SenseVoice stored from a previous install, the value is migrated to `Native` and the change is persisted. This prevents a returning user from landing on a disabled engine after the next app launch.
4. **Updated UI copy** — `Settings > Speech` on Windows shows the existing `speechNativeSTTWorks` info card (now accurate, no false promise about a Sherpa fallback), a new `speechOnDeviceWindowsDisabled` warning card explaining the limitation and pointing the user to the Native engine, and the on-device engine radio tiles appear disabled with platform-specific hint text.
5. **i18n** — a new `speechOnDeviceWindowsDisabled` key is added to `englishTemplate` in `tool/i18n/arb_strings.dart`. All 13 non-English locale blocks have their stale `speechNativeSTTWorks` translation removed so they fall back to the new accurate English copy; translators can fill in proper localizations in a follow-up.

### Rationale

- The user impact (app closes) is more severe than the feature loss (no on-device STT on Windows). Native UWP speech recognition is a serviceable fallback and is the only STT path that does not depend on `record`.
- Centralizing the platform support table prevents future drift between the chat input and the settings UI when other engines or platforms are added.
- Auto-migrating existing Windows selections avoids a class of "I opened the app and it just doesn't speak anymore" support tickets, because the change is transparent — the user wakes up on Native instead of being silently switched during a settings change.
- The UI copy is the load-bearing piece for user trust: the on-device engines are not "broken on my machine", they are intentionally disabled because the underlying microphone plugin is the problem. The error card plus the disabled radio tiles make that explicit.
- Keeping `record: ^6.0.0` pinned in `pubspec.yaml` (rather than upgrading to `record 7.0.0` or `record_windows 2.0.0`) is intentional — both require Flutter 3.44/Dart 3.12 which is above the current `sdk: ^3.8.1` constraint, and the risk of a major-version audio regression on macOS/Linux outweighs the theoretical Windows benefit. The platform exclusion is the targeted mitigation.

### Consequences

- ✅ Windows users no longer experience a hard crash when activating voice input. The app stays responsive and surfaces a clear explanation in the settings.
- ✅ The chat input and settings UI cannot disagree about which engines work on which platform — both delegate to `SpeechEnginePlatformSupport`.
- ✅ Existing Windows users with on-device selections are silently migrated to Native on next launch, so the change is non-disruptive.
- ✅ Linux and macOS keep the full on-device engine set (Moonshine/Parakeet/SenseVoice/Sherpa) with no behavioral change.
- ⚠ On Windows, the only STT path is Native (UWP). If the OS speech privacy settings or online speech recognition are misconfigured, the user sees the existing `_buildUnavailableReason` hint and no transcription, but the app still does not crash.
- ⚠ Users who explicitly want on-device STT on Windows must wait for either `record_windows` to ship a stable fix or for an alternative microphone capture strategy (e.g., direct MediaFoundation bindings). The exclusion can be reverted by changing the `SpeechEnginePlatformSupport` flags and the Windows branch in `SettingsProvider`.
- ❌ On Windows, the on-device engine selection UI remains visible (so the user understands what is being disabled) but is non-interactive. The radio tiles, model management cards, and per-engine sub-cards all hide via the existing `_supports*` gates.
- ❌ The 13 non-English `speechNativeSTTWorks` translations are removed and fall back to English until translators update them. This is the expected behavior of the safe i18n workflow.

### Key Files

- `lib/presentation/utils/speech_engine_platform_support.dart` — new centralized platform support table
- `lib/presentation/widgets/chat_input_widget.dart` — chat input engine support delegates to the table
- `lib/presentation/pages/settings/sections/speech_settings_section.dart` — settings section delegates to the table + Windows info card
- `lib/presentation/providers/settings_provider.dart` — Windows STT selection auto-migration
- `lib/presentation/services/speech_input_service_stt.dart` — existing Windows-specific `_buildUnavailableReason` hint retained for Native init failures
- `lib/l10n/app_en.arb` + 13 locale ARBs — `speechOnDeviceWindowsDisabled` added; `speechNativeSTTWorks` updated; non-English translations removed for safe fallback
- `tool/i18n/arb_strings.dart` — source of truth updated, then `generate_arb.dart` + `flutter gen-l10n` regenerated
- `test/unit/presentation/speech_engine_platform_support_test.dart` — per-platform regression coverage (issue #43)
- `test/unit/providers/settings_provider_test.dart` — Windows migration regression coverage
- `BEHAVIOR.md` — new "Windows on-device STT is intentionally disabled" section + updated platform table
- `CODEBASE.md` — new "Speech-to-Text Platform Support" cluster section
- Ref: issue #43

---

## ADR-039: Real Windows STT Fix — Actionable Settings Links and Typed Microphone Preflight (2026-06-08)

**Status**: Accepted for actionable settings links and typed preflight; Windows engine policy superseded by ADR-044.

**Related**: ADR-006 (Speech Input Architecture), ADR-023 (Official OpenCode contract-first compatibility), ADR-038 (historical Windows mitigation — disable on-device engines).

### Context

ADR-038 mitigated the Windows STT hard crash by disabling the on-device engines (Sherpa, Moonshine, Parakeet, SenseVoice) and force-migrating saved Windows selections to Native. The user still cannot use third-party STT, and the Native error message is generic. Issue #43 explicitly requests (a) a real fix for third-party STT, (b) actionable links to open the relevant Windows settings, and (c) a runtime permission prompt if Windows supports it.

Research established three facts that shape the partial fix:

1. `record: ^6.0.0` → `record_windows: 1.0.7` (MediaFoundation) hard-crashes the host process with `EXCEPTION_ACCESS_VIOLATION_READ` (llfbandit/record#453). Dart `try/catch` cannot catch a native segfault, so re-enabling the current `record` code path is not safe.
2. `permission_handler_windows` does not implement a real microphone permission check or prompt for unpackaged Win32 apps; it returns a hardcoded `GRANTED`.
3. Windows does not show a runtime microphone permission prompt for unpackaged Win32 apps. The realistic flow is: probe capture, report the typed status (`allowed` / `denied` / `noInputDevice` / `deviceBusy` / `unknown`), and offer a one-tap link to the exact Settings page via `url_launcher`.

A full re-enable of the on-device engines on Windows requires a validated WASAPI capture backend (a new native C++ plugin that uses `IAudioClient` shared mode, never touches MediaFoundation, and is built and smoke-tested on a Windows host). Shipping that without a Windows CI gate risks reintroducing the very crash the user reported. The partial fix in this ADR ships the parts that are independently useful and well-tested on non-Windows: the actionable settings links, the typed microphone preflight, the `SpeechAudioCapture` lifecycle cleanup, and the architecture for adding the WASAPI backend later.

### Decision

Build on top of ADR-038 (still the runtime contract) and add the parts of the fix that are independently useful on Windows, while keeping the on-device engines disabled until a validated WASAPI capture backend lands.

1. **Actionable Windows settings helpers** — `WindowsSettingsLinks` wraps `url_launcher` with three official Microsoft Settings URIs: `ms-settings:privacy-microphone`, `ms-settings:privacy-speech`, and `ms-settings:speech`. The helpers no-op on non-Windows targets.
2. **Typed Windows microphone preflight** — `WindowsMicrophoneService.probe()` exposes `WindowsMicrophoneAccessStatus` (`allowed` / `denied` / `noInputDevice` / `deviceBusy` / `unknown` / `notSupported`) over a `codewalk/windows_microphone` MethodChannel. The probe fails soft: any `PlatformException` maps to `unknown`, any `MissingPluginException` maps to `notSupported`. The EventChannel surface (`codewalk/windows_microphone_stream`) raises `MicrophoneBackendUnavailableException` when the native side is missing so the engine can fall back to Native.
3. **Actionable Native STT preflight** — `SttSpeechInputService._buildUnavailableReason` probes the Windows microphone access status first and returns a specific reason with a stable reason key (`microphoneDenied` / `noInputDevice` / `deviceBusy` / `speechPrivacy`) that the UI can map to the correct settings link.
4. **Actionable composer snackbar** — the chat input failure path on Windows shows a snackbar with an action button whose target URI is picked from the typed `unavailableReasonKey` (`speechPrivacy` / `noInputDevice` → speech settings, `deviceBusy` / `microphoneDenied` / `generic` → microphone privacy). Non-Windows targets keep the existing copy.
5. **`SpeechAudioCapture` lifecycle cleanup** — the on-device engines no longer create their own `AudioRecorder` instances; the wrapper owns the recorder lifecycle end-to-end so the previously-leaked `AudioRecorder` is no longer reachable. This change is platform-neutral and fixes a latent leak that affected Linux/macOS too.
6. **Settings UI** — the Windows setup card in `Settings > Speech` is now actionable: three buttons (microphone, speech privacy, speech language) that launch the corresponding `ms-settings:` URI. On non-Windows the card is hidden.
7. **i18n** — new keys `speechOpenMicrophoneSettings`, `speechOpenSpeechPrivacy`, `speechOpenSpeechSettings`, `speechWindowsSetupHint` are added in English; non-English locales fall back to English (expected behavior of the safe i18n workflow).
8. **Regression coverage** — new unit tests cover `WindowsSettingsLinks` URIs and `WindowsMicrophoneService.probe()` (typed status parsing + `PlatformException` + `MissingPluginException` mapping). Existing tests assert that Windows still force-migrates on-device selections to Native so the user never lands on a crashing engine.
9. **On-device engine re-enable on Windows is deferred** — the WASAPI capture backend (a new C++ plugin using `IAudioClient` shared mode, no MediaFoundation) is the follow-up deliverable. Until it is built and validated on a Windows host, the on-device engines remain disabled on Windows and the actionable settings card is the user-facing remediation.

### Rationale

- The user's primary ask in issue #43 is the actionable settings links; this ADR ships them with full test coverage and no platform risk.
- The Native STT preflight is independently useful: even without re-enabling the on-device engines, the user gets a specific reason + one-tap remediation for every Windows failure mode.
- The `SpeechAudioCapture` lifecycle cleanup is a latent leak fix that is worth shipping on its own and unblocks the future WASAPI backend.
- Shipping a Windows C++ plugin without a Windows CI gate risks reintroducing the original crash. The follow-up is well-defined and can land once `release.yml`'s `windows-latest` job is wired into the regular CI feedback loop.

### Consequences

- ✅ The user can open the exact Windows settings page from `Settings > Speech` and from the chat input failure snackbar.
- ✅ The Native engine reports a specific reason (microphone privacy / no input device / device busy / speech privacy) on Windows; the user gets a one-tap action that opens the relevant Settings page.
- ✅ The on-device engines no longer leak the legacy `AudioRecorder` instance on Linux/macOS.
- ✅ Existing Windows users with on-device selections are still force-migrated to Native so they never land on a crashing engine.
- ⚠ The on-device engines (Sherpa, Moonshine, Parakeet, SenseVoice) are still disabled on Windows. A validated WASAPI capture backend is required to re-enable them; this is tracked as a follow-up to ADR-039.
- ⚠ The `ms-settings:` URIs are only resolvable on Windows 10/11. On other platforms the helpers return `false` so the UI can hide the action button.
- ❌ The non-English `speechNativeSTTWorks` translation remains removed and the new `speechOpen*` / `speechWindowsSetupHint` keys fall back to English until translators update them. This is the expected behavior of the safe i18n workflow.
- ❌ This ADR does not address `record 7.0.0` / `record_windows 2.0.0` upgrades (still blocked by the SDK constraint), MSIX packaging (out of scope), or the WASAPI capture backend (follow-up).

### Key Files

- `lib/presentation/utils/windows_settings_links.dart` — `url_launcher` wrappers for the three Microsoft Settings URIs
- `lib/presentation/services/windows_microphone_service.dart` — typed probe + EventChannel bridge + `MicrophoneBackendUnavailableException`
- `lib/presentation/services/speech_audio_capture.dart` — engine-side abstraction with end-to-end `AudioRecorder` lifecycle (Windows is currently a no-op stub for the on-device engines)
- `lib/presentation/services/speech_input_service_stt.dart` — Native STT preflight with `unavailableReasonKey`
- `lib/presentation/services/speech_input_service_{sherpa,moonshine,parakeet,sensevoice}_io.dart` — on-device engines now consume `SpeechAudioCapture` and no longer create their own `AudioRecorder`
- `lib/presentation/pages/settings/sections/speech_settings_section.dart` — actionable Windows setup card
- `lib/presentation/widgets/chat_input/chat_input_speech_controller.dart` — actionable snackbar on Windows; action target derived from `unavailableReasonKey`
- `lib/l10n/app_en.arb` + 13 locale ARBs — `speechOpen*` / `speechWindowsSetupHint` keys; `speechNativeSTTWorks` updated
- `tool/i18n/arb_strings.dart` — source of truth updated, then `generate_arb.dart` + `flutter gen-l10n` regenerated
- `test/unit/presentation/windows_settings_links_test.dart` — new helper unit tests
- `test/unit/services/windows_microphone_service_test.dart` — new probe unit tests (happy path + `PlatformException` + `MissingPluginException`)
- `BEHAVIOR.md` — Windows STT table updated; "Windows on-device STT is intentionally disabled (with actionable Windows settings links)" section
- Ref: issue #43, llfbandit/record#453, https://learn.microsoft.com/en-us/windows/apps/develop/launch/launch-settings, https://learn.microsoft.com/en-us/windows/win32/coreaudio/wasapi

---

## ADR-040: Client-Owned Per-Project Icon Discovery (2026-06-19, updated 2026-06-28, 2026-07-03)

**Status**: Accepted

**Related**: ADR-002 (Context Isolation), ADR-022 (Unified Project Context Controls), ADR-023 (Official OpenCode contract-first compatibility), issue #68, issue #73 (implemented).

### Context

The conversations sidebar and project selector currently use the same folder icon for every project. Users can only distinguish projects by text, which is slow when several project paths share similar names. OpenChamber provides a useful community reference: it discovers a project favicon on demand, stores icon bytes under app-owned storage, records icon metadata separately from the project path, and falls back to preset/folder icons when no favicon is found.

Official OpenCode docs expose project list and project lookup endpoints, but they do not define a project icon field or an icon-discovery endpoint. Under ADR-023, CodeWalk must not invent OpenCode project payload fields or rely on server-side favicon endpoints as if they were official OpenCode behavior. The icon feature is therefore a client-owned personalization layer.

### Decision

Implement project icons as local CodeWalk metadata, not as OpenCode project state:

1. **Discovery is render-triggered for open/active project icons only**: the icon is discovered when an open/active project is rendered via `ProjectIcon(autoDiscover: true)` (backed by `ProjectIconProvider.autoDiscoverIcon`), not via background scanning, file-watch events, or project-add polling. There is no user-initiated trigger — the previous explicit `ProjectIconDiscoveryButton` affordance was removed. Closed project history rows render display-only using the last cached icon and do not trigger discovery until they are reopened, so cold-render work stays bounded to rendered widgets and there is no filesystem watch.
2. **Discovery scope is universal local app-icon discovery with a web favicon fallback**: known app-icon locations are checked first — Tauri `src-tauri/icons/*`, Electron direct `build/icon.*`, Flutter / React Native / native Apple `AppIcon.appiconset/*.png`, Flutter Windows `windows/runner/resources/app_icon.ico`, Flutter Linux `linux/runner/resources/app_icon.png`, Android `mipmap-*/ic_launcher*.png`, and common `icon.*` / `app_icon.*` / `logo.*` assets — then fall back to `favicon.{ico,png,svg,jpg,jpeg,webp}` and other sized web icons. Discovery reads the local project filesystem only; no network favicon services. `build/icon.*` is probed directly so the generated `build` directory stays excluded from traversal. `.icns` and XML-style app icons are intentionally not rendered; supported formats remain PNG/JPEG/SVG/WebP/ICO with ICO normalized to PNG. Ranking is app-icon priority first, then quality/density, then shortest relative path so root-folder favicons win over deeply nested files.
3. **No network favicon services**: discovery reads the local project filesystem only. It does not call external services, parse remotes, or fetch GitHub/raw assets.
4. **Client-owned storage**: icon bytes and metadata live under CodeWalk app support storage, keyed by a stable project identity hash. OpenCode project responses remain unchanged.
5. **Supported formats and cap**: PNG, JPEG, SVG, WebP, and ICO are accepted with a 5 MB maximum. Empty, oversized, unreadable, or unsupported files (including `.icns` and XML-style app icons) fall back to the default icon. ICO is normalized to PNG at decode time.
6. **Flutter-native rendering**: CodeWalk should use a shared `ProjectIcon` widget backed by `ImageProvider`/local file bytes rather than adding an embedded HTTP route or custom URL scheme.
7. **Fallback first**: if no icon is configured or loading fails, render `Symbols.folder_open`. Preset icons, custom uploads, SVG recoloring, and `apple-touch-icon`/manifest parsing remain follow-ups.
8. **Search exclusions**: the walker must skip heavy/generated directories such as `.git`, `node_modules`, `dist`, `build`, `.dart_tool`, `.gradle`, `.next`, `.turbo`, `.cache`, `coverage`, `tmp`, `logs`, `ios/Pods`, and platform build output folders. The direct probe of `build/icon.*` is the only exception to the `build` exclusion.

### Rationale

- Keeping icon metadata local preserves the official OpenCode project contract and avoids an ADR-023 exception.
- On-demand scanning avoids surprising mobile users and avoids background filesystem work on remote or cloud-mounted directories.
- App-icon-first discovery (Tauri / Electron / Flutter / RN / native Apple / Android / common `icon.*` / `app_icon.*` / `logo.*`) makes the feature useful across desktop, mobile, and cross-platform projects where no web favicon exists, while the favicon fallback preserves validated OpenChamber behavior for web projects.
- A Flutter-native image path is simpler than an app-local HTTP route and works across desktop/mobile without an extra serving layer.
- Skipping `.icns` and XML-style app icons keeps the renderer surface bounded to the already-supported PNG/JPEG/SVG/WebP/ICO set, avoiding a custom decoder and keeping ICO normalization simple.
- Deferring uploads and presets keeps the feature testable and easy to roll back.

### Consequences

- ✅ Project identity in the sidebar can become more scannable without server support.
- ✅ The feature remains additive and local; OpenCode project APIs stay authoritative for project path/name/lifecycle only.
- ✅ Backward compatibility is straightforward because existing `Project` JSON does not need new server-originated fields.
- ✅ App-icon-first discovery makes icons useful for desktop, mobile, and cross-platform projects where no web favicon exists, while the favicon fallback still covers web projects.
- ⚠ Icon storage must be pruned when projects are forgotten/closed permanently or when metadata no longer points at a valid project identity.
- ⚠ Local filesystem traversal must stay off the UI isolate and must enforce depth/entry/byte limits to avoid jank.
- ⚠ Adding a new app-icon location requires updating the discovery priority list so app-icon matches keep winning over web favicons; ad-hoc per-file probes outside that list are discouraged.
- ⚠ Discovery is now render-triggered for open/active project icons via `ProjectIcon(autoDiscover: true)` and `ProjectIconProvider.autoDiscoverIcon`, using the existing local/remote discovery service. Closed project history rows remain display-only (using the last cached icon) until reopened, so cold-render is bounded to rendered widgets and not a background scan or file-watch event.
- ❌ Custom upload, icon presets, SVG recoloring, manifest parsing, and external favicon services remain intentionally out of scope; the patch changes the trigger model (user-initiated button → render-time for open/active projects) but not the local-only scope, app-support storage layer, OpenCode payload immunity, or supported-format set.

**Note** (issue #73): The ADR-023-compliant client-owned implementation is in place. Discovery is render-triggered for open/active project icons (`ProjectIcon(autoDiscover: true)` / `ProjectIconProvider.autoDiscoverIcon`) and stays display-only for closed history rows until reopened. Icon bytes and metadata live under app support storage, OpenCode project payloads remain unchanged, and no network favicon services were introduced. The dedicated `ProjectIconDiscoveryButton` was removed in favor of the render-time trigger.

**Note** (2026-06-28, historical): Project icon discovery was expanded from web/favicon-only to universal local app-icon discovery while preserving the ADR-023 contract. Discovery priority now checks known app-icon locations before web favicons: Tauri `src-tauri/icons/*`, Electron direct `build/icon.*`, Flutter / React Native / native Apple `AppIcon.appiconset/*.png`, Flutter Windows `windows/runner/resources/app_icon.ico`, Flutter Linux `linux/runner/resources/app_icon.png`, Android `mipmap-*/ic_launcher*.png`, common `icon.*` / `app_icon.*` / `logo.*` assets, then `favicon.*` and sized web icons. `build/icon.*` is probed directly without traversing the generated `build` directory. `.icns` and XML-style app icons are intentionally not rendered; supported formats remain PNG/JPEG/SVG/WebP/ICO with ICO normalized to PNG. Ranking is app-icon priority first, then quality/density, then shortest relative path. As of this update, local-only filesystem scope, app-support storage, OpenCode payload immunity, and the no-network-services / no-custom-uploads invariants were preserved; the user-initiated trigger model that applied at the time was later superseded by the 2026-07-03 render-triggered change below.

**Note** (2026-07-03): The trigger model changed from the explicit `ProjectIconDiscoveryButton` user-initiated affordance to render-triggered auto-discovery for open/active project icons. Discovery now runs only when an open/active project is rendered via `ProjectIcon(autoDiscover: true)` (backed by `ProjectIconProvider.autoDiscoverIcon`), not via background scanning, file-watch events, or project-add polling. Closed history rows render display-only with the last cached icon until reopened, so cold-render work is bounded to rendered widgets and not a global filesystem scan. The change preserves the local-only filesystem scope, app-support storage layer, OpenCode payload immunity (no new fields injected into OpenCode project responses), and the no-external-favicon-services invariant established by ADR-040; supported formats, app-icon + favicon priority, ranking, search exclusions, and ADR-023 compliance are unchanged. The dedicated `ProjectIconDiscoveryButton` user-initiated entry point was removed in favor of the render-time trigger.

### Key Files

- **Project icon models / store / discovery service** — local CodeWalk-owned models, icon byte + metadata persistence under app support storage, and bounded app-icon + favicon filesystem discovery (no OpenCode payload coupling, no network services).
- **`ProjectIconProvider`** — state owner orchestrating discovery and storage for the chat sidebar and selector surfaces.
- **`ProjectIcon`** — shared renderer with `Symbols.folder_open` fallback and `autoDiscover: true` for open/active projects. Discovery is render-triggered via `ProjectIconProvider.autoDiscoverIcon`; the previous `ProjectIconDiscoveryButton` user-initiated affordance was removed. Closed history rows render display-only with the last cached icon until reopened.
- **Chat sidebar / selector integration** — sidebar group entries and project selector surfaces consume `ProjectIconProvider` to render per-project icons.
- **Tests**: `test/unit/services/project_icon_*_test.dart`, `test/widget/project_icon_test.dart`.
- **CODEBASE.md** — maps the local project icon subsystem.
- Ref: issue #68, issue #73, OpenChamber `project-icon-routes.js`, OpenChamber `fs/search.js`, OpenChamber `projectMeta.ts`.

---

## ADR-041: Chat Stability Invariants for Delta Reconciliation and Final Reveal (2026-06-24)

**Status**: Accepted

**Related**: ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-028 (Unified Scroll Ownership Model for Chat Timeline), ADR-037 (Chat Viewport and Scroll/Follow Synchronization Revamp), ADR-002 (Context Isolation), ADR-020 (Session-Level SWR Cache). Ref: issue #76.

### Context

Issue #76 surfaced residual jitter in the chat timeline under high-frequency delta events and viewport-bound reveal. Specifically: (a) assistant-message fallback reconciliation could regress against newer server snapshots because the merge had no monotonic tiebreaker; (b) stale fallback completions and metadata-only updates were sometimes allowed to overwrite authoritative completed state; (c) per-event rebuild notifications produced unnecessary layout churn under streaming load; (d) server-authoritative completed snapshots could be discarded when they arrived out-of-order with respect to local part updates; (e) the final-reveal scroll/FAB policy was sensitive to active incomplete assistant states and could either over-hide or over-reveal; (f) older-message prepend occasionally caused scroll extent flicker; (g) compaction decision equality used reference identity where value equality was required.

### Decision

Adopt the following client-side invariants for chat stability. All rules operate on existing OpenCode event shapes; no server contract changes are introduced.

1. **Monotonic local delta version for assistant fallback reconciliation.** Every assistant message with locally-applied `message.part.delta` updates gets a strictly increasing in-memory `deltaVersion` integer. Debounced fallback fetches capture the version at scheduling time; if another local delta advances the same message before the fallback returns, the fallback is stale and may not replace text/tool parts. The counter is bounded in memory per message id and is not a persisted protocol field.

2. **Stale fallback completion / metadata-only merge.** A stale fallback may still merge completion and metadata from a completed assistant snapshot, but it must preserve the currently-visible text/tool parts. The monotonic completion guard from ADR-023 Pitfall P-002 is preserved and extended: late incomplete events from draining fallback streams may never demote an already-completed message, and metadata-only merges may only add fields (never replace text or tool parts).

3. **Platform-conditional delta notification batching.** The chat provider applies each `message.part.delta` to in-memory state immediately, but coalesces listener notification with a platform-conditional timer: ~16ms (one frame) on mobile/web, 120ms on desktop where wider viewports make per-frame rebuilds disproportionately expensive. `session.idle` flushes any pending delta notification before terminal turn handling so the final state is visible before the composer leaves active-send state.

4. **Server-authoritative completed snapshots may reorder parts non-regressively.** When a non-stale server-authoritative completed snapshot arrives, the provider adopts the server's part order while preserving locally-visible non-regressive content: completed text is not shortened, completed/error tool calls are not reopened by late running snapshots, and already-represented text/reasoning parts are not appended as duplicates.

5. **Scroll/FAB final reveal policy.** Final-reveal scroll uses a 220ms animation and caps scroll-to-bottom passes at 3. The FAB (`Go to latest`) is hidden only when the **completed and settled** latest assistant message is visibly being read in the viewport. An **active incomplete** assistant message does not count as "read" and does not suppress the FAB while the user is not pinned to its tail. The viewport measurement is read fresh from render boxes; stale cached measurements are not used to hide the FAB.

6. **Older-message prepend microtask / double extent restore.** When older messages are prepended (top-scroll pagination or historical load), the chat page schedules the scroll-anchor restore in a microtask after the prepend is committed, then re-checks `maxScrollExtent` once the next frame lays out. If the second measurement differs from the first (e.g. late image decode), the restore offset is adjusted by the delta and the anchor message remains stable in the viewport. The restore runs at most twice per prepend to bound work; subsequent measurements are ignored until the next prepend.

7. **Compaction decision value equality.** Assistant-work compaction decisions are compared by value rather than by object identity. The `==`/`hashCode` overrides cover `shouldDeferLatestCollapse`, `latestRevealableAssistantMessageId`, and `settledLatestAssistantWorkGroupId`, preventing duplicate cache invalidation when independent rebuilds compute the same logical decision.

8. **Server-owned IDs and optimistic `local_user_*` contract preserved.** The invariants above never modify the server's ownership of message ids (`msg_*`) and never promote or rewrite an optimistic `local_user_*` id. Fallback reconciliation against the server uses the server id only; local optimistic ids remain client-only and continue to be excluded from any server-targeted payload (per ADR-023 Pitfall P-001).

### Rationale

- A monotonic local delta version is the simplest correct tiebreaker that survives concurrent streams, fallbacks, and reorderings without inventing a new protocol.
- The completion/metadata-only guard is a direct continuation of the ADR-023 Pitfall P-002 guard, extended to fallback paths where late completes were the regression source.
- 16ms is one frame at 60Hz and is the smallest batching window that meaningfully amortizes notify churn without becoming user-perceptible; desktop uses 120ms because wider multi-pane viewports make per-frame markdown re-parse/re-layout disproportionately expensive, still below the perception threshold for streaming text; bounded in-flight batches prevent starvation.
- Sticky terminal part state is necessary because users perceive "the tool result reverted" as a correctness bug even when the server is authoritative for a newer snapshot; preserving terminal state non-regressively is the lowest-risk compatibility policy.
- The 220ms / 3-pass final reveal keeps the animation responsive while preventing runaway reveal loops that have been a recurring source of viewport jitter (ADR-028, ADR-037). Separating completed/settled from active incomplete in the FAB policy removes the false-positive suppression that pinned the FAB unnecessarily during streaming.
- Double extent restore handles the recurring cause of scroll-anchor drift under older-message prepend: the first measurement happens before async image decode and the second corrects the offset without re-running pagination restore.
- Value equality for compaction decisions is the standard Dart fix for accidental identity-based comparisons and removes a class of duplicate-scheduling bugs that are otherwise hard to reproduce.
- Every rule is expressible inside the existing OpenCode event contract; no new endpoints, fields, or lifecycle semantics are introduced.

### Consequences

- ✅ Assistant message reconciliation is monotonic across fallback, streaming, and authoritative snapshot paths.
- ✅ Completed/settled assistant messages no longer flicker when stale fallback completions or metadata-only merges arrive late.
- ✅ Delta notifications produce ≤1 listener notify per message id per batch window (16ms mobile/web, 120ms desktop), reducing streaming-frame churn.
- ✅ Server-authoritative completed snapshots may reorder parts while preserving the user's terminal text/tool state.
- ✅ Final reveal animates within 220ms, capped at 3 scroll passes, with no runaway reveal loops.
- ✅ FAB hides only when the latest completed/settled assistant message is fully visible; an active incomplete assistant does not falsely suppress the FAB.
- ✅ Older-message prepend keeps the anchor message stable through microtask + double extent restore.
- ✅ Compaction scheduler collapses duplicate value-equal decisions into a single decision.
- ⚠ The 16ms batch window is a tuned constant; platforms with very different frame cadences (120Hz, low-power mode) may need the batch window revisited.
- ⚠ Non-regressive part reorder is conservative: if a server snapshot is genuinely a downgrade of a tool result (e.g. retraction), the local sticky terminal state wins and the user must refresh to reconcile. This is the intentional safety choice.
- ⚠ Double extent restore is bounded at 2 measurements; pathological decode pipelines that settle later than one frame may still cause minor anchor drift.
- ❌ Late fallback completions that contradict a newer authoritative snapshot are intentionally rejected; refresh is the reconciliation path.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023. No OpenCode server contract is changed: the rules operate entirely on existing event shapes, message ids, and lifecycle semantics. Server-owned message ids (`msg_*`) remain authoritative; the optimistic `local_user_*` contract (ADR-023 Pitfall P-001) is preserved unchanged. No new endpoints, no new fields, no divergence from official OpenCode lifecycle semantics. All invariants are client-side reconstruction from existing event structure and are additive to the current merge / scroll / compaction layer.

### Key Files

- `lib/presentation/providers/chat_provider/chat_provider_message_merge_ops.dart` — monotonic delta-version tiebreaker, completion guard, non-regressive part reorder
- `lib/presentation/providers/chat_provider/chat_provider_event_reducer_session_ops.dart` — platform-conditional delta batching window, in-flight batch bound
- `lib/presentation/providers/chat_provider/chat_provider_message_state_ops.dart` — sticky terminal part state, local delta-version counters
- `lib/presentation/providers/chat_provider/chat_provider_compaction_ops.dart` — value-equality compaction decision `==`/`hashCode`
- `lib/presentation/pages/chat_page/chat_page_runtime_support.dart` — 220ms final reveal, 3-pass cap, viewport-measured FAB hiding
- `lib/presentation/pages/chat_page/chat_page_scroll_coordinator.dart` — older-message prepend microtask + double extent restore
- `lib/presentation/pages/chat_page/chat_page_fab_presenter.dart` — completed/settled visibility check; active incomplete is not "read"
- `test/unit/providers/chat_provider_realtime_test.dart` — regression coverage for monotonic merge and completion guard
- `test/widget/chat_page_test.dart` — regression coverage for final reveal, FAB visibility, and older-message prepend
- Ref: issue #76

---

## ADR-042: Global App Logs Toggle with Default-Off and Lazy Performance Instrumentation (2026-06-25)

**Status**: Accepted

**Related**: ADR-007 (Modular Settings Architecture for `ExperienceSettings`), ADR-023 (Official OpenCode Contract-First Compatibility Policy). Ref: issue #91.

### Context

CodeWalk accumulates in-memory app logs and emits performance instrumentation (operation timings, span contexts, payload captures) across the runtime. Some of this work is observable to the user through an App Logs surface; some is internal telemetry used for diagnostics. Both paths consume CPU and memory even when the user has not asked for that information.

Historically, a `performanceLoggingEnabled` flag existed in `ExperienceSettings` (ADR-007), but there was no user-facing App Logs toggle and the default for new installs and at startup was effectively "on" — app logs accumulated from first launch and some performance-instrumentation call sites still built diagnostic context before the logger could decide whether to emit a timing entry. New users therefore paid a cost for a feature they never asked to enable, and there was no clear way to turn the App Logs surface off without disabling diagnostic support entirely. Legacy installs may also have `performanceLoggingEnabled = true` persisted with no explicit `loggingEnabled` value, creating an ambiguous state once a unified logging toggle is introduced.

### Decision

1. **Global App Logs toggle (`loggingEnabled`) in `ExperienceSettings`** — Add a single user-facing boolean that controls whether the App Logs surface and its in-memory buffer are active. Default value is `false` for new installs and at startup, so a fresh launch does not accumulate logs unless the user explicitly opts in.

2. **Explicit user preference preserved** — When the user has explicitly set `loggingEnabled` (true or false), that value is persisted and restored verbatim on subsequent launches. The migration below only applies to legacy state where no explicit `loggingEnabled` is present.

3. **Legacy migration** — On settings hydration, if the persisted payload contains `performanceLoggingEnabled = true` and no `loggingEnabled` field, copy that intent forward by setting `loggingEnabled = true`. This honors the user's earlier opt-in to performance-related logging without silently flipping the new toggle on for users who never had a logging preference. `performanceLoggingEnabled` itself is left intact for backward compatibility with code that still reads it.

4. **Buffer clear on disable** — When `loggingEnabled` flips to `false` at runtime, the in-memory app log buffer is cleared immediately so the user does not see stale entries in the App Logs surface after opting out. The buffer remains empty while the toggle is off; future log emissions are dropped at the source.

5. **Lazy performance context while logging is off** — Performance instrumentation call sites that need diagnostic context (operation timing tags, safe IDs, payload sizes) pass a lazy `contextBuilder` callback. `AppLogger` invokes that callback only after the effective performance gate is still enabled, including after async work completes. The call sites continue to compile and run, but the per-call work of hashing IDs and allocating context maps is skipped while logging or performance logging is off. This keeps the hot path cheap for the default-off case without scattering broad conditional logic through call sites.

6. **Settings UI** — The settings surface exposes the new `loggingEnabled` toggle with a clear label that it controls the App Logs surface. The migration is transparent: legacy users who had performance logging on will see the toggle enabled after first launch on the new build.

### Rationale

- A single global toggle is simpler to reason about than two coupled flags and matches the user's mental model ("do I want app logs running or not?").
- Defaulting to off respects the mobile-first UX principle: background work the user did not request should not run by default, especially on battery-constrained devices.
- Preserving an explicit `loggingEnabled` choice is non-negotiable — silently overriding a value the user set would create a worse UX than the original problem.
- The legacy migration is one-directional and lossless: it only flips `loggingEnabled` on for users who had the older, narrower `performanceLoggingEnabled` flag on. Users with no logging history stay off.
- Clearing the buffer on disable avoids showing stale log entries after the user has decided they do not want logs; this is a predictable "off means off" UX guarantee.
- Lazy context builders are the smallest-blast-radius way to gate expensive performance-log context without scattering `if (loggingEnabled)` checks through every call site, and they keep the call sites statically analyzable.
- This change is entirely client-side: no OpenCode contract change, no new endpoints, no server payload modifications — fully compatible with ADR-023.

### Consequences

- ✅ New installs and startups default to App Logs off, eliminating background log accumulation and performance-instrumentation overhead for users who do not opt in.
- ✅ Users with an explicit `loggingEnabled` preference keep it verbatim across upgrades.
- ✅ Legacy users with `performanceLoggingEnabled = true` and no `loggingEnabled` get the new toggle flipped on, preserving their previous opt-in intent.
- ✅ Disabling `loggingEnabled` at runtime clears the in-memory buffer and prevents further log emissions from accumulating.
- ✅ Performance-log context at expensive call sites is gated by lazy context builders, so the default-off hot path stays cheap.
- ✅ No server contract change — fully ADR-023 compliant.
- ⚠ The migration is keyed on the legacy `performanceLoggingEnabled = true` condition; future renames of that flag require updating the migration check.
- ⚠ The effective performance gate still runs on every instrumented operation. This is intentional — it is cheaper than always building diagnostic context, but not free.
- ❌ Users who relied on implicit-on logging on first launch must explicitly enable the App Logs toggle to see logs.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023. It introduces no OpenCode server contract change, no new endpoints, and no modification to existing request/response schemas or lifecycle semantics. The toggle, the migration, the buffer-clear behavior, and the lazy performance instrumentation are all client-side concerns operating on local preference state. Server-authoritative behavior and event semantics are unchanged.

**Note** (issue #71): Extends the default-off app logging surface introduced in this ADR with structured task timing and aggregation — strictly client-side, no OpenCode contract change, fully ADR-023 compliant:
1. **`TaskHandle` abstraction** — a typed wrapper for instrumentation sites to start/finish structured task timings when app logging is enabled, capturing duration, status, tags, and metrics in the in-memory log buffer.
2. **Tags / phase metrics** — task timings emit structured tags such as `task:<name>`, `phase:start`, `phase:end`, and `status:<status>` plus metrics such as `taskId`, `parentTaskId`, `operation`, `elapsedMs`, and `context`.
3. **Tag filtering** — the App Logs surface gains a tag-based filter so users can narrow the view to a single category (e.g. `task:load_sessions`, `network:sse`, `cache:read`) without touching settings or restarting the session.
4. **Slowest tasks** — the existing bounded in-memory buffer powers a "slowest tasks" view for selected `task:*` tag scopes, kept coherent with `loggingEnabled` and cleared on disable alongside the existing buffer-clear behavior.
5. **Local-only, ADR-023 compliant** — `TaskHandle`, tags, tag filtering, and the slowest-tasks view are entirely client-side. No new endpoints, request/response schemas, payload fields, or lifecycle semantics on the OpenCode server. Preserves ADR-023 without requiring an exception.

### Key Files

- `lib/core/logging/app_logger.dart` — in-memory app log buffer, global emission gate, effective performance gate, clear-on-disable, and lazy `contextBuilder` support
- `lib/domain/entities/experience_settings.dart` — `loggingEnabled` field, default-off value, and legacy `performanceLoggingEnabled` → `loggingEnabled` migration
- `lib/presentation/providers/settings_provider.dart` — toggle persistence, AppLogger synchronization, and buffer-clear hook on disable
- `lib/presentation/pages/logs_page.dart` — `Enable app logging` toggle, disabled-state explanation, and re-enable action
- `lib/data/datasources/app_local_datasource_storage_helpers.dart` — lazy cache-performance context builders for large cache read/write/migration paths
- `lib/presentation/providers/chat_provider.dart` — lazy context builders for session/message performance paths
- `lib/presentation/providers/project_provider.dart` — lazy context builders for project/directory switch performance paths
- `test/unit/logging/app_logger_performance_test.dart` — global gate, effective performance gate, lazy context, and in-flight disable coverage
- `test/unit/domain/experience_settings_test.dart` — default-off, explicit preservation, and legacy migration coverage
- `test/widget/logs_page_test.dart` — LogsPage disabled/default/toggle behavior and performance filter coverage
- Ref: issue #91

---

## ADR-043: Files as a Shell-Gated Micro File Manager with Capability-Probed Mutations (ADR-023 Exception) (2026-07-02)

**Status**: Accepted

**Related**: ADR-008 (Context-Scoped File Explorer and Viewer with Quick Open and Diff-Aware Refresh), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-027 (Server-Hosted PTY Terminal with Embedded Client Rendering), ADR-029 (Host-Discovered Quota and Rate-Limit Monitoring for OpenChamber Parity), ADR-002 (Context Isolation), ADR-040 (Client-Owned Per-Project Icon Discovery), ADR-052 (Bounded Default-Off Autosave Addendum for the Focused File Editor). Ref: issue #89, issue #90.

**Scoped addendum**: ADR-052 supersedes only the explicit-save-only/autosave exclusion below. All other ADR-043 decisions, including the shell-backed mutation boundary and focused-editor save contract, remain accepted.

### Context

ADR-008 established the file explorer as a read/navigation/diff-refresh surface over the official OpenCode read-only file API: the tree, quick open, viewer, and diff-aware refresh are all purely observational. Issue #89 extends the same surface with a micro file manager: create file, create folder, rename, delete, copy path, and explicit refresh, exposed through file-tree context menus and a root "New" menu. Together they turn the explorer into a lightweight, scoped file manager that lives next to the chat conversation.

The official OpenCode server file API is read/search only — it has no first-class mutation endpoints. At the same time, mutations (especially deletes) are destructive and must be safely contained. Three constraints define the design space:

1. **No invented server contract.** CodeWalk must not synthesize a new mutation endpoint or call non-Official OpenCode routes as if they were official (ADR-023, §3 "Explicit Divergence"). All existing read paths and event semantics must continue to be authoritative.
2. **No local `dart:io` mutation.** The client cannot write to the project filesystem on its own; the server host owns the workspace, environment, and toolchain (ADR-027, ADR-029). A local mutation would also defeat the cross-platform, server-hosted model that ADR-027 already settled on for shell access.
3. **Strict containment.** Mutations must be confined to the active project root, must refuse the canonical filesystem root, must refuse unsafe leaf names, and must require an explicit delete confirmation. The capability to mutate must be probed and cached, and a safe read-only fallback must be the default when the probe fails.

ADR-029 already established a hidden ephemeral OpenCode shell session as a server-side execution channel for host-discovered quota probes. The same transport — `POST /session`, `POST /session/:id/shell`, and `DELETE /session/:id` — hosts the file-operation pipeline. The terminal in ADR-027 stays separate: file mutations are one-shot scripted calls with no PTY, no interactive streaming shell, and no terminal UI.

Issue #90 extends the same surface with a focused text/code editor and explicit save: the file viewer (ADR-008) is upgraded into a dirty-tracked editor with an explicit `Save` action that writes back to the host filesystem through the same shell pipeline. The save path reuses containment, ephemeral-session lifecycle, and capability probing — it is not a parallel mutation surface. ADR-008's viewer stays the read-only fallback when the capability is missing; issue #90 only adds a `Save` affordance and a draft state machine, never a new mutation channel.

### Decision

1. **Mutation layer is `WorkspaceFileOperationsServiceImpl`.** All four mutations (create file, create folder, rename, delete) plus a `getCapabilities` / `invalidateCapabilities` pair are exposed as an abstract `WorkspaceFileOperationsService` so the UI can be wired against a fake in tests (`FakeWorkspaceFileOperationsService` in `test/widget/chat_page_test.dart`). The impl is injected through DI and the file-tree context menu actions and the root "New" menu are gated on its capability result, not on raw feature flags.

2. **Hidden ephemeral OpenCode shell session per call.** Each operation creates, routes, and finally deletes an ephemeral session using the official directory query on every leg. `POST /session/:id/shell` receives one transport-safe pipeline, not a semicolon-delimited command: `printf <encoded-static-script> | <negotiated decoder> | <operation ENV> sh`. The static POSIX program is decoded into one `sh` process; dynamic arguments and content are environment data. The session stays filtered from realtime and is never a PTY, terminal UI, or interactive shell.

3. **`CW_FILE_OP_JSON:` sentinel protocol.** The static program emits a structured sentinel. Parsing examines official `parts[].state.output` and `parts[].state.error` values, selects the last valid sentinel, and maps absent/invalid responses to bounded generic operation errors (`malformedResponse` included). Failed-operation logs record only the operation code plus path/newPath hashes; never the shell message, command output, or stderr.

4. **Capability and decoder negotiation are cached per server + directory.** The probe resolves the canonical root with `pwd -P`, rejects `/`, and negotiates a decoder in order across GNU `base64 -d`, BSD `base64 -D`, `base64 --decode`, and `python3`. The selected decoder is cached with the capability result by `serverScopeKey::directory`; capability invalidation also invalidates decoder selection. Literal and canonical filesystem roots remain blocked before and inside the shell.

5. **Encoded static POSIX program, no PTY.** The prior `malformedResponse` failure was observed in CodeWalk v1.174.0 and isolated against local OpenCode 1.17.18, where `/shell` separated semicolon commands into isolated shells. Every operation therefore transports one encoded static POSIX program through the negotiated decoder pipeline. It retains `set -u`, validation, containment, and sentinel helpers, while dynamic content is carried as ordered 48 KiB environment chunks and streamed inside `sh`. Richer operations still require a future ADR.

6. **Strict project-root containment.** Every mutation:
   - Normalizes and trims the leaf name; rejects empty, `.`, `..`, anything containing `/`, `\`, NUL, LF, or CR (`invalidName`).
   - Resolves both `rootDirectory` and `parentDirectory` with `normalizeFilePath`; rejects empty or `/` roots (`outsideRoot`); rejects any parent that is not the root or under the root (`outsideRoot`).
   - Refuses to delete or rename the project root itself (`rootDeleteBlocked`) if a generated target/source ever equals the canonical root; invalid leaf-name validation blocks the ordinary direct-root cases before any shell call.
   - Quotes every interpolated path with the project's `_shQuote` (single-quote with `'\''` escapes) so names with spaces, quotes, or unicode never break the script.

7. **Invalid leaf names blocked at the client boundary.** `_normalizeLeafName` runs in the same `_prepareLeafOperation` (or its rename-specific path) before any shell call, so a bad name never produces a network request. The same rule applies in both client-side and server-side (`cw_validate_name` in the shell) — defense in depth, since the shell runs on the host.

8. **Delete confirmation.** `delete` shows an `AlertDialog` (`filesDeleteTitle(name)` + `filesDeleteConfirm(name)`) with explicit Cancel and Delete actions before the service is called. The action is also flagged `destructive: true` in the file-tree context menu (`FileTreeContextMenuAction.destructive`) so the renderer can apply a danger color and the menu item does not adopt the modal-Enter policy from ADR-024. Copy path and refresh are always available even when mutations are not, because they are pure read-side affordances.

9. **Open-tab / tree reconciliation after rename and delete.** After a successful rename, `_reconcileRenamedFileTreePath` rewrites every key in `tabsByPath`, `tabSelection.openPaths`, `tabSelection.activePath`, `selectedLinesByPath`, and `lastSelectedLineByPath` from the old path prefix to the new one, and prunes the old directory subtree from the tree cache. After a successful delete, `_reconcileDeletedFileTreePath` closes any open tab whose path matches the deleted entry and prunes the subtree from the tree cache. New file / new folder reuses the existing `_refreshFileTreeDirectory(force: true)` to refetch the parent directory, and the `onUpdated` callback drives a `setState` so the tree, the tabs, and the quick-open dialog all observe the change without an extra round-trip.

   Issue #104 correction (plan `6eb28f0a`, commits `dc48fefc`, `99fb5bf`, `56353ed`): confirmed deletes reconcile absolute, relative, and root-relative aliases before and after the forced authoritative parent refresh, so failed, stale, or racing relists cannot restore a row already deleted by the host. While a delete is pending, matching and descendant editors/saves plus overlapping tree mutations/creates are blocked until the host result; failure unlocks and preserves state, success removes the confirmed path.

10. **Read-only fallback is the default.** The file-tree context menu only shows the four mutation actions when `_fileMutationsSupported(fileState)` is true, i.e. when `fileState.fileOperationCapabilities?.shellFileOpsSupported == true`. The root "New" menu (the `PopupMenuButton` with `file_tree_menu_new_file` / `file_tree_menu_new_folder` items) is hidden in the same condition. If the capability probe returns `unavailable` or `outsideRoot`, the UI stays exactly as it was under ADR-008: tree, quick open, viewer, diff-aware refresh, copy path, and explicit refresh all work, but no mutation affordance is exposed. There is no client-side fallback path that bypasses the shell.

11. **Focused editor with explicit save via `writeFile`.** The file viewer is augmented with a `CodeEditor`-backed focused editor (`_buildFocusedFileEditor` in `chat_page_file_viewer.dart`) that tracks a per-tab draft (`_FileEditorDraftState` with `isDirty`, `isSaving`, `savedContent`, `saveErrorMessage`) and surfaces a single explicit `Save` action (also bound to `Ctrl+S` / `Cmd+S` via the editor's key handler). `_saveFileEditorDraft` calls `WorkspaceFileOperationsService.writeFile({serverScopeKey, rootDirectory, path, content})`, which routes through the same ephemeral shell session. The implementation takes the editor's UTF-8 text buffer and base64-encodes it inside the service (`contentBase64: base64Encode(utf8.encode(content))`), so the channel carries text content only — no arbitrary binary payloads. The script (`_buildWriteFileCommand`) runs the existing `cw_validate_name` + `cw_prepare_parent` helpers, refuses to write if the target equals the canonical project root (`rootDeleteBlocked`) or is unwritable (`permissionDenied`), then writes the body to a unique sibling temp directory (`tmpdir=$(mktemp -d "$parent/.cw-write.XXXXXX")`, `tmp="$tmpdir/content"`) — replacing the prior fixed `$parent/.cw-write-$$.tmp` so concurrent saves do not collide on a shared name — decodes it via `cw_decode_content` (prefers `base64` / `base64 --decode`, falls back to `python3`), preserves the target's mode with `cw_copy_mode "$target" "$tmp"` before `mv --`, and cleans up by `rm -f -- "$tmp"` followed by `rmdir -- "$tmpdir"` on both success and failure paths. The host-side atomic rename under the same parent already passed the root-containment case check. The mutation request is refused client-side when `path` is empty, contains NUL/LF/CR, contains a `..` segment, or canonicalizes to the project root (`outsideRoot` / `rootDeleteBlocked` / `invalidName`); the capability probe is the gate. `_runMutation` clears the capability cache on `unavailable` / `malformedResponse`, same as the four pre-existing operations, so transient transport failures auto-recover. Read-only fallback is enforced at the UI boundary (`_editorReadOnlyReason`) and at the service boundary: large files (`> 1024 * 1024` bytes) open read-only to keep editing responsive. Save gating is computed against the **current draft UTF-8 byte length**, not only against the original on-disk content — an oversize draft sets the static `saveErrorMessage = 'Draft is too large to save from the editor.'` (not an ARB key) and blocks the save without dispatching a shell call. Empty non-binary text files (`isBinary == false && content.isEmpty`) load as ready editor drafts with an empty `CodeEditor` instead of the previous empty placeholder, so the user can type immediately without an extra open action. `_editorDraftForContent` schedules the controller's `replaceSavedContent` via a post-frame callback (`WidgetsBinding.instance.addPostFrameCallback`) so the `CodeLineEditingController` is never mutated during the build phase. The add-to-chat affordance for the currently open file reads the **current draft text** from the editor when a draft is active (falling back to the saved content otherwise), so what is sent to chat always reflects what the user is looking at; dirty tabs block silent tab reloads — when a diff-driven `_reloadFileTab` would overwrite an open tab whose draft is still dirty, the reload is skipped and the draft gets an inline `saveErrorMessage = 'Unsaved changes; reload skipped.'` (a static message baked into `_reloadFileTab`, **not** an ARB key) so an unsaved draft never gets clobbered; save errors are surfaced as an inline error banner/decoration (e.g. `'Permission denied.'` mapping via `_fileOperationErrorLabel`) and through a non-blocking snackbar (`_showFileOperationSnackBar`). The dirty marker is the literal character `*` rendered next to the tab title via the `file_viewer_tab_dirty_<path>` `ValueKey`.

12. **Transport and editor correction** (plan `e05a3b68037a57c74e73552de66c09a2b7dc3d6a`; commits `729fec2`, `aa52638`, `0f580a8`). This supersedes earlier ADR-043 wording that described a direct multiline script, a single `CW_CONTENT_B64` variable, or a 1 MiB editor-save limit. `writeFile` uses the same encoded static-script pipeline; UTF-8 dynamic content is split into ordered 48 KiB environment entries and streamed in `sh`. Live OpenCode verification sets a 64 KiB UTF-8 editor/save cap; larger files are read-only.

### Rationale

- **Server-hosted, no client mutation.** The project directory lives on the OpenCode server host; running `dart:io` writes on the client would either silently fail (remote/dev/staging) or corrupt cross-device state. Routing mutations through a hidden shell session is the same architectural decision ADR-027 took for the terminal: keep the host authoritative.
- **Reuse the ADR-029 transport safely.** The official session lifecycle remains reliable, but the failure observed in CodeWalk v1.174.0 was isolated against local OpenCode 1.17.18, where `/shell` separated semicolon-delimited commands into isolated shells. Encoding the static program and passing dynamic values separately preserves the same host-owned transport without relying on command-string splitting behavior.
- **Official WorkspaceRoutingQuery preserves session scope.** Issue #104 showed the ephemeral session must be created with the active directory, not only execute the shell with it. Passing the same official routing directory on create, shell, and cleanup — and relying on OpenCode's stored `session.directory` for session-scoped calls — keeps file operations pinned to the active project without a custom endpoint or local `dart:io` path.
- **Sentinel protocol has an official-envelope boundary.** The `CW_FILE_OP_JSON:` prefix is parsed only from `parts[].state.output` / `error`; choosing the last valid sentinel tolerates surrounding output while bounded generic errors and failed-operation logs limited to the operation code plus path/newPath hashes prevent shell text from becoming an app contract or a disclosure path.
- **Capability probe keeps the UI honest.** A server that does not support ephemeral shell sessions (older OpenCode, hardened deployments, missing `/session/:id/shell`) returns 404 — the service maps that to `unavailable`, the cache drops, and the UI stays read-only. There is no silent "this button does nothing" state and no invented success path.
- **Strict containment matches the blast radius.** Project-root containment, root delete blocking, and invalid leaf-name rejection are tested at both the client (`_normalizeLeafName`, `_isPathUnderRoot`, `_isUnsafeRoot`) and the shell (`cw_validate_name`, `cw_prepare_parent`). A bad name never produces a network call; a path outside the root never reaches the shell.
- **No PTY keeps the blast radius small.** One encoded static POSIX program runs through a one-shot `POST /session/:id/shell`, has no terminal UX, and is always followed by `DELETE /session/:id` in `finally`. This remains distinct from ADR-027's terminal lifecycle and UI.
- **Read-only fallback is non-disruptive.** If the probe is unavailable, the user keeps the full ADR-008 surface — tree, viewer, diff-aware refresh, copy path, manual refresh — and only loses the four mutation affordances. There is no upgrade path that breaks an existing user.
- **Open-tab and tree reconciliation preserve the existing context.** Renaming or deleting a path while a tab is open would otherwise leave the viewer pointing at a stale path; the reconciliation helpers guarantee the tabs, the tree, the selected lines, and the quick-open cache stay coherent without forcing the user to re-open the file manually.
- **Pending-delete guards make destructive reconciliation authoritative.** Blocking matching and descendant editors/saves plus overlapping tree mutations/creates until the host result prevents racing writes or creates during delete; reconciling absolute, relative, and root-relative aliases before and after the forced parent refresh prevents stale relists from resurrecting a host-confirmed deletion, while failure unlocks and preserves state.
- **Editor + explicit save reuses the ADR-043 transport, not a new contract.** `writeFile` sends the same encoded static program, negotiated decoder, and sentinel. UTF-8 dynamic content is split into ordered 48 KiB environment entries and streamed by `sh`; no content is interpolated into a multiline command. No endpoint, request schema, or event semantic changes, and the same capability gate supplies the read-only fallback.
- **Temp directory under parent + atomic `mv` keeps the host authoritative.** Writing to `tmpdir=$(mktemp -d "$parent/.cw-write.XXXXXX")` / `tmp="$tmpdir/content"` and `mv -- "$tmp" "$target"` is a host-side atomic rename that reuses the project-root containment (`cw_prepare_parent` + `case "$parent" in "$root"|"$root"/*)`) the four pre-existing operations already enforce. The `mktemp -d` template gives every save a unique directory, so concurrent saves for the same target (or quick repeated saves) never collide on a fixed `$parent/.cw-write-$$.tmp` name; cleanup runs `rm -f -- "$tmp"` followed by `rmdir -- "$tmpdir"` so a failed atomic rename does not leave the temp directory behind. `cw_copy_mode "$target" "$tmp"` is invoked before `mv --` so the replacement file preserves the existing target's permission bits instead of inheriting whatever umask produced the decoded content; the editor's draft state (`isDirty`, `isSaving`, `savedContent`, `saveErrorMessage`) is a UI-only cache that never touches the project filesystem, so the host stays the only writer.
- **Negotiated decoding avoids shell and host assumptions.** Capability probing selects GNU `-d`, BSD `-D`, `--decode`, or `python3` once per server/directory and invalidates that choice with capabilities. The static program consumes the ordered environment chunks without heredocs or unquoted content interpolation.
- **64 KiB editor limit + dirty-tab gates keep saves honest.** Live OpenCode verification limits editable/savable UTF-8 content to 64 KiB; larger files are read-only. Dirty tabs still refuse silent reloads and retain an explicit save error, so neither a size violation nor a refresh silently loses a draft.
- **Current-draft UTF-8 gating is authoritative.** The 64 KiB limit applies to the current draft, not only the loaded file, so an oversize paste/type is rejected before a shell call.
- **Empty non-binary files open as drafts.** Treating `isBinary == false && content.isEmpty` as a ready-to-edit draft (empty `CodeEditor` with a `Save` action) instead of an empty placeholder removes an extra "open" step and matches user expectation: an empty text file is a buffer waiting for input, not a special empty state.
- **Post-frame controller mutation keeps the editor build-pure.** Routing `_editorDraftForContent` through `WidgetsBinding.instance.addPostFrameCallback` guarantees that `CodeLineEditingController.replaceSavedContent` runs after the current frame's build phase, avoiding a known class of "controller used during build" assertions and double-rebuild loops. The post-frame scheduling is unconditional for the draft path because the controller lifecycle is owned by the editor widget. The post-frame callback is additionally guarded by an active-draft identity check so a stale draft cannot race a newer tab/scroll sync, and `_editorDraftForContent` recreates a clean draft (replacing the prior one) when a reload changes the file's detected line-break style — preventing a stale LF-only buffer from leaking into a CRLF re-edit and vice versa.
- **`replaceSavedContent` stores `controller.text` after controller normalization.** After `CodeLineEditingController.replaceSavedContent` runs in the post-frame callback, the editor re-reads `controller.text` (which the controller has normalized to the active `CodeLineOptions.lineBreak`) and writes it back to the draft's `savedContent`. This guarantees `savedContent` always reflects the controller-canonical form, so subsequent dirty comparisons and the next save round-trip start from the same normalized text.
- **`_FileEditorDraftState` preserves LF / CRLF / CR.** The draft detects the file's line break on load (LF, CRLF, or CR) and instantiates the editor with `CodeLineOptions(lineBreak: <detected>)`; `_editorDraftForContent` re-detects on reload, so a CRLF file edited and saved round-trips with CRLF preserved end-to-end and never silently collapses to LF.
- **Add-to-chat reads the current draft.** Sourcing the add-to-chat payload from the editor's current text (when a draft is active) instead of the last-saved content keeps what the user is reading and what the chat receives coherent; the chat input never quotes a stale copy of the file while the user is still editing.
- **Gutter selection splits LF / CRLF / CR with `_splitFileEditorLines`.** The add-to-chat gutter action routes the selected range through `_splitFileEditorLines`, which splits on the file's detected line break (LF, CRLF, or CR) — never on a hardcoded `\n` — so gutter-attached ranges from CRLF / CR files are quoted line-by-line with no cross-line bleed or trailing-CR artifacts.
- **Dirty / saving editor drafts block close, reload, rename, and delete before server mutation.** The file-tab close path, the diff-aware `_reloadFileTab` path, and the file-tree context-menu rename / delete paths each refuse to run when the affected tab carries a draft with `isDirty || isSaving`; the rename and delete handlers additionally check both the **absolute** path of the target and the **original relative-path alias** stored on the draft (since the tree may show the path as relative while the service expects an absolute join) so a relative-path rename or delete that would silently skip the dirty tab is caught and surfaced to the user before any shell call is dispatched.
- **Open-files dialog refreshes after a pending capability probe completes.** The quick-open / open-files dialog subscribes to the shared `fileOperationCapabilitiesLoad` future keyed by `serverScopeKey` + directory; when the dialog opens before the capability probe resolves (or while a probe is in flight), it auto-refreshes its rows once the probe completes, so a dialog that initially rendered under "capability unknown" never lingers stale once `shellFileOpsSupported` is known.

### Consequences

- ✅ File explorer becomes a usable micro file manager: create file/folder, rename, delete, copy path, and explicit refresh are all reachable from the file-tree context menu and the root "New" menu.
- ✅ Mutations run on the OpenCode host, so the active project's environment, permissions, and toolchain stay authoritative — same model as ADR-027.
- ✅ No invented server contract: the implementation reuses `POST /session`, `POST /session/:id/shell`, and `DELETE /session/:id`. No new endpoints, no modified request/response schemas, no event semantic changes.
- ✅ Ephemeral file-operation session creation, shell execution, and cleanup all carry the official `WorkspaceRoutingQuery` directory; OpenCode's stored `session.directory` is preferred for session-scoped calls.
- ✅ Strict containment at both layers: bad leaf names are rejected before any network call; bad parents are rejected by the shell script via `pwd -P` + case check; the project root itself cannot be deleted.
- ✅ Capability probe + cache keeps the UI honest: servers without ephemeral shell support stay read-only without inventing a fake success path.
- ✅ Decoder negotiation is cached per server/directory and invalidated with capabilities, supporting GNU `-d`, BSD `-D`, `--decode`, and `python3` hosts.
- ✅ Official `parts[].state.output` / `error` parsing selects the last valid sentinel; failures are bounded and logs retain only operation codes plus path/newPath hashes.
- ✅ Open-tab and tree reconciliation preserve viewer state across rename and delete.
- ✅ Confirmed deletes reconcile absolute, relative, and root-relative aliases before and after forced parent refresh, so stale or racing relists cannot restore deleted rows.
- ✅ Pending deletes block matching/descendant editors/saves and overlapping tree mutations/creates until the host result; failure unlocks and preserves state, success removes the confirmed path.
- ✅ Read-only fallback is the default — users on servers without the shell endpoint keep every ADR-008 capability.
- ✅ The encoded-static-script pipeline is auditable and avoids the semicolon-command-splitting behavior isolated against local OpenCode 1.17.18 after the failure observed in CodeWalk v1.174.0; richer operations still require a future ADR.
- ✅ File viewer becomes a focused text/code editor with explicit save: `Save` writes the dirty draft back to the host through the same ephemeral shell transport; the draft state machine (`isDirty` / `isSaving` / `savedContent` / `saveErrorMessage`) keeps the tab coherent without holding any local copy of the file content beyond the editor buffer.
- ✅ `writeFile` uses `mktemp -d "$parent/.cw-write.XXXXXX"` / `tmp="$tmpdir/content"` instead of a fixed temp name, so concurrent or repeated saves no longer collide on a shared `$parent/.cw-write-$$.tmp`; `cw_copy_mode "$target" "$tmp"` preserves the target's mode bits across the atomic rename, and the `rm` + `rmdir` cleanup runs on both success and failure paths.
- ✅ Save gating uses the current draft UTF-8 byte length: content over 64 KiB is read-only / unsavable and never dispatches a shell call.
- ✅ Empty non-binary text files open as ready editor drafts, so the user can type immediately; add-to-chat for the open file always reads the current draft text, keeping the chat input coherent with what the user is editing.
- ✅ `_editorDraftForContent` schedules `replaceSavedContent` via a post-frame callback, keeping the `CodeLineEditingController` mutation outside the build phase; the post-frame callback is guarded by an active-draft identity check so a stale draft cannot race a newer tab/scroll sync, and `_editorDraftForContent` recreates a clean draft when a reload changes the file's detected line-break style.
- ✅ Editor drafts round-trip LF / CRLF / CR verbatim: line break is detected on load and round-tripped through `CodeLineOptions(lineBreak: ...)`, and `replaceSavedContent` stores `controller.text` after controller normalization so `savedContent` always reflects the controller-canonical form.
- ✅ Dirty / saving editor drafts block close, reload, rename, and delete before any server mutation; rename and delete additionally check both the absolute target path and the original relative-path alias stored on the draft, so a relative-path rename or delete that would silently skip a dirty tab is caught client-side.
- ✅ The add-to-chat gutter selection splits on the file's detected line break via `_splitFileEditorLines` (LF / CRLF / CR), so gutter-attached ranges from CRLF / CR files are quoted line-by-line with no cross-line bleed or trailing-CR artifacts.
- ✅ The open-files dialog refreshes after a pending capability probe completes via the shared `fileOperationCapabilitiesLoad` future keyed by `serverScopeKey` + directory, so a dialog opened before the probe resolves never lingers stale once `shellFileOpsSupported` is known.
- ⚠ Adds a second consumer of the ephemeral shell transport alongside ADR-029 — the realtime filter and 5s prune in `ChatTitleGenerator` are now load-bearing for both features. A regression in that filter would leak ephemeral sessions into the chat timeline.
- ⚠ The shell scripts are POSIX `sh` only; Windows hosts that route through `bash`/WSL are covered, but exotic shells (fish, nushell) are not validated. The MVP is intentionally minimal.
- ⚠ Each mutation is a full round-trip (`POST /session` → `POST /session/:id/shell` → `DELETE /session/:id`), which is slower than a hypothetical native mutation endpoint. Acceptable for the four operations, but bulk operations (move many files, large refactors) would need a different transport.
- ⚠ The capability cache is in-memory only; a process restart re-probes every directory. This is the correct behavior for a probe that may have changed server-side, but it does mean a fresh launch on a slow host pays a one-shot latency cost.
- ⚠ `writeFile` remains a full session round-trip. Dynamic content is transmitted as ordered 48 KiB environment entries and streamed inside `sh`; the 64 KiB UTF-8 cap is a verified compatibility boundary, not support for large editor saves.
- ❌ Servers without ephemeral shell support cannot enable file mutations. This is the intentional safe fallback; no client-side bypass path is provided.
- ❌ No move-across-directories, no permissions editor, no bulk operations, no multi-select, no undo. These are follow-ups behind a future ADR.
- ❌ No local `dart:io` mutation path. The client never writes to the project filesystem directly — the host is always authoritative.
- ⚠ The original explicit-save-only boundary is narrowed by ADR-052: manual `Save` remains available and authoritative, while bounded opt-in autosave is governed by that addendum. Client-side format-on-save, diff/merge view, and multi-cursor persistence remain follow-ups behind separate decisions.

### ADR-023 Exception Declaration

This ADR constitutes an explicit ADR-023 exception per section 3 ("Explicit Divergence") of ADR-023.

**Deviation from official behavior**: Official OpenCode defines the file API as read/search only. There is no first-class mutation endpoint. CodeWalk performs file mutations by reusing the official ephemeral shell transport (`POST /session`, `POST /session/:id/shell`, `DELETE /session/:id`) with a structured `CW_FILE_OP_JSON:` sentinel payload. This is a server-side shell-backed mutation that lives outside the official file API surface.

**Why this is acceptable**:
- The OpenCode file API is unchanged — CodeWalk still uses the official endpoints for every read, navigation, search, and diff path. No new mutation endpoints are invented, and no read payload is reinterpreted.
- The ephemeral shell transport is the same `POST /session` → `POST /session/:id/shell` → `DELETE /session/:id` pattern ADR-029 already uses for host-discovered quota probes. It is a documented, server-supported surface, not a custom OpenCode extension.
- The feature is capability-gated: `getCapabilities` runs a probe and the UI only exposes mutation affordances when the server reports `shellFileOpsSupported = true`. A server that does not support the transport stays read-only.
- The probe uses canonical `pwd -P` and the strict `case "$parent" in "$root"|"$root"/*) ;; *) cw_fail outsideRoot ;; esac` containment so the server-side script enforces the same project-root boundary the client checks. The script is auditable, single-purpose, and short.
- The implementation never writes to the project filesystem on the client; the host is always authoritative.

**Why this is not a free pass for additional divergences**: The exception is scoped to the four mutation operations, focused-editor `writeFile` save (issue #90), capability/decoder probe, and the bounded autosave scheduling policy in ADR-052. Save and autosave are in scope only as the same one-shot encoded static-program pipeline with `CW_FILE_OP_JSON:` and `shellFileOpsSupported`; neither adds an endpoint, request schema, or event semantic. Any new mutation, cross-directory move, bulk operation, format-on-save, diff/merge view, or read-side change must still be separately evaluated against ADR-023. Future shell growth must preserve the encoded static pipeline, containment, bounded parsing, and no-content logging.

### Risks

- **Medium containment risk.** The program runs with server permissions. Client and shell root/leaf validation, canonical-parent checks, and quoted path handling remain mandatory; weakening any of them can escape the project root.
- **Medium transport risk.** The failure observed in CodeWalk v1.174.0 was isolated against local OpenCode 1.17.18, where `/shell` separated semicolon commands into isolated shells. The encoded-static-script pipeline is mandatory; decoder negotiation must fail closed and capability invalidation must discard its cached decoder.
- **Low parsing/privacy risk.** Shell envelopes can contain arbitrary output. Only the last valid sentinel in `parts[].state.output` / `error` is trusted; generic bounded errors and failed-operation logs limited to the operation code plus path/newPath hashes prevent message or stderr disclosure.
- **Low lifecycle and UX risk.** Session cleanup stays in `finally`; pending-delete locks and alias reconciliation stay in force until the host result. Failure unlocks without discarding drafts or restoring a confirmed deletion.

### Rollback / Fallback Plan

- **Per-server fallback**: invalidate capabilities and the paired decoder cache, then re-probe. There is no persisted mutation state or per-server toggle; an unsupported or malformed transport fails closed to read-only.
- **Product rollback**: remove the mutation affordances. The UI immediately returns to ADR-008's read-only surface; no filesystem changes are made by rollback itself.
- **Service fallback**: `unavailable`, negotiated-decoder failure, canonical-root refusal, or malformed response leaves mutations unreachable. The next explicit capability lookup may retry from a clean cache.
- **Server-level fallback**: if the OpenCode server later exposes an official mutation endpoint, the service can be re-pointed at it without UI changes — the abstract `WorkspaceFileOperationsService` interface is the seam. The capability probe becomes a check for the new endpoint and the sentinel protocol is retired.
- **Feature flag**: there is no global feature flag; the per-directory capability probe is the de facto flag. A future product-level kill switch (per profile or per server) can be added without API changes.

### Regression Tests

Plan `e05a3b68037a57c74e73552de66c09a2b7dc3d6a` (commits `729fec2`, `aa52638`, `0f580a8`) adds/updates unit and widget coverage under `test/unit/presentation/workspace_file_operations_service_test.dart` and `test/widget/chat_page_test.dart` for:

- one encoded-static-script pipeline with no semicolon-split execution path;
- decoder negotiation/caching per server+directory for GNU `-d`, BSD `-D`, `--decode`, and `python3`, including invalidation with capabilities;
- ordered 48 KiB environment chunk streaming, last-valid-sentinel extraction from `parts[].state.output` / `error`, bounded errors, and failed-operation logs limited to the operation code plus path/newPath hashes;
- 64 KiB UTF-8 editor/save boundaries (including multibyte content), with larger files read-only; and
- unchanged containment, atomic sibling-temp write, mode preservation, pending-delete locks, and delete alias reconciliation.

The historical cases below are retained only where compatible; any statement describing direct multiline commands, a single content environment variable, legacy decoder behavior, or a 1 MiB editor/save cap is superseded by this update.

#### Issue #90 (`writeFile` focused editor save)

**Service unit tests** — `test/unit/presentation/workspace_file_operations_service_test.dart`:

- **`write file uses base64 content and returns target path`** — exercises the success path: the script contains `CW_PARENT_INPUT=…`, `CW_NAME=…`, the UTF-8 text `content` is base64-encoded into a `CW_CONTENT_B64='…'` shell variable (using `base64Encode(utf8.encode(content))`), the script invokes `cw_decode_content "$tmp"`, `mktemp -d "$parent/.cw-write.XXXXXX"` (asserted via `contains('mktemp -d')`), and `cw_copy_mode "$target" "$tmp"` (asserted via `contains(r'cw_copy_mode "$target" "$tmp"')`) followed by `mv -- "$tmp" "$target"`; the test also asserts the script no longer contains the fixed `r'.cw-write-$$.tmp'` pattern, and `result.path` is the correctly joined target.
- **`write file rejects paths outside root before shell calls`** — escapes one relative (`../outside.dart`) and one absolute (`/repo/ab/main.dart`) path under `/repo/a`, asserts both return `outsideRoot` and `shellCallCount == 0`.
- **`write file blocks project root before shell calls`** — writes to the project root itself (`path: '/repo/a'`), asserts `rootDeleteBlocked` with `shellCallCount == 0`.
- **`write file malformed operation invalidates capability cache`** — sends a malformed shell response on the `writeFile` call, then makes a `createFile` call that must succeed only because the capability cache was dropped and had to be re-probed; asserts the next capability command is a `pwd -P` re-probe.

**Widget tests** — `test/widget/chat_page_test.dart`:

- **`file editor saves dirty content from open files dialog`** — types into the open editor via `tester.widget<CodeEditor>(…).controller!.text = …`, asserts the dirty marker `file_viewer_tab_dirty_<path>` is present, sends the `Ctrl+S` key sequence, asserts the dirty marker is gone, `writeFileCallCount == 1`, the captured `path` and `content` match, and the `'File saved.'` snackbar confirmation is shown.
- **`file editor keeps dirty state when save fails`** — injects a `FakeWorkspaceFileOperationsService` with `writeFileResult = WorkspaceFileOperationResult(ok: false, code: permissionDenied, message: 'denied')`, taps the `file_viewer_save_button`, asserts `writeFileCallCount == 1`, the dirty marker `file_viewer_tab_dirty_<path>` is still present, the inline error `file_editor_save_error_<path>` widget is shown, and the human-readable `'Permission denied.'` label is rendered via `_fileOperationErrorLabel`.
- **`file editor opens empty text files as editable drafts`** — opens a `FileNode` whose `FileContent` has `isBinary: false` and an empty `content`, asserts the focused `CodeEditor` is rendered (not the empty placeholder), the editor's controller starts empty, and a subsequent keystroke produces a dirty draft that the `Save` action can persist (i.e. the empty file is a ready draft, not a special empty state).
- **`file editor preserves CRLF line endings when saving`** — opens a draft seeded with CRLF content, edits and saves it, and asserts the captured `writeFile` call's content round-trips with CRLF preserved (no silent collapse to LF), confirming `_FileEditorDraftState` detects CRLF on load, `CodeLineOptions(lineBreak: ...)` keeps CRLF through the editor, and `replaceSavedContent` stores the controller-normalized `controller.text`.
- **`file editor gutter selection adds current draft to chat context`** — selects a multi-line range from the gutter of an open file with an active dirty draft, asserts the emitted chat-context entries are split via `_splitFileEditorLines` on the file's detected line break (LF / CRLF / CR) and that each entry references the live draft text (not the last-saved content).
- **`file editor blocks closing dirty tabs`** — taps the tab close affordance on a dirty draft, asserts the tab stays open and the close is refused with the `Save changes before closing this file.` message, confirming close is gated on `isDirty || isSaving` before any server-side action.
- **`file tree rename blocks dirty relative editor drafts`** — opens a file via a relative path so the draft stores the relative-path alias, triggers a rename of that path from the file-tree context menu, asserts the rename is aborted client-side via `_blockPathMutationForActiveEditorDrafts` with the `Save changes before changing this path.` message and the draft + tab remain intact, confirming the alias check (absolute + original relative) catches relative-path renames that would otherwise bypass the dirty guard.

#### Older ADR-043 covered tests (retained)

- **Sentinel extraction** (`extractSentinelPayload`): the last `CW_FILE_OP_JSON:…` line is returned from a nested `parts`/`state.output` envelope, even when it is not the last line of the payload.
- **Malformed payload mapping**: non-JSON or non-`Map` sentinel payloads map to `WorkspaceFileOperationCode.malformedResponse`; `_runMutation` also clears the capability cache on `malformedResponse` so the next mutation re-probes.
- **Shell quoting** (`shellQuoteForTest`): single quotes are escaped with `'\''`, spaces are preserved, and `_shQuote` is the only path used for interpolation in the generated scripts.
- **Capability probe + cache** (`getCapabilities`): the first call hits the shell exactly once; the second call with the same `serverScopeKey` and directory re-uses the cached result and does not hit the shell again. The deleted-session list confirms the ephemeral session is torn down on the same call.
- **Invalid leaf names fail before any shell call**: `..`, names containing `/` or `\`, and NUL/newline-bearing names all return `invalidName` with `shellCallCount == 0`.
- **Root directory is unsafe**: `getCapabilities(directory: '/')` returns `shellFileOpsSupported: false`; `createFile(rootDirectory: '/', …)` returns `outsideRoot` with `shellCallCount == 0`.
- **Probe fails closed on canonical root**: a non-literal directory that the server's `pwd -P` resolves to `/` causes `getCapabilities` to return `shellFileOpsSupported: false`; the captured probe command contains `pwd -P` and the `if [ "$root" = / ]` guard.
- **Mutation script rejects canonical root** for non-literal roots: when the capability probe succeeds but a subsequent mutation's parent canonicalizes to `/`, the script's `cw_fail outsideRoot` branch fires (`contains(r'if [ "$root" = "/" ]; then cw_fail outsideRoot; fi')`).
- **Create-file round-trip** (`createFile`): a successful run captures both the probe and the operation, returns the correctly joined target path, and embeds the `_shQuote`-escaped name (`CW_NAME='John'\''s notes.dart'`) on the wire.
- **Malformed probe disables shell file operations**: a `null` shell payload on the first `getCapabilities` call clears the capability cache and returns `shellFileOpsSupported: false`.
- **File-tree context menu widget coverage** (`test/widget/chat_page_test.dart`, including the right-click / mobile long-press read-only menu test, the four-mutation enablement test, and the create-file / create-folder / rename / delete flows via `FakeWorkspaceFileOperationsService`): the four mutation actions appear only when `shellFileOpsSupported == true`, `copyPath` and `refresh` remain available otherwise, the root "New" `PopupMenuButton` is hidden when the capability is missing, rename/delete reconcile path-keyed tab state and refresh the affected directory, and the destructive-action flag is set on the delete menu item.

> **Implementation behavior (not covered by the regression tests above, but still true per Decisions 1–11 above):** `_reloadFileTab` blocks silent reloads of tabs whose draft `isDirty` is true and stamps the draft with the static `saveErrorMessage = 'Unsaved changes; reload skipped.'` (not an ARB key); large files (> 1 MiB) force read-only via `_editorReadOnlyReason`; the editor enforces the `_maxEditableFileLength = 1024 * 1024` ceiling and an oversize **current draft** sets the static `saveErrorMessage = 'Draft is too large to save from the editor.'` (also not an ARB key) and blocks the save; `cw_decode_content` falls back from `base64` to `python3` when neither `base64` nor `base64 --decode` is on the host; the temp path is `tmpdir=$(mktemp -d "$parent/.cw-write.XXXXXX")` / `tmp="$tmpdir/content"`, the `mv -- "$tmp" "$target"` is preceded by `cw_copy_mode "$target" "$tmp"` to preserve mode bits, and cleanup runs `rm -f -- "$tmp"` followed by `rmdir -- "$tmpdir"` so a failed atomic rename does not leave the temp directory behind; targets that are missing/directories return `missing`/`notDirectory` from the shell-side checks; the focused editor's tab title carries the literal `*` dirty marker via the `file_viewer_tab_dirty_<path>` `ValueKey`; empty non-binary text files (`isBinary == false && content.isEmpty`) load as ready editor drafts; `_editorDraftForContent` schedules the controller's `replaceSavedContent` via `WidgetsBinding.instance.addPostFrameCallback` so the `CodeLineEditingController` is never mutated during build; the file-tree context menu exposes `copyPath` and `refresh` even when the shell probe is unavailable; the add-to-chat affordance for the open file reads the current draft text (when a draft is active) instead of the last-saved content.

### Key Files

- `lib/presentation/services/workspace_file_operations_service.dart` — operation interface/implementation, encoded static-program pipeline, per-server/directory capability + decoder negotiation, `parts[].state` sentinel parsing, path refusal, atomic sibling-temp writes, mode preservation, and cleanup
- `lib/presentation/services/chat_title_generator.dart` — `ephemeralSessionIds` set, `ephemeralSessionTitle` constant, 5-second delayed prune (reused from ADR-009; now also load-bearing for `writeFile`)
- `lib/presentation/pages/chat_page/chat_page_file_runtime.dart` — file-tree context menu actions (`_fileTreeActionsForNode`, `_handleFileTreeAction`, `_handleRootFileTreeAction`), root "New" menu plumbing, mutation dispatch, delete confirmation dialog, post-mutation reconciliation (`_reconcileRenamedFileTreePath`, `_reconcileDeletedFileTreePath`), focused-editor draft state machine (`_FileEditorDraftState`, `_saveFileEditorDraft`, `_fileMutationsSupported`), and the dirty-tab silent-reload guard in `_reloadFileTab` (which sets the static `saveErrorMessage = 'Unsaved changes; reload skipped.'` when a reload would clobber a dirty draft)
- `lib/presentation/pages/chat_page/chat_page_file_viewer.dart` — focused `CodeEditor`, 64 KiB UTF-8 edit/save boundary, read-only reason, dirty/saving state, inline error, and explicit `Save`
- `lib/presentation/pages/chat_page/chat_page_file_explorer_controller.dart` — root "New" `PopupMenuButton` with `file_tree_menu_new_file` / `file_tree_menu_new_folder` keys, `file_tree_refresh_button`
- `lib/presentation/widgets/file_tree_context_menu.dart` — `FileTreeContextMenuAction`, `FileTreeContextMenuActionType` enum, `fileTreeActionIcon`, destructive-action marker
- `lib/core/utils/path_utils.dart` — `normalizeFilePath`, `joinParentPath` (used by the service for path normalization)
- `lib/core/di/injection_container.dart` — DI wiring for `WorkspaceFileOperationsServiceImpl`
- `lib/l10n/app_en.arb` + locale ARBs — `filesNewFile`, `filesNewFolder`, `filesRename`, `filesDelete`, `filesDeleteTitle`, `filesDeleteConfirm`, `filesCopyPath`, `filesRefresh`, `filesOperationUnavailable` keys
- `test/unit/presentation/workspace_file_operations_service_test.dart` — static-pipeline transport, decoder negotiation/cache invalidation, 48 KiB chunk ordering, sentinel/error parsing, 64 KiB UTF-8 boundary, containment, and atomic-write/mode regression coverage
- `test/widget/chat_page_test.dart` — file-tree context menu wiring for create/rename/delete, root "New" menu visibility, destructive-action flag, `FakeWorkspaceFileOperationsService` plumbing (incl. `writeFile` / `writeFileCallCount` / `lastContent`), and the issue #90 focused-editor suite: `Ctrl+S` save success clears the dirty marker, button-driven save failure retains the dirty marker and renders an inline error via `_fileOperationErrorLabel`.
- Ref: issue #89, issue #90

---

## ADR-044: Windows STT Final Fix — Runner-Owned WASAPI Microphone Backend and Re-Enabled On-Device Engines (2026-07-03)

**Status**: Accepted

**Related**: ADR-006 (Speech Input Architecture with `SpeechInputService` and Platform Policy), ADR-023 (Official OpenCode contract-first compatibility), ADR-038 (Disable On-Device STT Engines on Windows — on-device path now restored), ADR-039 (Real Windows STT Fix — partial fix; actionable settings + typed preflight).

### Context

ADR-038 disabled the on-device STT engines on Windows because `record: ^6.0.0` → `record_windows: 1.0.7` hard-crashes the host with `EXCEPTION_ACCESS_VIOLATION_READ` in MediaFoundation (llfbandit/record#453). ADR-039 shipped a partial fix: actionable `ms-settings:` links, a typed microphone preflight over `codewalk/windows_microphone`, end-to-end `SpeechAudioCapture` lifecycle cleanup, and the architecture for a follow-up WASAPI capture backend. The follow-up has now landed: a runner-owned C++ plugin captures audio through WASAPI `IAudioClient` shared mode, never touches MediaFoundation or `record_windows`, and is compiled on `windows-latest` in CI. The `speech_to_text_windows` Native (UWP) engine is still the documented beta path and remains a native segfault surface, so it is now disabled alongside the on-device path in ADR-038 — but for a different reason.

### Decision

Finalize the Windows STT story:

1. **Runner-owned WASAPI microphone backend.** A new native C++ plugin — `codewalk/windows_microphone` MethodChannel + `codewalk/windows_microphone_stream` EventChannel — implements capture via WASAPI `IAudioClient` shared mode. The Windows voice path uses no MediaFoundation and does not instantiate `record_windows`. The plugin is built by Flutter's normal `windows/runner` CMake target and surfaces typed statuses (`allowed` / `denied` / `noInputDevice` / `deviceBusy` / `unsupportedFormat` / `unknown` / `notSupported`) plus a PCM stream the on-device engines consume through `SpeechAudioCapture`.
2. **Disable Native (UWP) on Windows.** `SpeechEnginePlatformSupport` reports `isNativeSupported` → `false` on Windows because `speech_to_text_windows` is still beta and can segfault during `initialize()` / `listen()`. The actionable settings card and typed preflight from ADR-039 remain and still route the user to the correct Windows settings page when the OS-side configuration blocks capture.
3. **Re-enable the on-device engines on Windows.** Sherpa, Moonshine, Parakeet, and SenseVoice report supported on Windows via the central platform support table. They consume `SpeechAudioCapture` (which routes through the WASAPI backend on Windows) and no longer touch `record_windows`.
4. **Migrate saved `Native` selections to Parakeet on Windows; preserve saved on-device selections.** `SettingsProvider.initialize()` migrates a saved `Native` value on Windows to Parakeet (the recommended Windows desktop default); saved on-device selections are left untouched. macOS / Linux / Android migration behavior is unchanged.
5. **Windows CI build validates the runner compile.** The `windows_build` job in `.github/workflows/ci.yml` runs on `windows-latest` and executes `flutter build windows --debug` so C++ runner regressions are caught before they reach users.
6. **Manual Windows microphone smoke remains required.** Automated CI cannot exercise physical microphone capture reliably. Hardware validation still requires a manual on-host smoke run on Windows desktop before end-to-end STT can be claimed for a given device/driver combination.

### Rationale

- WASAPI `IAudioClient` shared mode is the documented Windows capture path and is independent of MediaFoundation — the segment of `record_windows` that segfaults. Owning the plugin removes the dependence on a third-party platform channel whose stability is not guaranteed.
- Disabling Native on Windows mirrors the same reasoning as ADR-038 for the on-device engines: a native-side segfault cannot be caught from Dart, and `speech_to_text_windows` is still beta.
- Re-enabling only the on-device engines keeps the fix targeted — Sherpa / Moonshine / Parakeet / SenseVoice are all the WASAPI backend needs to support, the native plugin stays small, and the existing model / settings paths are untouched.
- Migrating saved `Native` selections to Parakeet gives returning Windows users the recommended desktop default without an extra prompt; preserving on-device selections avoids surprising users who already chose an on-device engine — Windows on-device engines were only disabled in ADR-038 because of `record_windows`, so a saved on-device value is still valid once the WASAPI backend is in place.
- A runner compile in CI catches breakage early without pretending physical capture is validated; the manual smoke caveat keeps the engineering team honest about what `windows-latest` confidence is and is not.

### Consequences

- ✅ Windows users can use the on-device STT engines (Sherpa / Moonshine / Parakeet / SenseVoice) again, with capture handled by the runner-owned WASAPI plugin. No `record_windows`, no `speech_to_text_windows`.
- ✅ The Native (UWP) engine is disabled on Windows to remove the remaining segfault surface; the typed preflight and actionable settings card from ADR-039 remain for OS-side misconfiguration.
- ✅ Existing Windows users with a saved `Native` selection are migrated to Parakeet on next launch; saved on-device selections are preserved unchanged.
- ✅ The `windows-latest` CI job compiles the runner, closing the "no Windows build feedback" gap that ADR-039 called out as the blocker.
- ✅ macOS, Linux, Android, and web behavior is unchanged; only Windows platform tables and settings migrations move.
- ⚠ Manual on-host microphone smoke is still required before claiming Windows hardware validation; CI compile + MethodChannel probe ≠ real capture on a specific audio device/driver.
- ⚠ Saved `Native` selections migrate to Parakeet (not user-choice) to keep the migration transparent; if Parakeet is unavailable because the model download fails, the user lands on the existing model-download dialog instead of an opaque broken state.
- ⚠ The WASAPI plugin ships shared-mode capture only; exclusive mode and loopback capture remain follow-ups if a future use case needs them.
- ❌ The Native (UWP) engine cannot be re-enabled on Windows without addressing the upstream `speech_to_text_windows` beta / COM / MediaFoundation crash surface; Native is intentionally disabled and Parakeet is the canonical Windows desktop default.
- ❌ macOS / Linux still rely on `record` for on-device engine capture; a WASAPI-style isolation on those platforms is out of scope for this ADR.

### Key Files

- `windows/runner/CMakeLists.txt` + new C++ plugin sources — runner-owned WASAPI `IAudioClient` shared-mode capture, `codewalk/windows_microphone` MethodChannel, `codewalk/windows_microphone_stream` EventChannel
- `lib/presentation/services/windows_microphone_service.dart` — typed probe + EventChannel bridge, now backed by real native code
- `lib/presentation/services/speech_audio_capture.dart` — engine-side abstraction consuming the WASAPI stream on Windows
- `lib/presentation/utils/speech_engine_platform_support.dart` — `isNativeSupported` → `false` on Windows; on-device engines re-enabled
- `lib/presentation/services/speech_input_service_{sherpa,moonshine,parakeet,sensevoice}_io.dart` — Windows engine paths no longer guarded off
- `lib/presentation/providers/settings_provider.dart` — Windows saved `Native` → `Parakeet` migration; on-device selections preserved
- `lib/presentation/pages/settings/sections/speech_settings_section.dart` — actionable Windows setup card copy adjusted for the new engine set
- `.github/workflows/ci.yml` — `windows_build` job compiles the Flutter Windows runner with the WASAPI plugin
- `BEHAVIOR.md` — Windows STT table updated for WASAPI-backed on-device engines and Native disabled on Windows
- `test/unit/presentation/speech_engine_platform_support_test.dart` — Native disabled + on-device enabled on Windows
- `test/unit/services/windows_microphone_service_test.dart` — typed status parsing against the real native bridge (path update)
- `test/unit/providers/settings_provider_test.dart` — Windows `Native` → `Parakeet` migration
- Ref: issue #43, llfbandit/record#453, https://learn.microsoft.com/en-us/windows/win32/coreaudio/wasapi

---

## ADR-045: CodeWalk Refined Visual Layer Over Material Stack (2026-07-07)

**Status**: Accepted

**Related**: ADR-007 (Modular Settings Architecture for `ExperienceSettings`), ADR-013 (MD3 WindowSizeClass Responsive Breakpoint Strategy), ADR-014 (Centralized MD3 Design Tokens for Shapes and Brand Colors), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-034 (Density-Aware Spacing Tokens via `AppDensitySpacing`). Ref: issue #86.

### Context

Issue #86 asks for a less default-Material visual revamp of CodeWalk. The current look and feel is unmistakably out-of-the-box Material 3: standard `Card`/`ListTile`/`AppBar` chrome, default filled/input chip elevations, and the conventional MD3 tonal surface treatment. Users perceive this as visually generic and want a more refined, opinionated look while still keeping CodeWalk a first-class citizen in the OpenCode ecosystem.

Three constraints define the design space:

1. **No iOS imitation.** The app must remain recognizably CodeWalk / Material-flavored. Adopting a Cupertino or iOS-style chrome would (a) break Material You expectations on Android, (b) conflict with the existing Material Symbols iconography (ADR-012), and (c) create inconsistent mobile/desktop look-and-feel. The refined look stays inside the Material 3 widget vocabulary.
2. **No third-party design-system package.** Pulling in `forui`, `mix`, `shadcn`, `fluentui`, `macos_ui`, or similar would (a) introduce a non-First-Party Flutter dependency for visual primitives, (b) create ongoing version-compat risk against Flutter/Material upgrades, (c) increase build size on mobile, and (d) leak a separate design vocabulary into surfaces that must remain consistent with the rest of the app.
3. **Preserve mobile / desktop / web / accessibility invariants.** RTL, focus traversal, keyboard shortcuts, dynamic color, AMOLED mode, density preference, Material Symbols icons, and the existing `OpenCodeThemeTokens` preset palette (the `OpenCode` brand theme + presets) must all continue to work. The refined layer is additive, not a replacement.

The Material You / MD3 stack (ADR-013, ADR-014, ADR-034) is already the canonical theme/token model. The refined layer must live on top of it without breaking its contract.

### Decision

Adopt a **refined visual layer** on top of the existing Flutter Material / Material 3 stack. New installations default to `refined`; `classic` remains available as a reversible user preference and as the compatibility fallback for legacy persisted payloads missing the `visualStyle` key.

1. **Persisted `VisualStyle` enum in `ExperienceSettings`** — add a `VisualStyle` enum (`classic` | `refined`) and persist it through `SettingsProvider` via the existing ADR-007 contract. New installs default to `refined` via `ExperienceSettings.defaults()`, while legacy persisted settings payloads missing `visualStyle` resolve to `classic` so existing users keep the prior look unless they opt in. The `OpenCodeThemeTokens` preset palette, dynamic color (`DynamicColorBuilder`), AMOLED mode, density (`AppDensity`), RTL, focus traversal, keyboard policy (ADR-024), and Material Symbols icons (ADR-012) are all preserved unchanged.

2. **`AppVisualStyleTokens` ThemeExtension** — introduce a new `ThemeExtension<AppVisualStyleTokens>` class that carries refined-only visual adjustments: surface tonal steps (card, panel, composer, muted-control, selected), hairline divider and border widths, refined corner radii (a separate scale, distinct from `AppShapes`), refined shadow tokens, and separator/tint colors. The extension is registered on the `ThemeData` produced by `AppTheme.lightFrom(...)` and `AppTheme.darkFrom(...)` for both styles; `classic` resolves to its baseline values (so today’s look is unchanged when `VisualStyle.classic` is active) and `refined` resolves to the refined scale. The extension exposes an `isRefined` flag so widgets can branch on the resolved style without re-reading the persisted setting, and provides refined-only surface/radius/border-width/shadow/separator-tint paths that call sites opt into while Classic fallbacks remain the default.

3. **`AppTheme.lightFrom` / `AppTheme.darkFrom` dispatch on optional `visualStyle`** — `AppTheme.lightFrom(...)` and `AppTheme.darkFrom(...)` accept an optional `VisualStyle` parameter (defaulting to `classic`) and resolve the same Material 3 color scheme, typography, and `AppDensity` inputs for both styles; only the refined constants (radii, shadows, hairline weights, tonal offsets) diverge. Both factories delegate to a private `_buildTheme(...)` helper that owns the shared resolution logic and registers `AppVisualStyleTokens` on the produced `ThemeData`. The result is two `ThemeData` flavors built from the same source-of-truth tokens, with the switch happening once per factory call instead of being scattered across widgets. A `withResponsiveSnackBars(theme)` helper layers tokenized snack-bar treatment on top of the resolved `ThemeData` when `theme.visualStyleTokens.isRefined` is true, so snackbars join the refined token path in this pass.

4. **Scoped migration of high-visibility surfaces** — the refined layer is rolled out incrementally across the highest-visibility surfaces first, then lower-priority ones in follow-ups: composer (`chat_input_widget.dart`), chat message bubbles (`chat_message_widget.dart` / `chat_message_content.dart`), the chat page scaffold / status / timeline / composer regions, and the session list (`chat_session_list.dart`). High-impact widgets consume `Theme.of(context).visualStyleTokens` and branch on `visualTokens.isRefined` to take refined-only surface / radius / border-width / shadow / separator-tint paths while preserving the existing Classic fallbacks; the dispatch is therefore not a single chokepoint but a deliberate per-widget opt-in over a shared token source. The visual section in `appearance_settings_section.dart` exposes the `VisualStyle` selector as a Material 3 `SegmentedButton` (no live preview); the choice is discoverable, reversible without restart, and rendered alongside the existing density / dynamic-color / AMOLED / theme-preset controls.

5. **`main.dart` wires the persisted style at startup** — `MyApp` reads the persisted `VisualStyle` from `SettingsProvider` on first frame and passes it into `AppTheme.lightFrom(...)` / `AppTheme.darkFrom(...)`. Theme rebuilds on style change are scoped through `SettingsProvider` listener so a settings change propagates without losing transient UI state.

6. **`OpenCodeThemeTokens` preset palette stays authoritative** — the `OpenCode` brand theme and the other official theme presets remain the canonical color source for both `classic` and `refined`. Dynamic color (`DynamicColorBuilder`, `SettingsProvider.dynamicColorAvailable`) continues to override the seed when available; AMOLED continues to apply on top of either style. The refined layer only modulates surface treatment, radii, shadows, and tonal offsets — it does not invent new color seeds.

7. **G4 settings-surface amendment (v1.257.0; code `bc2e673`, release `4b3b635f`)** — `SettingsSurfaceTheme` remains around the Settings root in both styles to preserve form state; in Refined only, it locally removes the side from existing `OutlinedBorder` card shapes. This scope includes compact inline and desktop detail settings, not separate Logs, setup-wizard, or setup-debug routes. It does not change global theme, dividers, input/focus/error styling, or Classic; the passive Tailscale container border is also removed in Refined only. No ADR-023 exception, design dependency, or protocol change is introduced.

### Rationale

- **Lower-risk incremental layer over existing architecture.** Material 3 widgets are kept; no widgets are replaced, no third-party design system is adopted, and the existing `AppShapes` / `AppDensitySpacing` / `OpenCodeThemeTokens` contracts are preserved. The refined look is an additive `ThemeExtension`, so most surfaces opt in by reading the extension while the rest of the widget tree keeps working unchanged.
- **Reversible rollout.** Because the choice is persisted in `ExperienceSettings`, the refined layer can be rolled back by switching the new-install default back to `classic` while preserving user-selected values and the existing legacy missing-key fallback. No destructive migration, no API contract change, no schema migration beyond the new `VisualStyle` field.
- **Preserves official OpenCode compatibility.** The visual layer does not touch server contracts, model payloads, message lifecycle, or any behavior governed by ADR-023. The `OpenCodeThemeTokens` preset palette continues to be the brand source; refined is a presentation-only layering on top of it.
- **`ThemeExtension` is the canonical Flutter mechanism.** Adding an extension is the standard way to carry design tokens that vary by theme without forking `ThemeData`. It composes cleanly with `MaterialApp.theme` / `darkTheme`, density (ADR-034), and dynamic color, and it is tree-shakable: widgets that don’t read it pay zero cost.
- **Shared resolution in `_buildTheme`, per-widget opt-in elsewhere.** `AppTheme.lightFrom` / `AppTheme.darkFrom` / `_buildTheme` own the per-call dispatch (color scheme, typography, density, registered extension) so the Material 3 inputs and refined offsets stay co-located; high-impact widgets read the same `Theme.of(context).visualStyleTokens` they already use and branch on `visualTokens.isRefined` for refined-only color / radius / shadow paths, with Classic fallbacks preserved. This keeps the resolution path single-sourced while letting each surface choose its level of refinement.
- **Discoverable, non-disruptive UX.** The `VisualStyle` selector is exposed in the existing appearance settings section as a Material 3 `SegmentedButton` (no live preview) next to the other visual preferences (density, dynamic color, AMOLED, theme preset). The choice is committed immediately, is reversible, and does not require a restart.

### Consequences

- ✅ CodeWalk gains a more opinionated, less default-Material visual identity without leaving the Material 3 widget vocabulary.
- ✅ New installs default to `refined`; Classic remains available and legacy missing-key payloads keep Classic for compatibility; the choice is reversible per user without restart.
- ✅ `OpenCodeThemeTokens`, dynamic color, AMOLED, density, RTL, focus, keyboard policy, and Material Symbols icons all continue to work unchanged.
- ✅ `ThemeExtension` keeps the refined tokens tree-shakable, type-safe, and composable with the existing Material 3 theme.
- ✅ Shared `_buildTheme` resolution keeps the Material 3 inputs and refined offsets co-located; high-impact widgets opt into refined paths by reading `Theme.of(context).visualStyleTokens` and branching on `visualTokens.isRefined`, with Classic fallbacks preserved.
- ✅ Migration is incremental — high-visibility surfaces first, lower-priority surfaces follow behind the same `VisualStyle` switch; snackbars are tokenized via `withResponsiveSnackBars` when refined is active.
- ⚠ The refined layer is constrained by what Material 3 widgets can express. Component-level customization beyond what `ThemeData` / `ThemeExtension` / widget builders expose requires either wrapped widgets or follow-up work.
- ⚠ Future broader component / library work (e.g. custom scrollbars, custom navigation rails) remains a separate decision behind its own ADR — the refined layer is intentionally visual-only in this pass.
- ⚠ Lower-priority surfaces (settings sub-pages, dialogs, tooltips) keep the classic treatment in this pass and can be migrated later behind the same `VisualStyle` switch.
- ⚠ The visual section in `appearance_settings_section.dart` gains an extra `SegmentedButton` selector; the section's existing density / dynamic-color / AMOLED controls must stay coherent with the new selector.
- ❌ No third-party design-system package is added (`forui`, `mix`, `shadcn`, `fluentui`, `macos_ui`, or similar are intentionally rejected).
- ❌ No global `AppShapes` change — `AppShapes` remains the canonical shape scale; refined radii live in the new `AppVisualStyleTokens` extension.
- ❌ No icon replacement — Material Symbols (ADR-012) remain the only icon vocabulary for both styles.
- ❌ No blur / vibrancy / glass effects in this pass — refined stays within MD3 surface tonal vocabulary.
- ❌ No JSON user-supplied theme system in this pass — preset selection continues to use the existing `OpenCodeThemeTokens` palette; user themes are a follow-up behind their own ADR.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023. It introduces no OpenCode server contract change, no new endpoints, no modification to existing request/response schemas, and no change to message lifecycle, realtime event semantics, or model/agent/provider resolution. The refined layer is a presentation-only change: `VisualStyle` lives in `ExperienceSettings`, the visual tokens live in a Flutter `ThemeExtension`, and the theme is built once per `AppTheme.lightFrom` / `AppTheme.darkFrom` call (via the shared `_buildTheme` helper). Server-authoritative behavior and the official OpenCode client contract are untouched.

### Key Files

- `lib/domain/entities/experience_settings.dart` — `VisualStyle` enum (`classic` | `refined`) with `refined` as the new-install default and `classic` as the legacy missing-key fallback; persistence field
- `lib/presentation/providers/settings_provider.dart` — `VisualStyle` getter / setter; persistence migration; listener-driven theme rebuild hook
- `lib/presentation/theme/app_theme.dart` — `AppTheme.lightFrom(...)` / `AppTheme.darkFrom(...)` accept an optional `VisualStyle` (default `classic`); private `_buildTheme(...)` owns shared resolution and registers `AppVisualStyleTokens` on both light and dark `ThemeData`; `withResponsiveSnackBars(theme)` layers tokenized snack-bar treatment when `theme.visualStyleTokens.isRefined`
- `lib/presentation/theme/app_visual_style_tokens.dart` — new `ThemeExtension<AppVisualStyleTokens>` carrying refined surface tonal steps, hairline divider and border widths, refined radii, shadow tokens, and separator/tint colors; baseline values for `classic`, refined values for `refined`; exposes `isRefined` so widgets can branch on the resolved style
- `lib/presentation/pages/settings/sections/appearance_settings_section.dart` — `VisualStyle` `SegmentedButton` selector (no live preview); placement next to density / dynamic-color / AMOLED / theme-preset controls
- `lib/main.dart` — reads persisted `VisualStyle` from `SettingsProvider` and passes it into `AppTheme.lightFrom` / `AppTheme.darkFrom`; `MaterialApp.theme` rebuild on style change
- `lib/presentation/widgets/chat_input_widget.dart` — consumes `Theme.of(context).visualStyleTokens`, branches on `isRefined` for refined composer color / radius / hairline-border / tonal-offset paths while preserving Classic fallbacks
- `lib/presentation/widgets/chat_message/chat_message_content.dart` — refined bubble / block surface treatment (token-driven, with Classic fallback)
- `lib/presentation/widgets/chat_message_widget.dart` — refined message shell (token-driven, with Classic fallback)
- `lib/presentation/pages/chat_page.dart` (import owner) + `chat_page_scaffold.dart` + `chat_page_status_presenter.dart` + `chat_page_timeline_runtime.dart` + `chat_page_composer_widgets.dart` + composer parts — refined scaffold / status / timeline / composer region treatment (token-driven, with Classic fallback)
- `lib/presentation/widgets/chat_session_list.dart` — refined sidebar list treatment (token-driven, with Classic fallback)
- `lib/presentation/pages/settings/widgets/settings_section_layout.dart`, `lib/presentation/pages/settings_page.dart`, `lib/presentation/pages/settings/sections/servers_settings_section.dart`, `test/widget/settings_surface_theme_test.dart` — v1.257.0 G4 scoped Settings card/Tailscale treatment and form-state/theme-isolation coverage (`bc2e673`, release `4b3b635f`)
- `test/unit/domain/experience_settings_test.dart` — `VisualStyle` default and serialization coverage
- `test/unit/providers/settings_provider_test.dart` — `VisualStyle` getter / setter and persistence migration coverage
- `test/unit/presentation/app_theme_test.dart` — `AppTheme.lightFrom` / `AppTheme.darkFrom` / `_buildTheme` dispatch and `AppVisualStyleTokens` registration coverage (including `withResponsiveSnackBars` Refined tokenization)
- `test/widget/settings_page_test.dart` — `VisualStyle` selector presence and persistence wiring in the appearance settings section
- `test/widget/chat_message_widget_test.dart`, `test/widget/chat_page_test.dart` — run as regression suites over the migrated widget paths; no new explicit refined assertions were added in this pass
- Ref: issue #86

---

## ADR-046: Client-Side Cloud TTS Provider Architecture (2026-07-08) ⚠️ SUPERSEDED by ADR-047

**Status**: Superseded

**Related**: ADR-006 (Speech Input Architecture with `SpeechInputService` and Platform Policy), ADR-007 (Modular Settings Architecture for `ExperienceSettings`), ADR-023 (Official OpenCode Contract-First Compatibility Policy).

**Superseded by**: ADR-047 (Experimental Direct Microsoft Edge/Bing Read Aloud TTS via Client WebSocket), which replaces the ADR-046 decision to block direct Microsoft Edge Read Aloud synthesis.

### Context

CodeWalk already exposes native read-aloud TTS for assistant messages, but users also need higher-quality generated voices from cloud providers. The implementation must preserve the native engine as the safe default, avoid storing provider secrets in normal settings payloads, and remain compatible with the official OpenCode client/server contract.

Cloud TTS introduces a different playback shape from native TTS: providers return generated audio bytes instead of driving the platform TTS engine directly. It also introduces privacy and reliability constraints because selected assistant text leaves the device and is sent to a configured third-party provider.

Microsoft Edge Speech is attractive as an experimental voice catalog, but the direct Edge Read Aloud synthesis path depends on an unofficial WebSocket transport with unstable Edge-specific headers and tokens. Shipping direct synthesis against that protocol would create a brittle dependency on a private browser transport rather than a stable provider API.

### Decision

Adopt a **client-side pluggable TTS backend architecture** for read-aloud, with native TTS remaining the default provider and cloud providers implemented as optional client-owned backends.

1. **Native read-aloud remains default.** `ReadAloudProvider.native` stays the default persisted provider in `ExperienceSettings`, so new and existing users keep platform-native TTS unless they explicitly choose another provider.
2. **Pluggable `TtsBackend` contract.** `ReadAloudService` routes read-aloud through provider-specific `TtsBackend` implementations. Backends declare whether they use the native engine or generated-audio playback through `TtsPlaybackMode`, allowing a single service to manage both `flutter_tts` lifecycle and generated audio playback.
3. **OpenAI-compatible cloud TTS.** The first active cloud backend is `ReadAloudProvider.openAiCompatible`, which sends sanitized assistant text to the configured OpenAI-compatible `/v1/audio/speech` endpoint, maps read-aloud rate to provider speed, receives generated audio bytes, and plays them through the generated-audio player path.
4. **Secrets only in secure storage.** OpenAI-compatible TTS API keys are stored only via `lib/core/auth/tts_api_key_storage.dart`, backed by `flutter_secure_storage` and namespaced by provider. API keys must not be serialized into `ExperienceSettings`, logs, normal preference payloads, or exported non-secret settings.
5. **Non-secret settings in `ExperienceSettings`.** Provider choice, voice ID/locale, model, base URL, response format, rate, pitch, and enablement remain ordinary non-secret read-aloud settings in `ExperienceSettings` so they can participate in the existing ADR-007 settings lifecycle.
6. **Sanitized assistant text boundary.** Cloud read-aloud uses `ReadAloudTextExtractor` to derive the spoken text from assistant message parts before sending it to a third-party provider, stripping markdown/code/table noise that is not useful speech content.
7. **Microsoft Edge Speech is experimental but blocked for direct synthesis.** `ReadAloudProvider.edgeExperimental` may expose voice-list discovery and settings UI as experimental, but direct synthesis is intentionally blocked in this build because the unofficial Edge Read Aloud WebSocket transport requires unstable headers/tokens. Users who need Edge-backed voices must use a stable OpenAI-compatible Edge proxy or choose another provider.

### Rationale

- Keeping native TTS as the default preserves offline/local behavior, platform accessibility expectations, and the least-surprise path for users who do not configure cloud credentials.
- A provider backend contract keeps the read-aloud UI and message controls independent from provider transport details, making future providers additive instead of special-cased in widgets.
- Generated-audio playback must be first-class because OpenAI-compatible `/v1/audio/speech` returns bytes, not a platform TTS session that can be paused/stopped through `flutter_tts`.
- Secure storage is the only acceptable location for provider API keys; `ExperienceSettings` is deliberately limited to non-secret provider configuration.
- Blocking direct Edge synthesis avoids shipping a feature that depends on a private, unstable browser protocol and could break without notice or require hardcoded transport tokens.
- The client-owned path keeps the OpenCode server out of user-selected third-party TTS traffic and avoids introducing a proxy responsibility the server contract does not define.

### Consequences

- ✅ Users keep native read-aloud by default while gaining an opt-in cloud TTS architecture.
- ✅ OpenAI-compatible providers can synthesize assistant-message audio through `/v1/audio/speech` without changing chat/session/model APIs.
- ✅ API keys remain outside `ExperienceSettings` and normal preference payloads, reducing accidental secret exposure.
- ✅ Provider settings are still durable and user-configurable through the existing settings architecture.
- ✅ Generated-audio playback supports byte-based provider responses with progress/completion handling separate from native TTS callbacks.
- ✅ Edge Speech can be explored safely as an experimental catalog/provider placeholder without relying on direct private WebSocket synthesis.
- ⚠ Cloud TTS sends sanitized assistant text from the client device to the configured third-party provider; users must understand the provider's privacy, retention, billing, and regional processing policies.
- ⚠ Provider availability, quota, latency, rate limits, response formats, and voice/model compatibility vary by provider and are surfaced as provider-specific errors.
- ⚠ Secure storage availability is platform-dependent; if secure storage fails, cloud TTS credentials cannot be read or written and the provider must fail closed.
- ⚠ Base URL configurability is powerful but risky: users can point the client at proxies or non-OpenAI-compatible services that may reject requests or mishandle data.
- ❌ CodeWalk does not proxy cloud TTS through the OpenCode server and does not store TTS API keys server-side.
- ❌ Direct Microsoft Edge Read Aloud WebSocket synthesis is intentionally not supported in this build.

### Risks and Mitigations

- **Third-party data exposure**: assistant text leaves the device for cloud TTS. Mitigation: make cloud TTS opt-in, keep native as default, show cloud TTS privacy copy in settings, and send only sanitized assistant text.
- **Credential leakage**: API keys could be accidentally serialized if future code treats them like normal settings. Mitigation: centralize key persistence in `TtsApiKeyStorage` and keep `ExperienceSettings` limited to non-secret fields.
- **Provider drift**: OpenAI-compatible providers may diverge in model, voice, format, or error semantics. Mitigation: keep the backend isolated, normalize known error categories, and avoid assuming provider-specific features outside the `/v1/audio/speech` contract.
- **Unstable Edge transport**: direct Edge synthesis depends on unofficial headers/tokens. Mitigation: block direct synthesis until a stable supported transport or proxy contract exists.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023. It introduces no OpenCode server contract change, no new OpenCode endpoints, no modification to existing OpenCode request/response schemas, and no change to message lifecycle, realtime event semantics, model/agent/provider resolution, or config mutation behavior.

Cloud TTS is a client-owned read-aloud feature: CodeWalk extracts sanitized assistant text from already-received message content and sends it directly from the client to the user-configured third-party TTS provider. The OpenCode server is not involved in synthesis, credential storage, provider routing, or generated-audio playback.

### Key Files

- `lib/domain/entities/experience_settings.dart` — `ReadAloudProvider` enum, native default, non-secret read-aloud provider/model/base URL/voice/format/rate/pitch persistence, and OpenAI-compatible defaults.
- `lib/core/auth/tts_api_key_storage.dart` — provider-namespaced secure storage for TTS API keys; the only accepted persistence path for cloud TTS secrets.
- `lib/presentation/services/read_aloud_service.dart` — provider routing, native/generated-audio playback state, secure API-key lookup, generated-audio lifecycle, and normalized read-aloud errors.
- `lib/presentation/services/tts/tts_backend.dart` — backend abstraction, playback modes, synthesis request/result model, voice options, callbacks, and provider error categories.
- `lib/presentation/services/tts/native_tts_backend.dart` — native `flutter_tts` backend and default local read-aloud path.
- `lib/presentation/services/tts/openai_compatible_tts_backend.dart` — OpenAI-compatible `/v1/audio/speech` request/response handling, voice defaults, generated-audio bytes, MIME mapping, and provider error mapping.
- `lib/presentation/services/tts/generated_tts_audio_player.dart` — byte-based generated-audio playback bridge over `audioplayers`.
- `lib/presentation/services/tts/edge_experimental_tts_backend.dart` — experimental Edge voice discovery with direct synthesis blocked because the unofficial transport is unstable.
- `lib/presentation/services/tts/read_aloud_text_extractor.dart` — assistant-message text extraction and markdown cleanup before cloud synthesis.
- `lib/presentation/pages/settings/sections/speech_settings_section.dart` — read-aloud provider selection, cloud TTS privacy copy, non-secret provider settings UI, and secure API-key entry flow.
- `lib/core/di/injection_container.dart` — registration of read-aloud backends and `TtsApiKeyStorage`.
- `lib/presentation/widgets/chat_message_widget.dart` — assistant-message read-aloud controls using sanitized text extraction and provider settings.
- `test/unit/auth/tts_api_key_storage_test.dart`, `test/unit/services/openai_compatible_tts_backend_test.dart`, `test/unit/services/edge_experimental_tts_backend_test.dart` — secure storage, OpenAI-compatible backend, and Edge experimental behavior coverage.

---

## ADR-047: Experimental Direct Microsoft Edge/Bing Read Aloud TTS via Client WebSocket (2026-07-08)

**Status**: Accepted

**Related**: ADR-006 (Speech Input Architecture with `SpeechInputService` and Platform Policy), ADR-007 (Modular Settings Architecture for `ExperienceSettings`), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-046 (superseded Edge direct-synthesis block), ADR-048 (adaptive first-run read-aloud defaults).

### Context

ADR-046 introduced the client-side cloud TTS architecture but intentionally blocked direct Microsoft Edge Read Aloud synthesis because it depended on an unofficial private WebSocket protocol. The new user requirement and implementation accept that risk for an explicitly experimental provider so CodeWalk can offer direct Microsoft Edge/Bing Read Aloud voices without an API key.

The feature must remain client-owned, and persisted user choice must remain authoritative once settings exist. ADR-048 narrows the first-run default rule: existing `ExperienceSettings` are never overwritten, while fresh installs may select Edge automatically when native TTS is unavailable or platform policy requires it. OpenAI-compatible TTS keeps its existing `/v1/audio/speech` behavior and secure API-key storage boundary, and ADR-023 compatibility must be preserved by avoiding any OpenCode server contract change.

Direct Edge/Bing synthesis sends sanitized assistant message text from the CodeWalk client to Microsoft. The implementation therefore needs a strict privacy boundary, no silent fallback to another provider, visible failure behavior, payload limits, and an easy rollback path if the private protocol changes or becomes unacceptable.

### Decision

Supersede ADR-046's direct Edge synthesis block and support **direct Microsoft Edge/Bing Read Aloud TTS experimentally** through a client-side WebSocket implementation that follows LobeHub/edge-tts protocol details.

1. **Adaptive first-run provider boundary.** Persisted `ExperienceSettings` remain authoritative and are never overwritten. For fresh installs, ADR-048 controls provider selection: native TTS is preferred when a runtime availability probe succeeds, while Linux and native-unavailable fresh installs may start on `ReadAloudProvider.edgeExperimental`.
2. **Edge remains experimental.** `ReadAloudProvider.edgeExperimental` is exposed as an experimental provider with settings copy that explains the unofficial private protocol, possible breakage/rate limits, and that message text is sent to Microsoft. Edge may be selected manually or by the ADR-048 first-run resolver only when no persisted settings exist.
3. **No silent fallback.** If Edge voice discovery, WebSocket connection, synthesis, parsing, rate limits, or playback fail, CodeWalk reports a visible read-aloud error and does not silently switch to native TTS or OpenAI-compatible TTS. Users must manually choose another provider.
4. **OpenAI-compatible provider unchanged.** The OpenAI-compatible backend continues to use the configured `/v1/audio/speech` endpoint and provider API key. API keys remain stored only through `TtsApiKeyStorage`/secure storage and must not enter `ExperienceSettings`, logs, normal preference payloads, or exported settings.
5. **Client-side Edge protocol boundary.** Edge/Bing synthesis is implemented in `edge_tts_protocol.dart` and `edge_tts_websocket.dart` using conditional imports. Native IO platforms perform a manual `HttpClient` WebSocket upgrade with Edge-style headers and edge-tts/LobeHub-compatible request/response framing. Web builds use a generic connector/stub boundary for build compatibility rather than introducing `dart:io` dependencies.
6. **Voice selection.** Settings expose an Edge voice picker populated from Microsoft Edge/Bing voices when discovery succeeds. The default Edge voice is `en-US-EmmaMultilingualNeural`.
7. **Payload limit and sanitization.** Edge synthesis sends only sanitized assistant text produced by the existing read-aloud text extractor, capped to 4096 bytes before transport. Tool metadata, hidden state, logs, credentials, and raw message internals are not sent.
8. **No server proxy or OpenCode contract change.** Edge/Bing Read Aloud traffic goes directly from the CodeWalk client to Microsoft. The OpenCode server is not involved in provider routing, synthesis, credential storage, request signing, or playback.
9. **Client-owned playback lifecycle and control state.** `ReadAloudService` exposes a preparation/loading state before actual playback starts, and chat message controls render that state as a loading indicator while synthesis or native preparation is in progress. App/window lifecycle transitions away from `resumed` do not automatically stop read-aloud playback; playback continues when the user switches windows/apps unless it is explicitly stopped by the user, a session/message change, or another read-aloud action. Long-pressing the read-aloud control opens `Settings > Speech` so provider, voice, and privacy settings remain discoverable from the control itself.

### Rationale

- The new product requirement values direct access to Microsoft Edge/Bing Read Aloud voices enough to accept private-protocol risk when the provider is clearly labeled experimental and automatic selection is limited to fresh-install/native-unavailable cases.
- Preferring native TTS whenever it is available preserves offline/local behavior and avoids surprising users with third-party data transfer on platforms with a working native engine.
- A client-side WebSocket implementation preserves ADR-023 because it does not require new OpenCode endpoints, schemas, proxy behavior, or server-side credential handling.
- No silent fallback keeps provider choice honest: if the user selected Edge, failures must be visible rather than quietly reading through another provider with different privacy and voice behavior.
- Conditional imports isolate platform-specific WebSocket mechanics and keep web/build targets compatible even when direct Edge synthesis is primarily an IO-platform capability.
- The 4096-byte cap reduces private-protocol fragility, bounds third-party data exposure, and prevents oversized synthesis payloads from entering the Edge transport.
- Keeping playback alive across app/window focus changes matches the user expectation that read-aloud behaves like media playback, while explicit stop paths preserve user/session/message ownership over when speech ends.
- A distinct preparation/loading state prevents ambiguous idle-looking controls during provider synthesis, native engine startup, or generated-audio buffering.

### Consequences

- ✅ Users can opt into direct Microsoft Edge/Bing Read Aloud voices without configuring an API key.
- ✅ Native read-aloud remains the safe preferred provider and manual rollback target on platforms with runtime native TTS availability; ADR-048 defines the Linux/native-unavailable fresh-install exceptions.
- ✅ OpenAI-compatible TTS behavior and secure API-key storage remain unchanged.
- ✅ ADR-023 compatibility is preserved: no OpenCode server endpoint, schema, lifecycle, event, model, agent, or config-contract changes.
- ✅ Edge voice selection is user-visible through an explicit picker, with `en-US-EmmaMultilingualNeural` as the default.
- ✅ Read-aloud playback continues across app/window switches unless explicitly stopped by user, session, or message actions.
- ✅ Message controls can show a loading indicator while speech is being prepared, and long-press gives a direct path to `Settings > Speech`.
- ⚠ Sanitized assistant text is sent directly from the client to Microsoft when Edge is selected; Microsoft's privacy, retention, region, quota, and availability policies apply outside CodeWalk's control.
- ⚠ The Edge/Bing Read Aloud WebSocket protocol is unofficial and private; headers, tokens, message framing, rate limits, or availability may change without notice.
- ⚠ Web support is a build-compatible generic connector boundary, not a guarantee that browser synthesis will work the same as native IO platforms.
- ⚠ Lifecycle changes must not become an implicit stop path again; any future automatic stop must be tied to explicit user/session/message ownership, not app focus alone.
- ❌ Edge/Bing Read Aloud is not a stable supported provider contract and must not be treated as reliable infrastructure.
- ❌ CodeWalk must not silently fall back from Edge to native or OpenAI-compatible TTS on provider failure.

### Risks and Mitigations

- **Private protocol drift**: Microsoft may change Edge/Bing headers, tokens, frame formats, voice endpoints, or throttling. Mitigation: isolate all protocol details in `edge_tts_protocol.dart` and `edge_tts_websocket.dart`, keep the provider labeled experimental, surface visible errors, and allow users to switch back to native TTS.
- **Third-party data exposure**: assistant text leaves the device for Microsoft when Edge is selected. Mitigation: limit automatic Edge selection to fresh installs with no persisted settings, show explicit privacy warning copy, send only sanitized assistant text, cap payloads at 4096 bytes, and exclude tool metadata, hidden state, logs, and credentials.
- **Silent provider mismatch**: automatic fallback could read private content through an unintended provider or confuse voice/privacy expectations. Mitigation: fail closed with a visible read-aloud error; fallback requires explicit user action in settings.
- **Platform transport variance**: IO and web WebSocket capabilities differ. Mitigation: use conditional imports, keep the IO manual upgrade isolated, keep the web connector build-compatible, and surface unsupported/runtime failures without changing provider selection.
- **Credential regression**: future changes might accidentally treat cloud provider secrets as normal settings. Mitigation: Edge uses no API key; OpenAI-compatible keys remain restricted to `TtsApiKeyStorage`/secure storage only.

### Rollback / Feature-Flag Plan

- **Immediate user rollback**: switch `Settings > Speech > Text-to-Speech provider` back to `System / Native` or `OpenAI-compatible`. Edge failures never trigger automatic fallback.
- **Product rollback**: hide or disable `ReadAloudProvider.edgeExperimental`, remove its backend registration, and restore a native-preferred resolver where runtime native TTS is available. Existing Edge selections should be treated as unavailable and prompt the user to choose another provider, preferably native; Linux/native-unavailable fresh installs should prompt instead of silently choosing Edge.
- **Protocol rollback**: leave OpenAI-compatible and native backends intact, remove or disable only the Edge WebSocket/voice-discovery path, and keep secure TTS API-key storage untouched.
- **No data migration required**: Edge stores only non-secret provider/voice preferences. OpenAI-compatible API keys remain in secure storage and are unaffected by Edge rollback.

### ADR-023 Compatibility

This ADR is compliant with ADR-023. CodeWalk still consumes OpenCode as an official client: no OpenCode server endpoint is added, no request/response schema changes, no realtime event semantics change, no session/message/model/agent lifecycle changes, and no server-side provider routing or proxying is introduced. The read-aloud loading state, app/window lifecycle playback continuity, message-control loading indicator, and long-press settings shortcut are purely client-side UI/service behavior.

Edge/Bing Read Aloud is a client-owned read-aloud feature. CodeWalk extracts sanitized text from already-received assistant message content and sends it directly from the client to Microsoft only when the experimental Edge provider is selected by the user or by the ADR-048 first-run resolver.

### Key Files

- `lib/presentation/services/tts/edge_experimental_tts_backend.dart` — experimental Edge provider backend, voice discovery, synthesis dispatch, no-silent-fallback error behavior.
- `lib/presentation/services/tts/edge_tts_protocol.dart` — Edge/Bing Read Aloud protocol framing, parsing, defaults, and payload-limit handling.
- `lib/presentation/services/tts/edge_tts_websocket.dart` — conditional WebSocket connector export boundary.
- `lib/presentation/services/tts/edge_tts_websocket_io.dart` — IO manual `HttpClient` WebSocket upgrade with Edge-style headers.
- `lib/presentation/services/tts/edge_tts_websocket_stub.dart` — web/build-compatible connector boundary.
- `lib/presentation/services/tts/read_aloud_text_extractor.dart` — sanitized assistant text extraction before cloud/Edge synthesis.
- `lib/presentation/pages/settings/sections/speech_settings_section.dart` — Edge provider warning, Edge voice picker, cloud privacy copy, and provider selection UI.
- `lib/presentation/pages/chat_page/chat_page_lifecycle.dart` — app/window lifecycle handling that does not stop read-aloud playback merely because the app leaves `resumed`.
- `lib/presentation/services/read_aloud_service.dart` — read-aloud playback orchestration, explicit stop ownership, and preparation/loading state before actual playback.
- `lib/presentation/widgets/chat_message_widget.dart` — message read-aloud control loading indicator and long-press shortcut to `Settings > Speech`.
- `lib/domain/entities/experience_settings.dart` — persists non-secret read-aloud provider/voice preferences only; adaptive resolution belongs to ADR-048 and `read_aloud_default_resolver.dart`.
- `lib/core/auth/tts_api_key_storage.dart` — unchanged secure-storage-only boundary for OpenAI-compatible API keys.
- `lib/core/di/injection_container.dart` — read-aloud backend registration including `ReadAloudProvider.edgeExperimental`.

---

## ADR-048: Adaptive First-Run Read-Aloud TTS Defaults (2026-07-08)

**Status**: Accepted

**Related**: ADR-007 (Modular Settings Architecture for `ExperienceSettings`), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-047 (Experimental Direct Microsoft Edge/Bing Read Aloud TTS via Client WebSocket).

**v2 note**: CodeWalk v2 does not use this first-run resolver; ADR-063 sets its read-aloud defaults. v1 keeps this ADR.

### Context

CodeWalk now supports multiple read-aloud providers, including native platform TTS and the experimental direct Microsoft Edge/Bing Read Aloud backend. The previous ADR-047 wording treated native TTS as the universal default and stated that Edge is never enabled automatically, but the current implementation needs first-run defaults that avoid a broken read-aloud experience on platforms where native TTS is unavailable.

Existing persisted `ExperienceSettings` must never be overwritten. Fresh installs are detected only when `getExperienceSettingsJson()` is missing or blank. Linux fresh installs require a non-native default because `flutter_tts` native TTS is unavailable on Linux. Windows, macOS, and other supported platforms should still prefer native TTS when it is actually available at runtime.

Edge remains experimental, depends on a private/unofficial protocol, and sends sanitized assistant text to Microsoft only when Edge is the selected read-aloud provider. This defaulting behavior is client-owned and must not change any OpenCode server contract, endpoint, schema, event, provider/model contract, or ADR-023 behavior.

### Decision

Adopt an **adaptive first-run read-aloud provider resolver** while preserving persisted settings as authoritative user state.

1. **Never overwrite persisted settings.** If `getExperienceSettingsJson()` returns a non-blank payload, CodeWalk keeps the stored `ExperienceSettings` values, including read-aloud provider, voice, locale, rate, pitch, and related non-secret provider preferences.
2. **Fresh install detection.** Adaptive defaults run only when `getExperienceSettingsJson()` is missing or blank. Reinstalls, migrations, and existing profiles with persisted settings must not be re-defaulted.
3. **Linux fresh-install default.** Linux fresh installs choose `ReadAloudProvider.edgeExperimental` because `flutter_tts` native TTS is unavailable on Linux.
4. **Native-preferred runtime probe elsewhere.** Windows, macOS, and other supported platforms prefer `ReadAloudProvider.native` only when a runtime native availability probe succeeds. If native TTS is unavailable, fresh installs fall back to `ReadAloudProvider.edgeExperimental`.
5. **Locale-aware Edge voice resolution.** When Edge is selected by the fresh-install resolver, CodeWalk maps the app locale first, then the system locale, to an Edge voice/locale.
6. **Privacy and ADR-023 boundary.** Edge remains an experimental/private-protocol provider. Sanitized assistant text is sent to Microsoft only when Edge is selected, and no OpenCode server contract, endpoint, schema, realtime event, provider/model contract, or ADR-023 behavior changes.

### Rationale

- Preserving non-blank persisted `ExperienceSettings` protects explicit user choice and prevents migrations from silently changing privacy-sensitive provider behavior.
- Missing/blank `getExperienceSettingsJson()` is the narrowest durable signal for a fresh install, avoiding platform-specific heuristics that could affect existing users.
- Linux needs a working first-run provider because native `flutter_tts` is unavailable there; choosing native would create a broken default.
- Runtime probing keeps native as the preferred local/offline path on platforms where it actually works, while avoiding a nonfunctional native default when it does not.
- App-locale-first voice resolution respects the user's selected CodeWalk language before falling back to the operating system locale.
- Keeping all provider selection and synthesis client-side preserves ADR-023 compatibility.

### Consequences

- ✅ Fresh installs get a working read-aloud default instead of a broken native provider on Linux or native-unavailable runtimes.
- ✅ Existing users and migrated profiles keep their persisted `ExperienceSettings`; provider, voice, and locale choices are not overwritten.
- ✅ Native TTS remains preferred on Windows, macOS, and other supported platforms when runtime probing confirms availability.
- ✅ Edge voice defaults follow app locale first, then system locale, improving first-run voice fit.
- ✅ ADR-023 remains unchanged: no OpenCode server endpoint, schema, event, provider/model, or lifecycle contract changes.
- ⚠ Linux and other native-unavailable fresh installs may start on the experimental Edge provider, so privacy warning copy and provider switching must remain visible.
- ⚠ Edge uses an unofficial/private protocol and may break, throttle, or change behavior outside CodeWalk's control.
- ⚠ Runtime native probing and locale-to-Edge mapping become part of the settings defaulting contract and require regression coverage.
- ❌ CodeWalk can no longer assume `ReadAloudProvider.native` is the universal first-run default.
- ❌ Edge must not proxy through OpenCode or imply a stable server/provider contract.

### Key Files

- `lib/domain/entities/experience_settings.dart` — `ExperienceSettings` persistence for non-secret read-aloud values and default enum fields; adaptive resolution lives outside the entity.
- `lib/data/datasources/app_local_datasource.dart` — `getExperienceSettingsJson()` fresh-install signal.
- `lib/presentation/services/tts/read_aloud_default_resolver.dart` — adaptive first-run provider and Edge voice/locale resolution.
- `lib/presentation/providers/settings_provider.dart` — settings hydration and no-overwrite persistence boundary using the resolver output.
- `lib/core/di/injection_container.dart` — injects the native TTS availability probe into `SettingsProvider` for runtime first-run defaults.
- `lib/presentation/services/tts/native_tts_backend.dart` — runtime native TTS availability probing.
- `lib/presentation/services/tts/edge_experimental_tts_backend.dart` — experimental Edge backend and voice discovery.
- `lib/presentation/services/tts/read_aloud_text_extractor.dart` — sanitized assistant text boundary before Edge synthesis.
- `test/unit/services/read_aloud_default_resolver_test.dart` — adaptive default, native-probe, and locale mapping coverage.
- `test/unit/providers/settings_provider_test.dart` — settings hydration and no-overwrite integration coverage.

---

## ADR-049: Cross-Platform Attention Surfaces and Secure Background Continuity (2026-07-12)

**Status**: Accepted

**Related**: GitHub issue #98; ADR-001 (secure credential storage), ADR-003 (realtime/background lifecycle), ADR-017 (Android foreground monitoring), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-046/ADR-047/ADR-048 (read-aloud provider policy).

### Context

Issue #98 requires an optional cross-platform attention surface for completed or attention-required root sessions without turning CodeWalk into a separate server-side notification system. The feature must remain disabled by default, preserve strict multi-server and directory/session isolation, survive only the background cases that can be restored safely, and keep display and speech data bounded and encrypted.

Android overlays require `SYSTEM_ALERT_WINDOW` and a policy-compliant foreground service. Desktop requires an independent window/engine lifecycle, while iOS cannot provide an out-of-app overlay. Network constraints, Data Saver, host reachability, authentication, and tunnel lifecycle must not be conflated. The implementation must also preserve ADR-003's low-cost non-current-session policy and fully comply with ADR-023.

### Decision

1. **Default-off presentation mode.** Add an `Off` / `Bubble` / `Panel` attention-surface preference, defaulting to `Off`. `Bubble` and `Panel` are explicit user opt-ins; rollback is always available by returning the preference to `Off`, which stops attention presentation and removes any active surface. iOS supports the feature in-app only and never attempts an out-of-app overlay.

2. **Root-only, active-server attention across known contexts.** Evaluate attention only for root sessions on the active server across its known directory contexts. Every candidate, snapshot, display action, speech action, and final fetch is bound to the exact `(serverId, directory, rootSessionId)` identity; a display label, project fallback, descendant/subsession ID, or stale active context is never a substitute. Child sessions and inactive-server sessions do not independently produce attention surfaces.

3. **Narrow ADR-003 final-fetch exception.** Keep ADR-003's realtime-first and non-current-session filtering intact. The only exception is one bounded, directory-scoped final message fetch after an authoritative `session.idle` for the matching root session identity on the active server. The result is used only to produce the final attention display/speech snapshot; it neither applies background message diffs nor starts child-session, global, or unbounded polling. Fetch multiplicity, payload size, retained entries, and retention time are bounded.

4. **Encrypted bounded snapshots and explicit read-aloud.** Persist display and speech snapshots only as AES-256-GCM encrypted, size- and retention-bounded records scoped to the exact identity. They contain no credentials, OAuth material, Tailscale state, raw logs, or unbounded message history. Speech is never automatic: only an explicit user `Read` action invokes the currently configured native, experimental Edge, or OpenAI-compatible TTS provider. Existing secure-storage-only handling for OpenAI-compatible secrets remains mandatory; secrets never enter snapshots, normal preferences, overlays, logs, or exported settings.

5. **Android isolated overlay host.** Android `Bubble`/`Panel` requires user-granted `SYSTEM_ALERT_WINDOW` and a dedicated, non-exported `specialUse` foreground service. That service owns a narrow overlay-only `FlutterEngine` and `FlutterView`; it is separate from, and must not share lifecycle or responsibilities with, the existing `dataSync` foreground service. The manifest declaration, runtime permission flow, foreground-service notification, and service start behavior must satisfy current Android and Play policy requirements.

6. **Desktop isolated window behind an app-owned boundary.** Define an app-owned desktop attention-surface abstraction whose implementation creates a separate Flutter engine/window. Use `desktop_multi_window` **0.3.0** only after a compatibility gate validates supported desktop builds, startup, teardown, inter-window messaging, and no main-window lifecycle regression. No alternative window package or shared-main-engine shortcut is accepted without a new ADR decision.

7. **Separate host and network lifecycle.** Track host/profile lifecycle (configured server, authentication state, transport/tunnel availability, and reachable host) independently from network lifecycle (connectivity, metering, cellular Data Saver, and scheduling permission). A foreground service remains background work for cellular Data Saver purposes and must not claim a foreground exemption merely because Android requires an FGS notification. Delayed attention timers expose their deadline, remaining duration, and pause reason; constrained or unavailable lifecycle states pause time observably rather than silently consuming delayed time.

8. **Process-death fallback is intentionally narrow.** After process death, the service may restore only a plain/unauthenticated or Basic-authenticated host through the dedicated service fallback. OAuth and Tailscale-backed contexts are frozen after process death and shown as reopen-required; the service must not refresh OAuth, recreate a tunnel, infer credentials, or silently reconnect those contexts. Opening CodeWalk is required to re-establish their app-owned lifecycle.

9. **Platform and policy capability gates.** Wayland overlay/window-manager limitations and Google Play restrictions on `SYSTEM_ALERT_WINDOW` and `specialUse` foreground services are first-class availability constraints. If the required platform capability or policy approval is absent, the affected Bubble/Panel path remains unavailable and CodeWalk falls back to its normal in-app behavior or `Off`; it does not emulate an overlay through unsupported background execution.

### Rationale

- Default-off, explicit modes, and explicit Read preserve user agency for privacy-sensitive overlays and speech.
- Exact server/directory/root-session identity prevents multi-server or descendant-session attention from leaking into the wrong workspace.
- The single post-idle bounded fetch provides a reliable final snapshot without undoing ADR-003's cheap non-current-session handling.
- AES-256-GCM bounded storage protects transient display/speech content without creating a second durable chat archive or credential path.
- Separate Android and desktop engine/window ownership avoids coupling overlays to the primary app UI or the existing data-sync service.
- Keeping host, network, Data Saver, OAuth, and Tailscale states distinct makes degraded behavior honest and recoverable instead of silently attempting unsafe reconnection.

### Consequences

- ✅ Attention surfaces are opt-in, reversible, and default to `Off` on every platform.
- ✅ Final attention data remains scoped, bounded, encrypted, and limited to root sessions on the active server.
- ✅ Android overlay ownership is isolated from the existing `dataSync` service, and desktop windows are isolated behind an app-owned abstraction.
- ✅ TTS respects the configured provider but requires an explicit Read action; OpenAI-compatible secrets retain their secure-storage boundary.
- ✅ ADR-003 keeps its non-current-session performance policy except for the single bounded post-idle root-session fetch.
- ⚠ Android overlays require user permission, a visible foreground-service notification, OEM-compatible behavior, and ongoing Play-policy review.
- ⚠ Wayland compositors may not support the required window behavior consistently; feature availability must be reported rather than assumed.
- ⚠ OAuth and Tailscale attention cannot resume after process death until the user reopens CodeWalk.
- ⚠ Compatibility with `desktop_multi_window` 0.3.0 is a release gate, not an assumption.
- ❌ No automatic speech, inactive-server attention, child-session overlay, unbounded background history, OAuth refresh, or Tailscale reconnection is supported by this feature.
- ❌ An FGS is not treated as a cellular Data Saver foreground exemption.

### Full ADR-023 Compatibility

This ADR is fully compliant with ADR-023 and is **not** an ADR-023 exception. It adds no OpenCode server endpoint, request/response schema, server-side proxy, authentication contract, session/message mutation, agent/model/provider behavior, configuration mutation, or realtime-event semantic. CodeWalk continues to consume official server events and existing authoritative read paths only.

The bounded final root-session fetch is solely the explicit ADR-003 event-scope exception documented above: it occurs after official `session.idle`, uses the exact server/directory/session identity, and produces client-owned encrypted display/speech snapshots. It neither changes the OpenCode contract nor substitutes client state for server authority. Overlay presentation, desktop windows, Android service lifecycle, encryption, TTS dispatch, Data Saver handling, and process-death gating are client-owned behavior.

### Key Files / Planned Areas

- `lib/domain/entities/experience_settings.dart` — default-off `Off` / `Bubble` / `Panel` preference and non-secret attention settings.
- `lib/presentation/services/attention/` — planned identity validation, bounded AES-256-GCM snapshot store, lifecycle coordinator, delayed-time observability, and platform capability gates.
- `lib/presentation/providers/chat_provider/` — planned root-session `session.idle` coordination and the narrow ADR-003 final-fetch guard.
- `lib/presentation/services/read_aloud_service.dart` and `lib/presentation/services/tts/` — explicit Read-only dispatch through configured native, Edge, or OpenAI-compatible providers; no secret persistence changes.
- `lib/core/auth/` and `lib/data/datasources/` — secure key access and exact server/directory/session-scoped persistence boundaries.
- `android/app/src/main/AndroidManifest.xml` — `SYSTEM_ALERT_WINDOW`, `specialUse` FGS declaration, and non-exported service configuration.
- `android/app/src/main/kotlin/com/verseles/codewalk/` — planned dedicated overlay `specialUse` FGS, narrow Flutter engine/view host, and Android capability bridge; separate from the `dataSync` service.
- `lib/presentation/services/attention/desktop/` and `pubspec.yaml` — planned app-owned desktop window abstraction and `desktop_multi_window` 0.3.0 compatibility gate.
- `ios/Runner/` and in-app presentation widgets — in-app-only iOS capability path.
- `test/unit/`, `test/widget/`, and Android/desktop integration coverage — identity isolation, post-idle fetch bounds, encryption, pause observability, permission/policy gates, process-death fallback, and rollback-to-Off behavior.

---

## ADR-050: Fork of `desktop_multi_window` for Non-Activating Window Presentation (2026-08-01) ⚠️ SUPERSEDED by ADR-051

**Status**: Superseded

**Related**: GitHub issue #129; ADR-049 (cross-platform attention surfaces).

### Context

The desktop attention Bubble delivered by ADR-049 is a `desktop_multi_window` sub-window. Issue #129 requires that showing or refreshing it never move keyboard focus away from the application the user is working in.

Two mitigations were possible without touching the plugin and both were applied first: the child engine now marks itself frameless and skip-taskbar before `runApp`, and the host service only calls show on the hidden→visible transition, so snapshot refreshes no longer touch window state. Neither addresses the first presentation, which still activates.

There is no API for a non-activating show. `window_manager` 0.5.1 exposes `setAsFrameless`, `setAlwaysOnTop`, `setSkipTaskbar`, `isFocused` and `isVisible`, but no `setFocusable`. `desktop_multi_window` 0.3.0 exposes only `show`, `hide`, `invokeMethod` and `setWindowMethodHandler`, and its native `window_show` actively takes focus on all three platforms: `ShowWindow(hwnd_, SW_SHOW)` on Windows, `gtk_widget_show` on Linux, and `makeKeyAndOrderFront` plus `NSApp.activate(ignoringOtherApps: true)` on macOS. The only `NOACTIVATE` in the package is in the Windows resize path, not in presentation.

### Decision

Fork `MixinNetwork/flutter-plugins` and add `WindowController.showWithoutActivating()` to `desktop_multi_window`, consumed as a Git dependency pinned to a branch.

Per platform the new method maps to the conventional no-activate presentation:

- **Linux (GTK):** `gtk_window_set_accept_focus(FALSE)` before mapping the window; `show()` restores accept-focus so both entry points remain usable.
- **Windows:** add `WS_EX_NOACTIVATE` to the extended style, then `ShowWindow(SW_SHOWNOACTIVATE)`.
- **macOS:** `orderFrontRegardless()` without making the window key and without activating the application.

Pointer input continues to work in all three cases, so the Bubble stays interactive when the user clicks it deliberately, satisfying the acceptance criterion that explicit interaction must keep working.

Rejected alternative: replacing `desktop_multi_window` with app-owned windows in our own runners. The plugin carries roughly 3,900 lines of native code across 24 files, and most of that is secondary Flutter engine plumbing rather than window management. Owning it would concentrate maintenance in the two platforms this project cannot validate locally — macOS is absent from CI and Windows has a single job — for a gain limited to focus policy.

### Consequences

- The project no longer tracks published releases of `desktop_multi_window` automatically. This is a small change in practice: the dependency was already pinned to an exact version rather than a caret range, and the package has published only six versions in its lifetime, the latest being 0.3.0 on 2025-10-28.
- The fork tracks upstream `main`, which is version 0.3.1, so the project also picks up unreleased upstream changes.
- The patch is deliberately small and confined to the presentation entry points, so rebasing onto a future upstream release is cheap.
- Wayland remains a documented limitation: focus policy belongs to the compositor and a non-activating show may not be honoured everywhere. This is a limitation, not a defect.

### Exit Criteria

Submit the change upstream as a pull request. If it is accepted and released, drop the fork and return to the published package. If it is rejected, keep the fork and rebase it on each upstream release that matters to the project.

### Key Files

- `pubspec.yaml` — Git dependency pointing at the fork branch, with the reason recorded inline.
- `lib/presentation/services/session_attention/session_attention_host_service_io.dart` — `_showDesktopWindow` calls `showWithoutActivating` and skips redundant presentations.
- `lib/presentation/services/session_attention/session_overlay_entrypoint.dart` — frameless and skip-taskbar applied before `runApp`.
- Fork: `insign/flutter-plugins`, branch `feat/show-without-activating`.

---

## ADR-051: Removal of Desktop Attention Surfaces (2026-08-01)

**Status**: Accepted

**Related**: Supersedes ADR-050; narrows ADR-049; GitHub issues #98 and #129.

### Context

ADR-049 gave every platform an attention surface. On desktop that meant a `desktop_multi_window` child window rendering the Bubble or Panel. Making that window behave like an overlay rather than an ordinary window required, in sequence: hiding it from the taskbar, removing its frame, forcing always-on-top, suppressing redundant re-presentations, and finally forking the plugin (ADR-050) to add a non-activating show with native patches on Linux, Windows and macOS.

That cost bought a surface that duplicates what desktop already provides. The project initialises native notifications for Linux, macOS and Windows in `notification_service.dart`, ships a tray icon with tooltip and context menu in `desktop_tray_service_io.dart`, and, since the session tab strip landed, shows per-session error, question, completion and activity indicators in the top band of the window.

A self-drawn floating window is also a worse notification than the native one: it does not appear in the notification centre, does not respect Do Not Disturb or Focus modes, has no history, does not stack, and ignores the position the user configured at system level.

The calculus differs on Android, where the overlay is the only way to draw over other applications and the pattern is familiar to users, and on iOS, where the surface is in-app only.

### Decision

Remove Bubble and Panel from desktop entirely. Desktop reports `SessionAttentionHostKind.unsupported`, the preference is not offered there, and no attention window is created. Attention on desktop is carried by native notifications, the tray, and the session tab indicators.

Drop the `desktop_multi_window` dependency and delete the fork created in ADR-050. Android and iOS behaviour is unchanged.

### Consequences

- The project no longer depends on `desktop_multi_window`, and no longer maintains a fork with native code on three platforms. The native no-activate patches are discarded along with it.
- Desktop users lose a persistent floating list of sessions needing attention. This is the accepted trade: the same information is available from notifications, the tray, and the tab indicators, all of which integrate with the operating system.
- `SessionAttentionPresentation` remains in the settings model because Android and iOS still use it. Only the desktop producer and consumer are gone.
- ADR-049 stays valid for Android and iOS; its desktop window lifecycle section no longer applies.

### Key Files

- `pubspec.yaml` — `desktop_multi_window` removed.
- `lib/presentation/services/session_attention/session_attention_host_service_io.dart` — desktop capability, activation, snapshot and window helpers removed; desktop now falls through to unsupported.
- `lib/presentation/services/session_attention/session_overlay_entrypoint.dart` — desktop child entry point, window channel and `WindowListener` removed; the host app is Android-only.
- `lib/main.dart` — desktop child bootstrap removed.
- `lib/presentation/pages/settings/sections/behavior_settings_section.dart` — the control is hidden where the capability is unsupported.

---

## ADR-052: Bounded Default-Off Autosave Addendum for the Focused File Editor (2026-08-02)

**Status**: Accepted

**Related**: ADR-043 (Files as a Shell-Gated Micro File Manager with Capability-Probed Mutations), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-002 (Context Isolation), ADR-008 (Context-Scoped File Explorer and Viewer).

**Scope**: This is a narrowly scoped addendum to ADR-043. It supersedes only the explicit-save-only/autosave exclusion; the existing mutation transport, containment, capability gate, editor size boundary, and manual-save contract remain accepted.

### Context

ADR-043 shipped a focused editor whose dirty drafts could be persisted only through an explicit `Save` action and deliberately deferred autosave for separate evaluation. Autosave is now shipped, but it must not become a second mutation architecture or allow a delayed write to cross a server, project context, root, or file path while the user navigates.

The feature also spans debounce timers, context transitions, controlled lifecycle callbacks, tab close, authentication, and the existing multi-request ephemeral shell operation. These boundaries must remain conservative: an autosave may reduce friction, but it cannot promise durability across an operating-system hard kill, invent OpenCode behavior, or silently write a draft into a new context.

### Decision

1. **Autosave is opt-in and bounded.** The autosave preference defaults to off. When enabled, a dirty draft schedules one autosave after **30 seconds of inactivity**; edits during the window reset the timer. Autosave is not a bulk queue, a continuous stream, or a format-on-save feature.

2. **Manual save remains available.** The focused editor's explicit `Save` action and `Ctrl+S` / `Cmd+S` shortcut remain available regardless of the autosave preference. Manual save and autosave use the same draft state, dirty marker, size limit, error handling, and host-authoritative completion rules.

3. **Reuse the same shell-gated one-shot write pipeline.** An autosave calls `WorkspaceFileOperationsService.writeFile` through ADR-043's capability gate and encoded static POSIX program. It uses the existing official `POST /session`, `POST /session/:id/shell`, and `DELETE /session/:id` lifecycle, `CW_FILE_OP_JSON:` sentinel, negotiated decoder, containment checks, ordered content chunks, and atomic sibling-temp write. Autosave adds no custom OpenCode endpoint, request/response schema, or event semantic.

4. **Every write carries exact ownership.** The autosave ownership tuple is the exact `(serverId, context/directory, rootDirectory, path)` captured by the draft. A delayed callback must match all four values before dispatching or applying a result; a server/profile label, display project name, current active root, or descendant session is not a substitute. A successful result clears only the matching draft, and a failed or stale result cannot clear another context's dirty state.

5. **Flush only within the same server and only when enabled.** Leaving a context on the same server and controlled lifecycle callbacks may request a **best-effort** flush of enabled, dirty drafts owned by that same server/context. No cross-server flush is attempted. A disabled preference suppresses both the debounce and lifecycle flush; autosave never turns an unrelated server switch into a write opportunity.

6. **Coordinate close and in-flight work.** Tab close, root/context disposal, reload, rename, and delete coordinate with an in-flight save instead of disposing or retargeting its draft. The existing dirty/saving guards remain effective; a close is deferred or refused until the matching write resolves, and a failure retains the dirty draft. No fire-and-forget completion may mark a replacement tab clean.

7. **Cancellation and rearming are generation-scoped.** Disabling autosave cancels pending debounce and lifecycle work and invalidates its callbacks. Cancellation of a request already accepted by the host is best-effort and cannot undo a host write, but its stale completion cannot rearm or clear a disabled/replaced draft. Re-enabling creates a new generation and rearms a fresh 30-second debounce from the current dirty draft; it does not reuse a stale timer or silently flush a different context.

8. **A server switch aborts the multi-request mutation.** Switching servers invalidates the autosave generation and aborts the in-flight client orchestration of the ephemeral-session create/shell/cleanup mutation. Once the active profile/base changes, remaining old-origin shell and `DELETE` requests are aborted or skipped to avoid cross-profile auth/transport; they are never rerouted to the new server, and stale results are ignored. An already-created old ephemeral session may remain and be cleaned server-side later; the client does not send cleanup to the captured old server after the switch.

9. **Basic auth is exact-origin only.** A lifecycle or autosave request using Basic auth must use the captured profile's exact origin (scheme, host, and effective port) and the matching configured server identity. Redirects, origin changes, host-only matches, or reuse of credentials against another origin fail closed; a server ID alone does not authorize the request.

10. **Do not reset dirty root ownership eagerly.** If a dirty or saving draft survives a root/context transition, its original `rootDirectory` and path ownership remain attached until the matching write resolves, is aborted, or the draft is explicitly discarded. Resetting dirty-root metadata is deferred so a delayed save cannot resolve its path against the newly selected root; a new root receives a separate draft identity.

11. **Durability remains explicitly bounded.** The 30-second debounce and lifecycle flush are best-effort. A crash, process termination, OS hard kill, power loss, or lifecycle callback that never runs may lose changes that were not explicitly saved or completed by the host. Autosave is not advertised as a durability guarantee.

### Rationale

- Reusing ADR-043's one-shot shell pipeline preserves server authority and ADR-023 alignment without creating a custom OpenCode contract.
- A default-off 30-second debounce coalesces active typing while bounding shell-session creation, network traffic, and host writes.
- Exact server/context/root/path ownership plus generation checks prevent delayed callbacks from leaking drafts across profiles or saving into a newly selected root.
- Same-server lifecycle flushing captures common navigation and controlled shutdown paths without pretending that an app can observe every process death.
- Keeping manual `Save` independent preserves an immediate user-controlled durability path and a clear recovery action after an autosave failure.
- Disable cancellation and enable rearm make preference changes deterministic: old work cannot revive after disable, and enabling starts from current state rather than stale timer state.
- Exact-origin Basic-auth validation prevents a convenience lifecycle path from becoming a credential-forwarding path.

### Consequences

- ✅ Typing-heavy editor use can persist dirty drafts without abandoning the explicit manual-save path.
- ✅ Autosave remains default-off, capability-gated, host-authoritative, and bounded to the existing ADR-043 transport and 64 KiB editor/save boundary.
- ✅ Exact ownership, same-server filtering, generation invalidation, and deferred root reset protect multi-server and project-context isolation.
- ✅ Close, path mutation, disable, re-enable, and server-switch races have explicit coordination rules rather than relying on timer timing.
- ⚠ Every autosave is still a full ephemeral-session round trip and may take longer than the 30-second quiet period; the UI must keep the draft dirty until the matching host result.
- ⚠ Controlled lifecycle flushes are best-effort and may be skipped when authentication, origin, capability, connectivity, or process lifecycle conditions are not safe.
- ⚠ A host-side change made after the editor read is not automatically merged; autosave retains the existing write semantics and does not add conflict resolution.
- ❌ There is no cross-server flush, bulk/multi-file autosave, format-on-save, diff/merge workflow, or guarantee against hard-kill data loss.

### ADR-023 Compatibility

This addendum does not create or broaden an OpenCode contract exception. Autosave is a client-side scheduling and lifecycle policy over ADR-043's already scoped shell-backed `writeFile` exception. It uses the same official session and shell endpoints, the same request/response envelopes and `CW_FILE_OP_JSON:` sentinel, and the same server event semantics; no custom endpoint, schema, event, or server-side autosave behavior is introduced. Any future bulk mutation, conflict/merge protocol, or new server behavior requires a separate ADR-023 evaluation.

### Risks

- **Medium lifecycle/durability risk.** A hard kill or crash before the debounce or controlled lifecycle callback completes can lose a draft; explicit `Save` remains the recovery and durability path.
- **Medium isolation risk.** A missing ownership or generation check could write to the wrong root or clear a replacement draft; every dispatch and completion must validate the exact tuple.
- **Medium transport risk.** The existing multi-request shell pipeline can fail or be interrupted between legs; server switches must abort it rather than reroute it.
- **Low authentication risk.** Exact-origin Basic-auth checks reduce availability when a profile origin changes, but fail-closed behavior is preferred to credential reuse across origins.
- **Low conflict risk.** Autosave can persist a draft over an external host change because ADR-043 has no merge protocol; the feature deliberately does not invent one.

### Rollback / Fallback Plan

- **User rollback:** turn autosave off. Pending debounce and lifecycle work are cancelled/invalidated; manual `Save` remains unchanged.
- **Feature rollback:** remove the autosave scheduler and lifecycle coordinator only. ADR-043's explicit editor save, capability probe, read-only fallback, containment, and write pipeline remain in place.
- **Transport fallback:** `unavailable`, malformed response, decoder failure, origin mismatch, or unsafe ownership fails closed; no client-side or cross-server write path is attempted.
- **In-flight fallback:** disabling or switching servers invalidates callbacks and aborts remaining client orchestration. A host write that already completed is not rolled back by the client.
- **Durability fallback:** there is no persisted autosave queue to replay after restart; users retain the explicit `Save` action for changes that must survive process termination.

### Regression Tests

The addendum retains the existing named regression anchors from ADR-043 and applies autosave assertions at the same service/widget seams:

- **Service anchors** in `test/unit/presentation/workspace_file_operations_service_test.dart`: one encoded-static-script pipeline with no semicolon-split execution path; decoder negotiation/caching per server+directory with capability invalidation; ordered 48 KiB environment chunk streaming and last-valid-sentinel extraction; the 64 KiB UTF-8 editor/save boundary; and containment, atomic sibling-temp write, mode preservation, pending-delete locks, and delete alias reconciliation.
- **Widget anchors** in `test/widget/chat_page_test.dart`: `file editor saves dirty content from open files dialog`; `file editor keeps dirty state when save fails`; `file editor opens empty text files as editable drafts`; `file editor preserves CRLF line endings when saving`; `file editor gutter selection adds current draft to chat context`; `file editor blocks closing dirty tabs`; and `file tree rename blocks dirty relative editor drafts`.
- **Named seams to preserve:** `FakeWorkspaceFileOperationsService`, `writeFileCallCount`, `lastContent`, `file_viewer_tab_dirty_<path>`, `file_editor_save_error_<path>`, and `_blockPathMutationForActiveEditorDrafts`.
- **Autosave policy assertions:** default-off produces no write; the 30-second debounce coalesces edits; same-server leaving-context and controlled lifecycle flush only run when enabled; disable cancels and invalidates callbacks and enable rearms; exact server/context/root/path ownership prevents cross-server flush; server switching aborts multi-request mutation; Basic auth rejects non-exact origins; dirty root reset is deferred; and no completion clears a replacement draft after close or hard lifecycle interruption.

### Key Files

- `lib/presentation/services/workspace_file_operations_service.dart` — existing capability-gated one-shot write transport and ownership inputs.
- `lib/presentation/pages/chat_page/chat_page_file_runtime.dart` — draft lifecycle, autosave scheduling, context/root transitions, close coordination, and mutation guards.
- `lib/presentation/pages/chat_page/chat_page_file_viewer.dart` — editor dirty state, manual `Save`, debounce ownership, and save error presentation.
- `test/unit/presentation/workspace_file_operations_service_test.dart` — transport, containment, decoder, sentinel, and write regression anchors.
- `test/widget/chat_page_test.dart` — focused-editor, dirty-tab, path-mutation, and fake-service regression anchors.

---

## ADR-053: Client-Owned Configurable API Speech-to-Text (OpenAI / Groq / Custom OpenAI-Compatible) (2026-08-12)

**Status**: Accepted

**Related**: GitHub issue #97; ADR-006 (Speech Input Architecture with `SpeechInputService` and Platform Policy), ADR-007 (Modular Settings Architecture for `ExperienceSettings`), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-038/ADR-039/ADR-044 (platform STT policy and `SpeechEnginePlatformSupport`), ADR-046/ADR-047/ADR-048 (client-owned cloud TTS provider precedent).

### Context

On-device STT engines (Native, Sherpa, Moonshine, Parakeet, SenseVoice) require local models and are unavailable or weak on some platforms. Users need an opt-in cloud speech-to-text path that sends recorded microphone audio to a user-configured third-party provider.

The feature must remain client-owned: the OpenCode server must not be involved in transcription, credential storage, or provider routing (ADR-023). It must also protect provider secrets, preserve the existing native/on-device engine set and platform policy unchanged, and keep a bounded, honest failure model — cloud transcription failures must never silently fall back to another engine with different privacy behavior.

The design space is deliberately constrained: only OpenAI, Groq, and user-defined OpenAI-compatible endpoints are offered. Google Cloud Speech-to-Text and xAI are excluded because they do not expose an OpenAI-compatible `/audio/transcriptions` contract; any provider that does expose such a contract is reachable through the Custom preset.

### Decision

Adopt `SpeechToTextEngine.api` as an opt-in engine backed by `ApiSpeechInputService`, with two pinned presets, one configurable provider mode, and strict security/platform boundaries.

1. **Provider scope and pinned presets.** `SpeechApiProvider { openAi, groq, custom }` is the only provider surface. Presets are pinned: OpenAI (`https://api.openai.com/v1`, `gpt-4o-mini-transcribe`) and Groq (`https://api.groq.com/openai/v1`, `whisper-large-v3-turbo`). `setSpeechApiProvider()` resets base URL and model to the provider defaults, and the base URL field is editable only for `custom`. Google and xAI are not offered as presets (see Context); other OpenAI-compatible endpoints are configured through `custom`.

2. **Secure per-provider secrets.** API keys are stored only through `SttApiKeyStorage`, backed by `flutter_secure_storage` and namespaced per provider (`stt_api_key::openai|groq|custom`). Keys never enter `ExperienceSettings`, normal preference payloads, logs, or exported settings. The Custom preset makes the key optional; for OpenAI/Groq a missing key fails with a typed `apiKeyMissing` reason. Saving an empty value deletes the stored key; secure-storage failure fails closed (`apiKeyStorageUnavailable`).

3. **Custom endpoint transport policy.** Custom base URLs must be `https` for any remote host; plain `http` is accepted only for loopback hosts (`localhost`, `127.0.0.1`, `::1`), and the model must be non-empty. Any other configuration fails with `apiConfigInvalid`. This prevents API keys from being transmitted in plaintext to arbitrary hosts while still supporting local OpenAI-compatible proxies.

4. **Mobile/desktop only; Web excluded and migrated.** `SpeechEnginePlatformSupport.isApiSupported => !kIsWeb`. On web the engine tile is disabled, `ApiSpeechInputService.initialize()` fails with `webUnavailable`, and `SettingsProvider.initialize()` migrates a persisted `api` selection back to `native`. This avoids exposing provider keys in browser builds and avoids mixed-content restrictions on HTTPS-hosted web clients.

5. **Final-only WAV upload.** Microphone PCM is accumulated locally with speech-activity threshold, silence timeout, and a 2-minute max duration. When the recording finalizes (manual stop, silence, or timeout), the PCM is encoded to WAV and uploaded exactly once as a multipart file to `POST {baseUrl}/audio/transcriptions` with `model`, `response_format: json`, and an optional `language` hint derived from the app locale. There is no streaming or partial upload; the transcript is inserted at finalize.

6. **Factory service isolation per composer.** `ApiSpeechInputService` is registered in DI with `registerFactory`, not as a lazy singleton. Each composer resolves and caches its own instance and calls `configure()` from the current settings at every voice start; `configure()` also clears the in-memory API key. This prevents credential/config mixing between composers and stale-key reuse after settings changes.

7. **Local/native paths preserved.** Native and all on-device engines (Sherpa, Moonshine, Parakeet, SenseVoice) and the `SpeechEnginePlatformSupport` platform table are unchanged. The API engine is used only when explicitly selected; if it fails to initialize or transcribe, the typed reason is surfaced and no other engine is silently substituted (the API engine has no fallback candidates).

8. **Typed provider errors.** 401/403 → `apiKeyRejected`; 400/404/422 → `apiRequestInvalid`; 429 → `apiRateLimited`; 5xx → `apiUnavailable`; network → `apiNetwork`; malformed response → `apiInvalidResponse`; empty audio/transcript handled explicitly. Stable locale-independent reason keys are mapped to localized copy at the UI boundary.

### Rationale

- **Client-owned model follows the TTS precedent (ADR-046/047/048):** the client talks directly to the user-configured provider; the OpenCode server never sees audio or keys, so no server contract change and no ADR-023 exception is needed.
- **Pinned presets keep tested defaults and a small provider surface:** OpenAI and Groq are the only curated presets; every other provider must expose an OpenAI-compatible `/audio/transcriptions` endpoint and is configured through Custom. Google/xAI are excluded because they lack that compatible contract; a preset list of incompatible APIs would force per-provider adapters for no client-owned benefit.
- **Secure storage plus non-secret `ExperienceSettings` mirrors ADR-001 and ADR-046:** keys live in `flutter_secure_storage`; only provider, base URL, and model are ordinary settings.
- **HTTPS-only remote / HTTP-loopback-only enforcement** prevents key exfiltration over plaintext while supporting local OpenAI-compatible proxies.
- **Web exclusion** protects keys in browser builds and avoids mixed-content failures on HTTPS-hosted clients.
- **Final-only upload bounds third-party exposure:** one WAV per utterance, capped at 2 minutes, with visible privacy copy — the same bounded-data principle as ADR-046/047 payload limits.
- **Factory-per-composer isolation** makes credential/config mixing structurally impossible rather than relying on call-site discipline.
- **No silent fallback** keeps provider choice honest: a failed cloud transcription must be visible, not quietly replayed through a different engine with different privacy and accuracy behavior.

### Consequences

- ✅ Opt-in cloud STT with pinned OpenAI/Groq presets and any OpenAI-compatible Custom endpoint, on mobile and desktop.
- ✅ API keys stay in per-provider secure storage only — never in settings, logs, preferences, or exports; storage failure fails closed.
- ✅ Custom endpoints are restricted to HTTPS (remote) or HTTP loopback; keys are never sent in plaintext to arbitrary hosts.
- ✅ Web is excluded with automatic migration of saved `api` selections to `native`.
- ✅ Final-only WAV upload keeps third-party data transfer to one bounded request per utterance (silence timeout + 2-minute cap).
- ✅ Factory-registered `ApiSpeechInputService` isolates credentials/config per composer and re-reads keys at each session start.
- ✅ Native and on-device engines, platform tables, and fallback chains are unchanged; the API engine never silently falls back.
- ✅ Fully ADR-023 compliant: no OpenCode server endpoint, schema, event, or lifecycle change; transcription traffic is client→provider only.
- ⚠ Recorded microphone audio leaves the device for the configured provider when the API engine is active; settings show privacy copy and the user must opt in explicitly.
- ⚠ Custom endpoints may diverge from OpenAI semantics (model/format/error behavior); failures surface as typed provider errors.
- ⚠ Custom API keys are optional, so a misconfigured custom endpoint without a key may produce provider-side 401/403s that surface as `apiKeyRejected`.
- ⚠ Browser builds lose the cloud engine (migrated to native); users wanting cloud STT must use a native build.
- ❌ No streaming or partial transcriptions; transcription happens only after the recording finalizes.
- ❌ Google and xAI are not offered as presets; only OpenAI-compatible endpoints are supported, via Custom.
- ❌ CodeWalk does not proxy STT through the OpenCode server and never stores STT keys server-side.

### Security Consequences

- **Secrets:** per-provider keys in `flutter_secure_storage` only; provider-namespaced keys (`stt_api_key::<provider>`); in-memory key cleared on every `configure()`; save-empty deletes; secure-storage failure fails closed with a typed reason.
- **Transport:** `Authorization: Bearer` header is sent only to the validated endpoint — HTTPS for remote hosts, HTTP only for loopback — so keys cannot be sent in plaintext to arbitrary custom hosts.
- **Data:** only the final WAV (≤ 2 minutes) plus model/language hints are sent; no logs, tool metadata, chat content, or credentials accompany the request.
- **Isolation:** factory registration per composer prevents one composer's key/config from leaking into another; settings changes re-configure and clear state before the next start.

### Rollback / Fallback Plan

- **User rollback:** switch `Settings > Speech` engine back to Native or an on-device engine; the API engine has no fallback candidates, so selection is explicit and reversible.
- **Platform migration:** web builds auto-migrate persisted `api` selections to `native` on startup; the engine tile is disabled.
- **Feature rollback:** remove the `SpeechToTextEngine.api` tile and the `ApiSpeechInputService` factory registration; stored keys remain unused in secure storage until an explicit migration purges the `stt_api_key::` namespace. No settings-data migration is required.
- **Failure fallback:** any API STT failure shows the typed localized reason; `apiKeyStorageUnavailable`, `apiConfigInvalid`, and `webUnavailable` fail closed before any audio is captured or sent.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023 and is **not** an ADR-023 exception. It adds no OpenCode server endpoint, request/response schema, realtime event, session/message/model/agent lifecycle change, config mutation, or server-side proxy. API STT is a client-owned speech feature: CodeWalk captures microphone audio on the client, encodes it to WAV locally, and sends it directly from the client to the user-configured third-party provider only when `SpeechToTextEngine.api` is selected. The OpenCode server is not involved in capture, transcription, credential storage, provider routing, or result delivery — the same client-owned boundary already established for cloud TTS in ADR-046/ADR-047/ADR-048.

### Key Files

- `lib/domain/entities/experience_settings.dart` — `SpeechApiProvider` enum, pinned preset constants (`kDefaultOpenAiSttBaseUrl`/`kDefaultOpenAiSttModel`, `kDefaultGroqSttBaseUrl`/`kDefaultGroqSttModel`), and non-secret `speechApiProvider`/`speechApiBaseUrl`/`speechApiModel` persistence.
- `lib/core/auth/stt_api_key_storage.dart` — per-provider `flutter_secure_storage` key storage; the only accepted persistence path for STT secrets.
- `lib/presentation/services/speech_input_service_api.dart` — `ApiSpeechInputService` engine: endpoint validation, final-only WAV upload, typed provider errors, silence/2-minute finalization.
- `lib/core/di/injection_container.dart` — `registerFactory(ApiSpeechInputService)` for per-composer isolation.
- `lib/presentation/utils/speech_engine_platform_support.dart` — `isApiSupported => !kIsWeb`; all other engine flags unchanged.
- `lib/presentation/providers/settings_provider.dart` — `setSpeechApiProvider`/`setSpeechApiBaseUrl`/`setSpeechApiModel` preset pinning; web `api` → `native` migration.
- `lib/presentation/pages/settings/sections/speech_settings_section.dart` — engine tile, provider dropdown, base URL (custom-only editable), model, obscured key entry, privacy copy, and typed status.
- `lib/presentation/widgets/chat_input/chat_input_speech_controller.dart` — engine resolution (API has no fallback candidates), per-start `configure()`, and typed reason snackbars.
- `lib/presentation/widgets/chat_input_widget.dart` — per-composer `ApiSpeechInputService` instance caching.
- `lib/l10n/app_en.arb` + locale ARBs — `speechApi*` keys (provider, privacy, batch hint, max duration, language hint, typed errors).
- `test/unit/` — key storage, engine validation/transport, settings migration, and platform-support coverage.
- Ref: issue #97

---

## ADR-054: Experimental Test-Only Android Auto Notification Messaging (2026-08-12) ⚠️ SUPERSEDED by ADR-055

**Status**: Superseded — the release/debug gating decision (items 1–2) is superseded by ADR-055 (2026-08-13); the technical messaging/background/ADR-023 decisions (items 3–14) are preserved and carried forward unchanged in ADR-055.

**Related**: GitHub issue #99; ADR-003 (realtime/background lifecycle), ADR-017 (Android foreground monitoring), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-049 (attention surfaces and background continuity), ADR-053 (client-owned API STT as the speech-backend precedent).

### Context

Issue #99 requests an Android Auto notification messaging prototype: surfaced on the car display as a `MessagingStyle` notification with a voice reply action, without opening the Flutter UI. The user explicitly chose to proceed with this experimental prototype while accepting that Google Play's automotive (MF-5) eligibility is unresolved — the feature is therefore test-only and must never ship as a Play-distributed automotive experience without a separate eligibility review and ADR.

Android Auto messaging notifications impose strict constraints: templates-only rendering (no custom UI), a single supported voice-reply `RemoteInput` per notification, no processing/intermediate messages, and no custom microphone/STT/TTS — the car head unit owns capture and speech. Background Android conditions after process death are severely constrained, and OpenCode's official prompt endpoint (`POST /session/:id/prompt_async`) has no client-supplied idempotency key, leaving a residual duplicate-or-loss window at POST time. ADR-049's background attention boundary is read-only; sending an explicit voice reply is a background write that this prototype must gate separately.

### Decision

1. **Double default-off gating.** The feature requires both a default-off Dart feature flag (`lib/core/config/feature_flags.dart`) and a default-off user preference. It is active only when the flag is enabled in a debug/test build and the user has explicitly opted in. Release builds ship only shared inert Dart code: `kDebugMode` keeps the runtime disabled and the automotive descriptor is absent.

2. **Automotive notification descriptor in debug source set only.** The Android automotive notification descriptor (automotive `res/xml/automotive_app_desc.xml` + manifest wiring under `android/app/src/debug/`) lives exclusively in the debug source set and is never part of the release artifact. The shared Dart code (models, encrypted store, services) is compiled into release builds but stays inert there. There is no Play eligibility claim anywhere in the app, manifest, store listing, or metadata.

3. **`MessagingStyle` renders only the final assistant response.** The notification shows the settled final assistant message text for the root session via `NotificationCompat.MessagingStyle`; it never renders diffs, intermediate events, processing states, or child-session content.

4. **Exactly one `RemoteInput` semantic reply plus mark-as-read.** The notification exposes exactly one `RemoteInput` whose `setLabel` describes replying to the assistant; a separate mark-as-read action is local-only. No other actions, inputs, or affordances are added.

5. **Explicit non-goals.** No custom notification UI, no `CarAppService`/`androidx.car.app` templates, no processing/intermediate messages, no custom microphone/STT/TTS (the head unit owns capture and speech; ADR-053's client STT engines are not invoked from this surface), and no Play MF-5 eligibility claim.

6. **Accepted background envelope.** The feature is expected to work when the phone is powered on but the screen is locked/off, the Flutter UI is closed, and Android performs normal process recreation. The reply is persisted via the existing `flutter_local_notifications` `ActionBroadcastReceiver`/background callback (encrypted, bounded) before the existing WorkManager headless execution path is scheduled to send it. A foreground app is not required.

7. **Explicitly excluded conditions.** Powered-off device, explicit Android force-stop, pre-first-unlock (Direct Boot) device state, an unlimited realtime delivery guarantee, and prolonged offline execution are not supported. The feature fails closed outside the accepted envelope.

8. **Honest bounded latency.** Delivery rides WorkManager scheduling latency; the notification and settings copy state this honestly. No foreground service is added and no cellular Data Saver bypass is attempted (per ADR-049's Data Saver stance).

9. **Exact identity and bounded state.** Every persisted reply and reconciled message is bound to the exact root-session `(serverId, directory, rootSessionId)` identity on the active server only. Thread/reply state is persisted as bounded AES-256-GCM encrypted records containing no credentials, OAuth material, Tailscale state, or unbounded history (mirroring ADR-049's snapshot discipline).

10. **Post-process-death auth envelope.** After process death, only plain/no-auth and Basic-authenticated hosts may send replies. OAuth and Tailscale-backed contexts are reopen-required (frozen until the user opens CodeWalk); Data Saver pauses reply scheduling rather than bypassing it.

11. **Official contract send path.** Replies are sent via the official directory-scoped `POST /session/:id/prompt_async` with no `messageID` and no schema invention — preserving ADR-023. Delivery confirmation uses bounded reconciliation against official status/message reads only; no new endpoint, header, or event semantic is added.

12. **Mark-as-read is local only.** The mark-as-read action updates client-side local state only; it never mutates server state.

13. **Residual duplicate-or-loss window.** Because OpenCode's `prompt_async` has no idempotency key, a bounded duplicate-or-loss window exists at POST (e.g., reply persisted, send started, process dies). The client retries a bounded number of times and fails closed (never guessing or fabricating a second send) when the window cannot be resolved; the user is told the reply's delivery is not guaranteed in that edge.

14. **ADR-049 boundary change, narrowly scoped.** This ADR changes ADR-049's prior read-only background attention boundary only for this separately gated explicit voice-reply prototype: where ADR-049 permits a bounded post-idle fetch for display/speech snapshots but never a background write, ADR-054 adds exactly one explicit user-initiated reply send through the official contract. It does not broaden overlay behavior, add background writes beyond this single gated surface, or relax any ADR-049/ADR-003 boundary otherwise.

### Rationale

- Android Auto mandates template-based messaging UX; `MessagingStyle` + one `RemoteInput` is the only compliant shape, and skipping custom UI, car templates, and custom speech keeps the surface minimal and testable.
- The user accepted the unresolved MF-5 eligibility risk, so confining the automotive descriptor to the debug source set with a double default-off gate makes the prototype reversible and keeps releases clean: release artifacts contain the shared Dart code (models, encrypted store, services), but it remains inert behind `kDebugMode` and the default-off flag, with no automotive descriptor.
- Reusing the existing `ActionBroadcastReceiver`/WorkManager path avoids a new background-execution mechanism (ADR-017 remains the only FGS) and keeps latency honest and bounded.
- Exact root-session identity, bounded AES-256-GCM state, and the plain/Basic-only process-death envelope mirror ADR-049's security discipline; the official `prompt_async` path with bounded reconciliation preserves ADR-023.
- Fail-closed retries and an explicitly documented duplicate-or-loss window are the only honest response to OpenCode's missing idempotency key.

### Consequences

- ✅ Test-only Android Auto messaging prototype with compliant `MessagingStyle` + single reply `RemoteInput` + local mark-as-read.
- ✅ Double default-off gating and debug-only descriptor keep release builds and Play submissions clean: release artifacts carry shared inert Dart code, but `kDebugMode` disables it at runtime and no automotive descriptor ships.
- ✅ Reuses existing notification broadcast and WorkManager machinery; no new FGS, no Data Saver bypass, honest bounded latency.
- ✅ Preserves ADR-023 (official endpoint only, no new contract), ADR-003/ADR-049 boundaries except the single gated reply write, and ADR-049's identity/encryption discipline.
- ⚠ Residual duplicate-or-loss window at POST is inherent to OpenCode's missing idempotency key; bounded fail-closed retries limit but cannot eliminate it.
- ⚠ OAuth/Tailscale contexts cannot reply after process death until the user reopens CodeWalk; Data Saver pauses scheduling.
- ❌ Not eligible for Play automotive distribution; unresolved MF-5 eligibility is an accepted, explicitly tracked risk (issue #99).
- ❌ No custom UI, car-app templates, processing messages, custom STT/TTS, unlimited realtime, or background execution beyond the accepted envelope.

### Rollback / Cleanup

- **Feature rollback:** disable the Dart feature flag and/or the user preference; both are default-off, and disabling either stops the surface immediately.
- **Descriptor removal:** deleting the debug source-set automotive descriptor removes the Android Auto surface from all builds; no release artifact ever contains it (shared Dart code remains in release builds but stays inert).
- **Queue/data cleanup:** reply state and encrypted thread records are purged when the feature is disabled or the identity/session is removed; bounded retention applies while active.
- **Tests required:** process-death restore behavior, notification action/RemoteInput shape, prompt_async request contract (no `messageID`), auth gating (plain/Basic vs OAuth/Tailscale reopen-required), and Data Saver pause handling.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023 and is **not** an ADR-023 exception. It adds no OpenCode endpoint, request/response schema, realtime event, session/message mutation, authentication contract, or configuration mutation. Replies ride the official directory-scoped `POST /session/:id/prompt_async` exactly as the app's foreground send path does; confirmation uses bounded official status/message reconciliation only. All Android Auto presentation, gating, encryption, and scheduling are client-owned behavior.

### Key Files (Implemented)

- `lib/core/config/feature_flags.dart` — default-off Dart feature flag; the flag plus `kDebugMode` keeps the feature disabled at runtime in release builds.
- `lib/domain/entities/car_messaging.dart` — messaging entities/models (reply, message, thread state).
- `lib/data/car_messaging/` — bounded AES-256-GCM encrypted store (`car_messaging_store.dart`, `car_messaging_file_store*.dart`) for persisted replies and thread state.
- `lib/presentation/services/car_messaging/` — runtime (`car_messaging_runtime.dart`), action handler (`car_messaging_action_handler.dart`), notification construction (`car_messaging_notification.dart`), dispatch (`car_messaging_dispatch_worker.dart`), and gating (`car_messaging_gate.dart`).
- `lib/presentation/services/notification_service.dart` — `MessagingStyle` notification callback integration with exactly one reply `RemoteInput` and local mark-as-read action.
- `lib/presentation/services/android_background_alert_worker.dart` — WorkManager headless integration scheduling the official `prompt_async` send.
- `android/app/src/debug/` — automotive notification descriptor (`res/xml/automotive_app_desc.xml` + `AndroidManifest.xml`) in the debug source set only; never in `src/main/` or release artifacts.
- `test/unit/data/car_messaging_store_test.dart` — encrypted store coverage (process-death restore, bounded retention).
- `test/unit/services/car_messaging_*_test.dart` — notification/action shape, auth gating, dispatch worker, and manifest coverage.
- Ref: issue #99

---

## ADR-055: Production Android Auto Notification Messaging for Sideloaded APK Distribution (2026-08-13)

**Status**: Accepted

**Note (2026-12-26, #737)**: Direct APK installation is no longer the only distribution the project builds for: ADR-083 adds a Google Play bundle. This ADR describes CodeWalk 1; CodeWalk 2 carries no automotive descriptor.

**Related**: GitHub issue #99; ADR-054 (superseded — release/debug gating portions), ADR-003 (realtime/background lifecycle), ADR-017 (Android foreground monitoring), ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-049 (attention surfaces and background continuity), ADR-053 (client-owned API STT as the speech-backend precedent).

### Context

ADR-054 prototyped Android Auto notification messaging behind a double default-off gate and a debug-only automotive descriptor because Google Play automotive (MF-5) eligibility was unresolved and the feature was therefore treated as test-only. Two user clarifications remove that gating rationale:

1. **"Device off" means screen off/locked.** The phone remains powered on with the screen off/locked — which is inside ADR-054's accepted background envelope (process recreation, WorkManager headless path), not the excluded powered-off condition.
2. **Distribution is direct APK sideload, not Google Play.** Release APKs are installed by sideloading; there is no Play review, store listing, or MF-5 eligibility submission in the distribution path.

The Android Auto technical constraints from ADR-054 remain fully valid because they derive from Android Auto's rendering/input contract and OpenCode's official API — not from distribution: templates-only rendering, exactly one voice-reply `RemoteInput`, no custom UI/STT/TTS, constrained background execution after process death, and `prompt_async` without a client-supplied idempotency key.

### Decision

1. **Automotive descriptor ships in every release APK.** The automotive notification descriptor moves from `android/app/src/debug/` to the main source set — `android/app/src/main/res/xml/automotive_app_desc.xml` — wired in `android/app/src/main/AndroidManifest.xml`. The normal release APK, the only distributed artifact, includes the Android Auto messaging surface.

2. **Debug gating is removed.** Remove the `kDebugMode` runtime gate, the `CODEWALK_ANDROID_AUTO_MESSAGING` compile flag, and the `androidAutoMessagingEnabled` preference/UI toggle. Release builds are no longer inert carriers; car messaging is active behavior in release APKs.

3. **Automatic activation.** Car messaging runs automatically whenever Android background alerts are enabled (the existing background-alert master switch) and the technical gates pass (root-session identity available, supported auth envelope, bounded encrypted store operational). There is no separate automotive toggle.

4. **Preserved technical constraints (unchanged from ADR-054).** Plain/no-auth and Basic-authenticated hosts only after process death; OAuth/Tailscale-backed contexts are reopen-required; Data Saver pauses reply scheduling rather than bypassing it; replies persist in the bounded AES-256-GCM encrypted store; delivery rides honest WorkManager latency; replies are sent via the official directory-scoped `POST /session/:id/prompt_async` with no `messageID`; `MessagingStyle` renders only the settled final assistant response with exactly one reply `RemoteInput` plus local mark-as-read; no custom car UI, `CarAppService`/`androidx.car.app` templates, processing/intermediate messages, or custom microphone/STT/TTS; force-stop, powered-off, and pre-first-unlock states remain excluded and fail closed; no claim of Google Play automotive eligibility anywhere.

5. **Harmless preference cleanup.** The obsolete persisted `androidAutoMessagingEnabled` preference is ignored on load and dropped from the settings JSON on the next persist/save — no explicit migration or key removal, no user-visible effect.

6. **Rollback is not gated.** Rollback is descriptor/code removal or the existing background-alerts master switch — never hidden debug gates.

7. **Existing notification channel reuse.** `MessagingStyle` car notifications reuse the existing `codewalk_agent` notification channel — the same channel, with the same default importance/priority, used by standard completion alerts — so channel behavior (sound/importance/mute) is identical and independent of which producer (car messaging or standard completions) happens to create the channel first. The car alert replaces the standard notification only when a new car message is actually published; otherwise the standard completion fallback remains in place.

### Rationale

- **Sideload distribution removes the Play gate:** with direct APK sideload there is no Play review or MF-5 eligibility submission; keeping the descriptor debug-only would force users to install debug builds for no compliance benefit.
- **The clarified "device off" meaning is inside the accepted envelope:** screen off/locked with the phone powered on was always supported by ADR-054's background envelope; the powered-off exclusion is unchanged.
- **Automatic activation follows the existing master switch:** car messaging reuses the background-alerts switch users already understand, eliminating a second opt-in surface and a dead settings toggle.
- **Technical constraints are distribution-independent:** they come from Android Auto's templates/RemoteInput contract and OpenCode's missing idempotency key, so preserving them verbatim keeps ADR-023 compliance and the honest bounded-latency/fail-closed model.
- **Eligibility honesty is preserved:** sideloading removes Play review, but the app still makes no claim of Google Play automotive eligibility.

### Consequences

- ✅ Release APKs — the only distributed artifacts — include the Android Auto notification messaging surface.
- ✅ `kDebugMode` gating, the `CODEWALK_ANDROID_AUTO_MESSAGING` compile flag, and the `androidAutoMessagingEnabled` preference/UI toggle are removed.
- ✅ Car messaging activates automatically with Android background alerts when technical gates pass.
- ✅ All ADR-054 technical constraints preserved: plain/Basic-only post-process-death, OAuth/Tailscale frozen, Data Saver pause, encrypted bounded store, honest WorkManager latency, `prompt_async` without `messageID`, no custom car UI/templates/speech, excluded powered-off/force-stop/pre-first-unlock, no Play eligibility claim.
- ✅ Obsolete `androidAutoMessagingEnabled` preference is ignored on load and dropped from the settings JSON on the next persist/save; no user-visible effect.
- ✅ `MessagingStyle` car notifications reuse the existing `codewalk_agent` notification channel with the same default importance/priority as standard completion alerts, preserving users' existing Android channel sound/importance/mute settings regardless of which producer (car messaging or standard completions) creates the channel first.
- ✅ Rollback is simple: descriptor/code removal or the background-alerts master switch.
- ⚠ Residual duplicate-or-loss window at POST remains (OpenCode has no idempotency key); bounded fail-closed retries unchanged.
- ⚠ Release APKs now advertise the automotive messaging descriptor to any car system where installed; eligibility copy must stay accurate.
- ❌ Not eligible for (and does not claim eligibility for) Google Play automotive distribution; any future Play submission requires a separate eligibility review and ADR.

### Rollback / Cleanup

- **Master switch:** turning off Android background alerts stops car messaging immediately — no hidden debug gates.
- **Code/descriptor removal:** deleting the main-source-set automotive descriptor and the car-messaging code removes the surface from all builds.
- **Queue/data cleanup:** reply state and encrypted thread records are purged when the feature is disabled or the identity/session is removed; bounded retention applies while active.
- **Tests required:** descriptor presence in the main source set, release-build activation without flag/toggle, process-death restore, notification action/RemoteInput shape, `prompt_async` request contract (no `messageID`), auth gating (plain/Basic vs OAuth/Tailscale reopen-required), Data Saver pause handling, and `codewalk_agent` notification-channel reuse — same default importance/priority as standard completions, standard fallback retained unless a new car message is actually published.

### ADR-023 Compatibility

This ADR is fully compliant with ADR-023 and is **not** an ADR-023 exception — unchanged from ADR-054. It adds no OpenCode endpoint, request/response schema, realtime event, session/message mutation, authentication contract, or configuration mutation. Replies ride the official directory-scoped `POST /session/:id/prompt_async` exactly as the app's foreground send path does; confirmation uses bounded official status/message reconciliation only. All Android Auto presentation, encryption, and scheduling remain client-owned behavior.

### Key Files

- `android/app/src/main/res/xml/automotive_app_desc.xml` — automotive descriptor moved to the main source set (from `android/app/src/debug/`); shipped in every release APK.
- `android/app/src/main/AndroidManifest.xml` — descriptor wiring in the main manifest.
- `lib/presentation/services/car_messaging/` — runtime, action handler, notification construction, dispatch worker, and gating (gate source now = background alerts + technical gates).
- `lib/presentation/services/notification_service.dart` — `MessagingStyle` notification callback with exactly one reply `RemoteInput`, local mark-as-read, reusing the existing `codewalk_agent` notification channel.
- `lib/presentation/services/android_background_alert_worker.dart` — WorkManager headless integration scheduling the official `prompt_async` send.
- `lib/domain/entities/car_messaging.dart` — messaging entities/models (reply, message, thread state).
- `lib/data/car_messaging/` — bounded AES-256-GCM encrypted store for persisted replies and thread state.
- `lib/core/config/feature_flags.dart` — `CODEWALK_ANDROID_AUTO_MESSAGING` compile flag removed.
- `lib/domain/entities/experience_settings.dart` + settings UI — `androidAutoMessagingEnabled` preference and toggle removed; the obsolete persisted key is ignored on load and dropped from the settings JSON on the next persist/save.
- `test/unit/` — updated tests: descriptor/manifest presence in main source set, release activation without flag/toggle, encrypted store (process-death restore), notification/action shape, auth gating, dispatch worker, obsolete-preference ignored-on-load/dropped-on-persist, and `codewalk_agent` notification-channel reuse — same default importance/priority as standard completions, standard fallback retained unless a new car message is actually published.
- Ref: issue #99

## ADR-056: Bounded Desktop Indeterminate Motion Policy (2026-09-17) ⚠️ SUPERSEDED by ADR-062

**Status**: Superseded by ADR-062 (2026-11-27)

### Decision

Indeterminate progress indicators (`CircularProgressIndicator`/`LinearProgressIndicator` with `value: null`, shimmer sweeps) must not hold a 60 Hz vsync ticker on desktop. All such indicators route through `AppIndeterminateRing`/`AppIndeterminateBar`:

- Reduced motion (`AppAnimations.enabled == false`): static icon/bar, zero ticks, every platform.
- Desktop (Linux/macOS/Windows) + motion on: slots at or below 20px render the static glyph; larger slots advance a determinate paint in ~125 ms steps driven by one shared ref-counted clock (~8 Hz, no vsync ticker).
- Mobile/web + motion on: native indeterminate Material indicators, unchanged.
- Continuous sweeps (lantern, skeleton, quota) use sweep-plus-rest duty cycles instead of `repeat()`.
- Never wrap a ring smaller than 24px in its own `RepaintBoundary` (it rasterizes into an isolated layer and aliases).

### Rationale

- A single visible 16px indeterminate ring sustained ~34% UI thread, ~9% raster, and a pinned ~700 MHz iGPU on Linux/Mesa with zero network activity; collapsing its host widget returned CPU/GPU to near zero. The cost is frame production, not pixels — isolation alone cannot fix it.
- Determinate painters register no vsync ticker, so stepping a determinate value at 8 Hz bounds cost while keeping a visibly alive indicator.
- The 20px threshold and the `RepaintBoundary` ban encode a verified regression: isolating the thin 16px ring aliased it and had to be reverted.

### Consequences

- ✅ Visible desktop indicators cost ~8 wakeups/s instead of ~60/s; hidden/collapsed/empty indicators cost zero (clock ref-count reaches zero, timer cancelled).
- ✅ Mobile and web rendering is byte-identical to before.
- ✅ Reduced-motion users get fully static UI with no timers.
- ⚠ Desktop motion is visibly stepped rather than smooth; accepted as the price of idle GPU.
- ⚠ New indeterminate call sites must use the shared widgets; raw indeterminate Material indicators on desktop are a review-time violation.

### ADR-023 Compatibility

Fully compliant, not an exception. Presentation-only: no endpoint, schema, event, or lifecycle semantic changes.

### Key Files

- `lib/presentation/widgets/app_indeterminate_progress.dart` — clock, ring, bar.
- `lib/presentation/theme/app_animations.dart` — `indeterminateStep`, `indeterminateSteps`, `compactIndicatorSize`, `boundedIndeterminate`.
- `test/widget/app_indeterminate_progress_test.dart` — platform matrix + clock lifecycle tests.

## ADR-057: Interaction-Frame Budget for Session Switching (2026-09-17)

### Decision

Switching tabs/sessions of the same project must never await storage, network, or subscription teardown on the tap path:

- Session-id persistence is write-behind through the existing per-scope ordered queue, with in-memory `_currentSession` as the read authority and a lifecycle/dispose flush for durability.
- Subscription teardown, pre-paint reads, composer-draft hydration, session insights, and outgoing snapshots all run unawaited or past the first frame, guarded by the selection generation so a superseded switch commits nothing.
- Calls that re-enter the already-current session must not invalidate its in-flight hydration or persistence.
- Oversized regenerable caches (notably provider catalogs above the file-store cap) are drained from SharedPreferences instead of kept: a multi-MB prefs file makes every write cost ~1s on Linux.
- Future work on this path must keep the tap free of awaits; the timing test below is the executable guard for this rule.

### Rationale

- Measured on-device: `select_session` ~1010ms ≈ one awaited whole-file prefs rewrite (~990ms for any payload size, file was 45.8MB), plus ~2s of serial revalidation and ~2-3s of snapshot fsync contention, for ~3s of desktop jank per switch.
- The cost is scheduling, not pixels: provider notifies measured 0-2ms throughout. Render work (markdown/highlight of up to 200 messages) is secondary and stays lazy/virtualized.
- Crash-durability loss is bounded to the write-behind window and self-heals via SWR on next launch; lifecycle flush covers backgrounding/dispose.

### Consequences

- ✅ Warm switches paint from cache on the tap frame; cold switches show hydration immediately and revalidate in background.
- ✅ The `selectSession returns before a slow session-id write completes` and `rapid switches persist only the final selected session id` tests fail if anyone reintroduces an await on the path.
- ⚠ A kill inside the write-behind window restores the previously persisted session; acceptable per SWR recovery.
- ⚠ InsightsBadges/todos/diffs may land one frame after paint; non-critical by design.

### ADR-023 Compatibility

Fully compliant, not an exception. No endpoint, schema, event, or lifecycle semantic changes; same requests, only rescheduled.

### Key Files

- `lib/presentation/providers/chat_provider.dart` — `selectSession` (no storage/network awaits on tap), `_isCurrentSelectSession`, `_postSwitchFrame`, `flushSelectionPersistence`.
- `lib/presentation/providers/chat_provider/chat_provider_cache_persistence_ops.dart` — `_scheduleCurrentSessionIdPersist`, ordered per-scope queue.
- `lib/data/datasources/app_local_datasource_storage_helpers.dart` — oversized regenerable catalog drain.
- `test/unit/providers/chat_provider_session_ops_test.dart` — switch persistence timing + latest-wins tests.

## ADR-058: CodeWalk v2 Harness-Neutral Architecture (2026-10-03)

**Status**: Accepted (amended 2026-10-21)

**Implementation**: Pending — the architecture is approved; the v2 skeleton and gates are not yet implemented.

**Amendment (2026-12-17):** For Codex only, ADR-072 replaces the Host route of decision 2 with a direct adapter in the app over SSH to Codex's native app-server, and amends the release train of decision 1 and D02 accordingly. The Host remains the plan for Claude Code and the other harnesses, for push, and for approvals while no app is open. Codex ships without waiting for the Claude Code recordings (G1) or the final CHP schema (G5); the canonical model, capabilities and G4 still apply unchanged. Everything else here stands.

**Owner amendment (2026-10-21):** The owner moved G1, G2 and the final G5 out of the Android/Linux MVP. The opt-in MVP beta (`V2-086`) requires G3, G4 and the provisional G5 revision; G1, G2 and the final G5 form the first post-MVP phase (`v2-plan.md` §11.6 phase 7), required before any other post-MVP feature, any v2.1 Host work and v2.0 GA. Decision 5 below is amended accordingly; the earlier rule that every public MVP prerelease requires G1–G5 is superseded prospectively and retained here as history.

### Context

CodeWalk v2 is a new client implementation on `main`, not a runtime mode added to the v1 client. The product decision is to ship a complete OpenCode v2 client first while ensuring the domain, UI, and contracts can support later harnesses without becoming OpenCode-shaped. At approval, `main` still contains the v1 source, tests, assets, and tooling as a temporary reference/reuse baseline; the v2 skeleton and its enforcement gates have not yet been implemented. ADR-023's contract-first principle remains in force, but its implementation-specific v1 routes and reconciliation workarounds must not leak into newly authored v2 code.

### Decision

1. **Implementation lines and release train.** Keep v1 as the legacy maintenance line and use `main` for the v2 rewrite. Preserve legacy material on `main` only as a temporary reference/reuse baseline and port reusable pieces selectively into governed v2 paths. Do not add a v1/v2 runtime switch. v2.0 is OpenCode v2 only; v2.1 adds CodeWalk Host and Codex; v2.2 adds Claude Code and Pi; v2.3 adds Grok Build and Muse Code. dsh remains experimental.

2. **Hybrid connection topology (D01).** The v2.0 app uses a direct OpenCode v2 adapter over the official HTTP/SSE contract; OpenCode users do not need to install the Host. Other harnesses are reached through a CodeWalk Host adapter speaking the CodeWalk Host Protocol (CHP), with the Host translating each harness's native protocol into the CodeWalk contract. Codex deliberately uses the Host in v2.1 despite its native app-server. The Host may also observe/pass through OpenCode later; this preserves a path to a universal gateway without making the Host a v2.0 prerequisite.

   A future direct harness adapter is allowed only when its server is official and documented; authenticated and protected by TLS or the user's tunnel; multi-client with sessions shared with the harness's own clients; stable or pinnable with reconnect that cannot silently lose state (replay or authoritative snapshots); and usable from a browser through CORS/Origin support or explicitly excluded from Web. The Host may connect to such a server as well.

3. **Ports, adapters, and canonical state.** Use ports and adapters: `codewalk_core` owns pure-Dart identity, domain, canonical events, reducer, capabilities, policy, and errors; `codewalk_net` owns transports; `harness_opencode` owns OpenCode v2 wire DTOs/client/decoder/projection; and `harness_host` owns CHP DTOs/client/mapper from v2.1. Wire DTOs and native protocol vocabulary stay at adapter edges. Features/UI consume canonical types only. A deterministic reducer returns effects rather than performing I/O; unknown event/item values remain safe, typed unknowns instead of crashes or invented assistant text. Shared mobile and desktop screens are capability-driven and must not branch on harness names. Capability availability is the verified intersection of adapter/version, negotiated features, session/model state, policy, and platform; unknown means unavailable until verified.

4. **Identity and operation contracts.** The canonical session identity is the composite `(HostId, HarnessInstanceId, nativeSessionId)` represented by `SessionRef`; it keys caches, drafts, tabs, and notifications. Native IDs alone and URL similarity are not identity. Define compatibility and operation behavior by connected harness/version. Preserve a command's original payload and correlation before mutation; a `CommandId` alone does not prove idempotency. Record replay guarantees per operation and version. If delivery is uncertain, replay only when that operation's same-command guarantee has been demonstrated; otherwise reconcile from authoritative state and retain an `uncertain` result until resolved or deliberately resent by the user. Never blindly resend a mutation or infer execution completion from a disconnect.

5. **G1–G5 are release gates.** The v2.0 release is blocked until all five gates pass; freezing v1 at MVP does not waive them. The opt-in Android/Linux MVP beta requires G3, G4 and the provisional G5 revision; G1, G2 and the final G5 are the first post-MVP phase, required before any other post-MVP feature, any v2.1 Host work and GA (owner amendment, 2026-10-21). Until G2/G5 freeze them, the canonical model and CHP schema stay at a provisional revision; a breaking change found by G1/G2 follows `v2-plan.md` §17:
   - **G1 — real recordings:** recorded Codex and Claude sessions cover text, tools, approvals, questions, background work, usage, and errors with version/topology provenance; static upstream facts or synthetic schema examples are not a pass.
   - **G2 — two-adapter fit:** both recordings map to canonical expectations with frame-to-event traceability and reducer assertions for ownership, interactions, lifecycle, and usage; expectations validate against canonical payload definitions and corresponding CHP frames validate against G5.
   - **G3 — fake harness:** a scripted adapter with no undo, terminal, queue, forms, and history-only external sessions drives the same screens.
   - **G4 — architecture enforcement:** CI guards enforce the §6.3 rules: `codewalk_core` imports no Flutter, `dart:io`, Dio, or harness package; Dio is confined to `codewalk_net`/`harness_*`; features do not import `harness_*`; no `part of`; no Dart file exceeds 1,500 lines without a recorded reason; feature UI does not compare harness names; and widgets do not look up `get_it`.
   - **G5 — Host protocol schema:** CHP v1 schema, named canonical payload definitions, and example frames are defined and validated as v2.0 artifacts. G2 and G5 MUST use the same final schema revision. Freezing the Host server implementation/distribution and proving desktop packaging is a v2.1 gate, not a v2.0 prerequisite.

6. **Transitional G4 and test scope.** From their first commit, G4 governs `packages/codewalk_*`, `packages/harness_*`, `lib/app/`, `lib/features/`, `lib/platform/`, `lib/shared/`, and the temporary v2 entry point (including `lib/main_v2.dart` if used). A separate transitional legacy-path manifest explicitly enumerates retained legacy paths that are temporarily excluded; these path exclusions are distinct from generated/vendor file-size exceptions. Generated/vendor exceptions to the size rule must be separately narrow and reasoned. Authored v2 is never exempt wholesale and must not import retained legacy code directly or transitively. V2-020A establishes first-commit guards and the transitional manifest; V2-021 proves the guards with planted violations; V2-020C establishes new-package test discovery and explicit v2 targets. V2-084 removes all retained-legacy path exclusions at cutover. These are planned work items, not claims that the packages, guards, targets, or tests already exist.

7. **Contract reference and scope routing.** ADR-023 remains the contract-first principle. New v2 consumers use the pinned, versioned OpenCode references `ai-docs-for-opencode-v2/opencode_v2_server.md`, `ai-docs-for-opencode-v2/opencode_v2_web.md`, and `ai-docs-for-opencode-v2/opencode_v2_models.md`; official OpenCode docs/source are primary, while a source pin is not live acceptance evidence. OpenChamber is secondary community reference only and cannot override official evidence. SP-01 and owning work items must revalidate live/version-specific facts before behavior depends on them. v1 maintenance and retained legacy paths—including legacy code still present on `main`—continue to use ADR-023's original `ai-docs/opencode_server.md`, `ai-docs/opencode_web.md`, and `ai-docs/opencode_models.md` anchors on the `v1` branch and their applicable v1 invariants. V1-only `local_user_*`, `prompt_async`, `/provider.connected`, and dual-SSE details do not constrain authored v2. EXC-001 is preserved as historical/legacy behavior and superseded for authored v2 by ADR-059. ADR-060 owns the approved transition, installer, data and release policies; neither policy ADR claims those behaviors are already implemented.

8. **Scoped legacy decisions.** ADR-002's `serverId::scopeId` identity/transition flow and ADR-003's v1 realtime lifecycle remain accepted for v1 and retained legacy implementation, but do not define authored v2 identity or event/retry/reconciliation behavior. Their original bodies and v1 validity are preserved. ADR-001 remains unchanged: its multi-server, isolation, and credential-storage principles are not displaced by this architecture.

### Rationale

- Direct OpenCode connectivity preserves the simplest v2.0 path, while a translating Host centralizes fast-changing harness protocols and shared approval/attention behavior.
- Ports, canonical state, stable composite identity, and capability-driven UI make adding adapters an edge change instead of a screen rewrite.
- Operation-specific replay and explicit uncertainty prevent duplicate sessions/turns when delivery or native guarantees are unclear.
- G1–G5 validate the architecture against real multi-harness evidence before v2.0 GA, any v2.1 Host work and any post-MVP feature, while transitional G4 lets `main` retain useful legacy evidence without allowing new code to depend on it. The opt-in MVP beta may precede G1/G2 because it is OpenCode-only and the CHP has no consumer before v2.1; G3, G4 and the provisional G5 still bound it.
- Line-scoped references retain the official-contract principle without incorrectly binding v2 to v1-only route and reconciliation details.

### Consequences

- ✅ v2.0 can ship without a Host while preserving a staged multi-harness release path.
- ✅ Domain state and shared mobile/desktop UI remain independent of harness wire formats and names.
- ✅ Explicit gate, test-discovery, and import boundaries permit temporary coexistence without requiring premature deletion of the legacy reference tree.
- ⚠ v2.0 progress depends on real Codex/Claude recordings and passing architecture gates even though those harnesses do not ship in v2.0.
- ⚠ The Host app-facing schema must settle with G2/G5 in v2.0; Host server packaging and distribution remain v2.1 work.
- ⚠ The MVP beta ships on a provisional canonical model and CHP revision; a G1/G2 finding may still force a breaking model change before GA.
- ❌ Authored v2 may not import retained legacy implementation, claim unverified capabilities, or automatically replay uncertain non-idempotent mutations.

Related: V2-002; `v2-plan.md` §§2, 4, 6.1–6.12, 8.3, 10, 11.2, 11.6. Official v2 anchors: `ai-docs-for-opencode-v2/opencode_v2_server.md`, `ai-docs-for-opencode-v2/opencode_v2_web.md`, `ai-docs-for-opencode-v2/opencode_v2_models.md`.

---

## ADR-059: Permission Modes in CodeWalk v2 (2026-10-04)

**Status**: Accepted product policy and ADR-023 exception for default-on automatic approval.

**Implementation**: Pending — this records D05 for authored v2. It changes no retained legacy code and does not claim that permission modes, the Android monitor or Host coordination have shipped. It supersedes EXC-001 only for authored v2; legacy `always` / `remember: true` behavior remains governed by EXC-001.

**Amendment (2026-11-13, owner decision, #494)**: the session's permission control is one switch, synchronized with the server, and it replaces the separate Ask / Allow all / Unrestricted menu. This amends decisions 1, 3 and 7 below; the others stand.

- **ON is the server's allow-everything rule.** Where the harness exposes readable session rules (OpenCode 2.0.22 `Session.Info.permissions`), turning the switch ON appends `{action: "*", resource: "*", effect: "allow"}` to the session's rules, and OFF removes the trailing allow-everything rule whoever added it (another device or client included), keeping every other rule. The switch shows what the server says: the rule present is ON, absent is OFF. There is no separate confirmation: the switch is the decision. Its subtitle first said the agent's own limits (Plan mode included) are bypassed in every client; **owner decision 2026-11-27 (#518)** removed that subtitle and titled the switch with the short "Auto-approve" equivalent in every language, the switch alone showing on or off. Refused, unconfirmed and changed-elsewhere notices, failed writes and the count of waiting requests stay under it. This replaces decision 7's separate, confirmed, ownership-only Unrestricted mutation and the "never a session wildcard automatically" clause of decision 3.
- **No server information means ON.** While the rules are unreadable or not exposed by the harness, the switch shows the local mode, ON by default, and CodeWalk's one-time `once` replies (decision 3) keep that promise; a local OFF then means Ask on this device only. Until a session's first read lands, and while its rules are read again, replies wait. Once the server has said, its word alone decides, whatever the local mode: the rule in effect is answered `once`, and its absence (OFF, or the rule no longer last) answers nothing. A request is decided by the rules of the session that asked: a child's request is answered only while the child's own rules are read and in effect, since the server asking at all shows they do not allow it. *(Superseded by the #495 amendment below.)*
- **New sessions start ON.** A session CodeWalk creates gets the rule before its first prompt when the global default is ON. A session from another client (a terminal, an IDE) keeps the server's word: without the rule it shows OFF, and CodeWalk never writes to a session the user did not create or switch here. This narrows decision 1's "every observed session" default, since writing the rule everywhere would make OFF indistinguishable from "never set".
- **Consequences.** ✅ One control, the same state on every client and device. ⚠️ ON overrides agent deny rules, Plan mode included, and is inherited by children created afterwards; turning it OFF does not roll back existing children or completed work. ⚠️ There is no upstream compare-and-set: removal reads right before writing and refreshes on a change instead of overwriting. ❌ Sessions from other clients are no longer auto-approved by default.

**Amendment (2026-12-15, owner decision "option B", #495)**: a sub-conversation (sub-agent child session) has no permission control of its own. This supersedes the child-decides sentence in the #494 amendment above; the rest stands.

- **The top of the tree decides.** Where the harness exposes readable session rules (capability `supportsUnrestricted`), the switch of the conversation at the top of the child's tree decides its automatic `once` replies: while the top conversation's allow-everything rule is in effect, a child's request is answered automatically, whether or not the child was opened or its own rules were read; while it is off, the request stays manual whatever the child's own rules say.
- **Fail closed.** Nothing is answered while a top conversation held by this client is not live and current, or while its rules are unread or being read again, so a switch turned off elsewhere is never overridden by its last known state.
- **Unknown top, previous chain.** Only while the top conversation's rules are not known to this client — it holds no view of it, or the rules cannot be read — does the previous chain apply: the child's own rule in effect, else the local precedence where rules cannot be read.
- **Required stays manual.** A request the harness marks as needing a person (OpenCode `metadata.required === true`) is never answered automatically; the adapter projects it with the existing canonical `autoApprovable: false`.
- **No readable rules, unchanged.** A harness without readable rules keeps the local Ask / Allow all precedence unchanged. Forms, questions and `requiresInput` stay manual. Only the native `once` choice is ever sent.
- **Rationale.** This matches the official OpenCode client, whose auto-accept is a per-project client setting that covers sub-agent sessions and skips `required` requests (`anomalyco/opencode` dev@6b214183, `packages/desktop/features/timeline-extras/src/auto_accept.rs`); it removes the inconsistency where a parent that is ON still left its sub-agents waiting.
- **Risk and rollback.** ⚠️ A sub-agent deliberately configured to ask is approved while the top conversation is ON. Rollback: restore the child-decides rule in `openCodeRulesAnswer` (`lib/platform/sessions/opencode_slot_requests.dart`).
- **Regression tests.** `test/v2/sessions/opencode_rules_answer_test.dart`, `test/v2/sessions/session_live_directory_test.dart` (#495 cases), `packages/harness_opencode/test/interaction_projection_test.dart`.

**Note (2026-12-17, ADR-072; amended 2026-12-27, #745):** For Codex, "Allow all" starts ON under the same default-on product policy. It is also the harness's own bypass, with no separate Unrestricted and no confirmation, as for Claude Code (ADR-073) and Antigravity (ADR-074); what is still asked gets the native one-time `accept`. The rest of this ADR stands.

**Note (2026-12-19, ADR-073):** Decision 4 no longer lists project trust among the explicit product interactions, since Claude Code no longer asks to trust a project. The rest of this ADR stands.

### Context

The product owner retains **Allow all ON by default for all sessions**, including sessions started in a terminal, while allowing per-session alternatives. OpenCode v2's official clients use one-time replies for auto-accept; their default is to prompt. Its session wildcard overrides agent restrictions and is inherited by new children, while `always` saves project-wide approvals. Reusing the v1 exception would therefore change the scope and persistence of authorization. ADR-023 requires an explicit exception for the default-on choice; the reply mechanism itself follows the native contract.

### Decision

1. **Default, persistence and effective mode.** New v2 installs default to Allow all ON. The v1 importer preserves an explicit OFF value. The global setting supplies the default, and each session may select a supported mode. The chip shows the acknowledged **effective** mode, not merely the requested preference. D05 applies to every session CodeWalk observes, including terminal-origin sessions and children; it is not limited to the focused conversation. A disconnected client cannot claim to approve unseen requests.

2. **Modes are capabilities.** Ask presents each pending permission request for manual response. Allow all automatically approves each eligible request once. Unrestricted uses the harness's native bypass only where verified and permitted, with explicit per-session confirmation explaining overridden restrictions and child inheritance. Additional native modes are shown only when supported. No-approval harnesses explain that they do not ask for approval; unavailable or unknown modes are not emulated or offered as effective.

3. **One-time automatic approval.** For eligible OpenCode `permission.asked`, reply through the native permission route with `decision: "once"`, addressed to the request's owning session and ID. Never send `always`, legacy `remember: true`, a persistent policy amendment or a session wildcard automatically. Ordinary `.env` reads and access outside the project are included when the harness asks. Existing deny rules remain effective: native denial does not become an auto-approvable request. Native defaults, rule evaluation and what is disclosed remain harness responsibilities.

4. **Never automatic.** Questions/forms, plan approvals, interactions requiring user input, unknown interaction kinds or choice sets, and any request projected as `autoApprovable: false` remain manual. An eligible request must have a verified one-time approval choice; never invent a choice or substitute a persistent one. `autoApprovable` is a CodeWalk canonical policy field, not an invented OpenCode wire field. Installation consent and the Unrestricted warning remain their explicit product interactions. Allow all does not answer forms, provide credentials or approve those interactions.

5. **Manual choices preserve native scope.** Render the action, resources, owning session/child badge and supplied diff preview. Offer only native choices. For OpenCode: **Allow once**; **Always for this project** only when save patterns are present, showing those patterns; **Reject with note** as the default rejection, allowing the model to continue; and **Reject and stop** without a note, ending the step. Both rejections also resolve the other pending requests of the same owning session, with or without a note; explain that batch scope and reconcile every affected card. Other sessions are unaffected by that rejection. A manual `always` may persist project-wide grants and is never described using v1's session-lifetime guarantee. It may also resolve other now-allowed pending requests across the project's sessions after native re-evaluation; reconcile every native `permission.replied` event under its owning session identity.

6. **Children and multiple clients.** Surface child-origin requests in the parent without changing their owning session identity. Dedupe by the canonical request/session identity, reconcile pending state and treat a late native not-found/already-resolved reply as answered elsewhere. First reply wins; CodeWalk does not lock TUI, IDE or other clients or promise exactly-once delivery for an unverified operation.

7. **OpenCode Unrestricted is a separate mutation.** Append `{action: "*", resource: "*", effect: "allow"}` to the current session permissions and record precisely the insertion CodeWalk owns. Do not replace unrelated rules. Turning it OFF removes only that owned insertion, preserving other rules; if ownership is ambiguous or another client changed the rules, warn and refresh rather than overwrite them. There is no upstream compare-and-set. Explain that existing children may retain inherited permissions; changing the parent's rule is not an automatic rollback of child state or of completed actions.

8. **Connected-client limit and Host authority.** In v2.0, automatic replies require a connected foreground client or the opt-in Android monitor; iOS/Web do not provide closed-app approval continuity. From v2.1, the linked Host observer is the sole CodeWalk automatic responder **only while its verified authority is current**. `approval.hostResponder` is a CodeWalk-owned signal over authenticated CHP, not an OpenCode `/api/info` extension. Define verified endpoint/observer alias, effective per-session mode, policy revision, activity renewal/expiry and restart epoch. Only that current signal suppresses client automatic replies; neither URL similarity nor a cached flag does. Submit mode changes to the authority and wait for acknowledgement before displaying them as effective. On unavailable authority the change stays pending; after authority expiry or observer stop, reconcile pending requests and resume client behavior using the last acknowledged effective mode. A returning Host renews authority before takeover. Native clients remain independent; globally atomic handover is not promised.

### Rationale and risks

- Default-on approval and all-observed-session coverage are explicit product decisions. They reduce approval friction but can authorize an action the user would have refused, including a request from a terminal or child session; Ask provides the immediate alternative.
- One-time native replies preserve agent deny rules and avoid writing permanent grants. This is distinct from Unrestricted, which intentionally overrides those restrictions after confirmation.
- Native first-reply-wins handling tolerates multiple responders but is not a distributed lock. Stale Host authority can cause missed or duplicate attempts unless expiry, reconciliation and effective-mode acknowledgement are implemented and tested.
- Unrestricted removal races with other clients and cannot undo executed work, manual project grants or independently inherited child permissions. Accurate warnings and ownership tracking are required.

### Rollback and implementation owners

- **Per-session rollback:** switch to Ask; stop future automatic responses for that session and retain its pending manual cards. Disable the global setting for future defaults; the Android monitor can also be disabled. This does not revoke a grant or action already completed.
- **Unrestricted rollback:** remove only CodeWalk's owned rule under the conflict policy above. Manual project-wide grants use native saved-permission management and are not silently removed by a mode switch.
- **Policy/adapter owners:** `V2-047A` implements reply eligibility, one-time mapping and resolved-elsewhere/batch reconciliation; `V2-047B` owns effective-mode UI, child cards and warned Unrestricted ownership. `V2-074` owns connected Android monitoring; `V2-076` preserves imported OFF.
- **Host owners:** `V21-004` defines the CHP authority/policy/attention contract; `V21-007` integrates and live-tests the explicitly linked OpenCode observer. Revert or disable a faulty automatic responder independently of manual approval; changing D05's product default requires a new decision, not a silent fallback.

### Required regression acceptance (not yet executed by this ADR)

- `V2-005C` provides observed OpenCode/version fixtures; `V2-047A/B` assert default ON, imported OFF and per-session Ask; all observed terminal/child session routing; automatic **once only**, no `always`/remember/wildcard mutation; preserved agent denies; and `.env`/external-directory requests when actually asked.
- `V2-047A` / `V2-048` assert forms, questions, plan approvals, interaction-required, unknown and non-automatic requests stay manual; only verified offered choices are used.
- `V2-047A/B` cover two clients/native replies, answered-elsewhere dismissal, child ownership, manual save-pattern/project scope and its native cross-session pending-request resolution, both rejection variants resolving the same-session batch and leaving another session unaffected.
- `V2-047B` covers confirmation, effective-mode acknowledgement, Unrestricted insertion/removal preserving others' rules, ambiguous ownership/concurrent edits and child-inheritance warnings.
- `V2-074` covers connected monitor eligibility and stop/disconnect limits. `V21-004` / `V21-007` cover phone + desktop + Host in Ask/Allow all, lost CHP connectivity, observer failure, restart epoch, stale/expired signals, return/takeover and native-client replies. Missing live/platform evidence remains pending.

### Contract provenance

The [v2 server anchor](ai-docs-for-opencode-v2/opencode_v2_server.md), [Web anchor](ai-docs-for-opencode-v2/opencode_v2_web.md) and [model/agent anchor](ai-docs-for-opencode-v2/opencode_v2_models.md) route to official pinned evidence. The `anomalyco/opencode@v2.0.21` source pin is `8a8bd622a3d7dc29ccf30ec17f84e363ed95ed72`: [permission implementation](https://github.com/anomalyco/opencode/blob/8a8bd622a3d7dc29ccf30ec17f84e363ed95ed72/packages/core/src/permission.ts) (deny/rule evaluation, replies, save and same-session rejection), [TUI one-time auto-accept](https://github.com/anomalyco/opencode/blob/8a8bd622a3d7dc29ccf30ec17f84e363ed95ed72/packages/tui/src/routes/session/index.tsx), and [TUI prompt default](https://github.com/anomalyco/opencode/blob/8a8bd622a3d7dc29ccf30ec17f84e363ed95ed72/packages/tui/src/config/index.tsx). These sources were directly inspected on 2026-10-04. They establish static semantics, not live acceptance on another version. [OpenChamber](https://github.com/openchamber/openchamber) was inspected as a secondary community reference; it does not override the native contract or D05.

Related: V2-003 ([#237](https://github.com/verseles/codewalk/issues/237)); ADR-023 / EXC-001; ADR-058; `v2-plan.md` D05, §§5.4, 6.5, 6.10, 6.11.6 and V2-047.

---

## ADR-060: CodeWalk v1 to v2 Transition (2026-10-04)

**Status**: Accepted transition policy (amended 2026-10-08, 2026-10-21 and 2026-11-04).

**Implementation**: Pending — this approves the transition decisions and bounded acceptance plan, not implementation. The update gate, installers, storage/importer, Web split, beta tooling, MVP freeze and GA release are not asserted to be implemented. All new bounded issues remain open/pending; this amendment grants no acceptance, release, publication or production-hosting change. No app identifier, runtime compatibility switch or release channel is changed by this ADR.

**Owner amendment (2026-10-08):** The owner selected the divided transition: use a real installed `v1.266.0-native.N` Android/Linux cohort as the migration source before MVP; defer Windows/macOS transition support and final stable `v1.266.0` until after MVP. This prospectively supersedes the 2026-10-06 platform decision that kept Web/Chrome in MVP and deferred only Safari validation/native iOS. The former decision is retained here as history; the current MVP boundary is Android/Linux only, with Web/Chrome, Safari, iOS, Windows and macOS deferred until after MVP.

**Owner amendment (2026-10-23):** The owner abandoned v1 → v2 data migration for both the MVP and GA, because few users run v1. v2 does not read or import v1 settings, server profiles, credentials, drafts or caches; it starts clean and users add their servers again. `V2-076` and `V2-076A` are cancelled. The `v1.266.0-native.N` cohort remains a published opt-in prerelease but is no longer a migration source. The v1 update dialog, the v2.0.0 release notes and the first v2 launch must say that servers and settings are entered again. v1 keys stay untouched, and the isolated `cw2.*` namespace remains.

**Owner amendment (2026-10-21):** `V2-086` requires G3, G4 and the provisional G5 revision instead of G1–G5; G1, G2 and the final G5 are the first post-MVP phase (`v2-plan.md` §11.6 phase 7), required before any other post-MVP feature, any v2.1 Host work and v2.0 GA (ADR-058 decision 5). Until `V2-086` is accepted, the fixed roadmap in `v2-plan.md` §11.6 orders the MVP work and its rows define the MVP native feature scope. No acceptance, release or publication is conferred by this amendment.

**Freeze record (2026-11-04):** CP7 accepted the MVP beta `v2.0.0-beta.1` (tag commit `c38a5f6d`, `prerelease: true`, `make_latest: false`) on the owner's Galaxy S25; Linux x64 was tested and approved by the owner on 2026-11-04, while Linux ARM64 was accepted before testing and remains residual risk rather than passing evidence (#321). Routine v1 maintenance is frozen with last stable `v1.265.1` at `a046da26` (still `latest`), published cohort `v1.266.0-native.1` at `2db66940`, and the `v1` branch tip `2db66940`. The sole planned post-freeze exception remains the finite original transition (final stable `v1.266.0` with Windows/macOS acceptance). G1, G2, the final G5, the deferred platforms, V1-02/V1-04 and GA (#320) remain pending and unwaived.

### Context

CodeWalk 2 replaces CodeWalk 1 under the same application ID, `com.verseles.codewalk`, and requires OpenCode 2. Legacy users need an explicit migration choice and retained downloads. Repository-wide latest-release selection cannot preserve a v1 pin or an approved desktop update target. Production Web currently follows `main`, so the v2 rewrite must not be published through that production route until the verified production/preview split exists. Preserving old data supports recovery but does not by itself make Android binary downgrade possible.

### Decision

1. **Version lines and preparation.** `v1` receives bounded `v1.266.x` maintenance until owner-accepted v2 MVP. Before MVP, `V1-02A` may publish only the separately authorized, immutable `v1.266.0-native.N` Android/Linux prerelease cohort (`N` numeric) as the real installed migration source; it is not final stable `v1.266.0`, a v2 beta, or an ordinary stable/v1 updater target. The final stable transition minor `v1.266.0`, including the full Windows/macOS transition support, follows MVP after its required acceptance. MVP acceptance freezes routine v1 development/releases; the sole finite post-MVP exception is completing that already-approved transition release, with no routine v1 revival. The v1 line was created from `d1ed5ee9`; reconcile ancestry and publication/tracking evidence without recreating or rewinding an advanced branch. `main` is the v2 development line and initially retains v1 source/assets/tests/tooling only for selective reuse and regression reference. Establish governed v2 packages, port relevant leaves with tests, and remove superseded legacy code at validated stages/final cutover. Do not empty `main`, introduce a v1/v2 runtime switch, or merge entire rewritten/legacy trees between the lines. Local per-machine worktrees are optional; their administration paths are not a portable project contract.

2. **Last-v1 update gate (D04).** The earlier sequencing rule to ship the final stable transition minor before the first v2 beta is superseded prospectively by the 2026-10-08 divided transition. `V1-02A`'s `v1.266.0-native.N` cohort is intended to validate the native D04 gate, consent and exact-target handoff through `V1-01` and `V1-05A` before installed migration; it is not rollout of final stable D04 to ordinary stable/v1 updaters and does not satisfy full Windows/macOS acceptance. The cohort must not enter ordinary stable/v1 updater selection. The final stable `v1.266.0` must deliver the gate when released after MVP. When its updater discovers a higher major, explain the OpenCode 2 requirement, v1-server incompatibility and migration notes, with **Update to CodeWalk 2**, **Stay on CodeWalk 1**, and **Remind me later**. Stay persists a v1-only preference, resolves stable `v1.*` releases through paginated semantic ordering, and offers v2 again only after a deliberate Settings change. Remind later obeys its configured interval. A user who never installs the transition minor may still be offered v2 by the older updater; release notes/announcement must begin with the OpenCode 2 requirement, and v2 detects a v1 server and links the legacy build.

3. **CodeWalk desktop installer contract.** `install.sh` and `install.ps1` install CodeWalk; this policy is separate from managed OpenCode installation. Both expose aligned, non-interactive-capable `stable`, `v1`, `beta` and exact-target inputs, including the documented pipe-to-shell/PowerShell entry points. Fix and test the precise interface in `V1-05`, rather than treating proposed environment names as an already supported API.
   - New installs default stable. Existing installs preserve the permitted major and saved channel; an existing bundle with an unknown/unreadable version is not treated as fresh. Persist an explicit v1 choice through update/reinstall until deliberately changed.
   - Stable excludes drafts/prereleases. Beta is explicit v2-prerelease opt-in. V1 traverses release pagination and chooses the highest compatible stable `v1.*` semantically, including after GA/freeze. Repository-wide `/releases/latest` or a branch name is not a major/channel selector. An explicit target tag must satisfy the approved major/channel policy.
   - Cross-major replacement requires an explanation and explicit consent. Without it, non-interactive execution exits clearly and preserves the installation. The app hands off the **exact approved tag, channel and migration choice**; a newer release appearing later cannot change that target.
    - Windows stages and applies exactly that payload across restart. Retain the staged target/channel/consent and use a compatible pinned/local executor or verified stable staging contract so a fetched newer installer cannot reinterpret them. Verify actual `raw.githubusercontent.com` direct-script/tag entry points.
    - Missing compatible release/asset, malformed metadata, network failure or incompatible staging stops before replacement or restores the prior usable bundle. Never silently choose another major/channel. Preserve user data, links, desktop integration and restart behavior. README commands become supported claims only after executable acceptance on the relevant platforms.
    - Full `V1-05` Windows/macOS installer and transition acceptance is post-MVP. The bounded Android/Linux `v1.266.0-native.N` migration-source cohort does not prove that desktop contract.

4. **v2 versioning and channel publication.** Set the v2 application to `2.0.0+<epoch build code>` when its owning implementation lands; never reset Android's build number. The separately authorized v1 migration-source cohort uses immutable tags `v1.266.0-native.N` (`N` numeric), actual `prerelease: true` and `make_latest: false`; it is neither a v2 beta nor ordinary stable/v1 updater content. MVP v2 beta artifacts are opt-in prereleases for Android/Linux only. Before beta publication, tooling must support tags `v2.0.0-beta.N` with actual `prerelease: true`, `make_latest: false`; the v2 updater uses full semantic prerelease ordering (`beta.2 < beta.10 < final`), offers stable/beta, ignores majors other than 2 and preserves the existing What's-new parser. During migration, stable v1 patches remain eligible for latest; MVP freeze leaves the last stable v1 release in place. GA explicitly promotes **exactly `v2.0.0`** with `prerelease: false`, `make_latest: true`; do not run a major increment from a `2.x` version. Post-GA authorized legacy releases use `make_latest: false`. Determine policy from tag/version and explicit promotion, not an assumed tag-job branch. Keep Android `versionCode` globally increasing across both lines in actual publication order, above the highest actually published code—including a final stable v1 release published after an earlier v2 beta—and verify it before each assignment. GA must upgrade devices running any published v1 patch or v2 beta. Publish only intended commits/tags.
    - `V2-077A` must implement and test true channel/semver guards, the actual v2 entry point and Android/Linux asset selection, plus fail-closed checks on every relevant `main` source push, tag and workflow side effect. A failure must suppress unsafe Web publication, latest promotion or legacy artifact overwrite; a tag-only metadata assertion is insufficient. Do not assume the current release tooling supports these guards or the v1 cohort metadata until verified.

5. **Isolated data and importer.** *(Importer parts superseded by the 2026-10-23 owner amendment: there is no v1 import; only the isolated `cw2.*` namespace and the untouched v1 keys remain in force.)* Write only `cw2.*`, versioned by `cw2.schema`, with a new file-payload directory. Keep v1 keys for at least two minor releases; update the Android pre-engine preference purge list in `CodeWalkApplication.kt` in the same importer change. Import once, read-only, idempotently and restartably: appearance, locale, accessibility, shortcuts, voice settings/API keys through secure storage, notification preferences, canned answers, the v1 Allow all value preserving explicit OFF, and server profiles marked **needs OpenCode 2 check**. Rebind credentials only to the same origin; never automatically rewrite port `4096` to `49374`. Do not treat old message caches or unmappable tabs/pins as v2 truth. Put unmappable drafts in **Recovered drafts**. Settings → About → Migration shows counts/unresolved items. `V2-076A` bounds the Android/Linux MVP slice to genuinely exclusive startup/raw-legacy-backend/native wiring, purge-list updates, recovered drafts and migration report. It depends on `V2-027` and the real installed `V1-02A` cohort; acceptance includes install-over, restart and idempotent migration against that real cohort plus controlled fixtures, without depending on full parent closure or creating a dependency cycle. Full stable-v1.266.0/all-platform migration remains a post-MVP/GA obligation under `V2-076`.

6. **Rollback boundaries.** The importer never deletes/mutates its v1 source, enabling a legacy client to read preserved data. Preserve existing downloads and source data. Android install-over rollback also needs a compatible signature and a higher legacy build code; a frozen artifact may fail that requirement. Do not promise binary rollback from data preservation alone. OpenCode owns its server database: back it up before a managed v1→v2 server upgrade and never run both binaries against the same database concurrently. Keep CodeWalk app import and OpenCode server migration separate.

7. **Production and preview Web.** *(Superseded by ADR-064 on 2026-11-28: production Web serves CodeWalk 2 from `main` and there is no legacy v1 Web alias.)* `V1-04` remains mandatory and post-MVP before **any** rewritten v2 Web preview/deploy, cutover or GA: the target split is production from `v1` and `main` to a preview alias, verified in both workflow destinations and hosting production-branch settings, with observed preview-only behavior on a main push and production still serving v1. Branch creation alone is insufficient. No production-hosting configuration change is made or claimed by this ADR amendment. Local, unpublished implementation may proceed under existing permissions. Before `V1-04`, every relevant `main` push and any native publication of rewritten v2 code require independently verified, fail-closed `V2-077A` guards covering all relevant push/tag/workflow side effects and suppressing unsafe Web publication, latest promotion and legacy artifact overwrite. This does not authorize a v2 Web deploy, and no current runtime guard acceptance is implied. A temporary `lib/main_v2.dart` is allowed; beta build jobs explicitly select and prove the v2 bootstrap. At `V2-084`, remove superseded v1 code and that temporary entry point so `main.dart` boots v2. At GA, move production to `main` and retain legacy Web at a stable alias; the alias choice requires hosting verification.

8. **Accepted MVP freezes routine maintenance; GA promotes stable.** The 2026-10-06 decision to keep Web/Chrome in MVP and defer only Safari validation/native iOS is superseded prospectively by the 2026-10-08 owner amendment above. The MVP platform boundary is Android/Linux only; Web/Chrome (`V2-008A`), Safari, iOS, Windows and macOS are post-MVP. `V2-020CA` (#356, dependent on `V2-020B` #254) is now the Android/Linux-only checkpoint. `V2-078A` (#357) is the bounded MVP platform/flow checkpoint, dependent on `V2-020CA`, `V2-028D` and `V2-076A` without requiring closure of their full GA parent issues. `V2-086` (#321) requires the real source cohort `V1-02A` (#359), `V2-076A` (#361), `V2-077A` (#362) and `V2-078A` (#357), plus native feature acceptance of the `v2-plan.md` §11.6 roadmap rows, G3, G4 and the provisional G5 revision; G1, G2 and the final G5 follow as the first post-MVP phase (owner amendment, 2026-10-21). Its owner checklist and installable opt-in beta cover Android/Linux connection/pairing, sessions/history, sending/streamed tools, permissions, stop/reconnect and v1 preservation/import; package and evidence must be real, not build-only. The complete GA matrix still covers six platform families with approved tiers: Android, Linux, Web (including Chrome and Safari), iOS, Windows and macOS. Deferred platform checks remain pending—not passed or waived—and are required for their approved full-GA tiers. This sequencing does not waive G1–G5, reviewer/platform gates, other product-owner acceptance, full SP04 acceptance or any existing quality/data/security/announcement permission gates, and authorizes no runtime/capability fallback. Public MVP beta still requires G3, G4, the provisional G5 revision, reviewer/platform gates, actual v2 packaging and beta-publication authority; G1, G2 and the final G5 remain mandatory before any other post-MVP feature, any v2.1 Host work and GA. A private smoke, missing runner or unaccepted checklist is not acceptance. On explicit owner acceptance, record the final v1 tag/commit and freeze routine v1 development/releases; the sole finite exception is the already-planned stable transition release `v1.266.0` after post-MVP Windows/macOS acceptance. Retain downloads and v1 production Web until GA *(production Web superseded by ADR-064 on 2026-11-28)*. Later critical legacy exceptions require a new explicit decision; this freeze does not permit routine v1 revival. GA release `V2-085` (#320) retains its existing prerequisites `V2-084`, `V2-077`, `V2-086` and `V1-02`; passing MVP does not promote stable/latest or satisfy remaining full-platform/GA obligations. Only separately authorized GA promotion switches stable/latest and production Web to v2 *(production Web: superseded by ADR-064)*.

    - `V2-028D` (#360), under `V2-028` (#268), bounds native IO HTTP/SSE/WebSocket transport, authentication, redirects, endpoint isolation and bounded reconnect for MVP; its prerequisites are `V2-028A` (#269), `V2-005A` (#240) and `V2-005B` (#241). Reuse the shared supervisor. Full transport work in `V2-028B`, `V2-028C` and `V2-028` remains GA scope; `V2-040` and `V2-042` depend on `V2-028D` instead of the full `V2-028` parent.
    - `V2-008A` (#358) remains the post-MVP Chrome checkpoint. `V2-078A` does not close the full `V2-078` parent; full parent/platform-tier evidence remains required for GA.

### Rationale and risks

- One application ID retains upgrade continuity. An explicit major gate and exact installer handoff prevent accidental replacement with an incompatible server client.
- New storage namespaces and read-only restartable import preserve legacy settings while avoiding incompatible cache/session assumptions. Credential origin binding prevents importing a secret into a different endpoint.
- Separate production routing lets the rewrite develop without replacing the stable Web client. Selective ports retain useful regression evidence without creating permanent dual-runtime support.
- *(Migration-source role superseded by the 2026-10-23 owner amendment.)* The divided transition provides a real Android/Linux-installed migration source before MVP without representing a prerelease as the final stable v1 transition; Windows/macOS support and the final stable release remain explicit post-MVP work.
- Users who never install the final transition minor remain exposed to the older updater's selection behavior; visible OpenCode 2 requirements and the final stable D04 gate mitigate that limit without pretending it is eliminated.
- Signature/build-code constraints limit Android rollback; failed/stale installer state, true channel guards and cross-line release ordering require executable acceptance. Static policy and source inspection are not native-platform passes.

### Implementation, regression and rollback owners

| Producer | Required acceptance and recovery boundary |
|---|---|
| `V1-03` | Verify legacy ancestry, live ref/publication/tracking and retained main baseline; preserve existing branches/work. |
| `V1-01`, `V1-05A/B/C` | Gate choices/persisted opt-out/reminder and exact approved handoff; offline pagination, stable/beta/major ordering, unknown installed version, consent/cancellation and failure/data preservation. Full Windows/macOS acceptance is post-MVP; Windows applies staged A after remote B/script changes, and macOS runs shared contract cases. On failure retain/restore the prior bundle; native checks remain required. |
| `V1-02A` (#359) | Under `V1-02` (#232), dependent on `V1-03` (#233), `V1-01` (#227) and `V1-05A` (#229): use a pinned, actually installed `v1.266.0-native.N` (`N` numeric) Android/Linux source cohort, not fixtures alone. Require separately authorized immutable `prerelease: true`, `make_latest: false` publication; it is not final stable `v1.266.0`, a v2 beta, or normal stable/v1 updater content. Implement and test true channel/semver guards rather than assuming current tooling supports them. Record app ID, signing identity/signature, version/build code, digests and native architecture. Preserve existing downloads/source data and do not promise binary rollback. Keep Android `versionCode` globally above the highest published value in actual cross-line publication order, including a later final v1 release after an earlier v2 beta. |
| `V1-02` (#232), `V1-04` (#234) | `V1-02` final stable `v1.266.0` and Windows/macOS transition support are post-MVP and remain GA ancestors; MVP freeze permits only this finite completion of the original transition, not routine v1 releases. `V1-04` remains mandatory before any rewritten v2 Web preview/deploy/cutover/GA; verify production/preview workflow routing and hosting settings before Web publication. Native-only publication may precede it only under independently verified `V2-077A` guards. No production-hosting change is made by this ADR. |
| `V2-027`, `V2-076A` (#361) | `V2-076A` is the Android/Linux-only migration slice under `V2-076` (#311), dependent on `V2-027` (#267) and `V1-02A` (#359): cover only exclusive startup/raw-legacy-backend/native wiring, purge-list synchronization, recovered drafts and report. Verify actual install-over/restart/idempotency against the installed source cohort plus controlled fixtures, preserving source and imported OFF; do not require full parent closure or create a dependency cycle. Full stable-v1.266.0/all-platform migration remains GA scope. |
| `V2-028D` (#360), `V2-040`, `V2-042` | Under `V2-028` (#268), `V2-028D` depends on `V2-028A` (#269), `V2-005A` (#240) and `V2-005B` (#241), and owns bounded native IO HTTP/SSE/WebSocket auth, redirect, endpoint-isolation and reconnect acceptance. Reuse the shared supervisor. Full `V2-028B/C` and parent transport work remain GA; `V2-040/042` use `V2-028D`, not the full parent. |
| `V2-020CA` (#356), `V2-008A` (#358) | `V2-020CA` depends on `V2-020B` (#254) and is Android/Linux-only. Chrome remains post-MVP under `V2-008A`; no deferred Web/browser check is recorded as a pass. |
| `V2-077A` (#362), `V2-078A` (#357) | `V2-077A`, under `V2-077` (#312), depends on `V2-020B` (#254), `V1-05A` (#229) and `V1-02A` (#359). It proves native opt-in beta ordering, exact tag/actual v2 entry point, Android/Linux assets, shared Android build-code ordering and fail-closed guards for every relevant main push/tag/workflow side effect; failures suppress unsafe Web publication/latest promotion/legacy overwrite. `V2-078A` depends on `V2-020CA`, `V2-028D` and `V2-076A`, independent of full parent closure. It covers the Android/Linux MVP checklist; full `V2-077`/`V2-078` channel and six-family/tier evidence remain GA obligations. |
| `V2-084`, `V2-086` (#321), `V2-085` (#320) | `V2-086` requires `V1-02A` (#359), `V2-076A` (#361), `V2-077A` (#362), `V2-078A` (#357), the native features of the `v2-plan.md` §11.6 rows, G3, G4 and the provisional G5 revision, plus explicit owner acceptance; then record the final v1 freeze artifact. G1, G2 and the final G5 follow as §11.6 phase 7, before any other post-MVP feature, v2.1 Host work and GA. `V2-084` owns validated legacy cutover/test retirement. GA `V2-085` retains existing prerequisites `V2-084`, `V2-077`, `V2-086` and `V1-02`, and still requires separate remaining-gate/full-platform acceptance and explicit production/stable promotion. An unaccepted MVP keeps bounded maintenance open; do not infer promotion from a freeze. |

This ADR is a documentary producer for `V2-020A`, `V2-027` and the bounded transition checkpoints above, not proof that their consumers or any release gate already pass. The new issues remain open/pending; no acceptance or release is conferred by this documentation change. GitHub Issues remain the evergreen acceptance and resume record; update this ADR at the accepted-MVP checkpoint if a transition decision changes.

Related: V2-004 ([#238](https://github.com/verseles/codewalk/issues/238)); V1-02A (#359), V2-020CA (#356), V2-078A (#357), V2-008A (#358), V2-028D (#360), V2-076A (#361), V2-077A (#362); ADR-023; ADR-058; ADR-059 (imported permission preference); `v2-plan.md` D03/D04, §§9, 11.6, 12.1, V2-076–078 and V2-084–086; `AGENTS.md` version-line/publication rules. Applicable server/database contracts are routed through the [v2 server](ai-docs-for-opencode-v2/opencode_v2_server.md), [Web](ai-docs-for-opencode-v2/opencode_v2_web.md) and [model/agent](ai-docs-for-opencode-v2/opencode_v2_models.md) anchors; retained v1 paths continue using their legacy anchors under ADR-023.

---

## ADR-062: Native Continuous Indeterminate Motion on All Platforms (2026-11-27)

**Status**: Accepted (supersedes ADR-056)

### Context

ADR-056 was adopted on 2026-09-17 for CodeWalk v1 after measuring high CPU/iGPU usage (~34% UI thread, ~9% raster, ~700 MHz iGPU) for a single 16px indeterminate ring on Linux under Skia/Mesa. To work around that cost, ADR-056 froze compact rings (`<= 20dp`) as static glyphs on desktop and stepped larger rings and bars at ~8 Hz via a shared timer (`AppIndeterminateClock`).

In CodeWalk v2, that policy produced visibly jerky 8 Hz stepped spinners on high-refresh desktop displays (e.g., 240 Hz Linux) while mobile ran smooth native vsync animations (#510). Meanwhile, the underlying assumptions changed:

1. Flutter 3.47+ switched desktop rendering on Linux, macOS, and Windows to Impeller by default (replacing the v1 Skia/Mesa path measured in ADR-056).
2. CodeWalk v2 already runs smooth vsync-driven desktop animations (such as `_WaitingFill` in #502 and microphone pulse animations) without reported idle CPU/GPU regressions.
3. The task list's long-running `inProgress` indicator moved to a static `Symbols.double_arrow` glyph (#511), removing the most persistent small spinner in active chats.

### Decision

Supersede ADR-056 and render native continuous indeterminate animations on every platform (Linux, macOS, Windows, Android, iOS, and Web):

- All indeterminate progress indicators in v2 still route through `AppIndeterminateRing` and `AppIndeterminateBar` so reduced-motion handling and loading-spinner semantics remain uniform and enforceable.
- When `AppIndeterminate.motion(context)` is `true` (`MediaQuery.maybeDisableAnimationsOf(context) != true`), `AppIndeterminateRing` renders a native indeterminate `CircularProgressIndicator` at all sizes (including `<= 20dp`) and `AppIndeterminateBar` renders a native indeterminate `LinearProgressIndicator`.
- Remove `AppIndeterminateClock`, the `_Stepped` mixin, `AppIndeterminate.bounded`, `AppIndeterminate.step`, `AppIndeterminate.steps`, and `AppIndeterminate.compactSize`.
- When reduced motion is enabled (`AppIndeterminate.motion(context) == false`), every platform keeps the static fallback (`Symbols.progress_activity` icon for rings, `0.35` determinate bar for bars) with zero animation frames.
- Offscreen or hidden routes continue to pause native tickers automatically through Flutter's `TickerMode`.

### Rationale

- Native vsync animations deliver smooth motion on high-refresh desktop displays matching mobile quality and existing v2 animations (#502, #525).
- Removing the custom timer and platform branching simplifies `app_indeterminate_progress.dart` to stateless widgets while keeping the central reduced-motion and accessibility seam intact.
- Keeping the source guard test ensures raw indeterminate Material indicators cannot bypass reduced-motion or semantics rules.

### Consequences

- ✅ Smooth, display-refresh-rate indeterminate spinners and bars across Linux, macOS, Windows, Android, iOS, and Web, including compact indicators.
- ✅ Less widget state and no global `Timer.periodic` clock to manage.
- ✅ Reduced-motion users still receive static indicators with zero scheduled frames, and hidden indicators still pause under `TickerMode`.
- ⚠️ Visible spinners on desktop now tick at display vsync; if future Linux/desktop telemetry shows unacceptable idle GPU/CPU cost, introduce a bounded frame-rate option rather than restoring the stepped 8 Hz timer.
- ❌ Tests that mount an `AppIndeterminateRing` or `AppIndeterminateBar` on desktop without `disableAnimations: true` must use bounded `pump(...)` calls instead of `pumpAndSettle()`.

### ADR-023 Compatibility

Fully compliant, not an exception. Presentation-only change with no endpoint, schema, event, or lifecycle semantic impact.

### Key Files

- `lib/shared/widgets/app_indeterminate_progress.dart` — stateless `AppIndeterminateRing`, `AppIndeterminateBar`, and `AppIndeterminate.motion`.
- `test/v2/shared/app_indeterminate_progress_test.dart` — cross-platform native animation, reduced-motion, `TickerMode`, semantics, and source guard tests.

Related: #510, #511, #509, #525; supersedes ADR-056.

---

## ADR-063: CodeWalk v2 Read Aloud with Microsoft Edge as the Keyless Default (2026-11-28)

**Status**: Accepted (replaces ADR-048 for CodeWalk v2 only; v1 keeps ADR-047 and ADR-048); amended 2026-12-13 for the Android device voice (#554, commit `496402bd`) and 2026-12-23 for automatic reading and the device's sound (#667)

**Related**: ADR-023 (Official OpenCode Contract-First Compatibility Policy), ADR-047 (Experimental Direct Microsoft Edge/Bing Read Aloud TTS via Client WebSocket), ADR-048 (Adaptive First-Run Read-Aloud TTS Defaults), ADR-058 (CodeWalk v2 Harness-Neutral Architecture), ADR-060 (CodeWalk v1 to v2 Transition). Issues #541 (Read aloud, Edge default) and #554 (Android device voice; commit `496402bd`).

### Context

CodeWalk v2 adds Read aloud to the message action bar (#539, #541). v1 code is a UX reference only, so v2 needs its own read-aloud stack and default. Constraints:

1. Read aloud must work out of the box on every native platform without a paid key or account.
2. The only keyless service with good multilingual voices is Microsoft Edge's read-aloud websocket (`speech.platform.bing.com`). It is unofficial and requires a `Sec-MS-GEC` token whose v2 algorithm is published by the `edge-tts` project (LGPLv3).
3. The device voice (`flutter_tts`) cannot ship now: on Windows it crashed before `main` (#640), it requires NuGet during the build, and it breaks the Android build under AGP 9's built-in Kotlin.
4. Message text is user data. Sending it to a third party must be visible, and API keys must never reach settings JSON or logs.
5. Read aloud is client-owned. It must not change the OpenCode server contract (ADR-023) and must stay harness-neutral (ADR-058).
6. **Amendment context (2026-12-13, #554).** The owner approved shipping the device voice on Android only, through CodeWalk's own bridge instead of `flutter_tts`, while Edge stays the default. The "device voice deferred on every platform" clause (Decision §6, original) is superseded for Android only; Windows and macOS remain deferred for the prior reasons in §3 above, and every other platform has no bridge and hides the provider.

### Decision

1. **Edge by default.** v2 read aloud defaults to Microsoft Edge, marked experimental. It needs no key and is on by default (`cw2.settings.readAloud`).
2. **Edge protocol.**
   - Synthesis runs over a client websocket.
   - The Sec-MS-GEC v2 token is ported to Dart in `lib/platform/voice/edge_token.dart` with an LGPLv3 attribution header (LGPLv3 is compatible with the app's AGPL-3.0). It is verified against reference vectors.
   - A 403 is retried once with the server's `Date` header to correct clock skew.
   - Text is split into chunks of at most 4096 UTF-8 bytes (64 KiB in total).
3. **Opt-in cloud providers.** OpenAI-compatible (`/v1/audio/speech`), ElevenLabs and NVIDIA NIM are opt-in.
   - Their keys live only in the device's secure storage (`cw2.voice.<provider>.apiKey`).
   - Requests have timeouts, no redirects, and audio and text limits.
4. **No silent provider fallback.** A failure is reported with a link to Settings and is never retried with another provider. The only fallback is Edge retrying once with its default voice for the language when a chosen voice returns no audio.
5. **Privacy notice.** Settings state, for every cloud choice, that the message text goes to that service. For Edge, it also states that the service is unofficial.
6. **Device voice: Android only, opt-in, own bridge (amended 2026-12-13, #554; commit `496402bd`).** The original "device voice deferred on every platform" decision is superseded for Android only. Windows and macOS remain deferred for the prior reasons in Context §3; other platforms have no bridge.
   - **Own `MethodChannel`/`TextToSpeech` bridge, no `flutter_tts`.** The Kotlin `SpeechBridge` owns Android's `TextToSpeech` on channel `com.verseles.codewalk/v2-speech`, attached from `MainActivity`; Dart reaches it through `MethodChannelNativeSpeech` (`NativeSpeechEngine`). Edge remains the default provider (§1); the device voice is opt-in only, and §4 stands: no silent provider fallback.
   - **Installed offline voices only.** A voice is usable only when it needs no network (`!isNetworkConnectionRequired` and no `KEY_FEATURE_NETWORK_SYNTHESIS`) and is installed (no `KEY_FEATURE_NOT_INSTALLED`). Voice listing and speaking both filter to usable voices (a language match chooses among installed voices only). Before speaking, `setVoice` must return `TextToSpeech.SUCCESS` and the engine's current voice must still be usable; otherwise the reading fails visibly as `noVoice` — never a network voice, never another provider.
   - **Bounded sentence queue.** Dart splits the text into sentences — including after CJK terminators (`…。！？`) with no following space — bounds each part to 3500 UTF-16 code units (surrogate pairs counted as 2), and queues each sentence as its own utterance (`QUEUE_ADD`).
   - **Pause/resume from the stopped sentence; stop/init races handled.** Pausing stops the engine but keeps the sentence it stopped at (reported back via utterance progress/errors), so Resume continues there instead of from the start. Dart generation/stop-epoch guards plus bridge session/init tokens (a 10 s init timeout, pending-init completion, stale-callback drops on detach) keep a stop during init or a superseded `speak` from resurrecting or moving a reading.
   - **Interruption policy, pitch/rate, Android settings.** Generated audio still plays through the shared `AudioPlaybackPort`. Native speech bypasses that player but follows the same policy: a foreign (attachment) audio loading/playing in the shared player stops the native reading, so the two never play over each other (hardened in `496402bd`). The settings speed/pitch map to the engine (rate 0.5–2.0, pitch clamped 0.5–2.0). For the system provider, Settings offers Android's TTS settings (`TTS_SETTINGS` intents, generic Settings fallback).
   - **Hidden where there is no bridge.** Without a handler the channel throws `MissingPluginException`, `available` stays false, and `SpeechProvider.system` is hidden from the provider list and settings — no fake capability and no platform branching in widgets (ADR-058).
7. **Playback.** Audio plays through the app's shared `AudioPlaybackPort`.
   - One reading plays at a time.
   - Readings are cached in memory: 16 entries, 32 MiB.
   - A reading stops when the user sends a prompt in its session or leaves the session.
8. **Automatic reading, only in the car and voice mode (amended 2026-12-23, #667).** While the user keeps that mode on, every final answer of the open conversation, and what the agent asks, goes to the service chosen here without a tap for each. It needs Read aloud on: turning that off still keeps all text away from the service, and the mode then says so instead of reading. The mode's page shows the service's notice (§5), request titles are redacted, and an answer longer than the service reads is cut, never sent elsewhere.
9. **The device's sound (amended 2026-12-23, #667).** While the mode is on, one bridge (`SpeechFocusBridge`) asks Android for the sound, for either voice, before any text leaves the device. It asks to lower other audio, not to stop it, and to be told instead of lowered. A refusal, as during a call, reads nothing; a loss pauses the reading. The audio player and the device's engine ask for none of their own meanwhile. Outside the mode nothing changes.

### Rationale

- A keyless default makes the feature useful at once on every native platform, which ADR-048's native-first resolver could not do while the device voice is not shippable.
- Porting the token algorithm keeps the app dependency-free for Edge and auditable. Keeping the attribution header satisfies LGPLv3.
- Never swapping providers on failure means message text only ever goes to the service the user chose.
- Keeping keys only in secure storage follows the existing v2 secrets boundary.
- A thin bridge of our own avoids the `flutter_tts` blockers in Context §3 (the Windows crash, the NuGet build step, and the Android build break under AGP 9's built-in Kotlin) and adds no package. Scoping it to Android — the one platform where the bridge is safe to ship — while Windows/macOS stay deferred and the provider stays hidden elsewhere keeps the capability honest (ADR-058) instead of shipping a known-broken path.
- Offering only installed offline voices keeps the message text on the device, so the device voice needs no cloud privacy notice beyond the platform's own TTS service; a missing/unusable voice fails visibly (`noVoice`) rather than silently swapping provider.
- Queuing one utterance per bounded sentence and reporting the stopped sentence back is what makes pause/resume honest: Android's `TextToSpeech` has no true pause, so Resume re-speaks from the stopped sentence.
- One owner of the sound, because `audioplayers_android` 5.3.0 ignores a refused request while Dart reports that it plays, and because Android lowers an app's own players, not the speech engine's.

### Consequences

- ⚠️ In the car and voice mode the chosen service receives every final answer of the open conversation, not only the ones the user picks.
- ✅ Read aloud works on Android, iOS, macOS, Windows and Linux with no setup. Users who prefer a paid voice can pick one.
- ✅ On Android, users can opt into the device's own offline voice: no key, no network, and the text never leaves the device. Edge remains the default everywhere.
- ✅ No OpenCode contract change. The feature is harness-neutral and client-owned.
- ⚠️ Edge's protocol is unofficial. Microsoft may change the token, version string or endpoint, or apply rate limits, and the Edge path would then fail until it is updated. Failures are reported, never hidden.
- ⚠️ With Edge as the default, message text goes to Microsoft unless the user switches provider or turns Read aloud off. The settings page states this.
- ⚠️ Android device voices vary by device/engine: a device whose voices all need the network (or are not installed) offers no device voice, and `setVoice` can still reject a listed voice — both fail visibly, never silently.
- ❌ No device voice on Windows or macOS (still deferred for the prior reasons), and none on platforms without a bridge, where the provider is hidden. `flutter_tts` is not a dependency. The Web offers no read aloud.

### ADR-023 Compatibility

Fully compliant, not an exception. Read aloud is a client-side feature with no endpoint, schema, event, or lifecycle change on the harness server. The Android device-voice bridge is likewise client-only (ADR-058 compliant): no harness API change, and the provider is hidden wherever no bridge exists.

### Key Files

- `lib/shared/voice/read_aloud.dart`, `lib/shared/voice/speakable_text.dart` — settings, provider model, failures and spoken text.
- `lib/platform/voice/edge_token.dart`, `lib/platform/voice/edge_speech_io.dart` — the Edge token and websocket synthesis.
- `lib/platform/voice/cloud_speech_io.dart`, `lib/platform/voice/speech_key_store_io.dart` — cloud providers and secure keys.
- `lib/platform/voice/native_speech_io.dart`, `lib/platform/voice/speech_factory_io.dart` — the `MethodChannel` device voice (sentence splitting/bounds, pause/resume index, stop/init race guards); `SpeechProvider.system` has no cloud synthesizer.
- `android/app/src/main/kotlin/com/verseles/codewalk/SpeechBridge.kt`, `MainActivity.kt` — the Android `TextToSpeech` bridge (offline-voice filtering, `setVoice` check, utterance queue, TTS settings intent), attached/detached with the activity.
- `lib/features/voice/read_aloud_controller.dart`, `lib/features/voice/read_aloud_actions.dart`, `lib/features/settings/read_aloud_settings_page.dart` — playback (including native interruption policy), bar action, pill and settings.
- `lib/shared/voice/speech_focus.dart`, `lib/platform/voice/speech_focus_io.dart`, `SpeechFocusBridge.kt` — the device's sound; `lib/features/sessions/session_voice_mode.dart` — automatic reading (#667).
- `test/v2/voice/` — token vectors, protocol helpers, controller, UI and native-speech tests.

## ADR-064: CodeWalk 2 Web Takes the Production Domain; v1 Web Retired (2026-11-28)

**Status**: Accepted (supersedes decision 7 of ADR-060; the rest of ADR-060 stands)

**Related**: ADR-060 (CodeWalk v1 to v2 Transition). Issues #234 (V1-04, superseded), #247 (V2-008 Web transport), #358 (V2-008A Chrome checkpoint).

### Context

ADR-060 decision 7 kept production Web on v1 until GA, behind a production/preview split (V1-04), and planned to keep the legacy Web at a stable alias. The Cloudflare Pages project `codewalk` serves `codewalk.verseles.com` and `codewalk.pages.dev`; its production deployment was the v1 app (v1.265.0), and its production branch was `v1`.

The CodeWalk 2 Web build compiles and boots, but its browser transport is not implemented: endpoint probing, pairing, the session catalog, history, live updates and actions select their stubs on the Web (#247, #358). It cannot connect to a server.

The frozen `v1` branch still holds a `web-pages.yml` that deploys with `--branch=main` when dispatched.

### Decision

On 2026-11-28 the owner chose to retire the v1 Web now and serve CodeWalk 2 on the production domain before the browser transport lands.

1. The Pages project `codewalk` serves the CodeWalk 2 Web build (`make v2-web`, `build/v2/web`) from `main`.
2. `.github/workflows/web-pages.yml` runs after every passing CI run of a push to `main` and deploys the newest `main` push whose CI passed; runs queue in order instead of replacing a pending one, and none deploys a commit older than the one production already runs. It deploys under the label `production`, which is the Pages project's production branch. A manual dispatch from `main` does the same for `production`, or deploys `main`'s tip to the preview alias `main.codewalk.pages.dev` (label `main`).
3. The frozen `v1` branch's workflow also deploys under the label `main`, which Pages keeps as a preview, so it can only reach that preview alias.
4. There is no legacy v1 Web alias: the first preview deploy replaces the v1 build that `main.codewalk.pages.dev` served. The last v1 production deployment (`89899c71`, v1.265.0) remains only as a rollback target.
5. v1 browser data stays untouched and is not imported.
6. Flutter 3.50's generated `flutter_service_worker.js` unregisters itself, which retires the service worker returning v1 visitors still have. `tool/release/check_web_bundle.py` refuses a bundle with missing assets, a version other than the pubspec's, or a worker that keeps serving.
7. Until the transport lands, the browser says that connecting to a server is not available yet and points to the native apps. *(Superseded by ADR-065 on 2026-11-28: the browser now connects.)*

### Rationale

- The owner asked to replace and fully abandon the v1 Web; a legacy alias would keep a v1 deploy alive.
- A production label other than `main` keeps an accidental dispatch of the frozen v1 workflow on the preview.
- Deploying the newest passing `main` push, rather than the commit that triggered the run, means a run that finishes late never leaves an older build live, and a newer commit that fails CI leaves the last passing one deployed. Ordered queues per target mean no run replaces a pending one. Every lookup fails closed: on an API error production keeps its deploy.
- Deploying from a passing CI run keeps production on reviewed, checked code without a manual step.

### Consequences

- ✅ One Web line. The v1 Web is no longer built or deployed, and deploys are automatic.
- ✅ Returning v1 visitors move to CodeWalk 2 without clearing site data.
- ⚠️ Web users cannot connect to a server until #247 lands. *(Resolved by ADR-065.)*
- ⚠️ OpenCode 1 users lose the v1 Web app. Native CodeWalk 1 remains via `CODEWALK_CHANNEL=v1`.
- ⚠️ Production Web changes on every passing push to `main`, without a release.
- ⚠️ A manual dispatch of the frozen `v1` workflow on ref `v1` would put v1 back on the `main` preview alias (never on production). Restricting the Pages credential to `main` would close it but needs the owner to store the token again in a `main`-only environment.
- ❌ Visitors lose a working v1 Web app until the CodeWalk 2 transport is ready.

### Key Files

- `.github/workflows/web-pages.yml` — the deploy trigger, the pick of the commit to deploy, the bundle check and the Pages target.
- `tool/release/check_web_bundle.py`, `tool/release/test_check_web_bundle.py` — the bundle guard.
- `tool/release/test_publication_paths.py` — the workflow's publication guard and its planted mutations.

## ADR-065: CodeWalk 2 Web Connects to OpenCode Servers from the Browser (2026-11-28)

**Status**: Accepted (supersedes decision 7 of ADR-064)

**Related**: ADR-060 (CodeWalk v1 to v2 Transition), ADR-064 (CodeWalk 2 Web takes the production domain). Issues #247 (V2-008 Web transport), #358 (V2-008A Chrome checkpoint).

### Context

ADR-064 put CodeWalk 2 on `codewalk.verseles.com` before it could connect: the probe, pairing, catalog, history, live and action factories selected stubs on the Web. The site is HTTPS, while most OpenCode servers listen on plain HTTP; browsers hide why a request failed (CORS, DNS, TLS, a refused connection); browser storage has no keychain; and the page has no isolates or `dart:io`.

### Decision

On 2026-11-28 the owner asked the Web to connect, keeping saved passwords encrypted in the browser.

1. **One transport seam.** `lib/platform/endpoints/endpoint_transport.dart` picks `IoEndpointHttpTransport` natively and `WebEndpointHttpTransport` (Fetch) in a browser; every factory is the same connected code on every platform.
2. **Fetch as the IO transport behaves.** CORS mode, no cookies (`credentials: omit`), no referrer, no cache, no redirect followed (an opaque redirect is an invalid response), host and cookie headers refused, credentials only as the headers bound to the endpoint. Every fetch rejection is a connection failure, whose browser detail is never kept. Uploads are gathered whole (plain `opencode serve` speaks HTTP/1.1) up to OpenCode's 100 MiB limit and may take 5 minutes to be sent and answered, since the browser reports no upload progress.
3. **Mixed content is decided before sending.** From an HTTPS page, plain HTTP goes through only to loopback (`localhost`, 127/8, `::1`) or, where Chromium's Local Network Access is available, to a private address literal (10/8, 100.64/10, 172.16/12, 192.168/16, 169.254/16, fc00::/7, fe80::/10, by bytes). Anything else, `.local` names and odd spellings included, is refused as unsupported with "use an https:// address", and no pairing code is spent on it.
4. **CORS is the user's step, surfaced.** A server the browser cannot reach shows `opencode service set cors <this site>` as copyable text. A pairing link is redeemed only after an authenticated check (which needs a CORS preflight) shows the server answers this site, because the redeem GET itself needs none and would spend the code while the browser hid the answer.
5. **Events parse on the page.** `SseRecovery` takes its batch parser: the isolate parser natively, `parseSseBatches` (64 KiB slices, yielding between them) in a browser.
6. **Credentials encrypted in the browser.** One AES-GCM-256 key, created by WebCrypto as non-extractable, lives in the site's IndexedDB (`cw2.credentials`); each record has a fresh IV, is bound to its key as additional data and carries its profile. Forgetting a profile removes all its records and refuses late writes from other tabs. It fails closed: no plaintext or memory fallback. Every tab changes the server list one at a time (Web Locks).
7. **Checked in Chrome on every push.** `make v2-web-check` runs the package's browser tests and `test/web` in CI; `test/web/live` drives a disposable OpenCode server from Chrome on request.

### Rationale

- One code path for every platform keeps native behavior unchanged and makes the browser a transport choice, not a fork.
- Refusing what the browser would block, before sending, turns an opaque failure into a clear message and protects one-time codes.
- The owner chose encrypted persistence over asking for the password on every visit; a non-extractable key stops the data and the key from being copied out.

### Consequences

- ✅ The Web app connects, pairs, lists, reads, sends and follows live events, as the native apps do.
- ✅ Saved passwords survive a reload without being readable as plaintext.
- ⚠️ The server must allow the site (`opencode service set cors https://codewalk.verseles.com`, or `--cors`); OpenCode allows `localhost` origins by default.
- ⚠️ Plain HTTP on a private address works only in Chromium-based browsers; other browsers need `https://`.
- ⚠️ A script running on the site could still use the vault key; the protection is against copying the data out.
- ⚠️ Headers the server does not expose to the site, such as `Retry-After`, are not seen in the browser.
- ⚠️ Attachment and prompt blobs stay in memory in the browser: an uncertain prompt over 32 KiB loses its same-ID retry after a reload (follow-up).
- ❌ Attachments cannot be opened in an external viewer from the browser.

### Key Files

- `packages/codewalk_net/lib/src/web_endpoint_transport.dart`, `browser_reach.dart`, `sse_batches.dart`, `streaming_sse_recovery.dart`.
- `lib/platform/endpoints/endpoint_transport{,_io,_web}.dart`, `probe_factory_connected.dart`, `pairing_factory_connected.dart`.
- `lib/platform/storage/web_credential_backend.dart`, `origin_lock{,_io,_web}.dart`, `lib/platform/media/attachment_picker_web.dart`.
- `Makefile` (`v2-web-check`), `.github/workflows/ci.yml` (`v2_web_checks`), `test/web/`.

## ADR-066: Provider Quotas Read in the App from OpenCode's Credential API (2026-11-29)

**Status**: Accepted (amends D06 of `v2-plan.md`)

**Related**: ADR-058 (multi-harness core), ADR-065 (Web transport). Issues #558 (quotas without the host), #334 (host connectors, v2.1), #294 (usage and context). ROADMAP: v2.1 host connectors stay planned.

### Context

D06 kept vendor quota connectors on the v2.1 host and forbade hidden shell sessions, reading `auth.json`, and using Claude OAuth tokens, because v1 ran a script through a hidden shell session that read `auth.json` and refreshed tokens in host files. OpenCode has no remaining-quota API, so v2.0 shows no provider quota bars. The owner asked for quotas now, without the host (option A, Claude included).

OpenCode 2.4.2 (checked on a disposable server) exposes `GET /api/credential`, documented as "List every stored integration credential, including its secret value"; entries imported from a legacy `auth.json` are listed too, with type `key` or `oauth` (`access`, `refresh`, `expires`, `metadata`). The route requires the server password, which already grants full control of the server.

### Decision

On 2026-11-29 the owner chose to read quotas in the app:

1. **Credentials through the official route only.** The OpenCode adapter reads `GET /api/credential`. No shell, no PTY, no file reading, no token refresh and no write-back. Tokens stay in memory for one fetch; they are never persisted, logged, cached or shown.
2. **The app asks each provider.** A per-provider reader calls that vendor's usage endpoint from the device. Official endpoints (for example OpenRouter credits, DeepSeek balance) and unofficial ones (for example ChatGPT/Codex usage, Copilot, Google, Anthropic OAuth usage) are labeled as such; the initial set is fixed in the #558 plan. **OpenCode Go:** unofficial `GET https://opencode.ai/inference/go/v1/usage`, Bearer Go key from integration `opencode-go`, five-hour/weekly/monthly windows, percent read as share used; browser-readable (CORS preflight verified 2026-12-01). **OpenCode Zen:** unofficial `GET https://opencode.ai/console/api/billing/status`, Console OAuth from integration `opencode` with `metadata.orgID` sent as `x-org-id`; `availableMicroCents`/`balanceMicroCents` /1e8 USD; an API key or a login without orgID, or a 403, shows "login not supported"; `metadata.server` is ignored so the token only goes to opencode.ai; browser-blocked by CORS.
3. **Consent.** A service whose stored login the server holds is ON by default, detected through `GET /api/integration` (connections without secrets count only if they are a credential connection of the login kind the usage endpoint takes; env-provided logins do not; on the Web only browser-readable services auto-enable). The user's explicit ON/OFF per server persists and wins. Detection is in memory only, reused 60 s, forced when Settings opens; a failed detection never revokes and turns on only explicit choices. Claude needs no warning (owner decision); its switch stays. No plain-HTTP confirmation (owner decision: a server registered without https is the user's choice, e.g. a VPN).
4. **Visible failure, never a made-up number.** An expired login, a changed endpoint or an unknown answer shows that state per provider. Native usage signals (tokens, cost, context, limit errors with window and reset) stay first.
5. **Where and when.** Quotas appear with the context usage screen (the place planned since v1) and as a short bar per provider in the model selector, from the same fetch. Following v1's lessons: fetch when those surfaces open, reuse a 60-second cache, offer a refresh button, read again every 20 minutes while a wide desktop popover or dialog stays open, and drop results after a server switch. There is no pinned quota pane (owner, 2026-11-29).
6. **Browser limit.** On the Web, providers whose endpoints refuse cross-origin requests show "unavailable in the browser"; running the readers on the server (PTY) is a follow-up after the terminal work.
7. **Harness-neutral model.** Quota windows, states and redacted logins live in the shared model; the per-service readers stay in the app's platform layer and the OpenCode credential source is one adapter. Other harnesses and the v2.1 host plug in without changing the screens.
8. **Consent per server.** Choices are recorded as `cw2.providerQuotas.<profileId>` v2 `{v:2, binding, choices:{name:bool}, retired?}`; an address edit keeps the choices and advances `binding` (written even without a record, retried until saved) so a tab on an older address can neither change them nor approve a token send; removal still retires the record (retried until saved). Consent writes of one server are serialized in-process and, on the Web, across tabs. v1 records (`.r<bindingRevision>`) migrate once for the current address: enabled → on; Claude accepted-then-turned-off → off; other v1 offs are not distinguishable and are lost. Owner ruled that an address edit wiping choices was a bug.

**Amendment (2026-12-01, owner decisions; commits d372863e, 3f369ddf).** Items 2 (OpenCode Go/Zen readers), 3 (consent) and 8 (consent per server) are amended in place and read as current truth; items 1, 4–7 stand unchanged.

**Amendment (2026-12-15, owner decision; issue #616).** Amends items 1 (no shell) and 3 (detection) for the Claude Agent login only; the rest stands. OpenCode 2.5 connects a Claude plan through the Claude Agent integration (`claude-agent`, credential `{type: external, methodID: claude-login}`): the server runs the installed Claude Code and stores no token, so `GET /api/credential` has nothing to read and Anthropic showed as not connected. *Exception to item 1:* for this login the app runs ONE fixed command through OpenCode's documented `POST /api/shell` (outside any session, never sent to a model): `claude -p /usage --output-format stream-json --verbose --no-session-persistence --strict-mcp-config`, with nothing from the app or server interpolated. It polls `GET /api/shell/:id`, reads `GET /api/shell/:id/output` (bounded to 256 KiB), parses only `usage_report.rate_limits.limits` of the stream-json report, and always removes the run with `DELETE /api/shell/:id`, also after a failure or the 30 s timeout. No token crosses the connection; nothing is refreshed, written or read from files. Mapping: exit 127 or no shell route → unsupported login; Claude Code signed out (error result or non-zero exit) → login expired; no plan limits (API key) → unsupported; timeout → network; unreadable → unknown answer. *Item 3:* a `claude-agent` connection of method `external` turns Anthropic on like a stored login; its reports name `claude-agent` as model provider so the model picker's bar matches Claude Agent models. Measured on a disposable OpenCode 2.5.1 server (2026-12-15): about 3.6 s and 13 KB per read, exit 0; `/usage` in print mode costs no model call but is undocumented, so it may change (the failure stays visible per service). Same change (#585, no ADR impact): ChatGPT and Anthropic answers are read leniently per window, ChatGPT's `spend_control.individual_limit` shows as a spending limit, and a 401 with `error.type = rejected_by_access_enforcement` shows as an unsupported login instead of an expired one.

**Amendment (2026-12-16, owner decision, option A; issue #637 item 2).** The official OpenCode `chatgpt-token-sharing` login has no app-readable usage endpoint, and CodeWalk's direct `wham/usage` reader cannot use that login. *Codex-specific exception to item 1:* through the documented `POST /api/shell`, CodeWalk runs one fixed `codex app-server` JSON-RPC exchange (`initialize`, then `account/rateLimits/read`) on the server, outside any session and never as a model turn. The read is bounded to 30 s, and the run is always removed, including after failure, cancellation or a server switch. This grants no general shell permission. CodeWalk reads no token or credential file for this exchange and performs no token refresh or write-back; the CLI owns its stored credentials and normal internal renewal.

Every successful CLI-derived report carries the optional canonical `ProviderQuotaReport.accountSource` value `codexCli` (`connectedLogin` is the default). Settings and the model picker label it `Codex CLI` and never present it as the OpenCode token-sharing account, because the account identity cannot be proven. Legacy browser/headless logins keep direct `wham/usage`; Web stays unavailable, and multiple candidate accounts stay ambiguous. Evidence: the isolated exchange with official Codex CLI 0.173.0 returned an authentication-required rate-limit response and exited 0. Successful quota values are covered by synthetic fixtures; no real-account values were verified.

**Amendment (2026-12-17, owner decision; issues #566, #565).** Amends items 1, 3 and 6; the rest stands. Gemini (#566) is read through the server's own Antigravity CLI with one fixed command, `agy usage --json`, over the existing fixed shell client: no turn, no token and no credential file read by CodeWalk; the CLI owns its login and its renewal. Rejected: calling Google's internal `v1internal:retrieveUserQuotaSummary`/`retrieveUserQuota` with the CLI's token file, which is undocumented, needs a Google token read outside the CLI, and expires within an hour. The Gemini CLI has no such command and stays out. *Item 3:* only the Gemini group's windows show; a window the CLI marks disabled is left out, and so is the limit the plan shares with Claude and GPT models. The source is always named "Antigravity CLI". It turns on by itself only where OpenCode holds a Google OAuth login. *Item 6:* in a browser (#565), ChatGPT and Anthropic, whose endpoints refuse CORS, are read through the server's Codex CLI and Claude Code with the same two fixed commands as on a device, without calling the route that lists stored secrets; each is named, since its account may differ from the connected one. Without the program or the shell route the service stays unavailable in the browser. OpenCode Zen stays unavailable there. Verified with the real CLI on 2026-12-17 (`agy` 1.5.32, weekly Gemini limit used up).

**Amendment (2026-12-21, owner decision Q2=B).** Replaces the Gemini-only filter in the 2026-12-17 amendment (#566). On both OpenCode servers (provider quota) and Antigravity SSH servers (ADR-074), CodeWalk shows both groups from `agy usage --json`: "Gemini Models" and "Claude and GPT models", each with weekly and five-hour windows. Each window carries its group as its scope label so the shared Claude/GPT limit is never presented as Gemini's own.

When the command fails without JSON, `agy usage` prints the same sign-in message for a signed-out user and an API-key account, for which usage is unavailable. If the server environment indicates an API-key login (`GEMINI_API_KEY`, `GOOGLE_API_KEY` or `GOOGLE_GENAI_USE_VERTEXAI`), show "unsupported login" (`ProviderQuotaStatus.unsupportedLogin`); otherwise show "not connected" (`ProviderQuotaStatus.notConnected`, signed out). A project name in `GOOGLE_CLOUD_PROJECT` alone does not establish a Vertex login. Never default to "login expired".

**Amendment (2026-12-23, owner decision; issue #663).** Two of the names and where the source shows change; what is read does not. The services are named after the plan each reading measures: "Codex" for the ChatGPT plan (was "ChatGPT") and "Claude Code" for the Claude plan (was "Anthropic"), which an API key does not share. `QuotaProvider` values, stored choices and integration ids stay. The context details and Settings > Provider quotas show that short name once, without the source beside or under it, for Gemini too. This replaces "Settings and the model picker label it `Codex CLI`" (2026-12-16) and "each is named" (2026-12-17) for those two screens: the model picker, whose bar has no service name, still names a secondary source, and the introduction in Settings says the numbers are those of the server program's own account, which may be another one. `accountSource` stays in the report, so one account's last numbers never stand in for another's. ⚠️ The context details no longer say that a reading may come from another account.

**Amendment (2026-12-23, issue #681).** Amends items 2 and 3 for OpenCode Go only, and adopts for it the experimental route this ADR had left for later; the rest stands. Signing in with an OpenCode account, the current way to connect Go, stores only the `opencode` OAuth login and no `opencode-go` key, so Go showed as not connected.

- *Item 2:* the app first asks the server, `GET /api/experimental/usage/limits` (OpenCode 2.2.0+), and takes only `data.go.{rolling,weekly,monthly}.{percent,resetsAt}`. The server asks Console itself, so no token leaves it, and `/api/credential` is not called when Go is the only service asked; beside any other, also one read on the server (Gemini, or Codex and Claude Code in a browser), it is still read at once, so that none waits for Console. Without a Go allowance there (signed out, no organization, no Go, route missing, 503 or an unreadable answer), the key reader of item 2 runs unchanged with a stored `opencode-go` key; without a key the row says "not connected" only when the server told that there is no Go or lacks the route, and names the failure otherwise. With both, the account wins, because the server runs the Go models on it. Console budgets, the workspace and its usage link are not read.
- *Item 3:* with an account login and no Go key, detection also reads `GET /api/provider/opencode-go` and turns Go on when its `integrationID` is `opencode`, the binding Console's configuration gives a workspace with Go; the record's settings and headers are never read. The usage route is not used for this, since it waits for Console up to 15 s. The check has 5 s. "A failed detection never revokes" now also holds per service: only that binding decides, and every other answer (a 404, another binding, no such field, a page, a failure) leaves Go in `ProviderDetection.undetermined`, because a location still activating, after a start or an idle hour, answers a 404 or Go's own binding as well. An undetermined service alone keeps its previous state, signing out still turns it off, and such a detection is not reused for 60 s.
- *Gate.* The quota source with its per-call fallback is the chosen gate; there is no new capability key.
- *Exception (ADR-023).* Rationale: it is the route the official client reads for these numbers, and the only one that sees an account's Go. Risk: it is experimental and absent from the pinned v2 docs, so it may change or vanish; every such failure ends in the key reader or a named state, never a number. Rollback: the per-server OpenCode Go switch, or removing the one call to `OpenCodeUsageLimitsClient`, which leaves the key reader as it was. Regression tests: `usage_limits_client_test.dart`, `credential_client_test.dart`, `provider_quota_source_test.dart` and `provider_quota_controller_test.dart`.
- ⚠️ One exception to "one account's last numbers never stand in for another's": the account's Go and a stored key are both `connectedLogin`. If they belong to different workspaces and both later fail, the dimmed last numbers may be the other one's. Rare, and accepted.
- ⚠️ Read in source and on a disposable server without an account (2.6.7: binding `opencode-go`, usage `null`); no real account with Go has confirmed the `opencode` binding or the three meters.

**Amendment (2027-01-01, owner decision, option B; issue #782).** Amends how the Gemini quota is read through OpenCode (2026-12-17 and 2026-12-21); the rest stands. An OpenCode server started by systemd has no `SSH_CONNECTION`, and without it the CLI did not find a login kept in a file, so a signed-in server showed "not connected". Verified with `agy` 1.6.7 on headless Linux with the login in a file: without `SSH_CONNECTION`, `SSH_CLIENT` and `SSH_TTY`, `agy usage --json` exits 1 with "Please sign in to view account usage"; with `SSH_CONNECTION="127.0.0.1 0 127.0.0.1 22"` it exits 0 with both groups.

- *Decision:* when the first call fails, whatever the failure, the fixed command runs `agy usage --json` once more with that fixed value. It does not when the CLI is missing (exit 127) or `SSH_CONNECTION` is already set, where a second call would change nothing. When both fail, the exit status of the first and the API-key marker stay; so the "unsupported login" of the 2026-12-21 amendment now shows only when both calls fail.
- *Scope:* this read alone. ADR-074 decision 2 holds for `agy acp` and for the quota read of an Antigravity server.
- ⚠️ *Accepted risk:* the CLI does not say which account answered. An old login in a file may show where the keyring one failed and, verified, a server with an API key in the environment shows the quota of the Google login stored beside it.
- *Rejected (option A, recommended by the agent):* retry only on the sign-in message, on Linux, without an API key and without a graphical session. Safer about the account, but it covers fewer cases.
- *Not tested:* macOS, and a desktop with the login in the keyring.
- *Rollback:* remove the second call from the command in `packages/harness_opencode/lib/src/antigravity_usage_client.dart`.

**Amendment (2027-01-01, issue #779).** Amends how the Claude plan is read (2026-12-15 and 2026-12-17) and the 20-minute round of item 5; the rest stands. The Claude quota failed often and came back later, for two reasons:

- *Slow command:* `claude -p /usage`, used for OpenCode's Claude Agent login, in browsers, and on Claude Code servers over their own connection, also reads every transcript of the last 7 days to tell "What's contributing to your usage". On a server with 5.5 GB of them (2,327 files) it took 14 to 16 s each time, network or not, against a 30 s deadline, so a cold disk or a busy machine passed it. With the same login and no transcripts it took 0.5 s.
- *Wrong state:* when Claude Code has the plan but cannot fetch its limits at that moment (offline, refused, its own 5 s limit), the report had none and the app said "login not supported".

What changes:

- *Decision:* the app sends one stream-json control request, `{"subtype":"get_usage","skip_behaviors":true}`, to `claude -p --input-format stream-json --output-format stream-json --verbose --no-session-persistence --strict-mcp-config`. It gives the same numbers in the same `limits` list, in 0.3 s. It starts no conversation and no turn, and no token leaves the server, as before.
- *Versions:* `get_usage` exists since Claude Code 2.1.169 and `skip_behaviors` since 2.1.261; the structured report of `-p /usage` needed 2.1.273, so nothing that worked stops working and there is no fallback to the old command. Versions 2.1.169 to 2.1.260 ignore the flag and are only slow.
- *States* (replace the 2026-12-15 mapping): `rate_limits_available: false` (signed out or an API key, which the answer does not tell apart) is "login not supported", as is exit 127; a plan with `rate_limits: null`, or no answer and another non-zero exit, is "the service is failing"; an error answer (too old) or another shape is "unexpected answer". The SDK types do not declare the `limits` list, only `five_hour`, `seven_day` and the per-model windows; an answer without the list is read from those declared windows, with each `model_scoped` row as a weekly window named after its model. This read no longer reports "login expired".
- *Retry, for every service:* while a ring or panel that keeps itself fresh is open and the app is in the foreground, a round that ends with the server out of reach or with a connection or service failure is asked again after 1 and then 5 minutes, instead of staying until the 20-minute round. A service that asks for a wait (`Retry-After` of a 429 or 503) is not asked before it ends; a 429 alone does not start this retry. The wait, in seconds or as an HTTP date, is kept for a day at most, on purpose: `RetryAfterHint` leaves a longer one without an automatic retry, but a quota screen may ask again after a day. It also holds while another server is shown or the service is off (#783): how the service failed and until when, never a number, is kept in memory per server and address. A restart of the app forgets it, and servers that use the same account do not share it. The two retries are counted for all services together, so a service still waiting when another has used them is asked again by itself only in the 20-minute round.
- ⚠️ *Risk:* the SDK marks this request as experimental (`usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET`); `/usage` output was undocumented too. A change shows as "unexpected answer".
- *Rollback:* the previous command in `packages/harness_claude/lib/src/claude_usage.dart` (run without input in `lib/platform/quotas/claude_quota_source.dart`) and in `packages/harness_opencode/lib/src/claude_usage_client.dart`, and its reader `readClaudeUsage` in `lib/platform/quotas/provider_quota_readers.dart`.
- *Rejected:* a longer deadline (still slow, and the scan grows with use); a temporary `CLAUDE_CONFIG_DIR` with a link to the login (a token refresh could replace the link and sign the user out, and macOS keeps the login by folder).
- *Verified* on Linux, and in Windows PowerShell 5.1 (the quoting of `echo '…' | claude`, signed out). *Not verified:* macOS, and `cmd.exe` as OpenCode's shell, where single quotes are not quotes. *Known gap:* PowerShell (measured on Windows PowerShell 5.1 and `pwsh`) exits 1, not 127, for a command that does not exist, so a server that uses it and has no Claude Code shows "the service is failing".

### Rationale

- The route is official and documented, so the app no longer scrapes files or hides shell sessions; the D06 risks of fragility and hidden side effects go away.
- The password that unlocks the route already grants full server control, so reading credentials adds no new privilege; keeping them in memory limits exposure on the device.
- Asking providers from the device needs no runtime on the server and leaves no trace in the user's sessions.

### Consequences

- ✅ Users see remaining quota for the services they connected to OpenCode, without the host.
- ✅ No hidden sessions, no file scraping, no token refresh.
- ⚠️ Provider tokens cross the user's connection to the device and live briefly in its memory; the route answers with every stored login, so on a plain `http://` server beyond the device, turning any service on first asks the user to confirm.
- ⚠️ Unofficial endpoints can change or break; each provider has its own switch and visible failure.
- ⚠️ Claude usage depends on an owner-accepted policy risk; it stays off until the user enables it after the warning.
- ⚠️ In the browser, providers that refuse cross-origin requests show no quota until server-side readers exist.
- ⚠️ `/api/credential` still returns every secret once any read runs; unasked ones are dropped while parsing (unchanged).
- ❌ (superseded for OpenCode Go by the 2026-12-23 amendment for #681; still so for the budgets) `GET /api/experimental/usage/limits` (official client path for Go meters + Console budgets, server-side, no device token) was evaluated and NOT adopted now: experimental, absent from the pinned v2 docs, needs Console OAuth with orgID, does not see an opencode-go key; it remains the preferred future path behind a capability.
- ⚠️ (2026-12-15) The Claude Agent read runs a fixed server command per refresh (about 3.6 s) and depends on undocumented `/usage` print-mode output (2027-01-01, #779: now `get_usage`, see the amendment). The Web still shows Anthropic as unavailable in the browser (the descriptor gate runs before the login kind is known), and a server shared by several people shows the server's Claude account to all of them.
- ⚠️ (2026-12-16) Token-sharing quota now depends on the server's Codex CLI login and supported shell runtime. Missing CLI or Python, a signed-out account, timeout, malformed response or unsupported host leaves a visible failure without fabricated values.
- ❌ Partially reverses D06's "only on the host, never in the app" for OpenCode quotas.

### Key Files

- `packages/codewalk_core/lib/src/provider_quota.dart` (services, descriptors, states, windows, reports, redacted logins).
- `packages/harness_opencode/lib/src/credential_client.dart` (`GET /api/credential`, `detect()`, per-service mapping, bounds).
- `packages/harness_opencode/lib/src/claude_usage_client.dart` (`OpenCodeClaudeUsageClient`: fixed `/api/shell` run, bounded output, cleanup); `ProviderLogins.onServer` in `provider_quota.dart`.
- `lib/shared/quotas/provider_quota_source.dart` (port), `lib/platform/quotas/provider_quota_readers.dart` (per-service requests and parsing; Go/Zen readers; `readClaudeUsage`), `provider_quota_factory.dart` (transports, limits, browser gate).
- `lib/features/quotas/provider_quota_controller.dart` (consent per server, cache, leases) and `provider_quota_widgets.dart` (context section, model-picker bar, settings page).
- `tool/l10n/provider_quota_catalog.py`; tests in `packages/codewalk_core/test/provider_quota_test.dart`, `packages/harness_opencode/test/credential_client_test.dart`, `test/v2/quotas/` (Claude Agent: `claude_usage_source_test.dart`).
- OpenCode Go of an account: `packages/harness_opencode/lib/src/usage_limits_client.dart`; `ProviderDetection.undetermined` in `provider_quota.dart`; `detect()` in `credential_client.dart`; `_askAccountGo` and `_goOrKey` in `provider_quota_factory.dart`.
- Codex CLI amendment: optional `accountSource` in `packages/codewalk_core/lib/src/provider_quota.dart`; `packages/harness_opencode/lib/src/fixed_shell_client.dart` and `codex_usage_client.dart`; `lib/platform/quotas/provider_quota_readers.dart` and `provider_quota_factory.dart`; source labels in `lib/features/quotas/provider_quota_widgets.dart` and quota fixtures in `test/v2/quotas/`.

## ADR-067: Guarded Experimental File Writes on OpenCode with Client Pre-Check (2026-12-01)

**Status**: Accepted (amends `v2-plan.md` §5.12 for OpenCode file writes)

**Related**: ADR-023 (contract first), ADR-058 (multi-harness core), ADR-065 (Web transport). Issues #290 (`V2-051B` guarded file writes and micro editor), #289 (`V2-051A` read-only file browser), #353 (`BL-09` create/rename/delete, remains deferred).

### Context

`v2-plan.md` §5.12 originally required OpenCode file saves to stay disabled behind an off-by-default **Settings → Experimental → File writes** toggle until upstream OpenCode provided verified server-side physical confinement against symlinks, junctions, and concurrent path replacement (TOCTOU). Fixture capture `V2-005E` (`test/contract/fixtures/opencode/2.0.22/e/README.md`) observed traversal, absolute-path, symlink, and race escapes on `POST /api/experimental/fs/write`.

Re-inspection of upstream `anomalyco/opencode` `dev` on 2026-12-01 (`packages/protocol/src/groups/fs.ts` and `packages/core/src/filesystem.ts:216-221`) confirmed that:

1. `GET /api/fs/read/*` enforces host realpath symlink containment on local server placements.
2. `POST /api/experimental/fs/write` still writes directly to `path.resolve(location.directory, input.path)` and explicitly documents `"Unlike read, the target is not confined to the location"`.
3. Upstream still exposes no create-directory, rename, or delete endpoints.

Keeping `files.write` unconditionally disabled prevents the micro editor (#290) from saving on OpenCode—the only shipped harness today—even on owner-operated personal servers where the agent already has full filesystem access. On 2026-12-01, the product owner explicitly selected Option A with **File writes enabled by default**, while keeping `#353` deferred without shell emulation.

### Decision

1. **Opt-out experimental toggle with explicit risk disclosure.** Add **Settings → Experimental → File writes** (`cw2.settings.fileWrites`), **ON by default** (absent when on, persisted as `false` when turned off). Its subtitle explicitly warns that OpenCode does not enforce remote physical symlink or TOCTOU confinement, and CodeWalk never claims server-side physical confinement.
2. **Existing text files only; no shell emulation.** Only existing, complete, non-binary, UTF-8 project files up to 64 KiB may be edited and saved. File creation, folder creation, rename, and delete remain out of scope (#353 deferred until official endpoints or host workspace services arrive), and hidden shell/PTY emulation remains forbidden.
3. **Harness-neutral capability and write port.** Expose `FileCapabilities.write = 'files.write'` in `packages/codewalk_core` and a dedicated `ProjectFileWriter` port in `lib/shared/sessions/`, keeping `ProjectFiles` strictly read-only. OpenCode advertises `files.write` as `Support.experimental`, verified only for compatible v2 servers (`OpenCodeCompatibility.supportsV2`). Harnesses omitting `files.write` remain cleanly read-only with no editing controls.
4. **Six-step client guard sequence in `OpenCodeProjectFileWriter`.** Every write runs directly over HTTP (never queued or replayed through the prompt outbox) and must pass all six checks in order:
   - Validate UTF-8 payload size (`<= 65536` bytes), non-empty project root, and lexical relative path via `openCodeRelativeSegments` (including Windows drive, stream, and trailing dot/space checks).
   - Verify the owning server profile binding, session lease, and project root before sending.
   - Run a confined pre-check via `GET /api/fs/read/*?location[directory]=<root>` (`maxBytes: 65536`). Missing files, oversized files, and symlinks escaping the project root fail closed here before any `POST`. Compare the returned bytes against the opened baseline and encoded payload: skip `POST` and reconcile if the server already holds the exact target bytes; surface a `conflict` failure (with explicit Reload / Save anyway actions) if the file changed externally.
   - Re-verify the owning server binding, lease, and project root immediately before sending.
   - Send `POST /api/experimental/fs/write?location[directory]=<root>&path=<relative>` with raw `application/octet-stream` bytes (20 s deadline, 64 KiB response cap).
   - Accept only HTTP 200 JSON whose echoed `location.directory` matches `root` and whose `data.path` resolves lexically inside `root` to the exact requested relative path; otherwise fail closed as `untrusted` (never issuing another write and never claiming realpath verification).
5. **Rollback / flag.** Turning **Settings → Experimental → File writes** OFF immediately disables editing and saving across all open tabs and returns the Files browser to read-only mode.

### Rationale

- Users operating their own paired OpenCode servers can edit and save project text files immediately in the micro editor while retaining an honest, one-toggle kill switch.
- Requiring a confined `GET /api/fs/read/*` pre-check before every `POST` prevents accidental creation of new paths and blocks static traversal and symlink targets that escape the project root, without hiding the remaining TOCTOU window.
- Keeping `ProjectFileWriter` separate from `ProjectFiles` preserves read-only invariants for image loaders and harnesses without write support.

### Consequences

- ✅ Existing project text files (<= 64 KiB) can be edited and saved in CodeWalk 2 on OpenCode (desktop, mobile, and Web) with undo/redo, line-ending preservation, optional autosave, and conflict detection.
- ✅ Harness diversity and ADR-058 remain intact: no wire types above `packages/harness_*` and honest read-only fallback on harnesses without `files.write`.
- ✅ Zero hidden shell emulation; `#353` stays cleanly deferred until upstream or host workspace services exist.
- ⚠️ Residual risk (accepted by owner): a concurrent symlink swap on the remote host between the confined `GET` pre-check and `POST /api/experimental/fs/write` (TOCTOU) can still write outside the project root, and the server's echoed `data.path` can remain lexically inside the root. The Settings toggle states this explicitly.
- ❌ Amends `v2-plan.md` §5.12's default-off and unconditional unavailability clauses for OpenCode file writes.

### Key Files

- `packages/codewalk_core/lib/src/capabilities.dart` (`FileCapabilities.write`).
- `packages/harness_opencode/lib/src/file_capabilities.dart`, `project_file_writer.dart`.
- `lib/shared/sessions/session_project_files.dart` (`ProjectFileWriter`, `ProjectFileWriterRelay`, `ProjectFileWriterCache`), `lib/platform/sessions/opencode_project_files.dart`.
- `lib/app/app_preferences_controller.dart`, `lib/features/settings/experimental_settings_page.dart`, `lib/features/settings/settings_shell_page.dart`.
- `lib/features/files/project_file_text.dart`, `project_file_editor_controller.dart`, `project_file_editor.dart`, `project_files_page.dart`.
- Regression tests in `packages/codewalk_core/test/`, `packages/harness_opencode/test/`, `test/v2/platform/`, `test/v2/files/`, and `test/v2/settings/`.

## ADR-068: File-Type Logos from `simple_icons` Beside Material Symbols (2026-12-11)

**Status**: Accepted (scoped exception to ADR-012 and ADR-045)

**Related**: ADR-012 (Material Symbols migration), ADR-045 (refined visual layer). Issues #586 and #592; ROADMAP #602 group 6.

### Context

ADR-012 made Material Symbols (`material_symbols_icons`) the app's icon set, and ADR-045 states that Material Symbols "remain the only icon vocabulary". Issues #586 and #592 (owner request of 2026-12-07, roadmap #602 group 6) ask for a different icon per file type in the file manager, as CodeWalk v1 had, and the same icon on a tool row that reads, edits or writes a file of a known type. Material Symbols has no brand or language logos (Dart, Rust, Python, Docker, ...).

### Decision

1. **One package, one purpose.** Add the pure-font package `simple_icons` (`^16.23.0`, pub.dev) only for file-type and brand logos.
2. **One mapping.** `lib/shared/rendering/file_type_icon.dart` (`fileTypeIcon(path)`: known file name first, then extension, `null` for unknown types) is the only place that may reference `SimpleIcons`.
3. **Material Symbols everywhere else.** Logos are monochrome and inherit the theme color. Generic kinds (image, PDF, archive, audio, video, table, font) and every other icon in the app stay Material Symbols; unknown types keep the generic Material Symbols icon.
4. **Build safety.** Every icon is a constant `IconData`, so icon tree shaking keeps working; the package adds no native plugin and no platform registrant. Every use is a named constant (`SimpleIcons.dart`), never `SimpleIcons.values`, the map of every icon, which would defeat the tree shaking.

**Amendment (2026-12-23, owner decision; issue #662).** Amends items 1 to 3: the package also draws the logo of each service in the provider quotas (context details and Settings > Provider quotas), in the color of its name. `lib/features/quotas/provider_quota_brand.dart` is the second and only other place that may reference `SimpleIcons`, keyed by `QuotaProvider`, never by harness, with named constants as in item 4. The package has no OpenAI mark, so Codex's is a Dart `Path` in the same file, converted from Lobe Icons (MIT, credited in `NOTICE`), with no new dependency; simple-icons' older OpenAI drawing is not used, since OpenAI asks not to use its old Blossom. The marks only label a service. Fallbacks if an owner objects: `SimpleIcons.claude` for Claude Code, and no logo for Codex.

### Rationale

- Material Symbols cannot draw language or brand logos, so a second source is the only way to meet #586 and #592.
- Confining `SimpleIcons` to one mapping keeps the exception small, reviewable and easy to remove.
- Monochrome logos that inherit the theme color sit beside Material Symbols without breaking the visual language.

### Consequences

- ✅ The file manager and tool rows show a recognizable logo for known file types, as CodeWalk v1 did.
- ✅ A new file type is added in the mapping file only.
- ✅ Icon tree shaking keeps working; no native plugin or platform registrant is added.
- ⚠️ ADR-012 stays in force for the app's own iconography; this ADR is a scoped exception for third-party file-type logos only.
- ⚠️ Rollback: remove the package and let the mapping return `null`, which restores the generic icon everywhere.
- ❌ The app now depends on a second icon package.

### Key Files

- `lib/shared/rendering/file_type_icon.dart` (`fileTypeIcon(path)`).
- `lib/features/quotas/provider_quota_brand.dart` (`ProviderQuotaLogo`, `providerQuotaColor`; amendment 2026-12-23).
- `pubspec.yaml` (`simple_icons`).
- `test/v2/shared/file_type_icon_test.dart`.

## ADR-069: Local Speech-to-Text on Linux and Windows with sherpa-onnx and Parakeet (2026-12-15)

**Status**: Accepted

**Related**: ADR-063 (voice), #307 (voice umbrella), #625, #546 and #634 (dictation in the composer), #478 (Windows microphone plugin).

### Context

Dictation uses the platform recognizer through `speech_to_text` (`NativeSpeechDictation`), which exists on Android, iOS, macOS and the Web only. On Linux and Windows the mic shows disabled. The owner chose (2026-12-15, #625 option B) a local model the user downloads on demand, with Linux dictation, Windows included without testing on Windows hardware, and no suggestion on the other platforms yet.

### Decision

1. **Runtime.** `sherpa_onnx` (pinned `2.0.4`) with an offline NeMo transducer (`modelType: 'nemo_transducer'`), decoding once when the user stops; no words while speaking in this slice.
2. **Model.** Parakeet TDT 0.6B v3 int8 from the k2-fsa `asr-models` release, one `tar.bz2` of 488,251,891 bytes pinned by SHA-256 `a2bc508667e1016024d4a335627c1f3d866a0b9e70a2279fed299b18e756e3d1`. It is never bundled: Settings > Voice input downloads it on request, verifies the digest before extracting, extracts in an isolate with a guard against paths leaving the target, stages in `<id>.partial` and renames atomically; cancel and remove are offered. Its CC-BY-4.0 attribution (NVIDIA) shows in that section.
3. **Capture.** Linux runs the first of `pw-record`, `parecord` or `arecord` that delivers audio within 3 seconds, reading raw s16le 16 kHz mono from stdout; none installed opens the section, which names them. Each dictation owns its capture and stops exactly it. Windows captures through the WASAPI plugin the runner kept from v1 (`windows/runner/windows_microphone_plugin.cpp`, #478), which already resamples to 16 kHz mono s16le on an event channel; it is built in CI but not tested on Windows hardware in this change.
4. **Scope.** Linux (x64, arm64) and Windows x64 only; Android, iOS, macOS and the Web keep their native recognizer. The mic on Linux or Windows without a model opens the Voice input section instead of saying it is unavailable.
5. **Size.** The plugin ships native libraries for every platform; the Android package excludes them, since Android does not use them.

**Amendment (2026-12-16, owner decision; issue #637).** The owner asked to extend the local model to Android and the other feasible platforms. This supersedes items 4 (scope) and 5 (Android library exclusions):

- **Scope and fallback.** The local model is now optional on Android and macOS. `ChoosingSpeechDictation` chooses the recognizer at each mic tap: the platform recognizer (`speech_to_text`) serves until the user downloads the model in **Settings > Voice input**, and again after removal. Linux and Windows keep their existing behavior. iOS is not shipped yet; the Web keeps the browser recognizer.
- **Capture.** Android and macOS use only the platform halves of the `record` plugin, called directly through `RecordPlatform`: `record_android` 2.3.0, `record_macos` 2.1.1 and `record_platform_interface` 2.2.0, all pinned. The umbrella `record` package was rejected because it adds native plugins to Linux and Windows, which already handle their own capture. Hand-written Kotlin and Swift capture were rejected because neither could be compiled or tested on the development host. If the device adjusts the sample rate, capture reports the actual rate and sherpa-onnx resamples the audio.
- **Android memory and package size.** Android unloads the model one minute after dictation; it holds about 1 GB while loaded. Phones reporting less than 5,000,000 kB in `/proc/meminfo` (roughly the threshold for phones sold with 6 GB of RAM) are not offered the download. The Android package includes `libonnxruntime.so` and `libsherpa-onnx-c-api.so` (about 29 MB uncompressed on arm64). `libsherpa-onnx-cxx-api.so` stays excluded because Dart never calls it.
- **Recording that breaks off.** Android requests audio focus, pauses for a short sound and follows a lost headset to its own microphone. On both platforms 3 seconds without audio, or a stop by the system, end the recording as broken: `record_macos` does not report a microphone that went away.
- **Device without a recognizer.** Where the platform has none and the model fits, the mic opens Settings > Voice input instead of turning off.
- **Memory order.** The engine itself orders loads, decodes and releases, so a load never starts before the last release ended and a removal waits for it; only a worker stuck past its limit can stay in memory until the app quits. A decode may take twice the length of its take, at least 2 minutes, on every platform.
- **Backup.** `files/stt/` stays out of Android's backup and device transfer, since the model alone exceeds the backup quota.
- **Consequences.** This change was not tested on a physical Android device or a Mac. Unpacking the 466 MiB archive takes minutes on a phone and temporarily needs about 2 GB of free space.
- **Rollback.** Restrict `localSttPlatform` to Linux and Windows and restore the Android `jniLibs` exclusions.

### Rationale

- One archive with a pinned digest is simpler and safer to install than several loose files, and it is the reference build sherpa-onnx itself publishes.
- Decoding once on stop keeps the first slice small; streaming can follow on the same engine.
- Shelling out to the sound server's own recorder avoids a new native audio plugin on Linux.

### Consequences

- ✅ Linux and Windows users can dictate without a cloud service once the model is downloaded.
- ⚠️ The download is about 466 MiB and the model needs about 700 MB on disk; installing needs about 2 GB free for a while (the archive, its unpacked tar and the staged files).
- ⚠️ Windows capture is untested on hardware; release notes say so.
- ⚠️ Linux needs PipeWire, PulseAudio or ALSA tools installed.
- ❌ Desktop builds grow by the plugin's native libraries (Linux about 30 MB, Windows and macOS similar); the Web build carries its unused WASM asset (about 16 MB, never loaded); Android excludes them.

## ADR-070: Local Dictation with tinyasr, Live Words and a Choice of Models (2026-12-17)

**Status**: Accepted

**Related**: #640 (decision and measurements), ADR-069 (local dictation), ADR-063 (voice), #637 (local dictation on more platforms), #639 (API recognizer), ADR-071 (amends item 5: API as a fourth explicit choice).

### Context

Parakeet v3 downloads about 466 MiB, is too memory-intensive for some Android phones and writes only when dictation stops. #640 adds a smaller local recognizer that shows words as the user speaks and keeps Parakeet available.

### Decision

1. **Runtime.** Vendor the unmodified crates.io `tinyasr` 0.1.0 crate in `third_party/tinyasr/native`, with hand-written `@Native` bindings. A Dart build hook runs Cargo with Rust pinned by `rust-toolchain.toml` for Android arm64, Linux x64/arm64, Windows x64 and macOS arm64. Those source builds now need Rust; other targets get no tinyasr library.
2. **Models.** Download one recognizer file per language group plus Silero VAD from `raw.githubusercontent.com`, pinned to the library's commit, with size and SHA-256 for each file. Update the library and models together; the commit is part of the install folder name. tinyasr is recommended; Parakeet v3 keeps its ID, files and digest and remains the more accurate option.
3. **Language and live words.** Use one language per dictation and validate its code before starting: an unknown code would enable every language. On each event, replace the live text with committed words plus the latest partial. Stopping returns the final text, with the engine-added `...` removed when the last sentence is unfinished.
4. **Worker and memory.** Both engines use `LocalSttEngine` / `SttTake` and the shared `SttWorker` isolate implementation. It orders loads, requests and releases so a model is freed before its replacement loads. Keep one audio push in flight; audio arriving meanwhile joins the next push. tinyasr uses two threads, and never the library's `low_cpu`. Android frees the model one minute after dictation. Only Parakeet keeps a memory gate.
5. **Recognizer choice.** Settings > Voice input offers one explicit choice: system recognizer, tinyasr or Parakeet. An installed Parakeet stays in use after the update. Otherwise tinyasr is the default where it knows one of the device's languages (owner, 2026-12-17), and the first tap on the mic, not the app's start, downloads that language's model by itself, with its progress around the mic. A missing Parakeet opens that page; a missing model never sends audio to another recognizer. #639 adds its API as another choice. The choice and the language are kept under `cw2.settings.voiceInput`; a finished download becomes the choice.
6. **License.** The library and models are GPL-3.0-or-later, compatible with the app's AGPL-3.0 license and outside the separate commercial grant. The owner accepted this on 2026-12-17; `LICENSE-COMMERCIAL.md` excludes third-party components. Credit YODAS v3 (CC BY 3.0) and Silero VAD (MIT).
7. **Verification.** `verify_v2_artifacts.py` checks for the library, its target architecture and its `NativeAssetsManifest.json` entry in all five release artifacts. The release workflow transcribes a FLEURS clip with the pinned model and opens the packaged library on Linux x64/arm64, Windows x64 and macOS arm64.
8. **Dictionary.** tinyasr takes no vocabulary hints, so the user's own replacements (`cw2.settings.voiceDictionary`) are applied to the text of whichever recognizer is in use, live words included, by one wrapper around `SpeechDictation`: whole words or phrases, whatever their case, longest first, in one pass.

### Rationale

- Building from pinned source keeps prebuilt binaries out of the repository. An environment switch was rejected because Flutter filters the variables its hooks receive.
- Enabling English alongside Portuguese gave the same text in 15 of 16 prompts and used 60% more CPU on FLEURS. The library's `low_cpu` mode, first planned for Android, uses about a third less compute with the same errors in Portuguese, but it lost nearly all of one 18-second Chinese clip (14 clips: 3.1% to 14.3% character errors), so it stays off.

### Consequences

- ✅ tinyasr shows words live and used 165 MB peak memory versus 1.5 GB for Parakeet v3 in the Portuguese benchmark.
- ⚠️ Foreign words inside Portuguese are a weak spot. Overall Portuguese word error was 6.0% versus 4.9% for Parakeet v3. tinyasr has not yet run on a physical phone.
- ⚠️ Upstream changes daily without release tags; updates are manual.
- ❌ A native panic aborts the app even inside an isolate. Pinning and verifying files and testing that corrupt models are refused reduce the risk. A worker killed before freeing its model may leave its allocation until the app quits.

**Rollback.** Remove `tinyasrModels` from the catalog, leaving Parakeet and the system recognizer, then remove the tinyasr package.

**Amendment (2026-12-17).** The API recognizer of item 5 is specified in ADR-071 as a fourth explicit choice.

## ADR-071: Dictation Through a Speech-to-Text Service (2026-12-17)

**Status**: Accepted

**Related**: #639 (API recognizer), ADR-058 (capabilities), ADR-063 (voice), ADR-069 (local dictation), ADR-070 (tinyasr and the choice of models). Files: `lib/shared/voice/api_stt.dart`, `lib/platform/voice/api_speech_dictation_io.dart`, `lib/platform/voice/nvidia_asr_io.dart`, `lib/features/settings/voice_api_section.dart`.

### Context

Dictation had the system recognizer and the local models of ADR-063, ADR-069 and ADR-070. The owner wants the three kinds side by side—system, local and hosted—and chose NVIDIA's hosted service (owner decision, 2026-12-17). #639 adds the service path without changing the existing choices.

### Decision

1. **Choice.** `SttChoice.api` is a fourth explicit choice in Settings > Voice input. No engine is ever a silent fallback for another: a missing model, a missing key or a refused request never sends audio to a different recognizer.
2. **Services.** OpenAI (`gpt-transcribe`, since the older transcription models shut down on 2027-02-26), Groq (`whisper-large-v3-turbo`), NVIDIA hosted, and the user's own OpenAI-compatible server (address and model editable, key optional). Fixed services cannot be pointed elsewhere.
3. **Audio.** Recorded on the device, converted to 16 kHz mono and sent once after the stop; a cancel drops the recording or the request; a silent recording is not sent.
4. **Keys and errors.** Keys live in the device's secure storage, one per service and origin, apart from Read aloud's; no redirects. The custom address follows Read aloud's rule: HTTPS, or HTTP only to this device, the local network or a tailnet. Failures carry a category and a status, never the service's text—NVIDIA's gRPC message names the account.
5. **NVIDIA transport.** NVIDIA has no hosted HTTP transcription route, only Riva over gRPC: one unary `RivaSpeechRecognition/Recognize` at `grpc.nvcf.nvidia.com` with the function id of `parakeet-1.1b-rnnt-multilingual` and language `multi`, chosen over `whisper-large-v3`, which wrote invented words for silence. It is written over `package:http2` (dart.dev) with a hand-written codec for three small messages, instead of `package:grpc`, which would add protobuf, `googleapis_auth`, `fixnum` and generated code for one call.
   *Amended on 2026-12-25 (#706):* the user picks among the hosted models. NVIDIA has no list that a key of build.nvidia.com is known to read, so the table `nvidiaSttModels` (function and language of each) comes from its model pages; models being retired or that only stream are left out. The recordings go by the unary `Recognize`; NVIDIA documents every one of these models as both streaming and offline, but only the default was in use before, so the others are untried against the hosted functions. Some of them now have an HTTP route, but not all, so gRPC stays.
6. **Gemini** (*added on 2026-12-25, #707*)**.** Dictation and Read aloud use the native `generateContent` at `generativelanguage.googleapis.com`; its OpenAI-compatible address has no audio routes. The service lists its models for a key but not which ones hear or speak, so their names decide. A 400 whose body says `API_KEY_INVALID` is a refused key: that body is read for this alone and never shown. On the free plan Google may use what is sent to improve its products, and people may read it (not in the EEA, Switzerland or the UK); the release notes say so, and the page says the text goes to Google Gemini.
7. **OpenRouter** (*added on 2026-12-25, #708*)**.** Its OpenAI-compatible audio routes, with the public catalog asked for without the key. The catalog says what each speech model takes (named voices, instructions, speed, formats), so nothing is guessed from a model's name and a request carries only that. Reading aloud needs the catalog once per run of the app.

### Rationale

- One unary call and three small protobuf messages do not justify the dependency and code generation of `package:grpc`.
- Explicit choices with fixed service endpoints keep a key from being sent to an unintended host, and status-only errors keep account details out of logs and screens.
- Refusing to send silence avoids paying for or displaying the invented words some hosted models produce.

### Consequences

- ✅ Dictation works through hosted services without a local model download.
- ⚠️ Audio leaves the device for a third party when the user picks this.
- ⚠️ The function id is NVIDIA's and can change, which then shows as a refused request.
- ⚠️ No live words; the Web and iOS stay out.
- ✅ Verified with a real NVIDIA key on 2026-12-17 (5.6 s clip in 0.6 s, 3 minutes in 3.6 s, wrong key refused), while OpenAI and Groq were checked only up to their refusal of an invalid key.

## ADR-072: Codex over SSH, Straight from the App (2026-12-17)

**Status**: Accepted (product owner decision)

**Related**: ADR-058 (harness-neutral architecture; amends D01 and D02 for Codex only), ADR-059 (default-on Allow all), ADR-061 (reserved CodeWalk Host and CHP), #246 (Claude Code recordings), #265 (final CHP schema); `v2-plan.md` D01, D02, §3.3, §6.12, §6.13, §17.

**Amendment (2026-12-27, owner order, #745).** The approvals decision is amended in place and reads as current truth; the rest stands. One switch replaces Allow all and the separate, confirmed Unrestricted: nothing is asked and there is no sandbox, also with the app closed. The access belongs to the thread on the server, so a terminal on the same conversation gets it too; that is why it is written only when this device sends, picks Plan or changes its switch, or to give back what it lifted, never by merely looking. It fails closed, in one place: `CodexUnrestricted.act` decides right where the call leaves, on the client that carries it and only while the conversation is read on it, so no answer from before a reconnect counts. With Ask or Plan wanted, nothing is sent unless the thread is known not to be at full access, and Plan restricts the thread before the mode changes, since Codex starts queued messages and goal turns by itself. Checked in the source of `openai/codex` at `rust-v0.166.0` and `rust-v0.173.0`: `ThreadSettingsUpdateParams` (for subsequent turns; `sandboxPolicy` and `permissions` exclude each other; a change that a requirement forbids is refused as an invalid request), and `ConfigRequirements.allowedApprovalPolicies` and `allowedSandboxModes`. Plan mode is instructions only in Codex, not a sandbox, so it keeps the user's own access; `thread/resume` and `thread/settings/updated` both carry `collaborationMode`, a Codex without `collaborationMode/list` or without Plan in it has only the default mode, and where Plan exists and nothing tells the mode the thread is restricted and the user answers: CodeWalk answers only in a mode it knows is not Plan. `CollaborationMode` needs a model (`Settings.model` is a plain string), so a mode picked while none is known is refused. `CodexSessions` owns the last known settings of each thread, by a read, a notification or an accepted change; `thread/read` of a thread nobody wrote in tells neither mode nor access, so a change that another client made to one while this device was offline stays unseen until the server tells it. For the same reason CodeWalk answers no request by itself in Plan. Risk: a prompt injection or a mistake acts unchecked on the whole server account. Rollback: `CodexSlot.wantsUnrestricted` returning null leaves every thread as it is and the app's own answers remain; threads already changed go back when their switch is turned off.

### Context

Codex CLI has a native app-server (JSON-RPC) served by a shared daemon on a Unix socket on the user's machine. D01 and D02 planned a CodeWalk Host, a TypeScript program, to translate every non-OpenCode harness, including Codex, in v2.1. The owner wants no CodeWalk program installed, updated and supervised on the server.

### Decision

1. **Package and transport.** A new Dart package `packages/harness_codex` speaks the app-server JSON-RPC over WebSocket frames inside an SSH channel that the app opens with `dartssh2` (4.5.0, MIT). One SSH connection per server, several channels.
2. **Connect sequence.** On connect, run `codex app-server daemon start` in a login shell — idempotent, and its JSON gives `socketPath` and `appServerVersion` — then open `socketPath` with `forwardLocalUnix`. Fallback: the official `codex app-server proxy` over an exec channel.
3. **SSH credentials.** The host key is verified and stored: ask when unknown, refuse when changed. A password or a private key lives in secure storage.
4. **Version policy.** Minimum Codex 0.166.0, no maximum; a missing method hides its feature. Not available on the Web (a browser has no SSH), with the reason shown.
5. **Approvals.** "Allow all" starts on for Codex as for OpenCode (ADR-059) and sets the threads this device sends to, except in Plan mode, to `approvalPolicy: never` with `dangerFullAccess` through `thread/settings/update`; what is still asked it answers with the one-time `accept`. Off restores the access from before.
6. **Scope of the amendment.** D01 and D02 are amended for Codex only. The Host stays the plan for Claude Code and the others, for push, and for approvals while no app is open. Codex ships without waiting for the Claude Code recordings (#246) nor the final CHP schema (#265). Codex data is mapped to the same canonical model and capabilities (ADR-058 unchanged): widgets never see the harness name, and what a harness lacks is hidden, not shown disabled.

### Rationale

- Alternatives rejected:
  - **CodeWalk Host first:** a program to install and update on every server, which the owner does not want there.
  - **Small bridge program:** kept in reserve if SSH proves unfit on mobile.
  - **Codex's own TCP listener:** a second server that does not share the daemon's live sessions, unauthenticated or token over the plain network.
  - **Public tunnel such as OpenTunnel:** a public URL without authentication, and TCP only, so it still needs a bridge.
- SSH is already the user's access to the machine; one SSH connection carries the daemon's Unix socket unchanged, so Codex's own daemon and sessions are shared without a translator process.
- Evidence (observed 2026-12-17, Codex 0.166, 0.173 and 0.178) from one machine to another: SSH connect in 0.9 s, direct socket in 0.46 s, proxy in 0.5 s; an approval answered from a second channel; 4.4 MB read in 1.6 s; SSH dropped mid-turn and resumed in 1.7 s with the turn finished; unknown host refused.

### Consequences

- ✅ Codex works from the app with nothing installed on the server, sharing the user's existing Codex daemon and sessions.
- ✅ Same canonical model and capability-driven UI as every harness; Codex ships without waiting for #246 or #265.
- ⚠️ The user needs SSH access to the machine.
- ⚠️ Approvals wait while no app is open.
- ⚠️ A daemon restart loses a pending approval and interrupts its turn.
- ⚠️ app-server methods are partly experimental and change between versions.
- Still to prove: SSH on Android, password login, bad mobile networks, sleep and resume, `codex` found by a non-interactive shell, macOS and Windows servers.
- ❌ Not available on the Web, where the browser has no SSH; the screen shows why.
- **Rollback:** the harness kind is not selectable until enabled; disabling it again hides Codex servers without touching OpenCode.

## ADR-073: Claude Code over SSH, Straight from the App (2026-12-18)

**Status**: Accepted (product owner decision, option A)

**Related**: ADR-058 (harness-neutral architecture), ADR-059 (default-on Allow all), ADR-061 (reserved CodeWalk Host and CHP), ADR-072 (Codex over SSH), #337 (Claude Code adapter), #246 (Claude Code recordings), #265 (final CHP); `v2-plan.md` D01, D02, D13, §6.12, §6.13, §7, §11.2, §17.

**Amendment (2026-12-18).** Decisions 2 and 5 are amended in place and read as current truth; the rest stands.

- **Continue in a copy.** It no longer runs the CLI with `--fork-session`: CodeWalk copies the transcript the way the official Agent SDK's fork does (new session id, fresh UUIDs, the conversation up to the chosen message, a custom title entry, written with `umask 077` and exclusive create, never overwriting), with no CLI process and no model call; the app localizes the copy's title. It also copies the source session's uploaded attachments into the copy's private uploads folder, rewrites their paths in the copied transcript, and removes the copy if that fails. Code: `packages/harness_claude/lib/src/claude_fork*.dart`.
- **Watchdog.** Beside each detached run, a small `sh` watcher, detached the same way as the run, ends the run with TERM when both its input and output files are unchanged for 24 hours by default (`CODEWALK_CLAUDE_WATCHDOG_MINUTES`, polled every 60 s) and exits with the run. It is the only CodeWalk process left on the server besides the CLI's own, an explicit exception to "nothing of CodeWalk left running". Code: `packages/harness_claude/lib/src/claude_scripts.dart`.
- **Login-shell lookup.** Scripts run under `sh -c`, never a login shell, with one exception: to locate the `claude` binary, the probe runs `command -v claude` in the user's login shell (`$SHELL -lc`), then `bash -lc`, then `sh -c` with the common install directories added to PATH; nothing else runs in a login shell.
- **Task tools.** The launch environment adds `CLAUDE_CODE_ENABLE_TODO_TOOLS=1` so the CLI's TaskCreate/TaskUpdate tools feed the conversation's task list (TodoWrite is unavailable in `-p`).
- **Detaching.** Whether logind kills user processes is read from logind's Manager property `KillUserProcesses` (`loginctl show-user` has no such property). Runs started with `systemd-run --user` receive the SSH session's `CLAUDE_CONFIG_DIR`, `PATH`, `ANTHROPIC_*` and `CLAUDE_CODE_*` variables and proxy settings, so they use the configuration and login the probe saw.
- **Usage.** Limits stay hidden until Claude Code is seen emitting a rate-limit event (against the mock a 429 produced only `api_retry`); cost is an estimate, the per-turn change of the CLI's cumulative `total_cost_usd`.
- **Undo.** Superseded by the 2026-12-25 amendment (#724). Undo restored files only (rewind of files); the conversation stayed and there was no redo.

**Amendment (2026-12-19, owner decision).** Decision 6 is amended in place and reads as current truth; the rest stands.

- **Project trust.** The app no longer asks to trust a project before the first run: the per-device trust state and trust dialog were removed, and sending starts the run directly, as on Codex and OpenCode servers. `-p` skips Claude Code's own trust dialog, so project hooks and settings apply as soon as a run starts. Before a run starts, CodeWalk resolves the project directory on the server over SFTP (canonical, absolute, an existing directory); when it is missing, the message is refused before any run starts and the draft is kept. This applies when no run is live; a message whose earlier attempt may already have reached Claude stays unconfirmed rather than being marked as not sent.

**Amendment (2026-12-19, owner decision).** Decisions 7 and 8 are amended in place and read as current truth; the rest stands.

- **Default permission mode.** A new Claude Code conversation starts in the Auto permission mode when the chosen model supports it, otherwise Ask; a mode picked by hand is kept. CodeWalk's Allow all (ADR-059) is unchanged and stays a separate local policy.
- **Kept model catalog.** The app keeps, per saved server and Claude Code version, the model catalog the last run's `initialize` reported — only model value, display name, effort support and levels, and Auto support; never commands, agents, skills or descriptions — so a new conversation can choose a model before its first message. With nothing kept, no model list is shown until a run reports one.

**Amendment (2026-12-20, owner decision).** The Usage bullet of the 2026-12-18 amendment is superseded; the rest stands.

- **Usage.** Limits no longer stay hidden until Claude Code emits a rate-limit event: CodeWalk reads the account limits by running the server's own Claude Code `/usage` (2027-01-01, #779: now `get_usage`, see the ADR-066 amendment) over the same SSH connection (the same reading OpenCode servers already use, ADR-066 provider quota), with Claude's own command constant in `packages/harness_claude` (`claude_usage.dart`); when it cannot read them nothing is shown. Risk: the print-mode output is undocumented and may change; rollback is the quota source returning no quota.
- **Goals.** A goal's met or active status is read from the transcript's `goal_status` attachment (`met: true` → complete; `met: false` with a reason stays active), live at turn end and on reopening. A typed `/goal <objective>` is tracked like the Goal control; `/goal clear|pause|resume` are not objectives; a queued `/goal` cancelled before it starts restores the previous goal; objectives are stored redacted.
- **Title.** The session title comes from the transcript or listing, or from the name another `claude` process gave it, never the "Claude Code" placeholder.
- **Project icons.** Claude Code and Codex servers reached over SSH read an optional `favicon.png` (root, `public/`, `web/`; PNG ≤48 KB; ≤256 KB total output; no symlinks; skipped while disconnected) through a shared reader in `packages/codewalk_ssh`; the canonical field is `ProjectInfo.icon`; no new capability (a missing icon keeps the folder glyph).
- **Terminal.** The SSH terminal had a decoder bug with `Uint8List` streams; fixed, no decision change.

**Amendment (2026-12-23).** Decision 3 is amended in place and reads as current truth; the rest stands.

- **Lock owner.** Creating the lock folder no longer proves ownership: the `mkdir` of uutils (Ubuntu's coreutils since 25.10) looks first and takes a lost race for success, so two processes could both hold the lock. The launch, write and transcript-change scripts share the rule. Code: `claim` in `packages/harness_claude/lib/src/claude_scripts.dart`.

**Amendment (2026-12-25, owner decision, #719).** The approvals decision is amended in place and reads as current truth; the rest stands. With Allow all on, runs use Claude Code's `bypassPermissions` mode, so nothing is asked with the app closed or by sub-agents, and its Auto-mode classifier no longer reviews actions. Rationale: the owner wants the switch to mean that nothing is asked. Risk: a prompt injection or a mistake acts unchecked, as with `--dangerously-skip-permissions`; the switch, the Plan mode and the refusal for root and by managed settings remain. Rollback: `ClaudeSessions.skipPermissions` returning false restores the app's own answers.

**Amendment (2026-12-25, #724).** The Undo bullet of the 2026-12-18 amendment is superseded; the rest stands. Undo restores the files and takes the message, with what follows it, out of the conversation; Redo returns the conversation, not the files, until the next message. The app first confirms it, and does nothing without that confirmation. The cut is kept only in the app: the next message relaunches the run with `--resume-session-at`, so CodeWalk never edits the transcript, where Claude Code keeps the old branch. Rationale: a conversation that still holds what was undone misleads the agent, and OpenCode and Codex already cut it. Alternatives: a copy of the conversation up to the message (a second conversation for each undo) and rewriting the transcript (it belongs to Claude Code). Risk: the option is documented for the Agent SDK only; if it goes, the launch fails and the message is reported as not sent. Rollback: `ClaudeTurnPort` without the cut restores the files alone, as before. Code: `packages/harness_claude/lib/src/claude_session_cut.dart`.

### Context

Claude Code has no shared daemon with a structured protocol. `claude --bg` sessions can only be attached to from a terminal, and Remote Control has no public protocol. The official programmable surface is `claude -p --input-format stream-json --output-format stream-json`, the protocol the Agent SDK speaks over stdio. D01 and D02 planned the CodeWalk Host for Claude Code. The Host is not built: `packages/harness_host` is a placeholder and #322–#332 are open. As with Codex, the owner wants no CodeWalk program to install, update or supervise on the server.

### Decision

1. **Package and transport.** A new Dart package, `packages/harness_claude`, connects directly over SSH. Extract the shared transport into `packages/codewalk_ssh` from `packages/harness_codex`; Codex behavior stays the same.
2. **Runs.** Use one detached, unmodified `claude -p` stream-json process per active session, beside one small `sh` watchdog per run. Send the fixed POSIX `sh` launcher as the SSH exec command `sh -c '<script>' sh <args...>` with validated arguments. Under `${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/claude/<session>/<run>/` (`umask 077`), keep an input FIFO held open, an append-only `out.jsonl`, `err.log` and `meta`. Always pass `--verbose --include-partial-messages --replay-user-messages --permission-prompt-tool stdio --permission-mode <mode>` and either `--session-id` or `--resume`. Set `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING=true` and `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`. Never use `--bare`: it ignores the claude.ai login. Detach with `setsid nohup` on Linux, `systemd-run --user` where logind's Manager property `KillUserProcesses` is set (passing the session's `CLAUDE_CONFIG_DIR`, `PATH`, `ANTHROPIC_*`, `CLAUDE_CODE_*` and proxy variables), or Perl `setsid` on macOS. Windows servers are unsupported.
3. **Input.** Write whole lines only. A detached writer stages each write on the server, checks its length and copies it into the FIFO under a portable lock (macOS has no `flock`): `mkdir` is only the first gate, and the owner is the process that creates the lock's pid file with the shell's noclobber (`set -C`). Answers use compare-and-set so only one answer per request reaches the process.
4. **Replay.** The cursor is a run ID and a byte offset. A changed run ID, shorter file or missing file triggers a resync: read a transcript page and send a fresh `initialize` to recover pending requests. Bound retention through rotation and pruning.
5. **Ownership.** Allow one writer per session. Check `claude agents --json --all` before each launch and attach, and while a run is active. Sessions held by a process CodeWalk did not start are read-only, with "Continue in a copy" (a transcript copy with its uploaded attachments copied and their paths rewritten; see the 2026-12-18 amendment). CodeWalk re-attaches live to its own runs; a session started in a terminal that no process holds any more is resumed here on send.
6. **Project trust.** CodeWalk does not ask to trust a project; sending starts the run directly, as on Codex and OpenCode servers (owner decision, 2026-12-19). `-p` skips Claude Code's own trust dialog, so project hooks and settings apply as soon as a run starts. Before a run starts, CodeWalk resolves the project directory on the server over SFTP (canonical, absolute, an existing directory); when it is missing, the message is refused before any run starts and the draft is kept. This applies when no run is live; a message whose earlier attempt may already have reached Claude stays unconfirmed rather than being marked as not sent. Reading history never starts a run.
7. **Approvals.** "Allow all" starts on (ADR-059) and puts the runs this device starts or writes to in `bypassPermissions`, except in Plan mode; what is still asked it answers one request at a time while a client is attached. It never answers questions or plan approvals and writes no persistent rules. A rule or a mode Claude Code suggests with a request is sent back only when the person picks it (2026-12-25, #723). A new conversation's permission mode is Auto when the chosen model supports it, otherwise Ask; a mode picked by hand is kept, and Allow all stays a separate local policy (owner decision, 2026-12-19).
8. **Version policy.** Minimum Claude Code 2.1.322. Recordings of 2.1.322 and 2.1.350 show the same message kinds. Model, effort, auto mode and the command, agent and skill catalogs follow `initialize`; the app keeps, per saved server and Claude Code version, only the model value, display name, effort support and levels and Auto support from the last run's catalog, never commands, agents, skills or descriptions, so a new conversation can choose a model before its first message, and shows no list until a run reports one (owner decision, 2026-12-19); the remaining session capabilities are fixed by the adapter (the `initialize` capability list is parsed but does not gate features), and a capability the adapter does not offer hides its feature. The Web is excluded because a browser has no SSH; the app shows why.
9. **Scope of the amendment.** D01, D02, D13, §6.12, §6.13 and §11.2 change for Claude Code only. Waive §6.12 conditions 1 (official server) and 3 (shared live sessions). Condition 4 holds through the run-ID cursor, gap and truncation detection, resync and version-pinned recordings. Condition 5 holds by excluding the Web. For Claude Code, G1 and G2 are met through the #246 recordings: mock-backed recordings now, with a signed-in capture before GA. G3 and G4 stay unchanged. G5 (#265) is not a prerequisite because the direct adapter speaks no CHP. The Host stays the plan for push, approvals while no app is open, the Web and the other harnesses.

### Rationale

- **Host first** requires an installed, supervised program and the Host is not built. **Foreground stdio over SSH** loses the turn and pending requests when the connection drops.
- **`--bg` or Remote Control** offer no public structured interface. **The Agent SDK in a small bridge** still requires an installed program.
- Observed on 2026-12-17 and 2026-12-18 with CLI 2.1.322 and 2.1.350 and a mock Messages API: a detached process runs without a client and another client can take over. A repeated `initialize` lists pending permission requests. Duplicate answers are ignored, and a UUID that already ran does not run again, even after `--resume`. A partial input line exits the process. On Ubuntu, both `setsid nohup` and `systemd-run --user` survive SSH logout.

### Consequences

- ✅ Claude Code works from the app without installing CodeWalk on the server. It uses the user's own sessions and login.
- ✅ Same canonical model and capability-driven UI as the other harnesses (ADR-058).
- ⚠️ Approvals wait while no app is open, and there is no push.
- ⚠️ Each active session uses one `claude` process on the server. Idle processes are evicted.
- ⚠️ Transcripts are an internal format that can change between versions. Read them as the official SDK does, tolerate unknown entries and keep recordings per version.
- ⚠️ Still to prove: Android on mobile networks and macOS servers.
- ❌ No Web support. Windows servers are unsupported.
- **Rollback:** the harness kind is not selectable until enabled. Disabling it hides Claude Code servers without touching OpenCode or Codex.

## ADR-074: Antigravity CLI over SSH, Straight from the App (2026-12-21)

**Status**: Accepted (product owner decisions Q1=A, Q2=B extended, Q3=A, 2026-12-21)

**Related**: ADR-058 (harness-neutral architecture), ADR-059 (default-on Allow all), ADR-061 (reserved CodeWalk Host and CHP), ADR-066 (provider quotas), ADR-072 (Codex over SSH), ADR-073 (Claude Code over SSH), #566 (Gemini quota), #643 (Antigravity CLI (agy) over SSH: new harness adapter); `v2-plan.md` D01, D02, D13, §6.12, §7, §17.

**Amendment (2026-12-23).** Decision 3 is amended in place to match the shipped lock and reads as current truth; the rest stands. The `mkdir` of uutils (Ubuntu's coreutils since 25.10) tells more than one process that it created the folder, so the folder alone does not name the owner. Code: `claim` in `packages/harness_antigravity/lib/src/antigravity_scripts_runs.dart`.

**Amendment (2026-12-27, owner order, #745).** Decisions 8 and 13 are amended in place and read as current truth; the rest stands. `--dangerously-skip-permissions`, excluded until now, is what Allow all starts `agy acp` with. Sources: `agy acp --help` (1.6.4), Google's ACP page (add it to the `args` "to skip prompts entirely") and permissions page (deny and ask rules keep precedence), and `agy changelog`: since 1.6.3 it no longer wins over admin controls at startup, so older versions keep asking; it skips only tool prompts, and a plan still waits for review. Not run against a real session, so Plan mode does without the flag, and where the `agy` process ends at start the run starts again without it; an error of a live one is not taken for that. Rationale: the owner wants the switch to mean that nothing is asked, as in Claude Code (#719). Risk: a prompt injection or a mistake acts unchecked; Google advises it only in a sandboxed or disposable environment. Replacing an idle run between turns also ends what it left running in the background. Rollback: `AntigravitySessions.skipPermissions` returning false starts every run with requests, and replaces those that do not ask before their next message.

### Context

Google's Antigravity CLI (`agy`) has no shared daemon CodeWalk can use. `agy server` (1.6.0+) is an undocumented loopback HTTP daemon. `-p --output-format stream-json` automatically denies commands (`denied_actions`) with no way to ask the user. The official programmable interface is `agy acp`, the Agent Client Protocol (ACP) v1 over stdio using JSON-RPC 2.0. Editors use the same interface; the ACP registry runs `agy acp --process-per-session`. The CodeWalk Host is not built. As with Codex and Claude Code, the owner wants nothing of CodeWalk installed on the server.

### Decision

1. **Package and transport.** A new Dart package, `packages/harness_antigravity`, depends only on `codewalk_core` and `codewalk_ssh` and speaks ACP v1 to `agy acp` over SSH. No preliminary refactor of `codewalk_ssh` or `harness_claude`. Never use `-p` or stream-json for conversations, or `agy server`.
2. **Runs.** Start one detached, unmodified `agy acp` process and one small `sh` watchdog per active session. Send the fixed POSIX `sh` launcher as `sh -c '<script>' sh <args...>` with validated arguments. Under `${XDG_STATE_HOME:-$HOME/.local/state}/codewalk/antigravity/<session>/<run>/` (`umask 077`), keep an input FIFO held open for reading and writing by the run (`exec 3<>`), append-only `out.jsonl`, input journal `in.jsonl`, `err.log` and `meta`. As in ADR-073, detach with `systemd-run --user` when logind's Manager property `KillUserProcesses` is set and lingering is enabled, otherwise `setsid nohup`, then Perl `setsid` on macOS.

   Forward the SSH session's real `SSH_CONNECTION`, `PATH`, `HOME`, proxy variables and any `GEMINI_*`, `GOOGLE_*` and `AGY_*` variables to `systemd-run`. Without `SSH_CONNECTION`, we observed `agy` keep its login in the desktop keyring and fail every session call with -32000 "Authentication required". CodeWalk never invents `SSH_CONNECTION` or sets `AGY_CLI_FORCE_FILE_TOKEN_STORAGE` itself: the latter changes the token backend and users have reported races between keyring and file storage. Locate `agy` as in ADR-073: try `$SHELL -lc`, then `bash -lc`, then `sh -c` with common install directories added to `PATH`. The usual location, `~/.local/bin`, is often missing from a non-login shell's `PATH`.

   **Amendment (2027-01-01, owner decision, #782).** The Gemini quota read through OpenCode is the only exception to "never invents `SSH_CONNECTION`" (ADR-066 amendment of 2027-01-01). It never reaches `agy acp`, nor the quota read of an Antigravity server (`lib/platform/quotas/antigravity_quota_source.dart`): over SSH there is a real one, and on this computer the conversations run without it too, so a login that only it would find is not the one they use.
3. **Input.** Stage whole JSON-RPC lines and copy them into the FIFO under a portable lock: `mkdir` is only the first gate, and the owner is the process that creates the lock's owner file with the shell's noclobber (`set -C`). Write only complete JSON objects: a single non-JSON line left the process alive but permanently unresponsive. Use compare-and-set for answers to agent requests so only one answer per request ID reaches the process. `agy` also ignores duplicate and late answers.
4. **Protocol.** Send `initialize` with `protocolVersion: 1` and `clientCapabilities.elicitation.form`, without filesystem or terminal capabilities. Reject a different protocol version in the reply. Start with `session/new`, continue with `session/resume` (no replay) and read history through `session/load` replay in a short-lived, foreground `agy acp`. Loading fired no hooks in testing. Prefer `session/set_config_option` for model, thinking level and mode. Reapply the chosen values at run start because `agy` resets the model to the account default on new and load. Omit `auto` mode: it requires sandbox support and rollout and was rejected with -32602.

   `session/cancel` ends the turn immediately as `cancelled`, even with a permission pending. A prompt during a turn steers it: we observed `end_turn` on the first prompt while the stream continued under the new one. Always filter `session/list` by `cwd`; it has no paging.

   **Amendment (2026-12-21).** When no version-matched catalog is cached, the New Chat picker uses `agy models`, which lists models without opening a conversation. Completed reads are cached per `agy` version and connection, including a non-zero exit or no parsable models; interrupted reads (timeout, transport error, signal) are retried after a short cooldown. ACP remains authoritative once the session opens. Compact (`/compact`) and Goal (`/goal <objective>`, start and start again only, no status read) are offered only while the live session advertises those commands and is writable.
5. **Cursor and replay.** The cursor is a run ID and byte offset into `out.jsonl`. A changed run ID, shorter file or missing file triggers resync from a `session/load` replay. A fresh `initialize` does not repeat pending permission requests. Recover them from requests in `out.jsonl` without a journaled answer in `in.jsonl`. Sweep only unwatched runs with no turn or approval pending, after two hours of inactivity or 64 MiB of output; prune dead run directories after seven days. Do not rotate a watched or busy run. CodeWalk does not automatically retry a persisted prompt whose delivery could not be confirmed: ACP has no durable prompt idempotency key.
6. **Ownership.** Enforce one writer per session with CodeWalk's own lock. We observed `agy` accept two processes on the same session and interleave their history on disk. CodeWalk's own unheld sessions stay writable and re-attach live; conversations held open by another `agy` process open read-only with "Continue in a copy" (`session/fork`), as amended below (while Stop and Interrupt can still end CodeWalk's own live run). Hide app and IDE conversations the CLI does not list (-32002).

   **Amendment (2026-12-21, owner choice A).** Live inspection of interactive `agy` 1.6.1 processes showed they hold `FLOCK ADVISORY WRITE` on `$HOME/.gemini/antigravity-cli/presence/<session>.lock` (while `agy acp` does not create or lock it). CodeWalk now checks `flock -s -n` on that file (trusting `$HOME` itself, and failing closed when `HOME` is unset or relative, `flock` is unavailable, or any segment below `$HOME` is a symlink, non-directory, unsearchable, or non-regular file). A conversation currently held by another `agy` process stays read-only (`runningElsewhere`, including if an idle CodeWalk run is alive) and unlocks automatically once that process exits; a closed external conversation can be adopted and resumed on first send or selection change (guarded by `antigravityOwnScript` and `antigravityLaunchScript` returning exit 9 if the lock is held).
7. **Hooks (Q3=A).** Project and user hooks (`.agents/hooks.json`, `~/.gemini/config/hooks.json`) run on every prompt. We observed SessionStart, Pre/PostInvocation, Pre/PostToolUse and Stop. As in ADR-073, CodeWalk shows no trust dialog. Disclose this on the server screen and in `BEHAVIOR.md`. Resolve the project directory over SFTP (since 2026-12-31 by one command, ADR-088 amendment) before starting a run; if missing, refuse the send and keep the draft.
8. **Approvals and questions.** `agy` offers only `allow_once` and `reject_once`. Allow all (ADR-059) starts runs with `--dangerously-skip-permissions`, except in Plan mode and before 1.6.3; the choice is recorded in the run's `meta`, and an idle run that began otherwise is replaced before the next message, never during a turn. What is still asked it answers with `allow_once`, one request at a time, while a client is attached, but not in Plan mode: Google's page on modes says that `plan` only "prepends the /plan instruction prefix" and that rules and `--dangerously-skip-permissions` take precedence in every mode, so nothing enforces it (checked 2026-12-27). It writes no persistent rule and never answers questions. `ask_question` arrives through `elicitation/create` in form mode (`oneOf` for single choice, `anyOf` for multiple choices, optional `*_other` free-text fields). Only the user can accept, decline or cancel. With no app open, a pending request waits indefinitely (observed for at least 90 s).
9. **Usage.** Read context from `usage_update` (`used`/`size`) and tokens from the prompt result's `usage`. No cost. Read both groups of account limits with the server's `agy usage --json` over the same SSH connection (ADR-066 amendment). An exhausted plan produces only agent text ("⚠ Individual quota reached … Resets in …") with `end_turn`. Show it as the agent's message.
10. **Watchdog (Q1=A).** As in ADR-073, the watcher checks every 60 s and sends TERM when both the input journal and output have stayed unchanged for 24 hours by default (`CODEWALK_AGY_WATCHDOG_MINUTES`). It exits with the run. This is an explicit exception to "nothing of CodeWalk left running".
11. **Version policy.** Minimum `agy` 1.6.1, no maximum. `agy --version` prints the bare version. Gate features strictly on `initialize`: `loadSession`, `sessionCapabilities` (resume, fork, list, close) and `promptCapabilities` (image, embeddedContext). Keep fixtures recorded with 1.6.1 in the package's tests.
12. **Platforms.** Linux servers first. Keep macOS servers disabled until Perl `setsid`, the `mkdir` lock and keychain behavior are verified. Windows servers are unsupported. Exclude the Web because a browser has no SSH.
   **Amendment (2026-12-25, #646).** `agy server` was prototyped on 1.6.4 (Linux arm64) with `tool/antigravity/agy_server_probe.py` and stays out: decisions 1 and 13 hold. It can carry a conversation: the answer to a short message in 0.7 to 0.9 s, a stream whose first frame is a full snapshot (a second one opened mid-turn too), permissions and questions as steps that wait, an answer to a permission, cancel in 50 ms and history in 10 ms. Four things decide against it:
   - ACP and the shared server do not see each other. `agy acp` loaded and continued a conversation the server held, unrefused; the server never showed that exchange and then wrote its own steps over it. Neither can be the other's fallback on one conversation, and CodeWalk's live runs, other `agy acp` clients and plain `agy` terminals would all lose messages.
   - Permission presets of one conversation are refused (`conversation-scoped permissions are not enabled`).
   - `agy server restart` cancels the turns under way after a warning, without asking, and any program of the user can run it.
   - The interface is internal and undocumented, with about 430 methods and names found only in the binary.

   Speed is no reason either: over ACP a model change took 20 ms, and the slow picker that raised the question was CodeWalk's own (#647). Reconsider when Google documents the server, or when `agy acp` refuses or joins a conversation the server holds; run the probe again then. Not tried: attachments, Goal, Compact, sub-agents, macOS, Windows, and the way through the app's SSH connection.
13. **Out of scope.** `agy server`, stream-json conversations, CodeWalk Host/CHP, undo or rewind (no ACP method), embedded terminal login and reading tokens, SQLite databases or email addresses. For sign-in, CodeWalk only explains how to run `agy` once in a terminal over SSH.
14. **Scope of the amendment.** As in ADR-073 decision 9, amend `v2-plan.md` for Antigravity only. Waive §6.12 conditions 1 (official server) and 3 (shared live sessions). Condition 4 holds through the run-ID cursor, resync and version-pinned fixtures. Condition 5 holds by excluding the Web.

### Rationale

- **Host first** requires an installed program and the Host is not built. **Foreground stdio over SSH** loses the turn when the connection drops.
- **Stream-json** cannot ask for permission. **`agy server`** has no documented interface.
- Observed on 2026-12-21 with `agy` 1.6.1 on Linux aarch64: detached `agy acp` behind a held-open FIFO survives writers closing and exits in about 100 ms on TERM. Replies echo IDs with their types preserved. A second `initialize` is idempotent.

### Consequences

- ✅ Antigravity uses the user's own login and sessions without installing CodeWalk on the server.
- ✅ Same canonical model and capability-driven UI as the other harnesses (ADR-058).
- ⚠️ Approvals wait while no app is open, and there is no push.
- ⚠️ Each active session uses one `agy` process on the server.
- ⚠️ Conversations currently open in another `agy` process (terminal/IDE) stay read-only until closed; closed conversations can be resumed directly in CodeWalk (or copied via Continue in a copy).
- ⚠️ Project and user hooks run without asking.
- ⚠️ The CLI's ACP interface can change. Keep fixtures per version.
- ❌ No Web or Windows server support. macOS servers must wait for verification.
- **Rollback:** mark the harness kind `comingSoon` in the connection options so it cannot be selected. Saved Antigravity profiles stay hidden without a migration.

## ADR-075: Session Titles Renewed by the Server, with Their Origin Kept on the Session (2026-12-23)

**Status**: Accepted (product owner decisions of 2026-12-22 and 2026-12-23)

**Related**: supersedes ADR-009; ADR-058 (harness-neutral architecture), ADR-072 (Codex over SSH), #670, #672 (action capabilities), #659 (dictation mark); `v2-plan.md` §4 invariant 3, §6.7, §7, §17. Files: `packages/codewalk_core/lib/src/session_title.dart`, `packages/harness_opencode/lib/src/session_title_mark.dart`, `lib/platform/sessions/opencode_session_titles.dart`, `lib/features/sessions/session_title_renewal.dart`.

### Context

OpenCode titles a session once, from its first message, so the title does not follow the conversation. v1 renewed it with a hidden `_title_gen` session (ADR-009), which v2 forbids, and could replace a title the user had typed. OpenCode writes a title again when `PATCH /api/session/{id}` carries an empty one, but no event or field says whether a person or the server renamed a session, metadata is replaced whole with no compare-and-set, and forks and children start with a copy of it.

### Decision

1. **Generation is the harness's.** OpenCode: `title: ""`, waited for up to 90 s on a transport of its own, never repeated, followed by one read. Codex: one `thread/sample` and `thread/name/set`. No hidden session, agent or process anywhere; a harness without its own way does not offer the action.
2. **Two capabilities.** `sessions.title.regenerate` offers "Suggest new title"; `sessions.title.origin` allows renewals by themselves. OpenCode has both, Codex the first, Claude Code and Antigravity neither.
3. **The origin lives on the session.** `metadata.codewalk.title` is `{v, session, renews, auto, previous, turns, turn, at}`. Only a create without a title sets `renews`; a rename, a suggestion or a title other than `auto` ends it for good. `session` voids inherited copies; the stamp written at the create cannot name the session and counts only on a root that is no fork. Every write reads first, replaces that one key and runs alone for its session.
4. **At most three renewals**, after the successful replies 1, 3 and 8, counted in the mark by the device that sent the run's last message, and given up after the 10th. The reply and its milestone are written as spent before the request, and given back only when it was refused or not sent, so a closed tab or a killed app never pays twice. The session is read once more after that write, and asked about only while its title is the same. A milestone whose follow-up read also fails may stay spent: the choice that costs nothing.
5. **Authorship is proven by observation.** A title is recorded as automatic only when the live view saw exactly one change without a gap: the first within 60 s of the first message, a renewed one at most 2 s before the answer to the request. A re-read on the same connection is no gap. Without the proof the title is taken as a person's and the end is written in the mark, with the title before it.
6. **No undo and no setting.** The rename dialog offers the previous title.

### Rationale

- The mark on the server makes the phone and the computer agree and survives a restart; a local record would not.
- Counting in the mark, because the server's message list does not accept a filter for finished runs in 2.0.20 and 2.0.22, and the loaded timeline is only a tail.
- Rejected: proof by a gap in the durable sequence, since a side question leaves the same gap; adopting whatever title is there after a request, since the server drops its own title when a rename lands meanwhile and still answers success.
- Observed on 2026-12-23 on disposable servers with a free model, 2.0.20 and 2.6.7: a generated title is announced within 1 ms of the answer; it took 4 to 11 s and about 500 input tokens in short conversations; a request let go stops the generation; a rename during it wins; 2.0.20 often answers with the same title; the first title came up to 11 s after a short reply, which is why it is waited for by the message's age and not by a fixed pause; a metadata write moves `time.updated` and leaves the idle and viewed times alone. After three turns the title went from "Saying hello" to "Sourdough schedule at 15C".

### Consequences

- ✅ Titles follow the conversation and a person's title is never replaced by itself, but for the residual below.
- ⚠️ Known residual, since the server names no author: a rename in another client that lands while the server writes its first title (the server then drops its own), or within about 2 s of a renewal's answer, cannot be told from the server's own title and may be renewed later. The previous title stays one tap away in Rename.
- ⚠️ A title typed in another client between our last read and the server's own read of it, an instant apart, is replaced, and is kept nowhere.
- ⚠️ A message of another device that is taken for the one of a `/` command sent here can have both devices renew; the mark still allows three milestones only.
- ⚠️ Another client's metadata written in the milliseconds between our read and our write is lost.
- ⚠️ Each generation uses the server's model; at most three by themselves for a session, and none for one that nobody continues in CodeWalk.
- ⚠️ Every doubt ends the renewals of that session: a phone locked right after the first message keeps the server's first title.
- **Rollback:** drop `sessions.title.origin` from the OpenCode adapter; the marks stay unread.
- **Later:** renewals of forks, and Codex's by themselves once their quota cost is measured.

## ADR-076: System Notifications from Observed Evidence, Behind a Neutral Port (2026-12-23)

**Status**: Accepted (orchestrator's ruling of 2026-12-23 on the plan of #309)

**Related**: ADR-058 (harness-neutral architecture), ADR-075, #309, #668 (activity of every open project), #688, #691, #331; `v2-plan.md` §4 invariant 12, §5.13, §17. Files: `lib/shared/attention/attention.dart`, `lib/features/attention/`, `lib/app/attention_controller.dart`, `lib/platform/notifications/`. ADR-017 and ADR-018 describe v1's monitor and are not touched.

### Context

A conversation can wait for the user, fail or finish while the app is behind another window or shows another conversation. Harnesses differ in what they report: OpenCode lists the pending requests and the last outcome of a session, Codex a status and an unread mark, Claude Code and Antigravity nothing of a session that is not open. Every stream reconnects, re-reads and replays, and Codex renames its requests at each connection.

### Decision

1. **Evidence, not events.** A pure tracker compares what the open views and the lists tell now with what it holds. A cause is held while it lasts and is shown once; what is unknown changes nothing. There is no new subscription or feed.
2. **One source for a conversation at a time.** Its open view, once live, also through a reconnect; the lists without one, or when it failed. The first state of each source is a baseline and silent; a view that comes back after it failed is not a first one.
3. **An end needs proof.** In a view, a last `TurnOutcome` not seen before; after a gap, only if the turn was running before it. In a list, an unread idle time later than the last one known on a session that does not run, and, where the row carries no outcome, a run that was seen. A live process is not a turn.
4. **A request clears only where it was read.** `SessionAsk.directory` names the location that told it; a location whose read failed keeps what it told.
5. **The lineage is resolved before anything shows.** The lists hold roots, so an unknown sub-agent is read once, up to eight levels; one that cannot be read stands for itself, unless a conversation of its server is muted: then it is held and read again.
6. **A neutral port.** `AttentionNoticePort` has no plugin type. `flutter_local_notifications` 22.3.3 implements it on Android, Linux, macOS and Windows; the browser has its own over `package:web`, because the plugin's worker does not bring the tab to the front. Payloads carry ids and a route, never content.
7. **Built only where a port exists.** Tests and iOS have none, so nothing of it runs there.

### Rationale

- Deduplicating by cause makes reconnects, re-reads and reopened tabs harmless by construction, where an event feed needs a memory of everything already told.
- 23.x of the plugin needs compileSdk 37; 22.3.3 is the last with 36, which Flutter 3.50.1 uses.
- Rejected: Kotlin and Swift bridges of our own; an Android foreground service in this unit, which needs a device to measure (it stays open in #309); a list-based end for Claude Code, whose process stays up for hours after a turn.

### Consequences

- ✅ The same rules serve every harness; one that reports more notifies more, with no branch on its name.
- ⚠️ Android may pause the app soon after it is left, and the notifications stop until the return. The app says so and promises no time.
- ⚠️ On Windows an unpackaged app cannot remove one notification, only all of them.
- ⚠️ A list-only end that carries no outcome is missed when the run started and ended between two reads.
- **Rollback:** pass no port in `lib/main_v2.dart`.

**Amendment (2026-12-25, #691): buttons on Android.** The port says whether it `answers`; only Android does, as only there the system unlocks before a button opens the app. A payload still carries ids, plus a digest of what was shown, a one-time key and a fixed sentence without content. The app answers through a lease of its own that reads the request again, so every harness follows one path. Refuse arrives in the plugin's separate engine, which only hands it to the running app and never sends: with the app gone it says to open it. Allow once is withheld from anything a banner could cut (40 characters). Rejected: sending from that engine, which would need sign-ins and SSH outside the app; a lasting permission; buttons on systems that do not unlock first. **Rollback:** `answers` false.

- **Later:** push (#688) uses the same ids and slots, so both write over one notification; 23.x with compileSdk 37.

## ADR-077: Noticing a Trip on Android to Offer the Car Mode (2026-12-23)

**Status**: Accepted (product owner decisions of 2026-12-22 and 2026-12-23)

**Related**: #667; ADR-058 (harness-neutral architecture), ADR-063 (read aloud, amended for the car mode); `v2-plan.md` §17. Files: `lib/shared/voice/driving_sensors.dart`, `lib/shared/voice/driving_watch.dart`, `lib/features/voice/driving_detector.dart`, `lib/platform/voice/driving_sensors_io.dart`, `lib/features/settings/voice_mode_detection_settings.dart`, `android/app/src/main/kotlin/com/verseles/codewalk/DrivingBridge.kt`.

### Context

The car mode's button should come up by itself while its user drives, with the least battery and the fewest permissions, and the user must know why before Android asks. Android tells of a trip in several ways: Android Auto's connection, a Bluetooth audio device, physical activity from Google Play services, and speed from the location. None tells a driver from a passenger, or a car from a bus.

### Decision

1. **It only offers.** A trip shows the button. The user turns the mode on, and no conversation is told anything before.
2. **Only while the app shows.** The watch runs while the app is on the screen, the mode is offered but off, detection is on and the button is not already always shown. There is no background work, service or background location, and nothing noticed is stored or sent.
3. **Signals without a permission first.** Android Auto is read from its public provider (`content://androidx.car.app.connection`, column `CarConnectionState`), which needs a `<queries>` entry on Android 11+, without the `androidx.car.app` library. "My car" is the name of a connected Bluetooth audio output, not `BLUETOOTH_CONNECT`.
4. **Physical activity by default.** `ACTIVITY_RECOGNITION` (Android 10+) or Play services' own permission (up to Android 9, `maxSdkVersion=28`), read by `requestActivityUpdates` every 20 s. It is optional and asked only after an explanation, in a balloon offered once after the first dictated message or in the settings.
5. **GPS only by choice**, explained first, through the location plugin and permission the app already has for attachments (#473).
6. **A direct Gradle dependency**, `com.google.android.gms:play-services-location:21.2.0`: the version `geolocator_android` already packs, which it declares as `implementation` and app code cannot see. The two versions move together.
7. **Two sure signs in a row, five minutes of patience.** A car's own signal counts at once; an activity needs 75% confidence, a speed 7 m/s, each twice in a row. The trip ends 5 minutes after the last sign.
8. **Without Play services** the button always shows, unless the user turns that off.
9. **The activity receiver is declared in the manifest, not exported.** A registration left behind by a process that died is dropped at its first delivery.

### Rationale

- The transition API uses less battery, but nothing in its documentation says that it reports a trip already under way, which is the usual case when the app is opened in the car.
- Rejected: cell towers and the network's location, which need the location permission and tell little; `BLUETOOTH_CONNECT`, a permission only to read a name Android already gives with the audio device; turning the mode on by itself, which would send messages nobody asked for.

### Consequences

- ✅ With Android Auto or a chosen car nothing is asked, and no location is used unless the user chooses GPS.
- ⚠️ A passenger, a bus or a train may bring the button. It costs a glance, never a message.
- ⚠️ Not verified on a phone: the delay of the first activity, what each car calls itself over Bluetooth, and makers that hide the device's name. microG may accept the request and never answer; "Always show the button" is the way out.
- ⚠️ Google Play asks for a declaration about physical activity, which the bundle of ADR-083 keeps.
- ⚠️ A new major version of `geolocator` must be checked against the pinned Play services version.
- **Rollback:** pass no `DrivingSensors` in `composition_root.dart`; the button then always shows on a phone. The permission, the receiver, the `<queries>` entry and the dependency can go with it.

## ADR-078: MCP Sign-In Finished with a Pasted Return Address (2026-12-23)

**Status**: Accepted (product owner decision on #698, option A)

**Related**: #698, #351; ADR-023 (contract first), ADR-058 (harness-neutral architecture), ADR-066 (the other exception to the same invariant); `v2-plan.md` §4 invariant 4, §6.14, §6.16, §17. Files: `packages/codewalk_core/lib/src/mcp_server.dart`, `packages/harness_opencode/lib/src/mcp_client.dart`, `lib/features/manage/mcp_sign_in_controller.dart`, `lib/features/manage/mcp_sign_in_dialog.dart`.

### Context

An MCP server may ask for an OAuth sign-in. OpenCode runs it: it gives the address to open, listens on its own `localhost` for the browser's return and keeps the token. A phone's browser returns to the phone's `localhost`, where nothing listens, so the sign-in cannot end. OpenCode's own way out (2.2.6+) is that the person copies the address the browser ended at and hands it over; that address holds a one-time authorization code, which CodeWalk's rule "never forward a credential" forbids.

### Decision

1. **One exception, for MCP servers only.** The app sends the pasted address to the same server, on the attempt it began, and nothing else. It connects no provider account.
2. **Checked on the device first.** At most 8 KiB, an `http` or `https` address with a `code` or an `error`, and the `state` of this sign-in. Any other stays on the device, and the error of a failed reading is dropped, because it may repeat the text.
3. **A hidden field, not a clipboard button alone.** No autocorrect, suggestions, learning keyboard, autofill or restoration; Paste only fills it, since a platform may refuse to read the clipboard. It is emptied before anything waits.
4. **Sent once.** It is an argument of one call and one request body: no field of the app keeps it, no result, error or log repeats it, and the server's words about a failure are never shown, since they may echo the code. A lost answer is not sent again; the server's state decides.
5. **The state is the only proof.** The server accepts an address also for an attempt already settled, so only `complete` is success; an attempt it no longer knows is judged by the list.
6. **Leaving cancels**, also a sign-in still beginning, because an attempt can hold a fixed callback port for 10 minutes. It does not cancel once the server has or may have the address: that would end the exchange of the code.
7. **What needs more than a browser stays on the server's computer**: a form, a command, a key, and an identity shared with other services, whose sign-in would replace its account everywhere.

### Rationale

- The token never reaches the device. The code is single-use, short-lived and bound to the server's own secret (PKCE or client), and it goes only to the server that asked for it, on the address and credential the user saved for it.
- Rejected: showing the state only and signing in at the computer, which leaves a phone user stuck; receiving the return on the phone, whose address the service does not know; opening nothing for an address that is not of this device, since the address does not tell where the browser runs.

### Consequences

- ✅ An MCP server can be signed in to from a phone with nothing installed or stored there.
- ⚠️ The clipboard keeps the address until something else is copied, and other apps may read it; the code is useless after the exchange.
- ⚠️ On a plain `http` server the address crosses the network readable, like the server's password already does.
- ⚠️ An attempt whose start got no answer is unknown to the app and ends by itself after 10 minutes; with a fixed callback port a new one may be refused until then.
- **Rollback:** `takesReturnAddress` always false in the adapter; the dialog then says that only a browser on the server's computer can finish.

## ADR-079: Reading Around an Old Prompt with a Typed Cursor (2026-12-24)

**Status**: Accepted (product owner decision on #675, option A; exception under ADR-023)

**Related**: #675, #658, #676; ADR-023 (contract first), ADR-058 (harness-neutral architecture); `v2-plan.md` §6.7, §7, §17. Files: `packages/harness_opencode/lib/src/prompt_index.dart`, `packages/harness_opencode/lib/src/history_reads.dart`, `lib/platform/sessions/opencode_prompt_index_port.dart`, `lib/features/sessions/session_prompt_jump.dart`.

### Context

A person wants to go to a message they sent long ago. OpenCode lists the prompts alone (`GET /api/session/:id/message?type=user`), but has no way to open the history around one. Its own desktop app walks the whole history back: 2,000 messages away cost 100 requests at the app's page, and every tool output in between, on mobile data.

A cursor of that list names one message and a direction. The type is not in it: the server reads it from each request, and the documentation asks to repeat it.

### Decision

1. **Follow a cursor of the prompt list without its type.** It then continues the whole history from that prompt. Three requests reach any message, whatever the distance. CodeWalk neither builds nor decodes a cursor.
2. **Prove every jump.** The page read towards the present must start at the chosen prompt. When it does not, or when nothing at all comes, nothing is shown and the shortcut stays off for that connection: the list then holds only what is loaded.
3. **Behind a capability**, `history.promptIndex`, experimental and only on OpenCode 2.x. The other harnesses list what is loaded and say so.
4. **A second window, not a moved one.** The stretch is held apart from the live window (at most 500 items), so live events keep their rows. Where both meet, the stretch goes on into the live one.
5. **A near prompt loads normally**, by at most three older pages, because there undo, rewind and fork work.

### Rationale

- Checked on real, disposable 2.0.20 and 2.6.7 servers (2026-12-24, 40 turns of a stub model): the order equals a full read, for the first, last and middle prompts of a page and for the first message of the session. The source of both reads the type apart from the cursor.
- Rejected: the documented walk (cost above); moving the live window, whose events would then miss their rows and start repairs; a separate read-only screen, which loses the running session. A walk as a fallback was planned and left out: both ends of the supported range pass the proof, and the loaded list still works.

### Consequences

- ✅ Any prompt opens in three small requests, five when newer ones arrived since the list was read.
- ⚠️ A later server may tie a cursor to its type. The proof fails, the shortcut goes off, and loaded messages still work.
- ⚠️ Undo, rewind and fork are not offered in the stretch.
- **Rollback:** drop `history.promptIndex` from `openCodeHistoryCapabilities`.

## ADR-080: Worktree Conversations inside the Project They Came From (2026-12-25)

**Status**: Accepted (product owner decision on #699, options 1A and 2A)

**Related**: #699, #677, #351; ADR-023 (contract first), ADR-058 (harness-neutral architecture); `v2-plan.md` §6.7, §17. Files: `packages/harness_opencode/lib/src/worktree_client.dart`, `lib/features/sessions/worktree_catalog.dart`, `lib/features/sessions/session_families.dart`, `lib/features/sessions/workspace_draft_worktree_flow.dart`, `lib/platform/sessions/project_workspace_store.dart`.

### Context

A conversation can work in a Git worktree, a second folder of the same repository. CodeWalk keys everything by folder: projects, pins, tabs, marks, alerts. A worktree would then be one more project for each task, and after its removal a project without a folder.

OpenCode gives every checkout of a repository, clones included, one project id. Its list filters either by exact folder or by that id, and it forgets a worktree once removed, while the conversations stay.

### Decision

1. **The folder stays the truth, the project is where it is shown.** `ProjectRef` still names the real folder. One function, `homeOf(folder)`, names the project it is listed in, and every place that groups conversations uses it.
2. **The map from worktree to project is kept on the device**, learned from the server's list and from what is made here. It is never dropped because the server no longer lists a worktree, and a closed project keeps its part. When the clone a worktree came from is opened, the server's answer moves it there.
3. **One list request per project.** `SessionQuery.family` asks by the repository's id and drops the rows of folders that are not the project or one of its worktrees. Only projects with worktrees use it.
4. **Creation is sent once, under a name saved before it.** The name has a random part, so after a lost answer the list tells whether it exists. The user decides what to do with one found that way.
5. **Removal never starts forced.** The server says when force is needed, and only a second question allows it.

### Rationale

- Checked on real, disposable 2.0.20 and 2.6.7 servers (2026-12-25): the id lists clones too, a taken name gets a number instead of an error, conversations outlive their worktree, and version control reads empty while a folder loads.
- Rejected: a project per worktree (the list fills with folders that then vanish); one request per worktree (cost grows with every task); guessing the project from the path (the server chooses it); running Git from the app (there may be no access to the computer).

### Consequences

- ✅ A project keeps all its conversations, also after the worktree is gone and after a restart.
- ⚠️ With other clones that are busier, a page of the family can need up to four small requests.
- ⚠️ On a new device a worktree already removed is unknown, so its conversations are not in the project's list; a link or the server's search still finds them.
- ⚠️ A server whose Git answers in another language may not say that force is needed; its reason shows and nothing is forced.
- **Rollback:** drop `WorktreeCapabilities.manage` from the OpenCode source; lists go back to one folder each, and the saved map is ignored.

## ADR-081: Notifications while the App Is Closed, through OpenCode's Push and UnifiedPush (2026-12-25)

**Status**: Accepted (product owner decision on #688, options 1A and 2A). ADR-023 exception: the route is experimental

**Related**: #688, #309, #691, #331; ADR-058, ADR-076; `v2-plan.md` D07, §5.13, §6.7, §17. Files: `packages/harness_opencode/lib/src/push_*.dart`, `lib/shared/push`, `lib/platform/push`, `lib/features/push`, `lib/app/push_background.dart`, `CodeWalkPushService.kt`

### Context

Android pauses the app soon after the user leaves, so ADR-076's notifications stop. OpenCode 2.4.5 and later posts sealed messages to an address a phone gives it, under `/api/experimental/push`, "may change without compatibility guarantees". CodeWalk runs no service of its own (D07, D08).

### Decision

1. **UnifiedPush carries them.** The user picks the receiving app. No Firebase, no relay, no foreground service. `unifiedpush_android` (Apache-2.0) stays on an exact version, reviewed at each change.
2. **Off by default, under Experimental**, and only where version and a `GET` say that the route exists.
3. **One key pair for each server**, in secure storage with the shared secret and the address. P-256, HKDF-SHA256 and AES-256-GCM as in OpenCode's `push/crypto.ts`, in Dart with `pointycastle`, which has no formal audit; a point off the curve is refused.
4. **The phone tests the way before it registers**, as distributors differ in the size and kind of body they carry.
5. **A ledger orders the messages**, since they come late, twice or out of order and to two processes. The ids are those of ADR-076, so the app and a push write over one notification.
6. **Messages of a type or version CodeWalk does not know, and plugins' own, are not shown**, although upstream suggests their plain title and body: nothing of an unknown kind goes on a lock screen.
7. **The background engine only shows and removes.** It never signs in to a server. Buttons (#691) stay out: the message is not the whole request.
8. **Turning off drops the address at the receiving app first.** A server that cannot be told gets 404 or 410 at its next message and forgets the phone, so no removal is kept to retry.

### Rationale

- Checked against a disposable OpenCode 2.6.7 (2026-12-25): registration, a permission, its clear after the answer and a finished turn arrived and opened with this code. The box also matches fixtures made by `node:crypto`.
- Rejected: Firebase (an account, a hosted relay); a permanent connection of our own (battery, a constant notification); waiting for a stable route.

### Consequences

- ✅ The user hears from the server with CodeWalk closed, and nobody between reads it.
- ⚠️ The relay sees sizes, times, the server's address and which messages are silent. No forward secrecy is claimed.
- ⚠️ Whoever holds the phone's address can send bytes to it; only boxes sealed with the server's key show.
- ⚠️ `tink` of the connector is replaced by `tink-android` 1.24.0, which secure storage also uses: an update has to keep saved sign-ins readable. Not yet verified on a device, nor are the delivery with the app killed and each receiving app.
- ⚠️ A phone that is not opened for 30 days stops being notified.
- **Rollback:** pass no distributor in `main_v2.dart`; without it nothing registers and no control shows.

## ADR-082: The Microphone's Dictionary Shared between Devices through a Public Store (2026-12-25)

**Status**: Accepted (product owner request in #703)

**Related**: #703, #640; ADR-069 (local dictation). Files: `lib/shared/voice/voice_dictionary_doc.dart`, `lib/shared/voice/voice_dictionary_sync.dart`, `lib/platform/voice/voice_dictionary_remote_io.dart`, `lib/features/settings/voice_dictionary_sync_tile.dart`.

### Context

The dictionary (#640) lived on one device, so every phone and computer had to be taught the same words. CodeWalk has no account and no server of its own. The owner asked for `kv.helio.me`, a public JSON store without sign-in: whoever knows a key can read, replace and delete its document, the last write wins, and it keeps no history.

### Decision

1. **Off until the user turns it on**, with the public store named beside the switch.
2. **The key is random by default**: 26 letters and digits from the system's secure source (130 bits), since it is the only thing that guards the document. A user may type any key the service takes, which is how a second device joins.
3. **Every word carries the date of its change, and removals are kept with theirs.** Two copies join word by word, the latest change winning, so any order of reads and writes ends in the same dictionary, and one device writing over another loses nothing: each looks once more a minute after it wrote, and puts back what is missing. A change is always dated after the one it replaces, whatever the clocks say.
4. **The document says what it is.** Anything else under the key, or a document that is not whole, is never written over.
5. **It syncs when the app opens or comes back (at most every 10 minutes), when the Dictionary tab opens, 2 seconds after a change, and on request.** There is no polling.

### Rationale

- Rejected: a ULID as the key (its first part is the date, and only 80 bits are chance); encrypting the words with the key (more to maintain for words with little to hide, and the screen says that the service is public); comparing with the last synced copy instead of dates (a write lost to a race would look like a removal).

### Consequences

- ✅ Devices agree with no account and no server to run.
- ⚠️ Who has the key can read and change the words, and there is no copy to go back to. Deleting the online copy ends it; a new key alone leaves the old document there. A removed word stays only as a short hash with its date.
- ⚠️ A device away while more than 1,000 other words were removed may bring an old one back.
- ⚠️ Of two changes to one word made before either device saw the other's, the later by each device's own clock wins.
- ⚠️ A device that goes back to an earlier version and then forward again has undated words, which lose to the ones online.
- **Rollback:** `createVoiceDictionaryRemote` returns null; the words stay on each device, in the record that earlier versions read.

## ADR-083: A Google Play Bundle without the Self-Updater, from One Define (2026-12-26)

**Status**: Accepted (product owner request in #737)

**Related**: #737; ADR-055 and ADR-077 (which assumed that the APK was the only distribution), ADR-070 (tinyasr). Files: `lib/shared/releases/play_build.dart`, `android/app/build.gradle.kts`, `android/app/src/github/`, `android/app/src/play/`, `tool/release/verify_play_bundle.py`, `tool/release/verify_v2_artifacts.py`, `.github/workflows/play-bundle.yml`.

### Context

The Android app updates itself from GitHub releases. Google Play accepts only App Bundles, updates its apps itself, and refuses an app that installs packages or updates by another way. The APK on GitHub must go on exactly as it is.

### Decision

1. **One switch, `--dart-define=CODEWALK_PLAY=true`.** Dart reads it as a constant and Gradle decodes the same `dart-defines` property, so the two halves cannot disagree. A release bundle without it fails, and so does any other Android build with it; other platforms do not take it.
2. **The installer is left out, not turned off.** Its Kotlin is in `src/github`; the Play build compiles a no-op `AppUpdates` from `src/play`, and a manifest overlay removes the install permissions, the receivers, and the media and storage permissions of `open_filex`, which CodeWalk does not need because it opens only its own copies. In Dart the constant guards the factories, so the AOT compiler drops the updater.
3. **The absence is proved on the built file**, by traces in the dex, the AOT library and the manifest. The same list is required, whole, in the GitHub APK: a trace that loses its meaning fails the GitHub release instead of passing unseen.
4. **Same application ID, versionCode one above the APK's** (build + 2001), so the bundle takes over an installed APK of the same version. Equal codes would hide the move until the next version.
5. **arm64 only**, as the APK, set as an ABI filter so that a plugin's other libraries do not offer the app to devices without `libapp.so`.
6. **16 KB pages.** The tinyasr build hook asks the linker for them, in both builds; every other library had them already.
7. **Its own workflow**, which never publishes: a failure there does not hold up a GitHub release.

### Rationale

- Rejected: product flavors (they rename tasks and outputs and need `--flavor` in every existing command); a separate Gradle property (its two halves could disagree); a run-time switch (the code and permissions would still be in the package).

### Consequences

- ✅ The GitHub APK keeps its name, permissions, receivers, code rule and updater.
- ⚠️ Moving between the two builds in place needs the same signing certificate; with another one, Android asks to uninstall first, which erases the data.
- ⚠️ Going from the bundle back to the APK needs a newer version, since the code of the same version is one lower.
- ⚠️ With one certificate, Google Play may take over the updates of an APK installed from GitHub.
- ⚠️ New code of the updater must stay behind the same constant and source set, and a new trace belongs in the shared list.
- **Rollback:** delete the workflow; the define, `src/play` and the verifier can go with it, and `src/github` back into `src/main`.

## ADR-084: Files from Other Apps through Small Bridges in the Runners (2026-12-26)

**Status**: Accepted (product owner request in #738 and #739)

**Related**: #738 (dragging), #739 (pasting); ADR-058 (capabilities), ADR-083 (the Play bundle's permissions). Files: `lib/shared/media/incoming_files.dart`, `lib/platform/media/incoming_files_*.dart`, `IncomingFilesBridge.kt`, `linux/runner/incoming_files.*`, `windows/runner/incoming_files.*`, `macos/Runner/MainFlutterWindow.swift`.

**Amendment (2026-12-31, owner decision, #742).** The consequence on pictures from an Android keyboard is amended in place and reads as current truth; the rest stands. On Android the session composer and New Chat offer a `ContentInsertionConfiguration` for PNG, JPEG, GIF and WebP, built by `ComposerPaste` (`lib/features/sessions/composer_paste.dart`), and the picture goes through `stageIncoming` with the limits and naming of a pasted one. It is offered whenever attachments can be stored, since the platform is told the accepted types when the input connection opens; a moment without files (shell mode, offline, held field) is refused at the insertion with the usual message. There is no native bridge, because `FlutterView` is created where no other reader can be put.

### Context

Files dragged from other apps must reach the composer on Android, Linux, Windows, macOS and the Web, and #739 will paste them. CodeWalk 1 used `desktop_drop`. Its 0.9 does not resolve (`cross_file ^0.4`, while `share_plus`, `file_picker` and `file_selector` need `^0.3`), and 0.8.4 gives up Android's permission before Dart reads, cuts Windows paths at `MAX_PATH`, prints them, and reads no virtual files. `super_drag_and_drop` adds a second Rust build on five platforms.

### Decision

1. **One small reader per platform, no package.** Each one separates the drag's events from the reading of the data object (`ClipData`, `GtkSelectionData`, `IDataObject`, `NSPasteboard`, `DataTransfer`), which paste shares.
2. **One port, `IncomingFilesPort`, and one entry, `stageIncoming`.** The port gives the picker's own `PickedAttachmentFile`, what was refused, and a release that runs once. The + button goes through the same entry, so limits and messages are the same. A drop is told at once, with its files as a future, because another app may only write them then; that fixes the conversation they belong to.
3. **Dart decides, natively remembered.** Whether a drop goes in depends on what is on screen, and the system wants an answer in the event, so the bridge answers with Dart's last word and Dart judges again at the drop.
4. **Android reads foreign `content://` only.** The bridge refuses `file:` and any authority of CodeWalk itself, also behind a user ID; otherwise another app could make it read, and send, its private files. The drag's permission is asked before the first read and kept until the release; bytes go to Dart in pieces of 256 KiB, and no URI does. No manifest permission is added.
5. **Local paths stay in the port.** Desktop files are opened in Dart from their paths, and only regular ones. No web address is fetched. A path on the user's own network share is accepted, as with +, so the system may use the network to read it.
6. **Files that exist nowhere yet** (Windows virtual files, macOS promises) are copied to a private temporary folder, deleted at the release and, after an abrupt end, swept at a later start. Windows stops a copy at 100 MiB, asks for a stream, and takes a file as one block of memory only when its size is told and at most 16 MiB; on macOS the other app writes the file, so its size is checked afterwards. A browser's link, which Windows offers as a `.url` file, is not one.
7. **The runner owns what a drop holds, and frees it in one place.** Dart sends one `release` for each drop, also when its own 2-minute limit passes; a runner whose window or app closes first releases them all itself.

   | Platform | Owner | Holds | Freed only in |
   |---|---|---|---|
   | Android | `Batch`, on the main thread | the drag's permission, each file's stream | `settle`: a stream at its file's end or the release, once nothing reads it; the permission once released and with no work under way; `detach` releases all |
   | Windows | `folders_` and `pastes_`, by drop or paste | the folder of copies; the clipboard's data object of a paste (a drop's ends with it) | `Release`; the destructor releases all; a window closed during the reading deletes at once |
   | macOS | `Batch`, by drop or paste | security-scoped access, the folder of promised files | `letGo`; a drop stays registered until its folder is gone, so `willTerminate` and `deinit` reach all; a file written later deletes itself |
   | Linux | `pastes`, by paste | the list of files a paste looked at; a drop holds nothing | `release`; the view's end frees all |
   | Web | the browser | file handles | |

   On Android and macOS each file has its own answer, and 90 seconds after the drop, less than Dart waits and never moved, those that are ready go in and the rest are refused. A desktop path has 20 seconds to say what it is. Any source, + included, may give nothing for a minute while it is read; then that file is refused and the next is read.
8. **On macOS the drag view holds Flutter's view, behind it.** A drag goes to the nearest registered view up from the one under it, and nothing else changes hands. A view on top would have had to pass on clicks, cursors and the screen reader.
9. **A batch holds its files in the store until the draft does.** The store evicts what nobody pins past 256 MiB, so it publishes and pins each file for a `stage:` owner in one operation, and refuses to pin what is not there. That owner goes once the draft is saved or the batch ends in any other way; a draft that cannot be saved keeps none of the batch. What an ended process was still writing goes at a later start, an hour after its last write.

   The Web's store does the same in IndexedDB (#740). A file over 1 MiB is written there in pieces of 1 MiB, with the SHA-256 taken along. The second piece is read ahead, to tell a small file from a large one; from then on each is written before the next is read, so at most 2 MiB of pieces wait in memory. One transaction then checks that every piece is there, marks them as the blob and pins it. Until then a Web Lock says that a page is writing them; a start deletes unmarked pieces whose lock is free (without Web Locks, an hour after the write began). A digest has one stored copy: bytes that come whole reuse the pieces already there, and pieces that lost their size entry to an older page are replaced. One stored whole beside its pieces by an older page loses the pieces at a start. A read of pieces takes several transactions, so the one that finds the blob also pins it, and nothing is given before that pin is committed; its dated `stage:` owner goes when the read ends, fails or is cancelled, and one left behind goes after 7 days, as any such owner. If the pin fails, room is made and it is tried once more; if it fails again, all pieces are read in one read-only transaction, so that such a read, alone, holds the file whole. Only what is pinned, or was stored or read in the last 15 minutes and may be waiting for its pin, can take the store past 256 MiB: a write, a start and the end of a read spare the latter, while the next pin or unpin does not. The database keeps its version and earlier blobs stay whole under their digest, so nothing is migrated. Rejected: one browser `Blob` put together piece by piece, since where the browser keeps it is not specified and it may be memory.
10. **Calls to other Android apps are bounded.** Each query has its own cancellation, since a signal ends only one, and at most 16 calls run at once for all drops. What still waits at its deadline is refused; closing files needs no such place.
11. **A paste looks first and reads after (#739).** The bridge says what the clipboard holds besides text (`clipboard`), a pure function in Dart, `clipboardAttaches`, chooses, and only then do the files come (`attach`), as a drop's. On Android the clip's description is asked first, so a clip of plain text is never read here. The paste reserves its place in the attachments' queue at the gesture, with a batch that turns out empty for text, so Send and later files wait with the mechanism they have. Each paste gets its text at once, from the one look at its own clipboard, or from Flutter's `Clipboard` when the look found text alone or failed; only putting it in waits for the pastes before it. A bridge that knows the clipboard is neither text nor files, or that it changed during the look (Linux counts its changes and asks at each answer), says `refused`, so that nothing is read again. The paste is for the binding of the attachments and the mode (message or command) of the gesture; any other takes nothing. The composer then puts the text in itself, through the field's `userUpdateTextEditingValue` as Flutter's `pasteText` does, because that one reads the clipboard again and cannot check, after its wait, that the conversation is the same.
12. **The paste keys through `PasteTextIntent`, the menu through its button, the browser through its `paste` event**, since the menu bypasses the intent and the browser pastes by itself. Flutter offers Paste only for text, so the composer adds it otherwise without looking at the clipboard.
13. **Bitmaps become PNG in Dart**, off the main isolate with the `image` package already in use, after their header is checked against their bytes, since the decoder allocates what a header says; TIFF never goes there (its decoder follows directories without end): macOS makes the PNG with ImageIO, and Linux does not take it; the bridges hand them over as they are. A clipboard keeps a picture whole in memory, so these bytes are not streamed. `IncomingClipboard.open` therefore lets one copied picture be held at a time in the app, from before its bytes are read until its batch is released and its PNG made; another is refused. macOS converts on a serial queue. Files the Windows clipboard only describes follow the rule of a drop: a stream, or a block of told size.

### Rationale

- The bridges are small, use only what each system offers, and the runners already hold others (`windows_microphone_plugin.cpp`, `FileSaveBridge.kt`).
- Rejected: `desktop_drop` 0.8.4 with fixes on Android alone (two listeners on one window, and the Windows defects stay); a dependency override of `cross_file` (0.4 removed members its users call).

### Consequences

- ✅ One path for +, drop and paste; no new dependency, permission or entitlement.
- ⚠️ Four native files to maintain. CI compiles them, but no automated test drags a file on Android, Windows or macOS.
- ⚠️ Windows copies virtual files on the UI thread, so a slow source holds the window until it ends.
- ⚠️ A Windows app that gives a file of untold size only as a block of memory, as older Chromium-based ones do with a dragged picture, has it refused with the usual message. Chromium now gives a stream.
- ⚠️ On macOS a drag whose promises cannot be matched to its files may attach one twice, rather than lose it.
- ⚠️ Android apps that never answer a call that cannot be cancelled may use up the 16; later drops are then refused until one ends.
- ⚠️ On macOS a native view inside Flutter's that takes drags itself would get those over it.
- ⚠️ An Android app that never answers a read keeps that drop's permission until the activity ends, since the permission outlives the work that uses it.
- ⚠️ On the Web, preparing a file is bounded (#740), sending one is not: Fetch takes an upload whole, up to 100 MiB, an inline attachment is read whole, up to 20 MiB, before it becomes base64, and so is an image for its chip's thumbnail. Where the browser stores nothing or has no room, memory holds the file, once.
- ⚠️ A tab still running a version from before #740 finds no bytes for a file another tab stored in pieces, until it is reloaded.
- ⚠️ GTK and AppKit hand a copied picture over whole, before its size is known, so the byte limits there bound what goes on to Dart, not that one copy.
- ⚠️ A paste started in shell mode is not looked at for files and pastes the clipboard's text form, a path included, as before #739: a path is useful in a command.
- ⚠️ Pictures inserted from an Android keyboard (#742) are read whole before any limit: Flutter's `InputConnectionAdaptor.commitContent` reads the stream into memory on the input thread, without a limit, and never closes it, before Dart hears of it (Flutter 3.50.1). On a read error its `readStreamFully` swallows the `IOException` and hands over the bytes read so far as the whole picture, so a cut one can be attached. The 100 MB attachment limit applies only after that. The owner accepted this risk; keyboard content is expected to be small, which was not measured. Revisit when the pinned engine reads with a limit and closes the stream. Rollback of this part: pass no `ContentInsertionConfiguration` to the two fields.
- ⚠️ File names keep only ASCII, so a pasted picture has its English name in languages of other scripts.
- **Rollback:** return null from `createIncomingFilesPort`; the composers then offer no target, paste only text, and + stays.

## ADR-085: An Invite that Sends, and a Standing Consent to Renew the Agent's Rules (2026-12-27)

**Status**: Accepted (product owner request in #744)

**Related**: #744, #702 (the request in About), #766 (the assistant and tour, which share the gate; it replaced #447); ADR-058 (capabilities), ADR-059 (permission modes). Files: `lib/features/agent_rules/`, `lib/platform/agent/agent_rules_store.dart`, `lib/shared/agent/agent_instructions.dart`, `packages/codewalk_core/lib/src/light_model.dart`, `packages/harness_*/lib/src/light_models.dart`.

### Context

The rules of `docs/agent-instructions.md` make replies display well, but only whoever opened Settings > About knew of them, and nobody heard when they changed. They live in the agent's global instructions, outside any project, in a file that CodeWalk cannot see. Until now CodeWalk only wrote the request, and the user sent it.

### Decision

1. **A tap on the card sends.** It is the consent for that one request; About still only writes it.
2. **Always update is a standing consent**, off until the user taps it on an update card, per server, and turned off in About. It covers one thing: the same request, for a newer revision, on a server where the agent already confirmed the rules, with a model the adapter recommends. The app runs it only in the foreground, on the selected server, at the moment it would otherwise have shown the card, checked again after the list is refreshed. The card names the model while it runs.
3. **At most one unattended try for each revision on a device.** The try is saved, under a lock and after a fresh read, before the conversation is created; if it cannot be saved, nothing runs. What is not known to have worked is never sent again without a tap.
4. **The agent downloads the rules from `main`**, byte for byte, and compares what it wrote. The app keeps a revision, raised by hand when an agent should behave differently, and a digest that a test checks against the file.
5. **The user's permission mode is followed, never raised.** The run holds a lease that counts as a screen on the conversation, so that Allow all answers there as in any conversation the user starts; in Ask the card says that the agent waits. A mode that the light model lacks becomes that model's default. Every run ends: one whose turn never shows is in doubt after 30 seconds, and gives the lease back.
6. **Success is the agent's word**: a fixed last line, and the card says so.
7. **The model is a neutral recommendation of each adapter.** Only OpenCode's own provider counts as free, since a zero price elsewhere may spend a subscription.

### Rationale

- Rejected: the rules inside the request, since a small model that retypes them could damage the file; a URL fixed to the app's version, since an older phone would undo what a newer computer wrote; inviting for each changed digest, since a typo would call everyone; a claim shared between devices, since no harness offers a lock, and two that race replace the same marked block with the same bytes.

### Consequences

- ✅ The user learns of the rules, and of their changes, without looking for them.
- ⚠️ With Always update, a change on `main` reaches the user's global instructions without their review. Only a new revision in an installed version of CodeWalk starts it.
- ⚠️ With Allow all, whatever that conversation asks is approved, as in any other, and the user may not be looking.
- ⚠️ A small model edits the user's own file. The markers, the comparison and "ask me first" limit the harm; there is no backup.
- ⚠️ The provider of a free model may keep the file it reads. The card does not say it: the rules are public, and the owner found the line unnecessary (2026-12-27).
- ⚠️ Whoever installed the rules by hand is invited once; the request then finds them in place.
- ⚠️ The model lists need care as harnesses rename their models; without a match nothing runs by itself.
- ⚠️ No real agent has run the request from the card yet.
- **Rollback:** do not start `AgentRulesController`; no card shows and nothing runs, and About works as before.

## ADR-086: The System's Media Controls through Small Bridges, without an Android Foreground Service (2026-12-28)

**Status**: Accepted (product owner request in #750; decisions 5 and 7 amended by ADR-087 on 2026-12-28 for #756)

**Related**: #750, #732 (audio), #736 (video); ADR-083 (the Play bundle), ADR-084 (small bridges in the runners). Files: `lib/shared/media/media_controls.dart`, `lib/shared/media/media_controls_coordinator.dart`, `lib/shared/media/last_sound.dart`, `lib/shared/media/last_video.dart`, `lib/platform/media/media_controls_*.dart`, `MediaControlsBridge.kt`, `windows/runner/media_controls.*`, `windows/runner/system_media_controls.*`, `macos/Runner/MainFlutterWindow.swift`.

### Context

#750 asks that the audio or video that plays shows in the system's own player: the lock screen, the notification shade, a media overlay, a headset's button. `audio_service` 0.18.19 needs a `mediaPlayback` foreground service, its permissions and another Activity, and covers neither Windows nor Linux. `smtc_windows` adds a second Rust build.

### Decision

1. **One port, `MediaControlsPort`, and the logic in Dart.** `MediaControlsCoordinator` follows `LastSound` and `LastVideo`, and decides what is shown and what a press does. The bridges only show what they are told and tell what was pressed; none plays anything, and a failure in one leaves what plays alone.
2. **Each platform's own interface, no media package:**

   | Platform | Controls | Where |
   |---|---|---|
   | Android | the framework's `MediaSession` and a `MediaStyle` notification | `MediaControlsBridge.kt` |
   | Windows | System Media Transport Controls, by C++/WinRT | `system_media_controls.*`, a static library of its own, because the runner's settings turn exceptions off |
   | macOS | `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter` | `MediaControls` in `MainFlutterWindow.swift` |
   | Linux | MPRIS, in Dart over `dbus` (already resolved, now a direct dependency) | `media_controls_mpris.dart` |
   | Web | `navigator.mediaSession` | `media_controls_web.dart` |

3. **A token for each audio or video.** Every press carries the token its button was shown with, and Dart ignores one that is not the current one, so a late press does not reach what plays next.
4. **Commands act only on what is loaded.** They pause, resume, seek or stop it; nothing is read, opened or started from them. The controls appear once a card's audio or video plays, stay while it is paused, and go when it ends, stops, fails or yields the player.
5. **Reading aloud and the cues of voice mode have no controls**, and the bridge never asks for audio focus.
6. **Titles are made safe for a lock screen**: one line of at most 120 characters, without credentials, an address or a folder. While notifications hide their content (`attentionHideContent`), the title is only "Audio" or "Video", in the app's language.
7. **No foreground service on Android**, so no new permission and no Play declaration. The coordinator follows what the system then allows:
   - Android 17 [silences background audio](https://developer.android.com/about/versions/17/changes/bg-audio) of an app without one, so there an audio is paused when the app goes out of sight, rather than go on unheard.
   - From Android 15 on, Play is not offered while the app is out of sight; Pause and Stop are.
   - The system may end the app at any time. The notification then expires by itself: after 1 minute if it was playing, 10 if paused. The app renews it while it runs, so one of an app the system froze may go before it returns. Android 7 cannot expire one, so it gets only the media session.

### Rationale

- One coordinator gives every platform the same rules and can be tested without a device; the bridges stay small, as in ADR-084.
- Without the service, the controls ship in both Android builds with nothing new to declare. The price is background listening, which is a product choice.
- **Open for the owner:** (a) keep it as it is; (b) add a `mediaPlayback` service to both builds, with its permissions and the Play declaration; (c) add it to the GitHub APK only, so that the two builds behave differently.
- Rejected: `audio_service` and `smtc_windows`, for the reasons in Context.

### Consequences

- ✅ What plays shows, and is controlled, where each system's users expect it, with no new permission, foreground service or package to download.
- ⚠️ An audio does not go on in the background on Android 17, and on earlier versions only for as long as the system lets the app live.
- ⚠️ Three native bridges to maintain. CI only compiles those of Android, Windows and macOS; none was tested on a device.
- ⚠️ The controls cover only what the app itself plays: on Linux audio alone, in the browser video alone.
- **Rollback:** return null from `createMediaControlsPort` for a platform; its controls alone go, and what plays is unchanged.

## ADR-087: A `mediaPlayback` Foreground Service for Audio and Read Aloud in Both Android Builds (2026-12-28)

**Status**: Accepted (owner chose option 1A / (b) from ADR-086 on 2026-12-28; Issue #756)

**Related**: #756, #750, #732 (audio), #736 (video), #667 (voice/car mode); amends ADR-086 decisions 5 and 7; ADR-083 (Play bundle), ADR-084 (small runner bridges). Files: `android/app/src/main/AndroidManifest.xml`, `MediaPlaybackService.kt`, `MediaControlsBridge.kt`, `SpeechFocusBridge.kt`, `SpeechBridge.kt`, `MainActivity.kt`, `lib/shared/media/media_controls.dart`, `lib/shared/media/media_controls_coordinator.dart`, `lib/platform/media/media_controls_io.dart`, `lib/platform/media/audio_playback_io.dart`, `lib/features/voice/read_aloud_controller.dart`, `lib/features/sessions/session_voice_mode.dart`, `tool/release/verify_v2_artifacts.py`, `tool/release/verify_play_bundle.py`.

### Context

ADR-086 shipped system media controls without an Android foreground service. Android 17 silences background audio from any app without one (regardless of `targetSdkVersion`), and apps targeting Android 14+ require a declared `mediaPlayback` foreground service type and permission to play audio or speech while the screen is off or another app is visible. The owner selected option 1A: add a `mediaPlayback` foreground service in **both** Android builds (GitHub APK and Google Play AAB), covering card audio and read aloud (cloud/Edge audio and offline device `TextToSpeech`), while leaving video to close on hide as before.

### Decision

1. **One non-exported, unbound, same-process `MediaPlaybackService`** declared in `src/main/AndroidManifest.xml` (`FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `WAKE_LOCK`, `android:exported="false"`, `android:foregroundServiceType="mediaPlayback"`, `android:stopWithTask="false"`), inherited identically by both Android builds. `onStartCommand` calls `startForeground()` synchronously before checking desired state (3-arg typed on API 29+, 2-arg on API 24–28; `START_NOT_STICKY`), and `requestStop` never calls `stopService()` while a start is pending, preventing `ForegroundServiceDidNotStartInTimeException`.
2. **Tag-less single notification (`0xC0DF`)**: `MediaControlsBridge` drops the legacy `"cw-media"` tag (cancelling it once on start/clear for upgrades) so `Service.startForeground(ID, ...)` and `NotificationManager.notify(ID, ...)` update the same notification.
3. **Reserve before async work**: the service starts while visible when card audio starts loading/playing or read aloud enters `preparing` (before synthesis, key read, or TTS init). For initial visible read-aloud requests, focus is requested first so call-refused 5-second retries never flicker UI or churn the service; on background `resume()`, the service promotes before requesting focus. Never started for video or voice-mode cues.
4. **Bounded 10-minute paused hold (matches Media3 default)**: explicit user pause and transient audio-focus loss keep the foreground service alive for up to 10 minutes (`PAUSED_HOLD_MS = 600_000L`), then demote (`STOP_FOREGROUND_DETACH` on API 26+ with a swipeable 10-min paused notification; `STOP_FOREGROUND_REMOVE` on API 24–25 so no notification outlives a killed app). Permanent focus loss (`AUDIOFOCUS_LOSS`), Stop, completion, error, paused notification dismissal, and task removal (`onTaskRemoved`) demote/stop immediately.
5. **Wake lock and noisy receiver**: a bounded partial wake lock (10 min preparing, 1 h playing) runs only while active; `ACTION_AUDIO_BECOMING_NOISY` (registered with `RECEIVER_NOT_EXPORTED` on API 33+) pauses on headphone unplug.
6. **Unified app-owned Android audio focus**: `SpeechFocusBridge` becomes an instantiable class with two mutually exclusive channels (`v2-speech-focus` transient may-duck for car/voice mode; `v2-playback-focus` lasting `AUDIOFOCUS_GAIN` for card audio and ordinary read aloud), emitting `{"transient": true|false}` on loss. `audioplayers` uses `AndroidAudioFocus.none` on Android (cues stay exempt) and switches from `FramePositionUpdater` to `TimerPositionUpdater` (500 ms) so position ticks continue with the screen off.
7. **Android-only read-aloud controls**: gated behind `MediaControlsPort.controlsReadAloud`. Actions are Pause/Resume (including Pause during preparing) and Stop, with no seek and always generic privacy-safe titles (`readAloudPreparing` / `readAloudAction`), regardless of `attentionHideContent`. Non-Android platforms keep ADR-086 decision 5 unchanged.
8. **Confirmed service gating replaces `_deaf = 35` / `_silent = 37`**: native emits `serviceState` (`foreground | failed | stopped`, `token`, `reason`). Refusal pauses playback and sets `canPlay = false` only while hidden (continuing legally while visible) and clears on resume. A preparing car-mode auto-reading started while visible survives hiding while the service holds or is starting; new answers arriving while hidden still wait. Standard root-Back behavior (`popSystemNavigator`) is left unchanged.
9. **Manifest verification**: both `verify_v2_artifacts.py` and `verify_play_bundle.py` assert all three permissions and the exact `.MediaPlaybackService` attributes (`exported="false"`, `stopWithTask="false"`, `foregroundServiceType` `mediaPlayback`/`0x2`).

### Rationale

- Small Kotlin bridges preserve ADR-084 / ADR-086 without adding `audio_service` or Media3.
- Keeping a 10-minute paused hold follows Android Media3's documented default and avoids background FGS-start refusals on lock-screen/headset resume during ordinary pauses and long phone calls; permanent loss and dismissal still release immediately.
- Timer-based position sampling fixes `FramePositionUpdater` stalling when Flutter draws no frames with the screen off.
- Unified focus ownership fixes `audioplayers` hiding transient vs permanent loss and device TTS taking no focus outside car mode.

### Consequences

- ✅ Audio attachments and read aloud continue with the screen off or another app open across Android 7–17 in both builds, with generic privacy-safe controls for read aloud.
- ✅ Same APK and Play AAB behavior, enforced by both release verifiers.
- ⚠️ Requires a Google Play Console "Media playback" foreground service declaration and short demonstration video from the owner (note: `geolocator_android-5.2.1` also merges an unused `location` service into both builds).
- ⚠️ Android 17 attribution of audio played by external `TextToSpeech` engine processes, real OEM resume behavior after 10 min, and `POST_NOTIFICATIONS` denial surfaces require real-device acceptance testing.
- **Rollback:** stop requesting foreground promotion in `MediaControlsBridge` / set `controlsReadAloud = false`, remove the three permissions and `.MediaPlaybackService` together with their verifier assertions, and restore ADR-086's `_deaf`/`_silent` guards.

## ADR-088: Shared SSH Connection Pool and Default-Off SSH/Switch Diagnostics (2026-12-28)

**Status**: Accepted (owner chose Tracks A + C in parallel; Issue #760)

**Related**: #760, #711 (credential schema untouched); amends ADR-042 (v2 finite diagnostics fields and zero-alloc default-off observer), ADR-072, ADR-073, and ADR-074 (shared refcounted transport across Codex, Claude Code, and Antigravity). Files: `packages/codewalk_ssh/lib/src/{ssh_pool_key,ssh_transport,ssh_connection,ssh_pool,ssh_observer}.dart`, `packages/codewalk_ssh/pubspec.yaml`, `packages/harness_codex/lib/src/{codex_ssh,codex_link,codex_endpoint}.dart`, `lib/platform/ssh/{ssh_runtime,ssh_runtime_io,ssh_runtime_stub,ssh_diagnostics_bridge}.dart`, `lib/platform/sessions/{codex,claude,antigravity}/*_servers.dart`, `lib/platform/endpoints/{ssh_prober_io,probe_factory,probe_factory_connected}.dart`, `lib/features/hosts/hosts_controller.dart`, `lib/shared/diagnostics/{diagnostics_controller,switch_timing}.dart`, `lib/app/{composition_root,app_dependencies,v2_bootstrap,workspace_controller,performance_probe}.dart`, `lib/features/sessions/session_route_page.dart`, `lib/features/settings/diagnostics_settings_page.dart`, `tool/l10n/diagnostics_catalog.py`.

**Amendment (2026-12-31, #760).** Fewer round trips per action. The decisions below stand, except that decision 3 first frees the waiting shells, and one command replaces the SFTP directory check of ADR-073 decision 6 and ADR-074 decision 7 over SSH.

- **Evidence.** With the pool shipped, the owner still waited seconds. Medians on a real link (PC to mercury, 117 ms round trip, about 40 ended runs; `packages/harness_claude/benchmark/ssh_latency.dart`):

  | Action (Claude Code) | Before | After |
  |---|---|---|
  | Message to a live conversation | 1630 ms | 289 ms |
  | Open a live conversation | 4830 ms | 500 ms |
  | Open an ended conversation | 2832 ms | 498 ms |
  | Message to an ended conversation | 6277 ms | 1067 ms |
  | New conversation plus first message | about 7340 ms | 800 ms |

  Run the benchmark only over a real link: on loopback, even behind a delaying proxy, the kernel acknowledges at once and hides the cost of small packets waiting for one another.
- **No Nagle.** `ssh_dial_io.dart` opens the TCP socket with `tcpNoDelay`, which Dart leaves off. It cost about one extra round trip per command (565 to about 400 ms between two hosts 105 ms apart). `ssh_dial.dart` is the Web side of the conditional import.
- **Waiting shells.** `SshReadyShells` (`ssh_ready_shells.dart`) keeps two exec channels on each pooled primary transport, each with a `sh` that reads one command (a line count, then that many lines, with `read`, which takes no more than it needs) and `exec`s it. Command and stdin go in one round trip.
  - Each command keeps its own process, stdout, stderr, exit status and kill; nothing stays on the server when the channel ends.
  - Only text written by `shellCommand` (`sh -c '...`) goes there, because only that means the same to `sh` and to the login shell. `run` and `start` of `DartSshConnection` use them; the local connection, PTY shells, SFTP, forwards and overflow transports do not.
  - They stop for that transport when opening one takes under 60 ms (on a LAN, reading the command costs more than it saves), when the server refuses a channel, or when one ends unasked. A refused channel open first ends the waiting shells, waits up to 3 s until the server has freed their channels (it keeps each until its process ends), and tries once more, before the overflow of decision 3.
  - A shell that ends without its whole command says so with exit 75 and a random mark of its own, which the command never sees. Only then, and only for a command that a waiting shell took, does `run` repeat it, in a channel of its own; `start` does not repeat. Any other end is reported as before, so an uncertain write stays uncertain and is reconciled by its UUID.
  - `shellQuote` writes backslashes outside of the single quotes. fish, as a login shell, reads two of them inside as one, which broke the scripts that hold `\\`.
- **Fewer trips in the harness layer.**
  - The Claude Code run listing starts no process per ended run (0.55 s to 12 ms for 21 runs); an ended run reports size 0.
  - `ClaudeRuns.learn` and `AntigravityServer.runs` take the state root from the connection's probe instead of probing again at the first launch.
  - The Claude Code launch script carries the `initialize` line (12th argument), written to the input before anything else; the first follower reads its answer from byte 0. A conversation just created is hydrated without reading owners or history.
  - A followed run with nothing owed takes a message without a state read. When the write is unanswered or the run is dead, `claude_session_delivery.dart` reads the run's state and, if it ended, its output and the conversation: the message goes to another run, once at most, only when both reads say that nobody has it, and a read that keeps failing leaves it uncertain. Ownership and the run are checked again right before each new write.
  - `resolveDirectory` (`directories.dart`, `cd -P` and `pwd -P`) replaces the SFTP realpath and stat before launches over SSH in the Claude Code, Antigravity and OMP slots; local connections keep the file check.
- **Rejected.** A multi-request runner over one channel (output framing, stdin and output staged in temporary files, one command blocking the next, resynchronization after a timeout); a daemon or installed helper (nothing may be installed or stay running); the input inside the command line (the user's text would show in `ps`); caching the directory check or the owners (stale answers); reading history in parallel with the owners (a run ending between both reads would lose its last lines).
- **Consequences.** ✅ The gains above, with `dartssh2` used only through its public API. ⚠️ A shell with a slow `read` gains less (bash as `sh`: about 100 ms for the 15 KB launch script on an ARM server). ⚠️ Up to two of the channels a server allows are held per primary transport until a refusal frees them. **Rollback:** do not pass `ready` in `_LeaseState` (`ssh_pool.dart`), which returns every command to a channel of its own; the other parts are independent.

### Context

Codex, Claude Code, and Antigravity each dialed separate SSH connections keyed by raw `'$endpoint $secret'` with a 20-second linger, and `DartSshConnection.close()` tore down the entire underlying transport. Moreover, `dartssh2` 4.5.0's `SSHKeepAlive` swallows errors and `ping()` has no timeout, so half-open sockets stayed open until a caller failed. App Logs (`ADR-042`) had no SSH phase, channel-count, refusal, UI-stall, or switch-latency events to separate reconnect overhead from OpenSSH `MaxSessions` contention or UI-isolate stalls.

### Decision

1. **Shared refcounted `SshConnectionPool` (`packages/codewalk_ssh`)**: one authenticated transport per length-prefixed SHA-256 `SshPoolKey` covering `(lowercased host, effective port, user, auth kind, password or private key, passphrase, confirmed host-key type, confirmed host-key blob)`. Unconfirmed (`identity == null`) and `changedHostKey` attempts never pool; `changedHostKey` evicts idle entries for that host and port. `SharedSshLease` stays separate from `SshConnection` so existing test fakes remain unchanged.
2. **Per-lease channel ownership and single-flight dials**: each lease owns and tears down only the `exec`/`start`/`shell`/`forwardLocalUnix`/`sftp` channels opened through it (destroying any late-opening channel after close). Concurrent dials coalesce onto one in-flight dial per key; cancelling or timing out one waiter never cancels the shared dial. Per-harness server `linger` stays 20 s.
3. **Reactive overflow retry (not Option B semaphore)**: on pre-command `SSHChannelOpenError` or `SSHChannelRequestError` refusal for `exec`, `shell`, or `sftp` (never Codex Unix forwards and never after a channel opens), retry once on an overflow transport capped at 3 transports per key, emitting an `overflow` event.
4. **Foreground/background linger, bounded `verify()`, and revocation**: idle transports stay warm for 3 min in foreground (`resumed`, `inactive`) and are capped at 20 s in background (`paused`, `hidden`, `detached`), sweeping stored `idleSince` on resume to handle frozen mobile timers. Health probes (`probe: true`) do not extend `idleSince`. Bounded single-flight `verify(8 s)` runs on idle reuse (>30 s), resume, route change, and exec timeout, removing failed entries before closing so holders coalesce into one redial. `retain(Set<SshPoolKey>)` on complete, error-free profile reconcile evicts idle unsaved keys immediately and retires held ones. Manual Add/Edit/Renew verification uses a fresh-dial prober (`fresh: true`).
5. **Non-destructive probe adoption**: Claude and Antigravity `_adopt` keep the live lease, generation, and channels unchanged when the incoming probe lease shares the same underlying transport (`sameSshTransport`), closing only the redundant probe lease.
6. **Default-off `SshObserver` and finite diagnostics (amends ADR-042)**: `packages/codewalk_ssh` emits sealed, `String`-free `SshEvent` subtypes only when `observer != null && observer.enabled` (no `Stopwatch`, event, timer, or frame callback when disabled). `DiagnosticsController` adds finite `DiagnosticDetail`, optional `count`, opaque per-run `link` (reset on clear/disable), keep-newest `copyFiltered` (64 KiB cap), `ssh*`, `serverProbe`, `sessionSwitch`, `projectSwitch`, `appResume`, and `uiStall` (lag >= 200 ms and slow frames per 10 s while enabled and foreground). Conditional `lib/platform/ssh/ssh_runtime.dart` keeps `dartssh2` out of Web builds.

### Rationale

- Reusing authenticated transports eliminates repeated TCP, key exchange, auth, and key-parse latency across session, project, and harness switches while keeping per-harness RPC/catalog state isolated.
- Keeping Option B (channel semaphore/queue) out of scope avoids premature admission complexity until real-device Track C logs confirm whether `MaxSessions` refusals actually occur.
- Reactive overflow retry capped at 3 prevents sharing one transport across harnesses from regressing `MaxSessions` capacity.
- Fresh-dial manual verification prevents a warm pooled connection from masking a revoked password or changed host key.

### Consequences

- ✅ Switches across harnesses/projects sharing identical confirmed SSH access reuse one warm connection with single-flight redial and per-lease teardown isolation.
- ✅ Raw secrets are no longer stored as `*_servers.dart` map keys.
- ✅ Default-off diagnostics give empirical breakdown of dial/handshake/open/exec/refusal/`uiStall`/switch latency with zero allocations when disabled and zero content/credentials/addresses emitted.
- ⚠️ Real-device latency gains and `MaxSessions` contention remain to be measured by the owner with App Logs enabled before deciding on Option B.
- ⚠️ `verify(8 s)` on a saturated link could falsely close a busy transport; Track C logs `verifyFailed` so the timeout can be tuned if needed.
- **Rollback:** switch `CodexServers`, `ClaudeServers`, `AntigravityServers`, and `ssh_prober_io.dart` back to unpooled `SshConnection.connect`; detach `SshDiagnosticsBridge` and `PerformanceProbe` while preserving existing App Logs behavior.

---

## ADR-089: Local "This computer" Host Seam and Hardened Local OpenCode Access (2026-12-28)

**Status**: Accepted ✅ (amended 2026-12-29 by ADR-090: macOS enabled in `_localSystems` for OpenCode, Codex, and Claude Code; Antigravity remains Linux-only; and by ADR-092: a fresh OpenCode can be installed from the app on Linux; and 2026-12-30 by ADR-095: Windows enabled for OpenCode only, without a POSIX shell)  
**Related**: #763 (Linux first; macOS pending #249 behind `_localSystems`, Windows later), #765 (in-app harness install out of scope), #761 (OMP reuses the same seam); amends ADR-072, ADR-073, and ADR-074 (local execution alongside SSH without changing harness protocols). Files: `packages/codewalk_ssh/lib/src/{host_connection,local_connection,local_environment,ssh_connection}.dart`, `packages/codewalk_ssh/lib/local.dart`, `packages/codewalk_core/lib/src/{endpoints,harness_options}.dart`, `lib/platform/profiles/{endpoint_profile_store,profile_catalogs}.dart`, `lib/platform/endpoints/{connect_options,local_detect*,local_host_io,local_opencode_io,local_opencode_stub,local_prober_io,local_prober_stub,opencode_transport,probe_factory*}.dart`, `lib/platform/sessions/{opencode_profile_slot,session_catalog_factory_connected,session_history_factory_connected}.dart`, `lib/features/hosts/{add_server_panel,hosts_controller,server_switcher}.dart`, `lib/app/{composition_root,workspace_controller}.dart`, `packages/harness_codex/lib/src/codex_ssh.dart`, `packages/harness_claude/lib/src/{claude_mcp,claude_scripts,claude_side_question}.dart`, `packages/harness_antigravity/lib/src/{antigravity_models,antigravity_scripts_runs}.dart`.

### Context

Users working on a desktop machine asked for a "This computer" connection option across OpenCode, Codex, Claude Code, Antigravity, and future harnesses (#761) without configuring SSH. Harness protocols differ (OpenCode HTTP/SSE, Codex daemon over Unix socket, Claude Code stream-json, Antigravity ACP), so local execution must share the host abstraction rather than force ACP. Existing released builds cannot parse a new endpoint scheme inside the shared profile catalog, desktop apps launched from menus lack login-shell `PATH`, agents must keep running after the app exits, and local OpenCode credentials live in a registration file that must never leave loopback or reach an unrelated listener.

### Decision

1. **`HostConnection` seam and SSH-only pool**: `packages/codewalk_ssh` introduces `HostConnection` (`done`, `close`, `run`, `start`, `forwardLocalUnix`). `SshConnection` extends it and alone keeps `sftp` and `shell`; `SshConnectionPool` remains typed to `SshConnection`. `LocalHostConnection` is exported only from `package:codewalk_ssh/local.dart`, tracks pending `run` completers in a set (never retaining completed results on `done.then`), rechecks closure right after `_spawn`, and uses a quiet watcher for `start` streams.
2. **Downgrade-safe `local://computer/` catalog**: local profiles use `EndpointProfile.localEndpoint` (`local://computer/`) stored exclusively in `cw2.localProfiles` (`EndpointProfileStore.localCatalog`), loaded independently so older builds never read or reject them; `existingV2Installation` includes `localCatalog` so local-only installs are not treated as fresh.
3. **Login environment and `sshd`-like state root**: `LocalEnvironment.read` captures the login shell environment once per app run (and on refresh) via `$SHELL -ilc`, then `-lc`, falling back to process env (5 s timeout, NUL-framed between markers, values never logged or placed in argv), stripping AppImage loader variables and inherited `SSH_*` except `SSH_AUTH_SOCK`. For CodeWalk's own runs, journals, and locks, `stateHome` is probed with a clean environment plus `SSH_CLIENT`/`SSH_CONNECTION`, socket stdin, and `/etc/environment` so local and SSH access share the same root; `sshd`-only overrides (such as `SetEnv XDG_STATE_HOME`) can split discovery and locks and are documented as a caveat in `BEHAVIOR.md`. Runner/helper scripts unset `CODEWALK_LOCAL`, `CODEWALK_STATE_HOME`, and `CODEWALK_SCOPE` before `exec`.
4. **Detachment**: on Linux, detached runs and services use `systemd-run --user --scope --collect --quiet` (with `--expand-environment=no` when a one-time probe confirms arguments stay intact) with `setsid` fallback; macOS keeps `perl` `setsid` behind `_localSystems`.
5. **Hardened local OpenCode discovery and lifecycle**: CodeWalk reads OpenCode's official `service.json` registration, accepts only loopback addresses, keeps the password only in memory, and never stops, replaces, or configures the service. Both HTTP and WebSocket transports force `findProxy: (_) => 'DIRECT'` and a loopback-only `connectionFactory` (rejecting proxy arguments and any non-loopback literal or lookup, trying validated loopback addresses in order via `ConnectionTask.fromSocket`). Before sending the password or deciding the service is absent, `_pidState` verifies `ps -o args= -p <pid>` with a 3-state result failing closed on `unknown`. Verified registrations are cached only when `found.canUse`, paired atomically via `verifiedConnection()` with the Linux `/proc/<pid>/stat` start token (excluding zombies), and rechecked in `connection()`, after probing, and before and after each socket connect. WebSocket transports rebuild only when `url`, `pid`, or start token changes (not on password/id rotation). Startup error output uses `harnessMessage`.
6. **Passive reads and guarded explicit start**: catalog, history, and live-slot transports use `starts: false` so app restore, background feeds, reconnects, and history reads never restart a stopped service. Explicit server open runs `HostsController.prepareOpen` -> `prepareLocalEndpoint` (OpenCode only, respecting the 30 s failure pause) inside `WorkspaceController.selectServer`'s `_switching` guard, revalidates target existence/binding before persisting selection, allows opening an already-selected stopped local server, and surfaces redacted CLI failure messages. Explicit Check connection uses `fresh: true`.
7. **Product boundaries**: Linux ships first with macOS kept behind `_localSystems` in `connect_options.dart` until sandbox removal (#249); Allow all / Auto-approve starts enabled locally with no warning; Claude Code and Antigravity offer no local terminal (OpenCode and Codex keep theirs); missing/outdated harnesses show the vendor's command to copy.

### Rationale

- Sharing `HostConnection` preserves every adapter protocol unchanged and lets future harnesses (such as OMP, #761) target both SSH and local connections from day one.
- Separating `cw2.localProfiles` guarantees downgrade safety without altering existing server catalogs or credentials.
- Forcing `DIRECT` proxying, loopback-only dialing, 3-state PID inspection, and `/proc` start-token rechecks closes ambient-proxy credential leaks and stale-registration hijacking without relying on OpenCode's destructive `ensure`.
- Keeping catalog/history/slot transports passive prevents unexpected background restarts while guarded explicit open preserves smooth one-tap startup and error visibility.

### Consequences

- ✅ Linux users can run OpenCode, Codex, Claude Code, and Antigravity locally with zero SSH setup, persistent detached turns, and shared local/SSH runs and locks under standard environments.
- ✅ Older builds continue loading remote servers unaffected by `cw2.localProfiles`.
- ✅ Local OpenCode passwords never leave loopback or reach recycled/proxy endpoints.
- ⚠️ `sshd`-only overrides (e.g., `SetEnv XDG_STATE_HOME`) can split run discovery and locks between local and SSH; avoid concurrent local and SSH writes to the same conversation in that setup.
- ⚠️ Local terminal for Claude Code and Antigravity, Windows, and in-app installation (#765) remain follow-ups; macOS moved into `_localSystems` (except Antigravity) under ADR-090.
- ⚠️ Real-device validation of desktop-session exit behavior remains outside automated CI.
- **Rollback:** remove Linux from `_localSystems` in `connect_options.dart` and revert `local_opencode_io.dart`/catalog wiring; `cw2.localProfiles` stays isolated from remote catalogs.

---

## ADR-090: Unsandboxed macOS Distribution, Container Migration, and Login Keychain via `/usr/bin/security` (2026-12-29)

**Status**: Accepted ✅  
**Related**: #249 (macOS sandbox removal, migration, and runner fallback), #763 (enables macOS for OpenCode, Codex, and Claude Code; Antigravity remains Linux-only); amends ADR-089 (removes the pending macOS sandbox block). Files: `macos/Runner/{DebugProfile,Release}.entitlements`, `macos/Runner/{ContainerMigration,MainFlutterWindow}.swift`, `macos/Runner.xcodeproj/project.pbxproj`, `macos/RunnerTests/RunnerTests.swift`, `lib/platform/storage/{login_keychain_io,login_keychain_stub,old_data_factory,secret_storage,credential_factory_io}.dart`, `lib/platform/push/push_secrets.dart`, `lib/platform/voice/speech_key_store_io.dart`, `lib/shared/storage/old_data.dart`, `lib/app/{old_data_gate,app_dependencies,app_preferences_controller,composition_root,v2_bootstrap}.dart`, `lib/main_v2.dart`, `lib/features/settings/{old_data_card,updates_settings_page}.dart`, `lib/platform/endpoints/{connect_options,local_opencode_io,probe_factory_connected}.dart`, `lib/shared/voice/local_stt.dart`, `lib/platform/voice/api_speech_dictation_io.dart`, `.github/workflows/{build-macos,release}.yml`, `tool/ci/notify_run.sh`.

### Context

Up to v2.122.0, CodeWalk's macOS release builds enabled the App Sandbox (`com.apple.security.app-sandbox = true`) while remaining ad hoc signed (`CODE_SIGN_IDENTITY = "-"`). Running local harnesses (#763) requires spawning processes, reading login environments, and opening Unix sockets outside the sandbox. Measurements on macOS 15 and 26 Intel runners showed two constraints: (1) ad hoc sandboxed builds were refused the data-protection keychain (`-34018`), so shipped builds never stored secrets; and (2) items created directly by an ad hoc build in the login keychain prompted for the keychain password on every app update even with an open access list.

### Decision

1. **Remove App Sandbox**: remove `com.apple.security.app-sandbox` (and sandbox-only entitlements) from `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`. CodeWalk continues to ship outside the Mac App Store.
2. **Staged, copy-not-move container migration**: `ContainerMigration.swift` runs on startup before any Dart storage opens. It recovers any interrupted commit journal first, parses and validates the container plist before staging, copies missing files from `Application Support/<bundle>` into a `.cw2-staging` folder, and publishes either by an atomic directory rename (when `support` does not exist) or a persisted commit journal with backup bytes that rolls back on error or Skip. The container is never modified or deleted, caches are skipped, only NSError domain and code are logged, and retries merge validated catalog indexes (`cw2.endpointProfiles.index`, `cw2.harnessProfiles.index`, `cw2.localProfiles.index`; full ID/label/URL contract, retired markers, `maxProfiles = 100`) and `cw2_blobs/pins.json` (preserving newer owners, failing on unreadable pins). While old data waits for retry, `AppPreferencesController.skipFirstRunDefaults` keeps missing Classic defaults in memory across launches and records explicit resets in `cw2.containerMigration.cleared` (honored then removed by migration). A failed migration holds the app at `OldDataGate` (localized Try again / Start without old data with confirmation); Settings > Version and updates keeps Retry reachable via `WaitingOldData.retryScheduled`.
3. **Login keychain via `/usr/bin/security` (owner Option A, 2026-12-29)**: `LoginKeychain` stores server credentials, push registrations, and voice keys in the explicitly resolved login keychain (`security login-keychain`), passing values only on stdin (`-i`, never argv), with a 20 s subprocess timeout and cross-instance per-key serialization via `KeySerialExecutor`. Values above 3,000 base64 characters split into parts under a non-secret `$key.pending` pointer for crash recovery; `write` rolls back safely without masking the original exception, and `read` completes interrupted multipart removals before returning `null`. Speech dictation (`readApiKeyStrict`) refuses to upload audio without auth when keychain reads fail.
4. **Enable macOS local harnesses (except Antigravity)**: add `TargetPlatform.macOS` to `_localSystems` in `connect_options.dart`, enforce per-harness `_localAllowed` in `probe_factory_connected.dart` so a saved Antigravity profile stays unsupported on macOS, and require a verified process start token on every platform (`ps -o state=,lstart= -p <pid>` on macOS, `/proc/<pid>/stat` on Linux; `null` always fails closed).
5. **Release runner fallback**: keep reusable `build-macos.yml` (`macos-15` first, `macos-26` fallback) already shipped in v2.122.0 (`559f8043e`).

### Rationale

- Removing the sandbox unblocks local harnesses without inventing an external helper daemon while keeping existing `~/Library` layouts upgrade-safe.
- Staging copies and parsing preferences before committing ensures failures and skips never leak half-migrated state, while catalog index merging avoids stranding old servers after retry.
- Using `/usr/bin/security` avoids repeated keychain prompts across ad hoc updates at the explicitly accepted cost of same-user read access while the login keychain is unlocked.
- Requiring non-null macOS process start tokens and per-harness runtime gating closes the exact PID-reuse and Antigravity gaps exposed by turning macOS on.

### Consequences

- ✅ macOS users can run OpenCode, Codex, and Claude Code locally without SSH and keep saved servers/settings across sandbox removal.
- ✅ Updates no longer trigger per-secret keychain password prompts on ad hoc builds.
- ✅ Migration failures fail closed with localized recovery and zero container mutation.
- ⚠️ Any program running as the same user can read secrets stored via `/usr/bin/security` while the login keychain is unlocked; stricter isolation and notarization require a Developer ID signature.
- ⚠️ Real-Mac validation with SIP enabled (container TCC prompt, microphone, location, file saving, `install.sh` update, and optional Desktop/Documents/Downloads usage descriptions) remains pending owner testing.
- **Rollback:** restore sandbox entitlements and remove `TargetPlatform.macOS` from `_localSystems`; the container remains untouched for older builds, though data written after migration lives in unsandboxed locations (`Application Support/<bundle>`, unsandboxed `NSUserDefaults`, login keychain) and is not visible to older sandboxed builds without copying it back.

---

## ADR-091: Oh My Pi (OMP) Adapter over RPC, File-Scanned Listing, and On-Device Form/Attachment Guards (2026-12-29)

**Status**: Accepted

**Related**: ADR-058 (Canonical Model), ADR-074 (Antigravity Detached Runs), ADR-088 (SSH Connection Pool), ADR-089 (Local Host Seam)

### Context

Issue #761 adds support for Oh My Pi (`omp` >= 19.8.15). Recordings against the v19.8.15 Linux binary showed four critical behaviors:
1. Opening a session over RPC (`--resume`, `switch_session`, `open_session`) appends `session_activation` and claims the write lease immediately, even for read-only inspection; a second opener is silently moved to a sibling session id.
2. `omp` exposes no read-only daemon health check; `omp ps --json` answers identically with no daemon or a broken daemon, while in-process `get_session_lease` claims `held` even when the daemon is missing.
3. `ask` HTML forms ignore `min`/`max`/`required` on the server, and PDFs or corrupt images are silently replaced with `[image omitted: undecodable ...]` with no error frame.
4. Turning `approvalMode` from `yolo` to `always-ask` via `--config` takes up to ~1 s to apply live, so turning Allow all off must replace an idle run before the next message.

### Decision

1. **File-scanned listing and history:** `ompListScript` (`awk`) and `ompReadScript` scan saved session JSONL files directly; listing, projects, and history never start `omp` or claim its lease.
2. **Detached RPC runs with lease fencing:** writing runs launch `omp --mode rpc-ui --config <overlay>` using shared `codewalk_ssh` detached helpers and `lib/platform/sessions/host/`. Launch pre-writes `negotiate_protocol` (2), `set_event_filter`, and `get_state`, checks `sessionId` matches (else stops as held elsewhere), and polls `omp session lease --json -- <id>` for ~3 s (else stops as `ompDaemonUnavailable`).
3. **Shared host hooks:** `HostAttachments` gains an optional `reject` callback so OMP refuses PDFs and undecodable images (decoded in `Isolate.run` with `package:image`) before sending. `HostOutbox` gains an optional `fate` callback so `abort_and_restore_queue` (`returned`) and `success: false` (`refused`) settle outbox rows without a timeline echo.
4. **On-device form validation and unsupported dialogs:** `SessionFormCard` validates active fields with `brokenFormRule` (`required` including whitespace-only, `minimum`, `maximum`, `minLength`, `maxLength`, `pattern`, `format`, `const`) and renders unsupported null-spec forms with title and Dismiss only.
5. **Scope limits:** Linux-only locally (and SSH on Android/desktop; unavailable in browsers), no quota source, no rename/delete, and `omp`'s sub-agents run in `yolo` without asking.

### Consequences

- ✅ Reading and listing never mutate session files or collide with terminal `omp` runs.
- ✅ Broken daemons, held sessions, invalid form answers, and silently dropped PDFs/corrupt images fail visibly instead of silently diverging.
- ⚠️ Opening a session over RPC for writing still appends a small `session_activation` entry (and `session_exit` on stop) even if a subsequent action is refused.
- ⚠️ `omp` has no read-only daemon health check prior to launch, and versions newer than 19.8.15 have breaking-change risk.
- **Rollback:** remove `HarnessOption(kind: 'omp', ...)` from `connect_options.dart` and return `null` from `omp_entry_io.dart`.

---

## ADR-092: Installing a Harness from the App, from the Vendor's Published File (2026-12-29)

**Status**: Accepted ✅  
**Related**: #765, #766 (reuses the port), #310 (service adoption, pairing and migration stay there), ADR-058 (harness-neutral architecture); amends ADR-089, which left in-app installation out of scope. Files: `packages/codewalk_core/lib/src/harness_install.dart`, `lib/platform/endpoints/{local_installer,local_installer_io,local_installer_stub,opencode_installer_io,single_file_archive_io,connect_options,local_opencode_io}.dart`, `lib/platform/releases/apk_fetcher_io.dart`, `lib/features/hosts/{harness_install_dialog,add_server_panel}.dart`.

### Context

"This computer" (ADR-089) could only show the vendor's command when a harness was missing. OpenCode's command is `curl | bash`: it runs remote code that can change at any time, edits shell files and gives no plan to review. OpenCode also publishes, for each system, one archive with its size and SHA-256. The same data folder may belong to OpenCode 1, and even `opencode --version` creates its folders (observed with 2.7.0), so neither an installation nor its check may touch the user's home carelessly.

### Decision

1. **Neutral port, narrow scope**: `HarnessInstaller` in `codewalk_core` offers `installs`, `plan` and `install`; screens ask the port, never the harness name. The only implementation, `OpenCodeInstaller`, covers a fresh OpenCode on Linux x64 and arm64. Updates, other agents, macOS, Windows, SSH targets, phones and browsers keep the vendor guidance to copy.
2. **The vendor's latest published file**: the plan comes from `https://opencode.ai/update/api/latest/cli/opencode` and is accepted only for a supported v2 version, the exact file address of that version, a valid SHA-256 and a bounded size. Every request and redirect must stay on `https://opencode.ai`. No vendor script runs.
3. **Consent is one plan**: the dialog shows the computer, version, address, size and program file before anything is written. Only the latest plan is accepted, and only once.
4. **Fresh computers only**: an existing program or link, a live or uncertain service, or an `opencode` data folder refuses the installation. This is checked for the plan, again before the download, and again before publishing.
5. **Staged and proved**: the download goes to a private folder beside the destination and must match the plan's size and SHA-256. The archive must hold exactly one regular file named `opencode`. The program then runs with `--version` in a temporary `HOME`, without the user's variables, and must report the planned version.
6. **Published without replacing**: a hard link puts the program at `~/.opencode/bin/opencode`; unlike a rename, it never replaces a file. The stage is then removed. A file lock plus an in-process flag allow one installation at a time per user.
7. **Nothing else changes**: no service is started, no server is saved and no shell file is edited. When a terminal would not find the program, the dialog shows the `PATH` line to copy. The add form then checks the installation, and saving stays with the user.

### Rationale

- A version pinned in the app would go stale with each app release, and OpenCode updates itself anyway.
- The digest comes from the same vendor origin over TLS. It proves integrity, not independence from a compromised vendor: the same trust as the vendor's own installer.
- Running the staged program tests compatibility on the actual computer, before anything is in place.
- Qualification on 2026-12-29 with 2.7.0: both archives matched the published size and SHA-256 and hold exactly one regular file; both programs need glibc 2.17. The arm64 program ran in an offline sandbox and left no process. The x64 program was not executed by us; there, the staged run on the user's computer is the first proof and fails closed.

### Consequences

- ✅ A fresh Linux computer gets OpenCode from a reviewed plan, without a terminal or a remote script.
- ✅ A failure or cancellation before publishing leaves no program in place, and existing installations are never replaced.
- ⚠️ A filesystem without hard links or mounted `noexec` refuses; the manual command remains.
- ⚠️ A data folder left by a removed OpenCode also refuses, since it may be OpenCode 1's.
- ⚠️ The user adds the `PATH` line by hand; CodeWalk finds the program without it.
- ❌ A compromised vendor origin is not detected.
- **Rollback:** make `createHarnessInstaller()` return `null`; the manual guidance remains.

---

## ADR-093: A First-Run Assistant that Looks without Starting or Saving (2026-12-29)

**Status**: Accepted ✅  
**Related**: #766 (replaces #447), #763 (ADR-089, This computer), #765 (ADR-092, installation), #744 (ADR-085, the invite that waits), #310 (managed service, out of scope), ADR-058 (harness-neutral architecture), ADR-072 (SSH access). Files: `lib/features/setup/`, `lib/app/{app_shell,app_router,composition_root}.dart`, `lib/features/hosts/{hosts_controller,add_server_panel}.dart`, `lib/platform/endpoints/{probe_factory_connected,ssh_prober_io}.dart`, `packages/harness_codex/lib/src/codex_ssh.dart`.

### Context

A new user met an empty workspace, then an empty server list, then a form that asks for one harness at a time. Nothing said what CodeWalk or an agent is, nor which agents a computer already has. The app must not bother people who already use it, and the existing footprint check misses whoever opened v2 and never saved a server. Looking for agents must also be harmless, while the usual Codex check over SSH starts its daemon.

### Decision

1. **New means storage created in this run.** The mark `cw2.setup.assistant` becomes `pending` only when the schema marker was absent, no server or update choice existed and no old data waits. It is prepared in `loadAppDependencies`, before the first frame. Any doubt or read error counts as an installation in use.
2. **Only a mark is kept**: `pending`, `skipped` or `done`. An unfinished assistant starts over; nothing typed is stored.
3. **One route, reusing what exists**: `/setup` holds the steps. *(Owner amendment, 2026-12-30, #778: Add server in Servers opens it as well, instead of the add form, and returns to the list.)* The add form, the connection check and save, the reviewed installation, the vendor guidance and the first draft are the ones the app already had.
4. **Looking is its own kind of check**: `HostsController.look` uses the prober that starts no service, touches no saved server and authorizes no save. Over SSH, Codex answers with `codex --version` there. Saving still needs a full check, started by a tap on Use.
5. **One sign-in first**: over SSH the first agent's check settles identity and sign-in, and only then are the others checked, each over its own connection.
6. **The tour only starts when asked**, so no "seen" mark exists. It finds its targets by anchors that widgets register, and passes over the missing ones.

### Rationale

- The schema marker is the one trace every v2 run leaves, so an update can never look like a new installation.
- Separate connections reuse each harness's own check unchanged. One shared connection would need a second path for each harness to save a few handshakes.
- Rejected: opening whenever there is no server, which would bother those who removed theirs; adding every ready agent at once; starting the tour by itself.

### Consequences

- ✅ A new user reaches the first conversation without passing by Servers, and nothing is installed, started or saved without a tap.
- ✅ A new harness appears in the assistant by declaring its connection methods.
- ⚠️ If the app dies between creating its storage and writing the mark, the assistant does not open by itself; Set up server still opens it.
- ⚠️ A look runs the vendor's own version and status commands with the user's home, since version managers find the program through it. Such a command may create the agent's folders (observed with `opencode --version`); CodeWalk itself writes nothing.
- ⚠️ A search over SSH opens one connection for each harness, up to three at once.
- ⚠️ Clearing the site data in a browser counts as a new installation.
- **Rollback:** do not call `prepare`, so it never opens by itself; Set up server and Settings can point back to `/hosts`.

---

## ADR-094: Windows Updates Swap Two Folders after the App Closes (2026-12-30)

**Status**: Accepted ✅  
**Related**: #770, #312 (updater), #211 (v1's updater flagged by Defender), ADR-060 (release channels). Files: `windows/updater/`, `windows/runner/flutter_window.cpp`, `lib/platform/releases/{windows_installer_io,desktop_archive_io}.dart`, `lib/shared/releases/desktop_update.dart`, `install.ps1`, `uninstall.ps1`.

### Context

Windows does not let a running program's files be replaced. CodeWalk 1 updated itself with a hidden PowerShell that ran the web installer with `-ExecutionPolicy Bypass`, which Defender flagged as a trojan, and which deleted the installation before copying the new one. CodeWalk 2 had no update inside the app on Windows, only that script.

### Decision

1. **The app prepares, a small program swaps.** The app downloads the exact release, checks it against the manifest and `SHA256SUMS` and unpacks it to `CodeWalk.update\payload`, beside the installation. `codewalk_updater.exe`, a native program without window, network or library of the app, ships in the package; the app starts a copy of it from `CodeWalk.update` and closes.
2. **Two renames in the same volume**: `CodeWalk` to `CodeWalk.old`, then the payload to `CodeWalk`. A rename happens whole or not at all, and fails while a file inside is in use.
3. **The old folder stays until the new version shows its first frame.** The updater creates an event named after the new process, which the runner sets; if the process ends before that, the folders go back and the old version opens.
4. **It waits for a process handle and never ends a process.** It answers the app before the app closes; another window of the same installation is a refusal.
5. **A `RunOnce` entry exists only during the swap**, so that a power cut between the renames is undone at the next sign-in. `install.ps1` undoes it as well.
6. **`install.ps1` uses the same folders, lock and order**, and keeps the `stage` and `apply` modes that installed CodeWalk 1 versions call.

### Rationale

- Every installation, shortcut and PATH entry that exists stays valid.
- Rejected: a fixed launcher with one folder per version, which also covers the power cut but converts every installation and adds a permanent part that cannot update itself (the owner chose the flat folder on 2026-12-30); running the shipped script, which needs `Bypass` on a default Windows; the app's own executable, which locks the libraries it would replace.

### Consequences

- ✅ A failed update leaves the previous version working, and says so.
- ⚠️ A power cut in the instant between the renames leaves nothing to open until the next sign-in or a run of the script; both versions stay on the disk. The same holds when a program keeps a folder in use for the whole time the updater tries to bring the old version back.
- ⚠️ A new version that breaks after its first frame is not undone.
- ⚠️ The updater is not signed, as the app is not: Defender or a policy may block it, and then the app stays open and shows the command.
- ⚠️ The first update inside the app is from the first version that ships the updater to the next one.
- **Rollback:** remove `Abi.windowsX64` from `currentUpdateTarget()`; the script keeps working.

---

## ADR-095: This Computer on Windows, for OpenCode Alone, through Windows' Own Calls (2026-12-30)

**Status**: Accepted ✅ (amended 2027-01-01, #763: Codex runs there too)  
**Related**: #763, ADR-090 (macOS), ADR-092 (installation), ADR-058 (harness-neutral architecture); amends ADR-089, which left Windows for later. Files: `lib/platform/endpoints/{local_opencode_host,local_opencode_io,local_host_io,local_detect_io,connect_options}.dart`, `packages/codewalk_ssh/lib/src/local_windows.dart`, `packages/codewalk_ssh/lib/local.dart`.

**Amendment (2027-01-01, #763): Codex too.** Decision 1 and the last ❌ consequence are amended in place and read as current truth; the rest stands. Files: `lib/platform/sessions/codex/windows_codex.dart`, `packages/harness_codex/lib/src/{codex_ssh,web_socket_messages}.dart`, `packages/codewalk_ssh/lib/src/{process_channel,byte_channel}.dart`.

- **Codex's own programs.** Its daemon for Windows listens on an AF_UNIX socket, which Dart cannot open there. CodeWalk runs `codex app-server daemon start` and, for each channel, `codex app-server proxy`, whose stdin and stdout carry the same WebSocket as elsewhere. The relay runs from the daemon's own copy of Codex (`managedCodexPath` in the JSON answer of `daemon start`), and from the user's `codex` only when that copy is not told or cannot be started: Windows replaces no program that is running, and a relay lives as long as the server is open, so the user's own `codex.exe` would resist an update. Nothing needs Git Bash, PowerShell scripts or WSL.
- **Seam.** `CodexMachine`, under `CodexSsh`, starts the daemon, opens a channel, reads icons and closes. The POSIX form is unchanged; `WindowsCodex` is the other. `ProcessChannel` and `RelayedByteChannel` in `codewalk_ssh` know no harness.
- **Closing.** The relay ends by itself once its input closes: within 5 ms in 9 of 9 runs with the real daemon and relay 0.180.0 on Linux, also when both of the app's pipes go at once, as when the app dies. This is not measured on Windows yet. So no Windows job object owns it; that was rejected because a child started by a `.cmd` before the assignment escapes it, and it adds signatures to maintain. If the relay is still there after 3 s, its process tree is killed (`taskkill /T /F`), since `codex` may be a `.cmd` around the real program. The relay notices a vanished server only when something is written, so a relayed WebSocket sends an unasked pong every 10 s.
- **Starting.** The daemon refuses an elevated process, and CodeWalk shows its message. The first start copies the CLI's package into the Codex home (about 490 MB estimated on one PC), so a start may take 3 minutes.
- **The server's system decides, not the app's.** Attachments (`<codexHome>\tmp`) and the terminal (`powershell.exe`) follow what `initialize` tells, and paths follow the form of those the server gives. This also holds for a Windows server reached another way.
- **Paths.** On a Windows server a typed `C:/p` or `//server/share` is opened in its `\` form, because Codex tells a conversation by its exact folder. A file note in a message that names a network path stays text, since only asking about such a file makes Windows sign in to another computer.
- **Commands to copy.** `HarnessOption` gains the optional `localInstallCommand` and `localUpdateCommand` (WinGet for Codex), so SSH servers keep their own commands in an app on Windows.
- ⚠️ No project icons on Windows: they are read with a POSIX script. CodeWalk does not clean the attachments in `<codexHome>\tmp`.
- ⚠️ Not verified yet: the real daemon and relay on Windows, the first copy, the terminal, and whether Codex's Windows sandbox reads `<codexHome>\tmp`. CI on Windows uses a stand-in for the relay.
- **Still out:** Claude Code, Antigravity and OMP. For Claude Code, the owner decided (2027-01-01) not to require Git for Windows if that can be avoided, so a proof of a small shell shipped with the app comes first.
- **Rollback:** take `HarnessConnectMethod.local` from Codex on Windows in `connect_options.dart`.

### Context

ADR-089 runs every local harness through a POSIX shell, which Windows does not have. OpenCode needs little of it, because it has a service of its own. On a real Windows 11 PC, OpenCode 2.7.0 used the same registration file (`opencode\service.json` under `XDG_STATE_HOME` or `%USERPROFILE%\.local\state`), with the same fields and a loopback address. The same `opencode service start` took 0.3 to 0.5 s, opened no window and left a service that outlives its parent.

### Decision

1. **Only OpenCode and, since 2027-01-01, Codex are offered locally on Windows.** Claude Code, Antigravity and OMP stay reachable there over SSH until their scripts and sockets have a Windows form.
2. **`LocalOpenCodeHost` holds only what differs by system**: the registration path, running the CLI, starting the service, looking at a process and its start token. `PosixOpenCodeHost` keeps the former behavior; `WindowsOpenCodeHost` uses `WindowsHost`. ADR-089's rules for verification, the password and loopback stay in one shared place.
3. **`WindowsHost` finds and runs programs without a shell of its own.** In each folder it looks for `.exe`, then `.cmd`: first the app's `PATH`, then the machine and user `PATH` in the registry, then known package-manager folders, never a relative one. The registry is read each time, so a new installation is seen without restarting the app. Arguments are constants of the app.
4. **Processes are looked at with Windows' own calls through `dart:ffi`.** The image name must contain `opencode`, and the creation time, read from the same handle, is the start token. Before anything is sent on a connection, the system's TCP table must say that the registered process is at its other end. A process that Windows says nothing of is unknown: no password is sent and nothing is started.
5. **WSL is another computer**: its OpenCode is not looked for.
6. **A missing OpenCode shows the vendor's WinGet command** to copy, from https://opencode.ai/v2/docs/ (checked 2026-12-30).

### Rationale

- The registration and the service command are OpenCode's own on both systems, so one small seam is enough and the security rules are not written twice.
- Rejected: requiring Git Bash or WSL, which a Windows user of OpenCode may not have; a PowerShell or `tasklist` subprocess for each check, which adds hundreds of milliseconds to each connection and has locale-dependent output; the `win32` package, large for a handful of calls.

### Consequences

- ✅ OpenCode runs on a Windows computer without SSH, Git Bash or WSL, under the same password and loopback rules as on Linux and macOS.
- ⚠️ `package:ffi` becomes a direct dependency of `codewalk_ssh`, and the signatures of the Windows calls are maintained here.
- ⚠️ The seam tests (`packages/codewalk_ssh/test/windows_host_test.dart`) run on `windows-latest` in CI; the app-level test (`test/v2/hosts/local_opencode_windows_test.dart`) runs only on a Windows machine, where `flutter test` needs Rust and MSVC.
- ⚠️ Installation from the app stays Linux-only (ADR-092).
- ❌ Claude Code, Antigravity and OMP still need SSH on Windows.
- **Rollback:** remove Windows from `_localSystems` in `connect_options.dart`; a saved entry then reads as unsupported.
