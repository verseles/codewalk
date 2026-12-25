import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/sessions/model_preference_store.dart';
import '../../shared/sessions/permission_mode.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_unrestricted.dart';
import 'session_live_controller.dart';
import 'session_selection_host.dart';
import 'session_selection_memory.dart';

/// A New Chat draft's agent, model and variant, picked with the same chips
/// and menus as an open session. Nothing reaches the server before the first
/// send, which creates the session with [selection].
final class WorkspaceDraftSelection extends ChangeNotifier
    implements SessionSelectionHost {
  WorkspaceDraftSelection({
    required bool Function() canChange,
    required Future<void> Function() refresh,
    required String? Function() profileId,
    required String? Function() project,
    this.modelPreferences,
  }) : _canChange = canChange,
       _refresh = refresh,
       _profileId = profileId,
       _project = project {
    modelPreferences?.addListener(_notify);
  }

  final bool Function() _canChange;
  final Future<void> Function() _refresh;
  final String? Function() _profileId;
  final String? Function() _project;
  DraftDefaults _defaults = const DraftDefaults();
  Selection? _picked;
  String? _explicitMode;
  bool _loading = false;
  bool _disposed = false;

  @override
  final ModelPreferenceStore? modelPreferences;

  /// What the first send applies: the user's pick, else the defaults.
  Selection? get selection {
    final picked = _picked ?? _defaults.selection;
    final options = _defaults.modelModes?.call(picked);
    if (options == null) return picked;
    final explicit = _explicitMode;
    final mode = options.modes.any((entry) => entry.id == explicit)
        ? explicit
        : options.defaultId;
    return Selection(
      agentId: picked?.agentId,
      modelId: picked?.modelId,
      modelProviderId: picked?.modelProviderId,
      modelVariant: picked?.modelVariant,
      modeId: mode,
      permissionMode: mode,
    );
  }

  /// New defaults for a newly opened draft or location drop an earlier pick.
  void reset(DraftDefaults defaults, {required bool loading}) {
    _defaults = defaults;
    _picked = null;
    _explicitMode = null;
    _loading = loading;
    _notify();
  }

  /// The lists of the same draft read again keep what the chips show: the
  /// user's pick, or the defaults shown so far, so a send never applies a
  /// selection the user did not see.
  void refreshed(DraftDefaults defaults) {
    _picked ??= _defaults.selection;
    _defaults = defaults;
    _loading = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    modelPreferences?.removeListener(_notify);
    super.dispose();
  }

  @override
  bool get supportsSelection => _defaults.supportsSelection;
  @override
  String? get quotaProfileId => _profileId();

  @override
  bool get canChangeSelection => !_loading && _offers && _canChange();

  /// A draft's pick is local, so it holds at once, also while the first send
  /// keeps it from changing.
  @override
  bool get selectionSettled => !_loading && _offers;

  /// The catalogs were read: every harness with agents has at least one.
  bool get _offers => _defaults.supportsAgents
      ? _defaults.agents.isNotEmpty
      : _defaults.models.isNotEmpty;

  @override
  SessionSelectionState get selectionState => SessionSelectionState(
    selection: _loading ? null : selection,
    // One that comes with the default agent says nothing of the others.
    defaultModel: _loading || _defaults.selection?.modelId != null
        ? null
        : _defaults.model,
    models: _defaults.models,
    agents: _defaults.agents,
    modes: _defaults.modelModes?.call(selection).modes ?? _defaults.modes,
    agentsSupported: _defaults.supportsAgents,
    providers: _defaults.providers,
    loading: _loading,
    modelUnavailable: !_loading && _defaults.models.isEmpty
        ? SessionSelectionUnavailable.emptyCatalog
        : null,
    agentUnavailable:
        !_loading && _defaults.supportsAgents && _defaults.agents.isEmpty
        ? SessionSelectionUnavailable.emptyCatalog
        : null,
  );

  @override
  bool get isChild => false;

  @override
  Future<void> refreshSelection() => _refresh();

  @override
  Future<void> selectModel(
    ModelEntry model, {
    String? variant,
    bool Function(SessionSelectionState state)? onlyIf,
    VoidCallback? onNotApplied,
  }) async {
    if (!canChangeSelection) return;
    if (onlyIf != null && !onlyIf(selectionState)) {
      onNotApplied?.call();
      return;
    }
    _picked = Selection(
      agentId: selection?.agentId,
      modelId: model.id,
      modelProviderId: model.providerId,
      modelVariant: variant,
      modeId: selection?.modeId,
    );
    // The variant picked here is the one the model comes back with (#547).
    if ((_profileId(), _project()) case (final profile?, final project?)) {
      final store = modelPreferences;
      if (store != null) {
        unawaited(
          store.recordVariant(
            profile,
            project,
            modelPreferenceKey(model.providerId, model.id),
            variant ?? ModelPreferenceStore.autoVariant,
          ),
        );
      }
    }
    _notify();
  }

  /// An agent brings the model it runs with, as the server would apply it; a
  /// model picked after it replaces that one.
  @override
  Future<void> selectAgent(
    CatalogEntry agent, {
    bool restoreModel = true,
  }) async {
    if (!canChangeSelection) return;
    if (agent.kind.known == CatalogKind.mode) {
      _explicitMode = agent.id;
      _picked = Selection(
        modelId: selection?.modelId,
        modelProviderId: selection?.modelProviderId,
        modelVariant: selection?.modelVariant,
        modeId: agent.id,
        agentId: selection?.agentId,
      );
    } else {
      final picked =
          _defaults.agentModels[agent.id] ?? Selection(agentId: agent.id);
      _picked = Selection(
        modelId: picked.modelId,
        modelProviderId: picked.modelProviderId,
        modelVariant: picked.modelVariant,
        agentId: agent.id,
        modeId: selection?.modeId,
      );
    }
    _notify();
  }

  @override
  List<String> get favoriteModels => switch (_profileId()) {
    final profile? => modelPreferences?.favorites(profile) ?? const [],
    null => const [],
  };

  @override
  String? lastVariant(String modelKey) => switch (_profileId()) {
    final profile? => modelPreferences?.lastVariant(profile, modelKey),
    null => null,
  };

  @override
  List<String> get recentModels => switch ((_profileId(), _project())) {
    (final profile?, final project?) =>
      modelPreferences?.recents(profile, project) ?? const [],
    _ => const [],
  };

  @override
  bool get canFavoriteModels =>
      _profileId() != null && (modelPreferences?.writable ?? false);

  @override
  Future<bool> setFavoriteModel(ModelEntry model, {required bool favorite}) =>
      switch (_profileId()) {
        final profile? =>
          modelPreferences?.setFavorite(
                profile,
                SessionLiveController.modelKey(model),
                favorite: favorite,
              ) ??
              Future.value(false),
        null => Future.value(false),
      };

  /// A draft has no permission requests and no session to hold a mode yet.
  @override
  int get pendingPermissions => 0;
  @override
  EditablePermissionModePolicy? get permissionModes => null;
  @override
  SessionPermissionModeState get permissionModeState =>
      const SessionPermissionModeState.unavailable('noSession');
  @override
  bool get savingPermissionMode => false;
  @override
  bool get canChangePermissionMode => false;
  @override
  Future<bool> setPermissionMode(PermissionMode mode) => Future.value(false);
  @override
  SessionUnrestrictedControl get unrestrictedControl =>
      SessionUnrestrictedControl.autoApprove;
  @override
  bool get supportsUnrestricted => false;
  @override
  SessionUnrestrictedState get unrestrictedState =>
      const SessionUnrestrictedState();

  @override
  bool get canEnableUnrestricted => false;

  @override
  bool get canDisableUnrestricted => false;

  @override
  bool get canRefreshUnrestricted => false;

  @override
  Future<void> enableUnrestricted() async {}

  @override
  Future<void> disableUnrestricted() async {}

  @override
  Future<void> refreshUnrestricted() async {}
}
