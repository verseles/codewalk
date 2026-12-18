import 'package:codewalk_core/codewalk_core.dart';

import '../../platform/sessions/model_preference_store.dart';
import 'session_selection_cycle.dart';
import 'session_selection_host.dart';
import 'session_selection_memory.dart';

/// The favorite and recent model memory of one live session and its
/// Alt+Tab-style model, agent and variant cycling (#178, #179). The host owns
/// the lease, the selection and the switches.
final class SessionLiveSelection {
  SessionLiveSelection({
    required SessionSelectionHost host,
    required String server,
    required String? Function() project,
    required DateTime Function() now,
  }) : _host = host,
       _server = server,
       _project = project,
       _cycle = SelectionCycle(now: now);

  final SessionSelectionHost _host;
  final String _server;
  final String? Function() _project;
  final SelectionCycle _cycle;
  String? _cycledStance;

  /// The next model: favorites, then recents, then the current provider's
  /// models, like the retained reference's `mod+m`.
  Future<void> cycleModel() async {
    if (!_host.canChangeSelection) return;
    final state = _host.selectionState;
    final current = selectionModelKey(state.selection);
    final provider = state.selection?.modelProviderId;
    final offered = {
      for (final m in state.models) modelPreferenceKey(m.providerId, m.id): m,
    };
    final own = state.models.where((m) => m.providerId == provider).toList()
      ..sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
    final next = _cycle.next(
      SelectionCycleDomain.model,
      current: current,
      // A retired model is not offered, as in the pick (#515), unless the
      // session runs it.
      candidates: [
        for (final key in [
          ...favoriteModels,
          ...recentModels,
          for (final m in own) modelPreferenceKey(m.providerId, m.id),
        ])
          if (offered[key] case final m? when !m.deprecated || key == current)
            key,
      ],
      history: recentModels,
    );
    final model = offered[next];
    if (model == null || next == current) return;
    // With the variant last used with it, as a pick does (#547).
    final remembered = lastVariant(next!);
    await _host.selectModel(
      model,
      variant: model.variants.contains(remembered) ? remembered : null,
    );
  }

  /// The next variant of the current model, Auto among them (`mod+t`).
  Future<void> cycleVariant() async {
    if (!_host.canChangeSelection) return;
    final state = _host.selectionState;
    final key = selectionModelKey(state.selection);
    final model = state.models
        .where((m) => modelPreferenceKey(m.providerId, m.id) == key)
        .firstOrNull;
    final project = _project();
    if (model == null || key == null || model.variants.isEmpty) return;
    const auto = ModelPreferenceStore.autoVariant;
    final current = state.selection?.modelVariant ?? auto;
    final next = _cycle.next(
      SelectionCycleDomain.variant,
      current: current,
      candidates: [auto, ...model.variants],
      history: project == null
          ? const []
          : _host.modelPreferences?.variantRecents(_server, project, key) ??
                const [],
    );
    if (next == null || next == current) return;
    await _host.selectModel(model, variant: next == auto ? null : next);
  }

  /// The next agent, or the previous one with [reverse].
  Future<void> cycleAgent({bool reverse = false}) async {
    if (!_host.canChangeSelection) return;
    final state = _host.selectionState;
    final project = _project();
    final remembered = _cycledStance;
    final rememberedEntry = remembered == null
        ? null
        : state.stances
              .where(
                (entry) => entry.id == remembered && state.selectsStance(entry),
              )
              .firstOrNull;
    final current =
        rememberedEntry ?? state.stances.where(state.selectsStance).firstOrNull;
    final next = _cycle.next(
      SelectionCycleDomain.agent,
      current: current?.id,
      candidates: [for (final a in state.stances) a.id],
      history: project == null
          ? const []
          : _host.modelPreferences?.agentRecents(_server, project) ?? const [],
      reverse: reverse,
    );
    final agent = state.stances.where((a) => a.id == next).firstOrNull;
    if (agent == null || next == current?.id) return;
    await _host.selectAgent(agent);
    _cycledStance = agent.id;
  }

  /// This server's favorite models, in the order they were starred.
  List<String> get favoriteModels =>
      _host.modelPreferences?.favorites(_server) ?? const [];

  String? lastVariant(String modelKey) =>
      _host.modelPreferences?.lastVariant(_server, modelKey);

  /// This project's recent models, newest first.
  List<String> get recentModels => switch (_project()) {
    final project? =>
      _host.modelPreferences?.recents(_server, project) ?? const [],
    null => const [],
  };

  /// A star can be saved now.
  bool get canFavoriteModels => _host.modelPreferences?.writable ?? false;

  /// Stars or unstars [model] for this server; false when it was not saved.
  Future<bool> setFavoriteModel(ModelEntry model, {required bool favorite}) =>
      _host.modelPreferences?.setFavorite(
        _server,
        modelPreferenceKey(model.providerId, model.id),
        favorite: favorite,
      ) ??
      Future.value(false);
}
