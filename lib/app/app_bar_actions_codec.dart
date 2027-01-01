import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import '../platform/storage/metadata_store.dart';

/// Actions that can be pinned to the workspace toolbar or reordered in the
/// "More actions" menu (#582, #612, #762, #764).
///
/// The first 15 names are frozen in [legacyAppBarActionNames] so v1 mirrors
/// remain readable by older builds on downgrade.
enum WorkspacePinnedAction {
  contextUsage,
  servers,
  settings,
  newChat,
  files,
  changes,
  terminal,
  display,
  search,
  undo,
  redoNext,
  redoAll,
  compactContext,
  sideQuestions,
  myMessages,
  cacheUsage,
  quotaChatGpt,
  quotaGithubCopilot,
  quotaOpenRouter,
  quotaAnthropic,
  quotaOpenCodeGo,
  quotaGemini,
}

/// Exact pre-#762/#764 vocabulary accepted by v2.124.0's strict v1 pin reader.
const legacyAppBarActionNames = <String>{
  'contextUsage',
  'servers',
  'settings',
  'newChat',
  'files',
  'changes',
  'terminal',
  'display',
  'search',
  'undo',
  'redoNext',
  'redoAll',
  'compactContext',
  'sideQuestions',
  'myMessages',
};

/// Maximum pins older builds accept in `cw2.settings.appBarPins` without
/// silently clipping the leading entries on load.
const legacyAppBarPinCap = 4;

/// Maximum serialized list length accepted from storage.
const maxStoredActionNames = 256;

const appBarActionsV2Key = 'appBarActionsV2';
const appBarPinsV1Key = 'appBarPins';
const appBarOrderV1Key = 'appBarOrder';

/// Returns the quota service represented by [action], or `null` for non-quota
/// actions.
QuotaProvider? quotaProviderOfAction(WorkspacePinnedAction action) =>
    switch (action) {
      WorkspacePinnedAction.quotaChatGpt => QuotaProvider.chatGpt,
      WorkspacePinnedAction.quotaGithubCopilot => QuotaProvider.githubCopilot,
      WorkspacePinnedAction.quotaOpenRouter => QuotaProvider.openRouter,
      WorkspacePinnedAction.quotaAnthropic => QuotaProvider.anthropic,
      WorkspacePinnedAction.quotaOpenCodeGo => QuotaProvider.openCodeGo,
      WorkspacePinnedAction.quotaGemini => QuotaProvider.gemini,
      _ => null,
    };

/// Returns the pin action for [provider], or `null` when the service has no
/// percentage windows (derived from [providerQuotaDescriptors], #764).
WorkspacePinnedAction? actionOfQuotaProvider(QuotaProvider provider) {
  if (providerQuotaDescriptors[provider]?.hasPercentWindows != true) {
    return null;
  }
  return switch (provider) {
    QuotaProvider.chatGpt => WorkspacePinnedAction.quotaChatGpt,
    QuotaProvider.githubCopilot => WorkspacePinnedAction.quotaGithubCopilot,
    QuotaProvider.openRouter => WorkspacePinnedAction.quotaOpenRouter,
    QuotaProvider.anthropic => WorkspacePinnedAction.quotaAnthropic,
    QuotaProvider.openCodeGo => WorkspacePinnedAction.quotaOpenCodeGo,
    QuotaProvider.gemini => WorkspacePinnedAction.quotaGemini,
    QuotaProvider.deepSeek || QuotaProvider.openCodeZen => null,
  };
}

final _actionsByName = <String, WorkspacePinnedAction>{
  for (final action in WorkspacePinnedAction.values) action.name: action,
};

WorkspacePinnedAction? parseAppBarActionName(String name) =>
    _actionsByName[name];

/// Authoritative v2 state stored under `cw2.settings.appBarActionsV2`.
///
/// Unknown future action names are retained verbatim in [pinsRaw] and
/// [orderRaw] so upgrades never discard them and never lock out editing.
final class AppBarActionsState {
  AppBarActionsState({
    required Iterable<String> pinsRaw,
    Iterable<String>? orderRaw,
    required Iterable<String> legacyPins,
    Iterable<String>? legacyOrder,
    this.mirrorPending = false,
    Iterable<String>? pendingLegacyPins,
    Iterable<String>? pendingLegacyOrder,
  }) : pinsRaw = List.unmodifiable(_dedupe(pinsRaw)),
       orderRaw = orderRaw == null
           ? null
           : List.unmodifiable(_dedupe(orderRaw)),
       legacyPins = List.unmodifiable(_dedupe(legacyPins)),
       legacyOrder = legacyOrder == null
           ? null
           : List.unmodifiable(_dedupe(legacyOrder)),
       pendingLegacyPins = pendingLegacyPins == null
           ? null
           : List.unmodifiable(_dedupe(pendingLegacyPins)),
       pendingLegacyOrder = pendingLegacyOrder == null
           ? null
           : List.unmodifiable(_dedupe(pendingLegacyOrder));

  final List<String> pinsRaw;
  final List<String>? orderRaw;
  final List<String> legacyPins;
  final List<String>? legacyOrder;
  final bool mirrorPending;
  final List<String>? pendingLegacyPins;
  final List<String>? pendingLegacyOrder;

  List<WorkspacePinnedAction> get pins => [
    for (final name in pinsRaw) ?_actionsByName[name],
  ];

  List<WorkspacePinnedAction>? get order => orderRaw == null
      ? null
      : [for (final name in orderRaw!) ?_actionsByName[name]];

  /// This state with [action] pinned or not; one already so keeps its place.
  AppBarActionsState withPin(WorkspacePinnedAction action, bool pinned) {
    if (pinsRaw.contains(action.name) == pinned) return this;
    final next = [...pinsRaw]..remove(action.name);
    if (pinned) {
      if (action == WorkspacePinnedAction.contextUsage) {
        insertContextUsagePinName(next);
      } else {
        next.add(action.name);
      }
    }
    return copyWith(pinsRaw: next);
  }

  /// This state with the known actions in [order]; names of newer versions
  /// keep their slots.
  AppBarActionsState withOrder(Iterable<WorkspacePinnedAction> order) =>
      copyWith(
        orderRaw: replaceKnownOrderSlots(
          previousRaw: orderRaw,
          knownOrder: [for (final action in order) action.name],
        ),
      );

  AppBarActionsState copyWith({
    Iterable<String>? pinsRaw,
    Object? orderRaw = _keep,
    Iterable<String>? legacyPins,
    Object? legacyOrder = _keep,
    bool? mirrorPending,
    Object? pendingLegacyPins = _keep,
    Object? pendingLegacyOrder = _keep,
  }) => AppBarActionsState(
    pinsRaw: pinsRaw ?? this.pinsRaw,
    orderRaw: identical(orderRaw, _keep)
        ? this.orderRaw
        : orderRaw as Iterable<String>?,
    legacyPins: legacyPins ?? this.legacyPins,
    legacyOrder: identical(legacyOrder, _keep)
        ? this.legacyOrder
        : legacyOrder as Iterable<String>?,
    mirrorPending: mirrorPending ?? this.mirrorPending,
    pendingLegacyPins: identical(pendingLegacyPins, _keep)
        ? this.pendingLegacyPins
        : pendingLegacyPins as Iterable<String>?,
    pendingLegacyOrder: identical(pendingLegacyOrder, _keep)
        ? this.pendingLegacyOrder
        : pendingLegacyOrder as Iterable<String>?,
  );

  Map<String, Object?> toJson() => {
    'v': 1,
    'pins': pinsRaw,
    'order': orderRaw,
    'legacyPins': legacyPins,
    'legacyOrder': legacyOrder,
    if (mirrorPending) ...{
      'mirrorPending': true,
      'pendingLegacyPins': pendingLegacyPins,
      'pendingLegacyOrder': pendingLegacyOrder,
    },
  };
}

const _keep = Object();

/// First [legacyAppBarPinCap] pre-#762/#764 names in [pinsRaw], safe to write
/// into `cw2.settings.appBarPins` for older builds.
List<String> legacyPinsMirror(Iterable<String> pinsRaw) => [
  for (final name in _dedupe(pinsRaw))
    if (legacyAppBarActionNames.contains(name)) name,
].take(legacyAppBarPinCap).toList(growable: false);

/// Pre-#762/#764 names in [orderRaw], safe to write into
/// `cw2.settings.appBarOrder` for older builds.
List<String>? legacyOrderMirror(Iterable<String>? orderRaw) => orderRaw == null
    ? null
    : [
        for (final name in _dedupe(orderRaw))
          if (legacyAppBarActionNames.contains(name)) name,
      ];

String encodeAppBarActionsV2(AppBarActionsState state) =>
    jsonEncode(state.toJson());

String encodeV1PinsMirror(Iterable<String> legacyPins) =>
    jsonEncode({'v': 1, 'pins': _dedupe(legacyPins)});

String encodeV1OrderMirror(Iterable<String> legacyOrder) =>
    jsonEncode({'v': 1, 'order': _dedupe(legacyOrder)});

void insertContextUsagePinName(List<String> pins) {
  final newChatIndex = pins.indexOf(WorkspacePinnedAction.newChat.name);
  pins.insert(
    newChatIndex >= 0 ? newChatIndex : 0,
    WorkspacePinnedAction.contextUsage.name,
  );
}

final class AppBarActionsHydration {
  const AppBarActionsHydration({
    required this.state,
    required this.needsPersist,
    required this.unreadable,
    this.onDiskLegacyPins = const [],
    this.onDiskLegacyOrder,
  });

  final AppBarActionsState state;
  final bool needsPersist;
  final bool unreadable;

  /// Actual legacy mirror values found on disk before migration/finalization.
  final List<String> onDiskLegacyPins;
  final List<String>? onDiskLegacyOrder;
}

/// Decodes `appBarActionsV2` together with the legacy v1 mirrors, reconciling
/// edits made by older builds without losing new or overflowed pins.
AppBarActionsHydration hydrateAppBarActions({
  required Object? rawV2,
  required Object? rawV1Pins,
  required Object? rawV1Order,
  required List<String> defaultPins,
}) {
  if (rawV2 != null) {
    try {
      final parsed = _decodeV2(rawV2);
      var pinsRaw = parsed.pinsRaw;
      var orderRaw = parsed.orderRaw;
      var legacyPins = parsed.legacyPins;
      var legacyOrder = parsed.legacyOrder;
      var needsPersist = parsed.mirrorPending;

      var onDiskPins = parsed.legacyPins;
      var onDiskOrder = parsed.legacyOrder;

      final v1Pins = _decodeV1PinsLenient(rawV1Pins);
      if (v1Pins != null) {
        onDiskPins = v1Pins;
        final matchesCommitted = _listEq(v1Pins, parsed.legacyPins);
        final matchesPending =
            parsed.mirrorPending &&
            parsed.pendingLegacyPins != null &&
            _listEq(v1Pins, parsed.pendingLegacyPins!);
        if (!matchesCommitted && !matchesPending) {
          pinsRaw = reconcileLegacyPins(
            fullPins: pinsRaw,
            baseline: parsed.legacyPins,
            edited: v1Pins,
          );
          legacyPins = legacyPinsMirror(pinsRaw);
          needsPersist = true;
        } else if (matchesPending) {
          legacyPins = parsed.pendingLegacyPins!;
        }
      }

      final v1Order = _decodeV1OrderLenient(rawV1Order);
      if (v1Order != null) {
        onDiskOrder = v1Order;
        final matchesCommitted =
            parsed.legacyOrder != null && _listEq(v1Order, parsed.legacyOrder!);
        final matchesPending =
            parsed.mirrorPending &&
            parsed.pendingLegacyOrder != null &&
            _listEq(v1Order, parsed.pendingLegacyOrder!);
        if (!matchesCommitted && !matchesPending) {
          orderRaw = reconcileLegacyOrder(
            fullOrder: orderRaw,
            baseline: parsed.legacyOrder,
            edited: v1Order,
          );
          legacyOrder = legacyOrderMirror(orderRaw);
          needsPersist = true;
        } else if (matchesPending) {
          legacyOrder = parsed.pendingLegacyOrder;
        }
      }

      return AppBarActionsHydration(
        state: AppBarActionsState(
          pinsRaw: pinsRaw,
          orderRaw: orderRaw,
          legacyPins: legacyPins,
          legacyOrder: legacyOrder,
        ),
        needsPersist: needsPersist,
        unreadable: false,
        onDiskLegacyPins: onDiskPins,
        onDiskLegacyOrder: onDiskOrder,
      );
    } on FormatException {
      return AppBarActionsHydration(
        state: AppBarActionsState(
          pinsRaw: defaultPins,
          legacyPins: legacyPinsMirror(defaultPins),
        ),
        needsPersist: false,
        unreadable: true,
      );
    }
  }

  try {
    final (pinsRaw, migrated) = _decodeV1PinsStrict(rawV1Pins, defaultPins);
    final onDiskPins = _decodeV1PinsLenient(rawV1Pins) ?? const <String>[];
    final orderRaw = _decodeV1OrderLenient(rawV1Order);
    return AppBarActionsHydration(
      state: AppBarActionsState(
        pinsRaw: pinsRaw,
        orderRaw: orderRaw,
        legacyPins: legacyPinsMirror(pinsRaw),
        legacyOrder: legacyOrderMirror(orderRaw),
      ),
      needsPersist: migrated,
      unreadable: false,
      onDiskLegacyPins: onDiskPins.take(legacyAppBarPinCap).toList(),
      onDiskLegacyOrder: orderRaw,
    );
  } on FormatException {
    return AppBarActionsHydration(
      state: AppBarActionsState(
        pinsRaw: defaultPins,
        legacyPins: legacyPinsMirror(defaultPins),
      ),
      needsPersist: false,
      unreadable: true,
    );
  }
}

/// Applies edits an older build made to the v1 pin mirror while preserving
/// new-only pins, legacy pins beyond the mirror cap, and likely cap evictions.
List<String> reconcileLegacyPins({
  required List<String> fullPins,
  required List<String> baseline,
  required List<String> edited,
}) {
  final cleanEdited = _dedupe(edited.where(legacyAppBarActionNames.contains));
  final added = [
    for (final name in cleanEdited)
      if (!baseline.contains(name)) name,
  ];
  final removed = [
    for (final name in baseline)
      if (!cleanEdited.contains(name)) name,
  ];
  // Older builds evict from the front once additions exceed remaining room
  // below the 4-pin cap (including 3 -> 4 transitions).
  final headroom = (legacyAppBarPinCap - baseline.length).clamp(
    0,
    legacyAppBarPinCap,
  );
  final evictedCount = (added.length - headroom).clamp(0, baseline.length);
  final evictionPrefix =
      cleanEdited.length >= legacyAppBarPinCap && evictedCount > 0
      ? baseline.take(evictedCount).toSet()
      : const <String>{};
  final deliberateRemovals = removed
      .where((name) => !evictionPrefix.contains(name))
      .toSet();
  final next = [
    for (final name in fullPins)
      if (!deliberateRemovals.contains(name)) name,
  ];
  final addedSet = added.toSet();
  for (var i = 0; i < cleanEdited.length; i++) {
    final name = cleanEdited[i];
    // Only import IDs actually added relative to [baseline]; otherwise a stale
    // mirror after an interrupted V2 unpin would resurrect removed pins.
    if (next.contains(name) || !addedSet.contains(name)) continue;
    // Insert right before the first surviving item that follows [name] in the
    // legacy list (e.g. contextUsage left of newChat).
    var insertAt = next.length;
    for (var j = i + 1; j < cleanEdited.length; j++) {
      final anchor = next.indexOf(cleanEdited[j]);
      if (anchor >= 0) {
        insertAt = anchor;
        break;
      }
    }
    next.insert(insertAt, name);
  }
  final activeEdited = [
    for (final name in cleanEdited)
      if (next.contains(name)) name,
  ];
  final activeEditedSet = activeEdited.toSet();
  final ordered = <String>[];
  var cursor = 0;
  for (final name in next) {
    if (activeEditedSet.contains(name)) {
      ordered.add(activeEdited[cursor++]);
    } else {
      ordered.add(name);
    }
  }
  return ordered;
}

/// Replaces only known action slots in [previousRaw] with [knownOrder],
/// keeping unknown future action names in their original relative slots.
List<String> replaceKnownOrderSlots({
  required List<String>? previousRaw,
  required List<String> knownOrder,
}) {
  if (previousRaw == null || previousRaw.isEmpty) {
    return _dedupe(knownOrder);
  }
  final cleanKnown = _dedupe(knownOrder);
  final out = <String>[];
  var cursor = 0;
  for (final name in previousRaw) {
    if (parseAppBarActionName(name) == null) {
      out.add(name);
    } else if (cursor < cleanKnown.length) {
      out.add(cleanKnown[cursor++]);
    }
  }
  while (cursor < cleanKnown.length) {
    out.add(cleanKnown[cursor++]);
  }
  return out;
}

/// Merges a downgraded build's `appBarOrder` edit into [fullOrder] by
/// reordering only the slots present in [edited], keeping hidden and new
/// actions in place.
List<String> reconcileLegacyOrder({
  required List<String>? fullOrder,
  required List<String>? baseline,
  required List<String> edited,
}) {
  final cleanEdited = _dedupe(edited.where(legacyAppBarActionNames.contains));
  if (fullOrder == null || fullOrder.isEmpty) {
    return cleanEdited;
  }
  final editedSet = cleanEdited.toSet();
  final result = <String>[];
  var cursor = 0;
  for (final name in fullOrder) {
    if (editedSet.contains(name)) {
      result.add(cleanEdited[cursor++]);
    } else {
      result.add(name);
    }
  }
  while (cursor < cleanEdited.length) {
    result.add(cleanEdited[cursor++]);
  }
  return result;
}

AppBarActionsState _decodeV2(Object? raw) {
  if (raw is! String || raw.length > V2MetadataStore.maxPreferenceChars) {
    throw const FormatException('Invalid appBarActionsV2');
  }
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
    throw const FormatException('Invalid appBarActionsV2 version');
  }
  final pins = _stringList(decoded['pins'], requireLegacy: false);
  final order = decoded['order'] == null
      ? null
      : _stringList(decoded['order'], requireLegacy: false);
  final legacyPins = _stringList(decoded['legacyPins'], requireLegacy: true);
  if (legacyPins.length > legacyAppBarPinCap) {
    throw const FormatException('Invalid legacyPins length');
  }
  final legacyOrder = decoded['legacyOrder'] == null
      ? null
      : _stringList(decoded['legacyOrder'], requireLegacy: true);
  final mirrorPending = decoded['mirrorPending'] == true;
  final pendingLegacyPins =
      mirrorPending && decoded['pendingLegacyPins'] != null
      ? _stringList(decoded['pendingLegacyPins'], requireLegacy: true)
      : null;
  if (pendingLegacyPins != null &&
      pendingLegacyPins.length > legacyAppBarPinCap) {
    throw const FormatException('Invalid pendingLegacyPins length');
  }
  final pendingLegacyOrder =
      mirrorPending && decoded['pendingLegacyOrder'] != null
      ? _stringList(decoded['pendingLegacyOrder'], requireLegacy: true)
      : null;
  return AppBarActionsState(
    pinsRaw: pins,
    orderRaw: order,
    legacyPins: legacyPins,
    legacyOrder: legacyOrder,
    mirrorPending: mirrorPending,
    pendingLegacyPins: pendingLegacyPins,
    pendingLegacyOrder: pendingLegacyOrder,
  );
}

(List<String>, bool) _decodeV1PinsStrict(
  Object? raw,
  List<String> defaultPins,
) {
  if (raw == null) return (List.of(defaultPins), false);
  if (raw is! String || raw.length > V2MetadataStore.maxPreferenceChars) {
    throw const FormatException('Invalid pinned actions');
  }
  final decoded = jsonDecode(raw);
  final List<dynamic> rawList;
  final bool isLegacyList;
  if (decoded is List) {
    rawList = decoded;
    isLegacyList = true;
  } else if (decoded is Map<String, dynamic> &&
      decoded['v'] == 1 &&
      decoded['pins'] is List) {
    rawList = decoded['pins'] as List<dynamic>;
    isLegacyList = false;
  } else {
    throw const FormatException('Invalid pinned actions');
  }
  if (rawList.length > maxStoredActionNames) {
    throw const FormatException('Invalid pinned actions');
  }
  final next = <String>[];
  for (final name in rawList) {
    // Refresh left the toolbar (#467): a pin saved before is dropped.
    if (name == 'refresh') continue;
    if (name is! String || !_actionsByName.containsKey(name)) {
      throw const FormatException('Unknown pinned action');
    }
    next.remove(name);
    next.add(name);
  }
  if (isLegacyList) {
    if (!next.contains(WorkspacePinnedAction.contextUsage.name)) {
      insertContextUsagePinName(next);
    }
    return (next, true);
  }
  return (next, false);
}

List<String>? _decodeV1PinsLenient(Object? raw) {
  if (raw is! String || raw.length > V2MetadataStore.maxPreferenceChars) {
    return null;
  }
  try {
    final decoded = jsonDecode(raw);
    final List<dynamic> rawList;
    if (decoded is List) {
      rawList = decoded;
    } else if (decoded is Map<String, dynamic> &&
        decoded['v'] == 1 &&
        decoded['pins'] is List) {
      rawList = decoded['pins'] as List<dynamic>;
    } else {
      return null;
    }
    if (rawList.length > maxStoredActionNames) return null;
    final out = <String>[];
    for (final entry in rawList) {
      if (entry == 'refresh') continue;
      if (entry is String && legacyAppBarActionNames.contains(entry)) {
        out.remove(entry);
        out.add(entry);
      }
    }
    return out;
  } on FormatException {
    return null;
  }
}

List<String>? _decodeV1OrderLenient(Object? raw) {
  if (raw is! String || raw.length > V2MetadataStore.maxPreferenceChars) {
    return null;
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic> &&
        decoded['v'] == 1 &&
        decoded['order'] is List) {
      final rawList = decoded['order'] as List<dynamic>;
      if (rawList.length > maxStoredActionNames) return null;
      final out = <String>[];
      for (final entry in rawList) {
        if (entry is String && legacyAppBarActionNames.contains(entry)) {
          out.remove(entry);
          out.add(entry);
        }
      }
      return out;
    }
  } on FormatException {
    return null;
  }
  return null;
}

List<String> _stringList(Object? raw, {required bool requireLegacy}) {
  if (raw is! List || raw.length > maxStoredActionNames) {
    throw const FormatException('Invalid action list');
  }
  final out = <String>[];
  for (final item in raw) {
    if (item is! String || item.isEmpty || item.length > 128) {
      throw const FormatException('Invalid action name');
    }
    if (requireLegacy && !legacyAppBarActionNames.contains(item)) {
      throw const FormatException('Non-legacy action in legacy mirror');
    }
    out.remove(item);
    out.add(item);
  }
  return out;
}

List<String> _dedupe(Iterable<String> names) {
  final out = <String>[];
  for (final name in names) {
    out.remove(name);
    out.add(name);
  }
  return out;
}

bool _listEq(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
