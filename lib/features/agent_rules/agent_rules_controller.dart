import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../app/workspace_chrome_controller.dart';
import '../../platform/agent/agent_rules_store.dart';
import '../../shared/agent/agent_instructions.dart';
import '../../shared/l10n/l10n_bridge.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_live_source.dart';
import '../hosts/endpoint_health_controller.dart';
import '../sessions/sessions_controller.dart';
import '../sessions/workspace_draft_controller.dart';
import 'agent_rules_run.dart';

/// What the card shows (#744). [progress] is null while it only invites.
@immutable
final class AgentRulesCardView {
  const AgentRulesCardView({
    required this.update,
    this.progress,
    this.light,
    this.fallback,
    this.canAlways = false,
    this.session,
  });

  /// The rules were there before and changed, rather than a first invite.
  final bool update;
  final AgentRulesProgress? progress;

  /// The recommended model, else the server's own by name, when known.
  final LightModel? light;
  final String? fallback;
  final bool canAlways;

  /// The run's conversation, once there is one.
  final SessionRef? session;
}

final class _Offer {
  const _Offer(
    this.profile,
    this.directory, {
    required this.update,
    this.defaults = const DraftDefaults(),
    this.always = false,
  });
  final EndpointProfile profile;
  final String? directory;
  final bool update;
  final DraftDefaults defaults;

  /// The user already agreed to updates without a tap.
  final bool always;
}

/// Invites the user to teach their agent about CodeWalk, at a quiet moment
/// after everything was seen to work, and runs what they accept (#744).
final class AgentRulesController extends ChangeNotifier {
  AgentRulesController({
    required this.catalog,
    required this.health,
    required this.drafts,
    required this.chrome,
    required this.directory,
    required this.store,
    required this.localizations,
    this.blocked,
    this.gates = const [],
    this.revision = agentRulesRevision,
  });

  final SessionsController catalog;
  final EndpointHealthController health;
  final WorkspaceDraftController drafts;
  final WorkspaceChromeController chrome;
  final SessionLiveDirectory? directory;
  final AgentRulesStore store;
  final L10nBridge localizations;

  /// Whether something else has the user's attention, such as a notice or a
  /// tour (#447); [gates] tell when that may have changed.
  final bool Function()? blocked;
  final List<Listenable> gates;
  final int revision;

  /// How long the moment has to stay quiet.
  static const quiet = Duration(seconds: 2);

  late final _sources = Listenable.merge([chrome, drafts, ...gates]);
  bool _started = false;
  bool _disposed = false;

  /// The host on screen, and whether its place is free: nothing over it and
  /// no field with the keyboard.
  Object? _host;
  bool _free = false;

  Timer? _quiet;
  Timer? _dismissal;
  bool _considering = false;

  /// Servers seen to end a conversation's turn, and those with nothing left
  /// to offer in this run of the app.
  final _proven = <String>{};
  final _settled = <String>{};

  /// One invite closed is enough for one run of the app.
  bool _declined = false;
  DateTime? _retryAt;
  static const _retryFirst = Duration(seconds: 30);
  static const _retryCap = Duration(minutes: 10);
  Duration _retryWait = _retryFirst;

  _Offer? _offer;
  _Offer? _running;
  AgentRulesRun? _run;
  AgentRulesProgress? _progress;
  SessionRef? _session;
  bool _hidden = false;
  AgentRulesCardView? _card;

  /// The entries read so far, for the settings.
  final _entries = <String, AgentRulesEntry>{};

  AgentRulesCardView? get card => _card;

  static String _key(EndpointProfile profile) =>
      '${profile.id}:${profile.bindingRevision}';

  void start() {
    if (_started || _disposed || directory == null) return;
    _started = true;
    _sources.addListener(_changed);
    _changed();
  }

  /// Tells whether the place of [host]'s card is free.
  void report(Object host, {required bool free}) {
    if (identical(_host, host) && _free == free) return;
    _host = host;
    _free = free;
    _changed();
  }

  void leave(Object host) {
    if (!identical(_host, host)) return;
    _host = null;
    _free = false;
    // During the unmount: nobody is left to rebuild.
    scheduleMicrotask(_changed);
  }

  // --- when ----------------------------------------------------------------

  String? get _directory {
    final shown = chrome.currentSession;
    if (shown != null) {
      final row = catalog.knownRow(shown);
      final home = row == null ? null : catalog.homeDirectory(row);
      return home ??
          chrome.activeLive?.state?.info?.project?.canonicalDirectory;
    }
    return drafts.currentKey?.canonicalDirectory ??
        catalog.selectedProject?.project?.canonicalDirectory;
  }

  bool _selected(EndpointProfile profile) =>
      catalog.selectedProfile?.sameBinding(profile) == true &&
      catalog.hosts.pendingBindingChange != profile.id;

  bool _online(EndpointProfile profile) =>
      health.foreground &&
      health.view(profile).status == EndpointHealthStatus.online;

  bool get _isQuiet {
    final profile = catalog.selectedProfile;
    if (!_free ||
        _declined ||
        _offer != null ||
        _running != null ||
        profile == null ||
        _settled.contains(_key(profile)) ||
        !_online(profile) ||
        !catalog.loaded ||
        catalog.failure != null ||
        // The list reads itself again by moments; that breaks no quiet.
        !const {
          SessionActionReason.none,
          SessionActionReason.listNotCurrent,
        }.contains(catalog.createReason) ||
        _directory == null ||
        (blocked?.call() ?? false)) {
      return false;
    }
    final live = chrome.activeLive;
    final writing = chrome.currentSession == null && drafts.isDraftActive;
    if ((writing &&
            (drafts.draft.text.isNotEmpty || drafts.attachments.isNotEmpty)) ||
        drafts.sending ||
        (live?.draft.text.isNotEmpty ?? false) ||
        (live?.attachments.isNotEmpty ?? false) ||
        (live?.state?.interactions.isNotEmpty ?? false) ||
        catalog.heldRows.any(catalog.waitsForUser)) {
      return false;
    }
    // A conversation that runs no more proves the login, the model and the
    // stream. The list tells nobody when it comes to know that much: the
    // health of the servers, told every 10 seconds, asks again.
    if (!_proven.contains(profile.id) &&
        catalog.sessions.any((row) => catalog.busy(row) == false)) {
      _proven.add(profile.id);
    }
    return _proven.contains(profile.id);
  }

  void _changed() {
    if (_disposed || !_started) return;
    // Another project may have other models: the invite comes back for it.
    if (_offer case final offer? when _directory != null) {
      if (!_selected(offer.profile) || _directory != offer.directory) {
        _offer = null;
      }
    }
    // One that is over waits only for its own server: what is in doubt is
    // saved, and read again there.
    if (_running case final over? when _over) {
      final selected = catalog.selectedProfile;
      if (selected != null && !selected.sameBinding(over.profile)) _drop();
    }
    if (!_isQuiet || _considering) {
      _quiet?.cancel();
      _quiet = null;
    } else {
      final wait = _retryAt?.difference(health.now) ?? Duration.zero;
      _quiet ??= Timer(wait > quiet ? wait : quiet, () {
        _quiet = null;
        unawaited(_consider());
      });
    }
    _show();
  }

  void _show() {
    final running = _running;
    final offer = running ?? _offer;
    AgentRulesCardView? next;
    if (offer != null &&
        _free &&
        !(running != null && _hidden) &&
        _selected(offer.profile) &&
        _online(offer.profile) &&
        // An invite yields to a notice; a run does not lose its card.
        (running != null || !(blocked?.call() ?? false))) {
      final defaults = offer.defaults;
      next = AgentRulesCardView(
        update: offer.update,
        progress: running == null ? null : _progress,
        light: defaults.lightModel,
        fallback: _named(defaults),
        canAlways: offer.update && !offer.always && defaults.lightModel != null,
        session: running == null ? null : _session,
      );
    }
    final now = _card;
    if (now?.update == next?.update &&
        now?.progress == next?.progress &&
        identical(now?.light, next?.light) &&
        now?.fallback == next?.fallback &&
        now?.canAlways == next?.canAlways &&
        now?.session == next?.session) {
      return;
    }
    _card = next;
    notifyListeners();
  }

  static String? _named(DraftDefaults defaults) =>
      defaults.model ??
      defaults.models
          .where((model) => model.id == defaults.selection?.modelId)
          .firstOrNull
          ?.label ??
      defaults.selection?.modelId;

  /// The moment stayed quiet: shows what there is to offer, or runs what the
  /// user agreed to beforehand.
  Future<void> _consider() async {
    final profile = catalog.selectedProfile;
    final directory = _directory;
    if (_disposed || !_isQuiet || profile == null || directory == null) return;
    _considering = true;
    try {
      final entry = await store.read(profile);
      if (_disposed) return;
      if (entry == null) {
        _settled.add(_key(profile));
        return;
      }
      _entries[_key(profile)] = entry;
      final update = entry.known > 0;
      if (entry.attempt case AgentRulesAttempt(
        open: true,
        :final session?,
        revision: final tried,
      ) when tried == revision && entry.known < revision) {
        if (_selected(profile)) _resume(profile, session, update: update);
        return;
      }
      if (update
          ? entry.known >= revision || entry.closedUpdate >= revision
          : entry.closedInstall) {
        _settled.add(_key(profile));
        return;
      }
      final defaults = await _defaults(directory);
      if (_disposed) return;
      if (defaults == null ||
          defaults.models.isEmpty ||
          (defaults.lightModel == null && _named(defaults) == null)) {
        // No model to name is none to agree to.
        _retryAt = health.now.add(_retryWait);
        _retryWait = Duration(
          seconds: min(_retryWait.inSeconds * 2, _retryCap.inSeconds),
        );
        return;
      }
      _retryAt = null;
      _retryWait = _retryFirst;
      bool still() =>
          !_disposed &&
          _isQuiet &&
          _selected(profile) &&
          _directory == directory;
      if (!still()) return;
      final offer = _Offer(
        profile,
        directory,
        update: update,
        defaults: defaults,
        always: entry.always,
      );
      if (_mayRunAlone(entry) && defaults.lightModel != null) {
        // Another device of the user may have done it already.
        await catalog.refresh();
        if (!still()) return;
        final title = _title;
        if (catalog.heldRows.any((row) => row.info.title.trim() == title)) {
          _settled.add(_key(profile));
          await _save(
            profile,
            (entry) => entry.copyWith(asked: max(entry.asked, revision)),
          );
          return;
        }
        await _start(offer, alone: true);
      } else {
        _offer = offer;
      }
    } finally {
      _considering = false;
      _changed();
    }
  }

  /// The user agreed, the agent once reported the block in place, and this
  /// device did not try this revision yet.
  bool _mayRunAlone(AgentRulesEntry entry) =>
      entry.always &&
      entry.confirmed > 0 &&
      entry.known < revision &&
      entry.attempt?.revision != revision;

  /// What the server offers now, rather than the last known lists.
  Future<DraftDefaults?> _defaults(String directory) async {
    try {
      final read = await catalog.draftDefaults(directory);
      if (read?.newer case final newer?) {
        return await newer.timeout(
          const Duration(seconds: 10),
          onTimeout: () => read!,
        );
      }
      return read;
    } on Object {
      return null;
    }
  }

  // --- the run -------------------------------------------------------------

  /// The tap on Install, Update or Try again. With [always], later revisions
  /// run without one.
  Future<void> accept({bool always = false}) async {
    final offer = _offer ?? _running;
    if (offer == null || (_running != null && !_over)) return;
    if (offer.defaults.models.isEmpty) {
      // A run of an earlier start names no model: the invite comes back.
      await _save(
        offer.profile,
        (e) => e.copyWith(attempt: AgentRulesAttempt(revision, open: false)),
      );
      return _forget();
    }
    _offer = null;
    _running = offer;
    _progress = AgentRulesProgress.running;
    _session = null;
    _show();
    if (always) await _save(offer.profile, (e) => e.copyWith(always: true));
    if (!_disposed) await _start(offer, alone: false);
  }

  bool get _over => const {
    AgentRulesProgress.failed,
    AgentRulesProgress.unknown,
  }.contains(_progress);

  /// The title that tells other devices of the user too.
  String get _title => 'CodeWalk rules r$revision';

  /// A run without a tap shows only once it is claimed; one that was tapped
  /// shows already, or was closed meanwhile.
  Future<void> _start(_Offer offer, {required bool alone}) async {
    final profile = offer.profile;
    // Before anything is created: a run nobody can account for never starts.
    final claimed = await _save(
      profile,
      (entry) => alone && !_mayRunAlone(entry)
          ? null
          : entry.copyWith(attempt: AgentRulesAttempt(revision)),
    );
    if (_disposed) return;
    if (alone) {
      if (claimed == null) {
        _settled.add(_key(profile));
        return;
      }
      _running = offer;
      _progress = AgentRulesProgress.running;
      _show();
    }
    final credential = catalog.hosts.credentialFor(profile);
    if (claimed == null || credential == null || !await _canCreate(profile)) {
      return _finish(offer, AgentRulesProgress.failed);
    }
    final result = await catalog.create(
      directory: offer.directory!,
      title: _title,
      initialSelection: _selection(offer.defaults),
    );
    if (_disposed) return;
    final ref = result.session?.host.value == profile.id
        ? result.session
        : null;
    _session = ref;
    if (ref != null) {
      await _save(
        profile,
        (entry) => entry.copyWith(
          attempt: AgentRulesAttempt(revision, session: ref.nativeId),
        ),
      );
      if (_disposed) return;
    }
    if (result.outcome != SessionActionOutcome.accepted || ref == null) {
      return _finish(
        offer,
        const {
              SessionActionOutcome.rejected,
              SessionActionOutcome.unavailable,
            }.contains(result.outcome)
            ? AgentRulesProgress.failed
            : AgentRulesProgress.unknown,
      );
    }
    _show();
    final run = _follow(offer, credential, ref);
    unawaited(
      run.send(
        agentInstructionsRequest(localizations.current, report: true),
        _title,
      ),
    );
  }

  void _resume(
    EndpointProfile profile,
    String session, {
    required bool update,
  }) {
    final credential = catalog.hosts.credentialFor(profile);
    if (credential == null) return;
    final offer = _running = _Offer(profile, _directory, update: update);
    _progress = AgentRulesProgress.running;
    final ref = _session = SessionRef(
      HostId(profile.id),
      HarnessInstanceId(profile.id),
      session,
    );
    unawaited(_follow(offer, credential, ref).resume());
  }

  AgentRulesRun _follow(
    _Offer offer,
    EndpointCredential credential,
    SessionRef ref,
  ) => _run = AgentRulesRun(
    session: ref,
    open: ({required watching}) => directory!.open(
      profile: offer.profile,
      credential: credential,
      session: ref,
      watching: watching,
    ),
    changed: (progress) {
      if (_disposed) return;
      switch (progress) {
        case AgentRulesProgress.running || AgentRulesProgress.needsAnswer:
          _progress = progress;
          _show();
        default:
          unawaited(_finish(offer, progress));
      }
    },
  );

  /// The list is read again by moments, and a create waits for it.
  Future<bool> _canCreate(EndpointProfile profile) async {
    for (var waited = 0; waited < 120; waited++) {
      if (_disposed || !_selected(profile)) return false;
      if (catalog.createReason == SessionActionReason.none) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  /// The recommended model over the server's defaults, in the user's own mode;
  /// the model's default one only where it lacks that.
  static Selection? _selection(DraftDefaults defaults) {
    if (!defaults.supportsSelection) return null;
    final base = defaults.selection;
    final light = defaults.lightModel?.selection;
    final picked = light == null
        ? base
        : Selection(
            agentId: base?.agentId,
            modelId: light.modelId,
            modelProviderId: light.modelProviderId,
            modelVariant: light.modelVariant,
            modeId: base?.modeId,
            permissionMode: base?.permissionMode,
          );
    final options = defaults.modelModes?.call(picked);
    final own = picked?.modeId ?? picked?.permissionMode;
    if (options == null || options.modes.any((mode) => mode.id == own)) {
      return picked;
    }
    final mode = options.defaultId;
    return Selection(
      agentId: picked?.agentId,
      modelId: picked?.modelId,
      modelProviderId: picked?.modelProviderId,
      modelVariant: picked?.modelVariant,
      modeId: mode,
      permissionMode: mode,
    );
  }

  Future<void> _finish(_Offer offer, AgentRulesProgress result) async {
    _run = null;
    _progress = result;
    // Of this run, whatever an earlier save could not write.
    final session = _session?.nativeId;
    final done = result == AgentRulesProgress.done;
    _show();
    if (done) {
      _settled.add(_key(offer.profile));
      _dismissal = Timer(const Duration(seconds: 6), _forget);
    }
    // One in doubt stays open, so a later start reads what became of it.
    final open = result == AgentRulesProgress.unknown;
    await _save(
      offer.profile,
      (entry) => entry.copyWith(
        asked: done ? max(entry.asked, revision) : null,
        confirmed: done ? max(entry.confirmed, revision) : null,
        attempt: AgentRulesAttempt(revision, session: session, open: open),
      ),
    );
    // Closed while it ran: its end asks for nothing.
    if (!_disposed && _hidden && identical(_running, offer)) _forget();
  }

  void _forget() {
    if (_disposed) return;
    _drop();
    _changed();
  }

  void _drop() {
    _dismissal?.cancel();
    _dismissal = null;
    _running = null;
    _progress = null;
    _session = null;
    _hidden = false;
  }

  // --- what the user decides -----------------------------------------------

  /// Closes the card, and no other invite shows until the app starts again.
  /// A run under way goes on and ends in silence, with nothing declined. An
  /// invite, or a run that did not end well, is declined: for good on this
  /// server, or until the next revision for an update. One that ended well
  /// only leaves.
  Future<void> close() async {
    final running = _running;
    final offer = running ?? _offer;
    if (offer == null) return;
    if (running != null && _progress == AgentRulesProgress.done) {
      return _forget();
    }
    _declined = true;
    if (running != null && !_over) {
      _hidden = true;
      return _show();
    }
    _offer = null;
    _forget();
    await _save(
      offer.profile,
      (entry) => entry.copyWith(
        closedInstall: offer.update ? null : true,
        closedUpdate: offer.update ? revision : null,
        attempt: entry.attempt == null
            ? null
            : AgentRulesAttempt(entry.attempt!.revision, open: false),
      ),
    );
  }

  /// The user took the request to the agent themselves, from the settings or
  /// by copying it: this revision is not offered again.
  Future<void> asked() async {
    final profile = catalog.selectedProfile;
    if (profile == null) return;
    if (_offer?.profile.sameBinding(profile) ?? false) _offer = null;
    _settled.add(_key(profile));
    _changed();
    await _save(
      profile,
      (entry) => entry.copyWith(asked: max(entry.asked, revision)),
    );
  }

  /// Whether the selected server's rules renew without a tap; null while
  /// there is nothing confirmed to renew.
  bool? get always {
    final profile = catalog.selectedProfile;
    final entry = profile == null ? null : _entries[_key(profile)];
    return entry == null || !(entry.always || entry.confirmed > 0)
        ? null
        : entry.always;
  }

  /// Reads the selected server's entry for the settings.
  Future<void> load() async {
    final profile = catalog.selectedProfile;
    if (profile == null) return;
    final entry = await store.read(profile);
    if (_disposed || entry == null) return;
    _entries[_key(profile)] = entry;
    notifyListeners();
  }

  /// False when the choice could not be saved.
  Future<bool> setAlways(bool value) async {
    final profile = catalog.selectedProfile;
    return profile != null &&
        await _save(profile, (e) => e.copyWith(always: value)) != null;
  }

  Future<AgentRulesEntry?> _save(
    EndpointProfile profile,
    AgentRulesEntry? Function(AgentRulesEntry entry) change,
  ) async {
    final hosts = catalog.hosts;
    if (hosts.complete &&
        !hosts.profiles.any((saved) => saved.sameBinding(profile))) {
      return null;
    }
    final saved = await store.change(
      profile,
      change,
      servers: hosts.complete
          ? {for (final saved in hosts.profiles) saved.id}
          : null,
    );
    if (saved != null && !_disposed) {
      _entries[_key(profile)] = saved;
      notifyListeners();
    }
    return saved;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_started) _sources.removeListener(_changed);
    _quiet?.cancel();
    _dismissal?.cancel();
    _run?.close();
    super.dispose();
  }
}
