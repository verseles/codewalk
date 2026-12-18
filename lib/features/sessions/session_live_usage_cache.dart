import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_usage.dart';

/// Caches the canonical usage view of a live session between identical inputs.
mixin SessionLiveUsageCache {
  SessionState? get state;
  SessionSelectionState get selectionState;
  Map<String, Capability> get usageCapabilities;

  SessionState? _cachedUsageState;
  SessionSelectionState? _cachedUsageSelection;
  Map<String, Capability>? _cachedUsageCapabilities;
  SessionUsageView? _cachedUsageView;

  /// Canonical, harness-neutral view of context occupancy, tokens, cost and quota.
  SessionUsageView get usageView {
    final currentState = state;
    final currentSelection = selectionState;
    final currentCapabilities = usageCapabilities;
    final cached = _cachedUsageView;
    if (cached != null &&
        identical(_cachedUsageState, currentState) &&
        identical(_cachedUsageSelection, currentSelection) &&
        identical(_cachedUsageCapabilities, currentCapabilities)) {
      return cached;
    }
    _cachedUsageState = currentState;
    _cachedUsageSelection = currentSelection;
    _cachedUsageCapabilities = currentCapabilities;
    return _cachedUsageView = resolveLiveSessionUsage(
      state: currentState,
      selection: currentSelection,
      capabilities: currentCapabilities,
    );
  }
}
