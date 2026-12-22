import 'package:codewalk_core/codewalk_core.dart';

/// Why one half of a session's selection (its model or its agent) is not
/// offered: what the catalog read of the session's location observed.
enum SessionSelectionUnavailable {
  /// The session names no location, so no catalog is read for it.
  locationUnknown,

  /// The server does not serve the catalog.
  routeAbsent,
  authenticationRequired,

  /// The read failed for now; a later read may succeed.
  serviceUnavailable,

  /// The answer could not be understood.
  catalogUnreadable,

  /// The location offers nothing to pick.
  emptyCatalog,
}

/// The session's last explicit change.
enum SessionSelectionPhase {
  idle,

  /// A switch is in flight; this session's sends wait for it.
  pending,

  /// The switch's outcome is unknown and one read could not settle it. Sends
  /// wait until a read, a fresh hydration or a new pick does.
  unconfirmed,
}

/// The outcome of the last explicit change, shown once beside the selection.
enum SessionSelectionNotice { none, refused, notApplied, changedElsewhere }

/// Canonical `(providerId, id)` reference to a catalog model in app state.
typedef SessionModelRef = ({String providerId, String id});

/// The model and agent of one session and what can be picked for it.
final class SessionSelectionState {
  const SessionSelectionState({
    this.selection,
    this.models = const [],
    this.agents = const [],
    this.modes = const [],
    this.agentsSupported = true,
    this.defaultModel,
    this.defaultModelRef,
    this.defaultModelInputModalities = const {},
    this.defaultModelContextLimit,
    this.providers = const {},
    this.loading = false,
    this.modelUnavailable,
    this.agentUnavailable,
    this.phase = SessionSelectionPhase.idle,
    this.notice = SessionSelectionNotice.none,
    this.receipt,
    this.awaitingReport = false,
  });

  /// The server's selection, or a change it accepted and has not echoed yet;
  /// null until the session is hydrated. A null field is the server default.
  final Selection? selection;
  final List<ModelEntry> models;
  final List<CatalogEntry> agents;

  /// How the harness can work on the task, where it has modes of its own
  /// instead of agents, such as building or only planning.
  final List<CatalogEntry> modes;

  /// False for a harness without agents: nothing of them is shown.
  final bool agentsSupported;

  /// What is picked beside the model. Some harnesses offer both independently.
  List<CatalogEntry> get stances =>
      modes.isEmpty ? agents : (agents.isEmpty ? modes : [...modes, ...agents]);

  bool selectsStance(CatalogEntry entry) =>
      entry.id ==
      (entry.kind.known == CatalogKind.mode
          ? selection?.modeId
          : selection?.agentId);

  /// The id of the one in use; null for the harness's default.
  String? get stance {
    for (final entry in stances) {
      if (selectsStance(entry)) return entry.id;
    }
    // Nothing offered matches: keep the legacy half's raw id.
    return modes.isNotEmpty ? selection?.modeId : selection?.agentId;
  }

  /// Whether there is anything to pick beside the model at all.
  bool get hasStances => modes.isNotEmpty || agentsSupported;

  /// The name of the model the server runs this session on while it has no
  /// model of its own: its agent's model, else the location's default; null
  /// while it is not known.
  final String? defaultModel;

  /// Canonical `(providerId, id)` of [defaultModel] when known from the
  /// selection lane; null when only a display name or nothing is known.
  final SessionModelRef? defaultModelRef;

  /// The declared input modalities of the model named by [defaultModel];
  /// empty while they are not known.
  final Map<String, bool?> defaultModelInputModalities;

  /// The declared context window limit of the model named by [defaultModel];
  /// null while unknown.
  final int? defaultModelContextLimit;

  /// Provider display names by provider id; a provider not named here shows
  /// its id.
  final Map<String, String> providers;

  /// The catalog is being read and nothing was read before.
  final bool loading;
  final SessionSelectionUnavailable? modelUnavailable;
  final SessionSelectionUnavailable? agentUnavailable;
  final SessionSelectionPhase phase;
  final SessionSelectionNotice notice;
  final CommandReceipt? receipt;

  /// The server took a change and has not reported it yet; the next pick
  /// waits for that report (#431). While the change is also unconfirmed, the
  /// report may never come, and a check that the user asks for settles it.
  final bool awaitingReport;

  /// A change of this session is in flight or unconfirmed.
  bool get holdsSend => phase != SessionSelectionPhase.idle;

  /// Active model's declared input modalities (e.g. `image`, `pdf`, `text`);
  /// empty while they are not known.
  Map<String, bool?> get activeModelInputModalities {
    final modelId = selection?.modelId;
    if (modelId == null) return defaultModelInputModalities;
    final providerId = selection?.modelProviderId;
    for (final m in models) {
      if (m.id == modelId &&
          (providerId == null || m.providerId == providerId)) {
        return m.inputModalities;
      }
    }
    return const {};
  }

  /// Positive context window limit for ([modelId], [providerId]) in [models],
  /// or null when unknown or non-positive.
  int? contextLimitForModel(String modelId, String? providerId) {
    for (final m in models) {
      if (m.id == modelId &&
          (providerId == null || m.providerId == providerId)) {
        final limit = m.contextLimit;
        return limit != null && limit > 0 ? limit : null;
      }
    }
    return null;
  }

  /// Active selected (or server default) model's positive context limit, or
  /// null when unknown.
  int? get activeModelContextLimit {
    final modelId = selection?.modelId;
    if (modelId == null) {
      final limit = defaultModelContextLimit;
      return limit != null && limit > 0 ? limit : null;
    }
    return contextLimitForModel(modelId, selection?.modelProviderId);
  }

  /// The offered catalog entry for the active explicit selection, or for
  /// [defaultModelRef] when the session uses the server/agent default.
  ///
  /// When an explicit selection omits its provider id, a catalog match is
  /// returned only if [models] contains a single unique entry with that id.
  ModelEntry? get effectiveCatalogModel {
    final current = selection;
    if (current == null) return null;
    final modelId = current.modelId;
    if (modelId != null) {
      final providerId = current.modelProviderId;
      if (providerId != null) {
        for (final m in models) {
          if (m.id == modelId && m.providerId == providerId) return m;
        }
        return null;
      }
      ModelEntry? match;
      for (final m in models) {
        if (m.id == modelId) {
          if (match != null) return null;
          match = m;
        }
      }
      return match;
    }
    final ref = defaultModelRef;
    if (ref == null) return null;
    for (final m in models) {
      if (m.id == ref.id && m.providerId == ref.providerId) return m;
    }
    return null;
  }
}
