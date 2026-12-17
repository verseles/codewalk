import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/sessions/model_preference_store.dart';
import '../../shared/sessions/permission_mode.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_unrestricted.dart';

/// What the composer's agent, model and variant chips and their menus read
/// and change: an open session, or a New Chat draft that applies its pick
/// when its first send creates the session.
abstract interface class SessionSelectionHost implements Listenable {
  bool get supportsSelection;
  bool get canChangeSelection;

  /// A change can be sent now, and none before it is still being sent,
  /// reported, or followed by the model its agent last used.
  bool get selectionSettled;
  SessionSelectionState get selectionState;

  /// A sub-conversation shows its parent's choice and changes nothing.
  bool get isChild;

  /// The server whose provider quotas the picker shows beside its model
  /// groups (#558), or null for none.
  String? get quotaProfileId;

  Future<void> refreshSelection();
  Future<void> selectModel(
    ModelEntry model, {
    String? variant,
    bool Function(SessionSelectionState state)? onlyIf,
    VoidCallback? onNotApplied,
  });

  /// [restoreModel] brings back the model the agent last used; false when
  /// the caller names the model next.
  Future<void> selectAgent(CatalogEntry agent, {bool restoreModel = true});

  ModelPreferenceStore? get modelPreferences;
  List<String> get favoriteModels;
  List<String> get recentModels;

  /// The variant last used with the model of [modelKey] on this server,
  /// favorite or not; null for Auto (#547).
  String? lastVariant(String modelKey);
  bool get canFavoriteModels;
  Future<bool> setFavoriteModel(ModelEntry model, {required bool favorite});

  /// Permission requests waiting for the user, counted on the agent chip.
  int get pendingPermissions;

  /// Null when this host has no per-session permission mode.
  EditablePermissionModePolicy? get permissionModes;
  SessionPermissionModeState get permissionModeState;
  bool get savingPermissionMode;
  bool get canChangePermissionMode;
  Future<bool> setPermissionMode(PermissionMode mode);
  SessionUnrestrictedControl get unrestrictedControl;
  bool get supportsUnrestricted;
  SessionUnrestrictedState get unrestrictedState;

  /// The session's own allow-everything rule, which the permission switch
  /// writes where the server holds it (ADR-059, amended for #494).
  bool get canEnableUnrestricted;
  bool get canDisableUnrestricted;
  bool get canRefreshUnrestricted;
  Future<void> enableUnrestricted();
  Future<void> disableUnrestricted();
  Future<void> refreshUnrestricted();
}
