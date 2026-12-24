import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_usage.dart';

/// Caches the canonical usage view of a live session between identical inputs.
mixin SessionLiveUsageCache on ChangeNotifier {
  SessionState? get state;
  SessionSelectionState get selectionState;
  Map<String, Capability> get usageCapabilities;

  /// The open lease.
  SessionLiveHandle? get lease;
  bool get disposed;

  static const _subagentCostAge = Duration(seconds: 30);
  Cost? _subagentCost;
  final _subagentCostRead = Stopwatch();

  /// Whether the read under way still has someone waiting for it.
  bool Function()? _subagentCostWanted;

  /// What the sub-agents spent, as last read (#696); null when unknown.
  Cost? get subagentCost => _subagentCost;

  /// Reads [subagentCost] again, unless it was read a moment ago or is being
  /// read. A failure keeps the last value.
  Future<void> refreshSubagentCost({required bool Function() wanted}) async {
    final handle = lease;
    if (handle is! SessionSubagentCostSource ||
        usageCapabilities[UsageCapabilities.cost]?.isAvailable != true ||
        (_subagentCostWanted?.call() ?? false) ||
        _subagentCostRead.isRunning &&
            _subagentCostRead.elapsed < _subagentCostAge) {
      return;
    }
    bool current() => !disposed && wanted() && identical(lease, handle);
    _subagentCostWanted = current;
    Cost? cost;
    try {
      cost = await (handle as SessionSubagentCostSource).subagentCost(
        wanted: current,
      );
    } on Object {
      cost = null;
    } finally {
      if (_subagentCostWanted == current) _subagentCostWanted = null;
    }
    if (cost == null || !current()) return;
    _subagentCost = cost;
    _subagentCostRead
      ..reset()
      ..start();
    notifyListeners();
  }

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
