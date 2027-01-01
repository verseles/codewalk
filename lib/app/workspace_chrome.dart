import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../features/changes/project_changes_page.dart';
import '../features/files/project_file_editor_controller.dart';
import '../features/files/project_files_page.dart';
import '../features/hosts/endpoint_health_view.dart';
import '../features/hosts/hosts_controller.dart';
import '../features/quotas/provider_quota_brand.dart';
import '../features/quotas/provider_quota_controller.dart';
import '../features/quotas/provider_quota_ring.dart';
import '../features/sessions/session_context_usage.dart';
import '../features/sessions/session_live_controller.dart';
import '../features/sessions/session_prompt_list.dart';
import '../features/sessions/session_side_questions.dart';
import '../features/sessions/sessions_controller.dart';
import '../features/sessions/workspace_draft_page.dart';
import '../shared/l10n/generated/v2_localizations.dart';
import '../shared/l10n/l10n_context.dart';
import '../shared/theme/app_surface_tokens.dart';
import '../shared/widgets/app_snack_bar.dart';
import 'app_preferences_controller.dart';
import 'workspace_actions.dart';
import 'workspace_chrome_controller.dart';
import 'workspace_menu_reorder.dart';

String workspaceBadgeText(V2Localizations l, WorkspaceBadge badge) {
  final title = badge.title.trim().isEmpty
      ? l.sessionExportUntitled
      : badge.title;
  return switch (badge.kind) {
    WorkspaceBadgeKind.none => '',
    WorkspaceBadgeKind.serverAlert => l.chatBadgeServerNeedsAttention,
    WorkspaceBadgeKind.error => l.chatBadgeConversationError(title),
    WorkspaceBadgeKind.needsInput => l.chatBadgeConversationNeedsInput(title),
    WorkspaceBadgeKind.updateReady => l.updatesCachedInstall,
    WorkspaceBadgeKind.updateAvailable => l.settingsAboutUpdateAvailable(
      badge.title,
    ),
    WorkspaceBadgeKind.unread => l.chatBadgeConversationNewReply(title),
    WorkspaceBadgeKind.syncAlert => l.chatBadgeSyncing,
  };
}

class WorkspaceMenuButton extends StatelessWidget {
  const WorkspaceMenuButton({required this.openDrawer, super.key});
  final VoidCallback openDrawer;
  @override
  Widget build(BuildContext context) {
    final badge =
        context.watch<WorkspaceChromeController?>()?.badge ??
        const WorkspaceBadge(WorkspaceBadgeKind.none);
    final isUpdateBadge =
        badge.kind == WorkspaceBadgeKind.updateReady ||
        badge.kind == WorkspaceBadgeKind.updateAvailable;
    return IconButton(
      key: const ValueKey('workspace-drawer'),
      tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
      onPressed: openDrawer,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Symbols.menu),
          if (badge.kind != WorkspaceBadgeKind.none)
            PositionedDirectional(
              end: -5,
              top: -5,
              child: Semantics(
                label: workspaceBadgeText(context.v2L10n, badge),
                child: Icon(
                  isUpdateBadge ? Symbols.download : Symbols.circle,
                  key: ValueKey('workspace-badge-${badge.kind.name}'),
                  size: isUpdateBadge ? 12 : 10,
                  fill: 1,
                  color: switch (badge.kind) {
                    // A slow sync is not an error: it stays neutral.
                    WorkspaceBadgeKind.syncAlert => Theme.of(
                      context,
                    ).colorScheme.onSurfaceVariant,
                    WorkspaceBadgeKind.serverAlert ||
                    WorkspaceBadgeKind.error => Theme.of(
                      context,
                    ).colorScheme.error,
                    WorkspaceBadgeKind.needsInput => Theme.of(
                      context,
                    ).colorScheme.tertiary,
                    _ => Theme.of(context).colorScheme.primary,
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A green download icon beside the sidebar's Settings (#631), shown while
/// an update is ready to install or available: a ready one opens the
/// installer, an available one Settings > Version and updates. Only the
/// platforms that find updates by themselves (Android, Linux) show it.
class WorkspaceUpdateButton extends StatelessWidget {
  const WorkspaceUpdateButton({super.key});

  @override
  Widget build(BuildContext context) {
    // Only the update decides; the rest of the chrome does not rebuild it.
    final (ready, available) = context
        .select<WorkspaceChromeController?, (String?, String?)>(
          (chrome) => (
            chrome?.pendingCachedCandidate?.version.toString(),
            chrome?.availableUpdateCandidate?.version.toString(),
          ),
        );
    final version = ready ?? available;
    if (version == null) return const SizedBox.shrink();
    final l = context.v2L10n;
    // Both name the version they bring.
    final label = ready != null
        ? '${l.updatesCachedInstall} ($version)'
        : l.settingsAboutUpdateAvailable(version);
    return IconButton(
      key: const ValueKey('sidebar_update_icon_button'),
      tooltip: label,
      onPressed: () {
        Scaffold.maybeOf(context)?.closeDrawer();
        if (ready != null) {
          unawaited(
            context
                .read<WorkspaceChromeController?>()
                ?.installPendingCachedUpdate(),
          );
        } else {
          context.push('/settings?section=updates');
        }
      },
      icon: Icon(
        Symbols.download,
        size: 20,
        color: Theme.of(context).surfaceTokens.statusOnline,
      ),
    );
  }
}

class WorkspaceDrawerNotice extends StatelessWidget {
  const WorkspaceDrawerNotice({super.key});
  @override
  Widget build(BuildContext context) {
    final chrome = context.watch<WorkspaceChromeController?>();
    if (chrome == null) return const SizedBox.shrink();
    final badge = chrome.badge;
    final showSecondaryUpdateTile =
        chrome.hasPendingCachedUpdate &&
        badge.kind != WorkspaceBadgeKind.updateReady;
    if (badge.kind == WorkspaceBadgeKind.none && !showSecondaryUpdateTile) {
      return const SizedBox.shrink();
    }
    final l = context.v2L10n;
    final primaryColor = Theme.of(context).colorScheme.primary;
    final tiles = <Widget>[
      if (showSecondaryUpdateTile)
        ListTile(
          key: const ValueKey('workspace-update-notice'),
          dense: true,
          leading: Icon(Symbols.download, color: primaryColor),
          title: Text(l.updatesCachedInstall),
          onTap: () {
            Scaffold.maybeOf(context)?.closeDrawer();
            unawaited(chrome.installPendingCachedUpdate());
          },
        ),
      if (badge.kind != WorkspaceBadgeKind.none)
        ListTile(
          key: const ValueKey('workspace-drawer-notice'),
          dense: true,
          leading: Icon(
            switch (badge.kind) {
              WorkspaceBadgeKind.syncAlert => Symbols.sync,
              WorkspaceBadgeKind.updateReady ||
              WorkspaceBadgeKind.updateAvailable => Symbols.download,
              _ => Symbols.info,
            },
            color:
                badge.kind == WorkspaceBadgeKind.updateReady ||
                    badge.kind == WorkspaceBadgeKind.updateAvailable
                ? primaryColor
                : null,
          ),
          title: Text(workspaceBadgeText(l, badge)),
          onTap: switch (badge.kind) {
            WorkspaceBadgeKind.updateReady => () {
              Scaffold.maybeOf(context)?.closeDrawer();
              unawaited(chrome.installPendingCachedUpdate());
            },
            WorkspaceBadgeKind.updateAvailable => () {
              Scaffold.maybeOf(context)?.closeDrawer();
              context.push('/settings');
            },
            _ =>
              badge.session == null &&
                      badge.kind != WorkspaceBadgeKind.serverAlert
                  ? null
                  : () {
                      Scaffold.maybeOf(context)?.closeDrawer();
                      if (badge.session case final ref?) {
                        context.go(
                          Uri(
                            pathSegments: [
                              '',
                              's',
                              ref.host.value,
                              ref.nativeId,
                            ],
                          ).path,
                        );
                      } else {
                        context.push('/hosts');
                      }
                    },
          },
        ),
    ];
    if (tiles.length == 1) return tiles.single;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: tiles,
    );
  }
}

class WorkspaceAppBarActions extends StatefulWidget {
  const WorkspaceAppBarActions({
    required this.compact,
    this.pinBudget = double.infinity,
    super.key,
  });

  final bool compact;

  /// Finite horizontal space reserved for pinned toolbar buttons (#764).
  /// Defaults to unbounded for standalone widget tests.
  final double pinBudget;

  /// From this many pinned buttons on the bar counts as full (#777).
  static const crowdedFrom = 4;

  /// Width of one toolbar icon button: touch platforms pad it to a full
  /// target. Material 3 draws it alike in every density.
  static double slotWidth(BuildContext context) =>
      Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded
      ? kMinInteractiveDimension
      : tightSlotWidth;

  /// Width of one in a full bar, where only the height keeps the full target.
  static const tightSlotWidth = 40.0;

  /// Computes the finite width available for pinned actions from the enclosing
  /// shell constraints so `AppBar.actions` never clips or overflows.
  static double computePinBudget(
    BuildContext context, {
    required double toolbarWidth,
    required double leadingWidth,
    required double titleSpacing,
    required bool compact,
    int extraActionCount = 0,
    double windowBandReserve = 0,
  }) {
    final slot = slotWidth(context);
    final minTitle = compact ? 72.0 : 160.0;
    final used =
        leadingWidth +
        titleSpacing +
        minTitle +
        slot +
        extraActionCount * slot +
        windowBandReserve;
    final budget = toolbarWidth - used;
    return budget < 0 ? 0 : budget;
  }

  @override
  State<WorkspaceAppBarActions> createState() => _WorkspaceAppBarActionsState();
}

class _WorkspaceAppBarActionsState extends State<WorkspaceAppBarActions>
    with WidgetsBindingObserver {
  final MenuController _menuController = MenuController();
  late final ProviderQuotaLeaseDriver _quotaLease = ProviderQuotaLeaseDriver(
    onResetPassed: () {
      if (mounted) setState(() {});
    },
  );
  WorkspacePinnedAction? _overflowPanelAction;

  bool get compact => widget.compact;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _quotaLease.resync();
    }
  }

  @override
  void didUpdateWidget(covariant WorkspaceAppBarActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.compact != widget.compact) {
      _overflowPanelAction = null;
      if (_menuController.isOpen) _menuController.close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_menuController.isOpen) _menuController.close();
    _quotaLease.dispose();
    super.dispose();
  }

  void _openOverflowPanel(
    BuildContext context,
    WorkspacePinnedAction action, {
    required SessionLiveController? live,
    required String? profileId,
  }) {
    final useSheet = compact || MediaQuery.sizeOf(context).width < 600;
    if (useSheet) {
      if (action == WorkspacePinnedAction.cacheUsage && live != null) {
        unawaited(showContextUsageSheet(context, live));
      } else if (quotaProviderOfAction(action) case final provider?
          when profileId != null) {
        unawaited(showProviderQuotaSheet(context, profileId, provider));
      }
      return;
    }
    if (_menuController.isOpen) _menuController.close();
    setState(() => _overflowPanelAction = action);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overflowPanelAction != action) return;
      final currentChrome = context.read<WorkspaceChromeController?>();
      final currentLive = currentChrome?.activeLive;
      final currentProfile =
          currentLive?.profile.id ??
          context.read<SessionsController?>()?.selectedProfile?.id;
      final valid = action == WorkspacePinnedAction.cacheUsage
          ? currentLive != null
          : quotaProviderOfAction(action) != null && currentProfile != null;
      if (!valid) {
        setState(() => _overflowPanelAction = null);
        return;
      }
      _menuController.open();
    });
  }

  /// A live session whose turn port has no redo hides it instead of disabling it.
  static bool _hidesRedo(SessionLiveController? live) {
    if (live == null) return false;
    final state = live.turn.port?.state;
    return state == null ||
        !state.redoSupported ||
        state.filesOnly && !state.staged;
  }

  /// The menu's rows, so a dragged one knows where the others are and keeps
  /// its gesture as it moves among them.
  final _rows = {
    for (final action in WorkspacePinnedAction.values)
      action: GlobalKey(debugLabel: 'menu row ${action.name}'),
  };

  static const _fixedOnWide = {
    WorkspacePinnedAction.terminal,
    WorkspacePinnedAction.search,
    WorkspacePinnedAction.undo,
    WorkspacePinnedAction.redoNext,
    WorkspacePinnedAction.redoAll,
    WorkspacePinnedAction.compactContext,
  };

  String _label(V2Localizations l, WorkspacePinnedAction action) =>
      switch (action) {
        WorkspacePinnedAction.contextUsage => l.contextUsageTitle,
        WorkspacePinnedAction.cacheUsage => l.cacheUsageTitle,
        WorkspacePinnedAction.newChat => l.chatNewChat,
        WorkspacePinnedAction.servers => l.settingsServersTitle,
        WorkspacePinnedAction.settings => l.settingsTitle,
        WorkspacePinnedAction.files => l.filesTitle,
        WorkspacePinnedAction.changes => l.changesTitle,
        WorkspacePinnedAction.terminal => l.terminalTitle,
        WorkspacePinnedAction.display => l.chatDisplayMenu,
        WorkspacePinnedAction.search => l.liveSearch,
        WorkspacePinnedAction.undo => l.chatUndoLastTurn,
        WorkspacePinnedAction.redoNext => l.chatRedoLastTurn,
        WorkspacePinnedAction.redoAll => l.chatRedoAll,
        WorkspacePinnedAction.compactContext => l.chatCompactContext,
        WorkspacePinnedAction.sideQuestions => l.sideQuestionTitle,
        WorkspacePinnedAction.myMessages => l.myMessages,
        final other when quotaProviderOfAction(other) != null =>
          providerQuotaDescriptors[quotaProviderOfAction(other)!]!.brandName,
        _ => l.providerQuotaTitle,
      };
  IconData _icon(WorkspacePinnedAction action) => switch (action) {
    WorkspacePinnedAction.contextUsage => Symbols.donut_large,
    WorkspacePinnedAction.cacheUsage => Symbols.cached,
    WorkspacePinnedAction.newChat => Symbols.add_comment,
    WorkspacePinnedAction.servers => Symbols.dns,
    WorkspacePinnedAction.settings => Symbols.settings,
    WorkspacePinnedAction.files => Symbols.folder_open,
    WorkspacePinnedAction.changes => Symbols.difference,
    WorkspacePinnedAction.terminal => Symbols.terminal,
    WorkspacePinnedAction.display => Symbols.tune,
    WorkspacePinnedAction.search => Symbols.search,
    WorkspacePinnedAction.undo => Symbols.undo_rounded,
    WorkspacePinnedAction.redoNext => Symbols.redo_rounded,
    WorkspacePinnedAction.redoAll => Symbols.fast_forward,
    WorkspacePinnedAction.compactContext => Symbols.compress,
    WorkspacePinnedAction.sideQuestions => Symbols.chat_bubble,
    WorkspacePinnedAction.myMessages => Symbols.person_search,
    _ => Symbols.data_usage,
  };
  VoidCallback? _run(
    BuildContext context,
    WorkspacePinnedAction action, {
    required bool showUsageControl,
    required bool showCacheControl,
    required String? profileId,
    required Set<QuotaProvider> enabledQuotas,
    required WorkspaceChromeController? chrome,
  }) {
    final catalog = context.read<SessionsController?>();
    final preferences = context.read<AppPreferencesController?>();
    final live = chrome?.activeLive;
    final quotaProvider = quotaProviderOfAction(action);
    if (quotaProvider != null) {
      return profileId != null && enabledQuotas.contains(quotaProvider)
          ? () => _openOverflowPanel(
              context,
              action,
              live: live,
              profileId: profileId,
            )
          : null;
    }
    return switch (action) {
      WorkspacePinnedAction.contextUsage =>
        showUsageControl && live != null
            ? () => unawaited(
                showContextUsageFromOverflow(context, live, compact: compact),
              )
            : null,
      WorkspacePinnedAction.cacheUsage =>
        showCacheControl && live != null
            ? () => _openOverflowPanel(
                context,
                action,
                live: live,
                profileId: profileId,
              )
            : null,
      WorkspacePinnedAction.newChat =>
        catalog == null || !canOpenWorkspaceDraft(catalog)
            ? null
            : () => openWorkspaceDraft(context),
      WorkspacePinnedAction.servers => () => context.push('/hosts'),
      WorkspacePinnedAction.settings => () => context.push('/settings'),
      WorkspacePinnedAction.files =>
        live?.projectFiles == null
            ? null
            : () => unawaited(_openFiles(context, chrome, preferences)),
      WorkspacePinnedAction.changes =>
        chrome == null || live?.projectChanges == null
            ? null
            : () => _openChanges(context, chrome, preferences),
      WorkspacePinnedAction.terminal =>
        live?.terminal?.canOpen == true
            ? () => context.read<WorkspaceActions?>()?.toggleTerminal()
            : null,
      WorkspacePinnedAction.display =>
        preferences == null ? null : () => showWorkspaceDisplayMenu(context),
      WorkspacePinnedAction.search => live?.search.show,
      WorkspacePinnedAction.undo =>
        live != null && live.turn.canUndo
            ? () => unawaited(live.turn.undoLast(context: context))
            : null,
      WorkspacePinnedAction.redoNext =>
        !_hidesRedo(live) && live != null && live.turn.canRedoNext
            ? () => unawaited(live.turn.redoNext(context: context))
            : null,
      WorkspacePinnedAction.redoAll =>
        !_hidesRedo(live) && live != null && live.turn.canRedoAll
            ? () => unawaited(live.turn.redoAll(context: context))
            : null,
      WorkspacePinnedAction.compactContext =>
        live != null && live.turn.canCompact
            ? () => unawaited(live.turn.compact(context: context))
            : null,
      // Back to the last /btw answers, or a first question (#637).
      WorkspacePinnedAction.sideQuestions =>
        live?.sideQuestions == null
            ? null
            : () => showSideQuestions(context, live!),
      WorkspacePinnedAction.myMessages =>
        live == null ? null : () => unawaited(showMyMessages(context, live)),
      _ => null,
    };
  }

  Future<void> _openFiles(
    BuildContext context,
    WorkspaceChromeController? chrome,
    AppPreferencesController? preferences, {
    String? file,
    int? line,
  }) async {
    final live = chrome?.activeLive;
    final files = live?.projectFiles;
    if (live == null || files == null) return;
    await showProjectFiles(
      context,
      files,
      owner: live,
      current: () => live.projectFiles,
      writer: live.keptProjectFileWriter,
      currentWriter: () => live.keptProjectFileWriter,
      preferences: preferences,
      onAddToChat: (snippet) =>
          insertProjectFileSnippetIntoDraft(live.draft, snippet),
      file: file,
      initialLine: line,
    );
  }

  void _openChanges(
    BuildContext context,
    WorkspaceChromeController chrome,
    AppPreferencesController? preferences,
  ) {
    final live = chrome.activeLive;
    final changes = live?.projectChanges;
    if (live == null || changes == null) return;
    unawaited(
      showProjectChanges(
        context,
        changes,
        owner: Listenable.merge([live, chrome]),
        current: () => live.projectChanges,
        left: () => chrome.currentSession != live.session,
        onOpenFile: live.projectFiles == null
            ? null
            : (context, path, line) => unawaited(
                _openFiles(
                  context,
                  chrome,
                  preferences,
                  file: path,
                  line: line,
                ),
              ),
      ),
    );
  }

  Widget _pinButton(
    AppPreferencesController preferences,
    V2Localizations l,
    WorkspacePinnedAction action, {
    bool disabledQuota = false,
  }) {
    return ListenableBuilder(
      listenable: preferences,
      builder: (context, _) {
        final pinned = preferences.appBarPins.contains(action);
        // A disabled pinned quota may be unpinned, never newly pinned (#764).
        final canToggle =
            preferences.canEditAppBarPins && (!disabledQuota || pinned);
        return IconButton(
          key: ValueKey('workspace-pin-${action.name}'),
          tooltip: pinned ? l.chatAppBarUnpinAction : l.chatAppBarPinAction,
          padding: const EdgeInsets.all(8),
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          iconSize: 18,
          icon: Icon(
            Symbols.push_pin,
            color: pinned
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onPressed: canToggle
              ? () => preferences.setAppBarPinned(action, !pinned)
              : null,
        );
      },
    );
  }

  /// The keys tests and the smoke run find each menu item by.
  static ValueKey<String>? _menuKey(
    WorkspacePinnedAction action,
  ) => switch (action) {
    WorkspacePinnedAction.contextUsage => const ValueKey(
      'workspace-menu-contextUsage',
    ),
    WorkspacePinnedAction.cacheUsage => const ValueKey(
      'workspace-menu-cacheUsage',
    ),
    WorkspacePinnedAction.files => const ValueKey('workspace-files'),
    WorkspacePinnedAction.changes => const ValueKey('workspace-changes'),
    WorkspacePinnedAction.terminal => const ValueKey('workspace-terminal'),
    WorkspacePinnedAction.display => const ValueKey('workspace-display-menu'),
    WorkspacePinnedAction.sideQuestions => const ValueKey(
      'workspace-side-questions',
    ),
    WorkspacePinnedAction.search => const ValueKey('workspace-search'),
    WorkspacePinnedAction.myMessages => const ValueKey('workspace-my-messages'),
    WorkspacePinnedAction.undo => const ValueKey('turn-menu-undo'),
    WorkspacePinnedAction.redoNext => const ValueKey('turn-menu-redo-next'),
    WorkspacePinnedAction.redoAll => const ValueKey('turn-menu-redo-all'),
    WorkspacePinnedAction.compactContext => const ValueKey('turn-menu-compact'),
    _ => null,
  };

  /// Moves [action] by [places] among the actions this layout's menu lists;
  /// the others keep their places in the one order (#612).
  static void _move(
    AppPreferencesController preferences,
    List<WorkspacePinnedAction> shown,
    WorkspacePinnedAction action,
    int places,
  ) {
    final from = shown.indexOf(action);
    final to = from + places;
    if (from < 0 || places == 0 || to < 0 || to >= shown.length) return;
    final next = [...shown]..remove(action);
    next.insert(to, action);
    var i = 0;
    preferences.setAppBarOrder([
      for (final action in preferences.appBarOrder)
        if (shown.contains(action)) next[i++] else action,
    ]);
  }

  Widget _menuLeading(BuildContext context, WorkspacePinnedAction action) {
    final provider = quotaProviderOfAction(action);
    if (provider != null) {
      return ProviderQuotaLogo(
        provider,
        color: providerQuotaColor(Theme.of(context).colorScheme, provider),
        size: 18,
      );
    }
    return Icon(_icon(action));
  }

  bool _showPinned(
    WorkspacePinnedAction action,
    SessionLiveController? live, {
    required bool showUsageControl,
    required bool showCacheControl,
    required bool quotasSupported,
    required Set<QuotaProvider> enabledQuotas,
  }) {
    final quotaProvider = quotaProviderOfAction(action);
    if (quotaProvider != null) {
      return quotasSupported && enabledQuotas.contains(quotaProvider);
    }
    return switch (action) {
      WorkspacePinnedAction.contextUsage => showUsageControl,
      WorkspacePinnedAction.cacheUsage => showCacheControl,
      WorkspacePinnedAction.files => live?.projectFiles != null,
      WorkspacePinnedAction.changes => live?.projectChanges != null,
      WorkspacePinnedAction.terminal => live?.terminal?.canOpen == true,
      WorkspacePinnedAction.sideQuestions => live?.sideQuestions != null,
      WorkspacePinnedAction.redoNext ||
      WorkspacePinnedAction.redoAll => live != null && !_hidesRedo(live),
      WorkspacePinnedAction.compactContext ||
      WorkspacePinnedAction.myMessages => live != null,
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferencesController?>();
    final catalog = context.watch<SessionsController?>();
    final chrome = context.watch<WorkspaceChromeController?>();
    final quotas = context.watch<ProviderQuotaController?>();
    final live = chrome?.activeLive;
    final profileId = live?.profile.id ?? catalog?.selectedProfile?.id;
    final quotasSupported =
        quotas != null && profileId != null && quotas.supports(profileId);
    final enabledQuotas = quotasSupported
        ? quotas.enabled(profileId)
        : const <QuotaProvider>{};
    final l = context.v2L10n;
    final wide = !compact;
    final pins =
        preferences?.appBarPins ?? AppPreferencesController.defaultAppBarPins;
    final pinnedQuotaProviders = {
      for (final action in pins) ?quotaProviderOfAction(action),
    };
    final sessionKey = live == null
        ? null
        : '${live.profile.id}:${live.session.nativeId}';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _quotaLease.sync(
        controller: quotas,
        profileId: profileId,
        sessionKey: sessionKey,
        pinnedProviders: pinnedQuotaProviders,
        everyWindow: preferences?.quotaRingEveryWindow ?? true,
      );
    });
    // One order for the menu and the toolbar's pins (#612).
    final order =
        preferences?.appBarOrder ?? AppPreferencesController.defaultAppBarOrder;
    // A Settings pin saved on a wide layout must not duplicate the fixed
    // drawer-header action when the compact bar renders.
    bool layoutAllows(WorkspacePinnedAction action) => wide
        ? !_fixedOnWide.contains(action)
        : action != WorkspacePinnedAction.settings;
    // What the menu lists here: gated actions show while available or
    // pinned; a wide window has search, undo and the rest on its toolbar.
    bool listed(WorkspacePinnedAction action) {
      final quotaProvider = quotaProviderOfAction(action);
      if (quotaProvider != null) {
        return (quotasSupported && enabledQuotas.contains(quotaProvider)) ||
            pins.contains(action);
      }
      return switch (action) {
        WorkspacePinnedAction.cacheUsage =>
          (live?.usageView.supportsTokens ?? false) || pins.contains(action),
        WorkspacePinnedAction.settings => wide,
        WorkspacePinnedAction.files =>
          live?.projectFiles != null || pins.contains(action),
        WorkspacePinnedAction.changes =>
          live?.projectChanges != null || pins.contains(action),
        WorkspacePinnedAction.sideQuestions =>
          live?.sideQuestions != null || pins.contains(action),
        WorkspacePinnedAction.myMessages =>
          live != null || pins.contains(action),
        WorkspacePinnedAction.terminal =>
          !wide && (live?.terminal?.canOpen == true || pins.contains(action)),
        WorkspacePinnedAction.search || WorkspacePinnedAction.undo => !wide,
        WorkspacePinnedAction.redoNext || WorkspacePinnedAction.redoAll =>
          !_hidesRedo(live) && !wide && (live != null || pins.contains(action)),
        WorkspacePinnedAction.compactContext =>
          !wide && (live != null || pins.contains(action)),
        _ => true,
      };
    }

    final menuOrder = [
      for (final action in order)
        if (listed(action)) action,
    ];
    ValueChanged<int>? mover(WorkspacePinnedAction action) =>
        preferences != null && preferences.canEditAppBarPins
        ? (places) => _move(preferences, menuOrder, action, places)
        : null;
    Widget menu(
      bool showUsageControl,
      bool showCacheControl,
      ButtonStyle? style,
    ) {
      final firstEnabled = menuOrder.firstWhere(
        (action) =>
            _run(
              context,
              action,
              showUsageControl: showUsageControl,
              showCacheControl: showCacheControl,
              profileId: profileId,
              enabledQuotas: enabledQuotas,
              chrome: chrome,
            ) !=
            null,
        orElse: () => WorkspacePinnedAction.servers,
      );
      final overflowPanelAction = _overflowPanelAction;
      final showingPanel =
          (overflowPanelAction == WorkspacePinnedAction.cacheUsage &&
              live != null) ||
          (overflowPanelAction != null &&
              quotaProviderOfAction(overflowPanelAction) != null &&
              profileId != null);
      final menuChildren = showingPanel
          ? <Widget>[
              if (overflowPanelAction == WorkspacePinnedAction.cacheUsage &&
                  live != null)
                buildUsagePopoverContent(
                  live: live,
                  hostContext: context,
                  onDismiss: () {
                    if (_menuController.isOpen) _menuController.close();
                  },
                )
              else if (overflowPanelAction != null &&
                  quotaProviderOfAction(overflowPanelAction) != null &&
                  profileId != null)
                buildProviderQuotaPopoverContent(
                  context,
                  profileId: profileId,
                  provider: quotaProviderOfAction(overflowPanelAction)!,
                  onDismiss: () {
                    if (_menuController.isOpen) _menuController.close();
                  },
                ),
            ]
          : <Widget>[
              for (final (index, action) in menuOrder.indexed)
                WorkspaceMenuRow(
                  key: _rows[action]!,
                  divided: index > 0,
                  onMove: mover(action),
                  child: MenuItemButton(
                    key:
                        _menuKey(action) ??
                        ValueKey('workspace-menu-${action.name}'),
                    // Pointer opening must also transfer keyboard focus into the
                    // menu.
                    autofocus: action == firstEnabled,
                    leadingIcon: _menuLeading(context, action),
                    onPressed: _run(
                      context,
                      action,
                      showUsageControl: showUsageControl,
                      showCacheControl: showCacheControl,
                      profileId: profileId,
                      enabledQuotas: enabledQuotas,
                      chrome: chrome,
                    ),
                    trailingIcon: preferences == null
                        ? null
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _pinButton(
                                preferences,
                                l,
                                action,
                                disabledQuota:
                                    quotaProviderOfAction(action) != null &&
                                    (!quotasSupported ||
                                        !enabledQuotas.contains(
                                          quotaProviderOfAction(action),
                                        )),
                              ),
                              WorkspaceMenuDragHandle(
                                key: ValueKey('workspace-drag-${action.name}'),
                                rows: [
                                  for (final action in menuOrder)
                                    _rows[action]!,
                                ],
                                index: index,
                                onMove: mover(action),
                              ),
                            ],
                          ),
                    child: Text(_label(l, action)),
                  ),
                ),
            ];
      // Single root MenuAnchor so items close the menu, it opens below the
      // AppBar, and resize/scroll dismissal stays active (#762, #764).
      return MenuAnchor(
        controller: _menuController,
        crossAxisUnconstrained: false,
        onClose: () {
          if (mounted && _overflowPanelAction != null) {
            setState(() => _overflowPanelAction = null);
          }
        },
        style: showingPanel
            ? MenuStyle(
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: Theme.of(context).surfaceTokens.panelRadius,
                  ),
                ),
              )
            : null,
        builder: (context, controller, child) => IconButton(
          key: const ValueKey('workspace-actions'),
          style: style,
          icon: const Icon(Symbols.more_vert),
          tooltip: l.chatAppBarMoreActions,
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
              return;
            }
            if (_overflowPanelAction != null) {
              setState(() => _overflowPanelAction = null);
            }
            // Discover connected logins on cold-start open even without pins.
            if (quotasSupported) quotas.ensureDetected(profileId);
            controller.open();
          },
        ),
        menuChildren: menuChildren,
      );
    }

    Widget actions() {
      final showUsageControl = live != null && live.usageView.supportsAny;
      final showCacheControl = live != null && live.usageView.supportsTokens;
      final eligiblePins = [
        for (final action in order)
          if (pins.contains(action) &&
              layoutAllows(action) &&
              _showPinned(
                action,
                live,
                showUsageControl: showUsageControl,
                showCacheControl: showCacheControl,
                quotasSupported: quotasSupported,
                enabledQuotas: enabledQuotas,
              ))
            action,
      ];
      final fixedWideCount = wide
          ? 2 +
                (live?.terminal?.canOpen == true ? 1 : 0) +
                (live != null ? 1 : 0) +
                (live != null && !_hidesRedo(live) ? 2 : 0)
          : 0;
      final roomy = WorkspaceAppBarActions.slotWidth(context);
      const tight = WorkspaceAppBarActions.tightSlotWidth;
      // The budget already left one roomy slot for the overflow button.
      int fitting(double slot) => widget.pinBudget.isFinite
          ? ((widget.pinBudget + roomy - (fixedWideCount + 1) * slot) / slot)
                .floor()
                .clamp(0, eligiblePins.length)
          : eligiblePins.length;
      final crowded =
          tight < roomy &&
          (eligiblePins.length >= WorkspaceAppBarActions.crowdedFrom ||
              fitting(roomy) < eligiblePins.length);
      final visiblePins = eligiblePins.take(fitting(crowded ? tight : roomy));
      // Told to each button, as a theme would reach the menus they open too.
      final style = crowded
          ? IconButton.styleFrom(
              minimumSize: const Size(tight, kMinInteractiveDimension),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in visiblePins)
            if (action == WorkspacePinnedAction.contextUsage && live != null)
              ContextUsageButton(
                key: const ValueKey('workspace-pinned-contextUsage'),
                style: style,
                live: live,
                compact: compact,
              )
            else if (action == WorkspacePinnedAction.cacheUsage && live != null)
              CacheUsageButton(
                key: const ValueKey('workspace-pinned-cacheUsage'),
                style: style,
                live: live,
                compact: compact,
              )
            else if (quotaProviderOfAction(action) case final provider?
                when profileId != null)
              ProviderQuotaRingButton(
                key: ValueKey('workspace-pinned-${action.name}'),
                style: style,
                profileId: profileId,
                provider: provider,
                compact: compact,
              )
            else
              IconButton(
                key: ValueKey('workspace-pinned-${action.name}'),
                style: style,
                tooltip: _label(l, action),
                onPressed: _run(
                  context,
                  action,
                  showUsageControl: showUsageControl,
                  showCacheControl: showCacheControl,
                  profileId: profileId,
                  enabledQuotas: enabledQuotas,
                  chrome: chrome,
                ),
                icon: Icon(_icon(action)),
              ),
          if (wide)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (live?.terminal?.canOpen == true)
                  IconButton(
                    key: const ValueKey('workspace-terminal'),
                    style: style,
                    tooltip: l.terminalOpen,
                    icon: const Icon(Symbols.terminal),
                    onPressed: () =>
                        context.read<WorkspaceActions?>()?.toggleTerminal(),
                  ),
                // v1: chat_page_chrome.dart:983 (#462).
                IconButton(
                  key: const ValueKey('workspace-search'),
                  style: style,
                  tooltip: l.liveSearch,
                  icon: const Icon(Symbols.search),
                  onPressed: live?.search.show,
                ),
                IconButton(
                  key: const ValueKey('turn-menu-undo'),
                  style: style,
                  tooltip: l.chatUndoLastTurn,
                  icon: const Icon(Symbols.undo_rounded),
                  onPressed: live != null && live.turn.canUndo
                      ? () => unawaited(live.turn.undoLast(context: context))
                      : null,
                ),
                if (live != null) ...[
                  if (!_hidesRedo(live))
                    IconButton(
                      key: const ValueKey('turn-menu-redo-next'),
                      style: style,
                      tooltip: l.chatRedoLastTurn,
                      icon: const Icon(Symbols.redo_rounded),
                      onPressed: live.turn.canRedoNext
                          ? () =>
                                unawaited(live.turn.redoNext(context: context))
                          : null,
                    ),
                  if (!_hidesRedo(live))
                    IconButton(
                      key: const ValueKey('turn-menu-redo-all'),
                      style: style,
                      tooltip: l.chatRedoAll,
                      icon: const Icon(Symbols.fast_forward),
                      onPressed: live.turn.canRedoAll
                          ? () => unawaited(live.turn.redoAll(context: context))
                          : null,
                    ),
                  IconButton(
                    key: const ValueKey('turn-menu-compact'),
                    style: style,
                    tooltip: l.chatCompactContext,
                    icon: const Icon(Symbols.compress),
                    onPressed: live.turn.canCompact
                        ? () => unawaited(live.turn.compact(context: context))
                        : null,
                  ),
                ],
              ],
            ),
          menu(showUsageControl, showCacheControl, style),
        ],
      );
    }

    return live == null
        ? actions()
        : ListenableBuilder(
            listenable: Listenable.merge([live, live.turn]),
            builder: (context, _) => actions(),
          );
  }
}

/// Delivers a controller-confirmed warning only while its workspace is mounted.
class WorkspaceWarningObserver extends StatefulWidget {
  const WorkspaceWarningObserver({required this.child, super.key});
  final Widget child;
  @override
  State<WorkspaceWarningObserver> createState() =>
      _WorkspaceWarningObserverState();
}

class _WorkspaceWarningObserverState extends State<WorkspaceWarningObserver> {
  WorkspaceChromeController? _controller;
  int _seen = 0;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.watch<WorkspaceChromeController?>();
    if (identical(next, _controller)) return;
    _controller?.removeListener(_changed);
    _controller = next;
    _seen = 0;
    next?.addListener(_changed);
    _changed();
  }

  void _changed() {
    final controller = _controller;
    if (controller == null || controller.warningRevision == _seen) return;
    _seen = controller.warningRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(controller, _controller)) return;
      final profile = controller.takeWarning();
      if (profile == null) return;
      final l = context.v2L10n;
      final hosts = context.read<HostsController?>();
      final reason = endpointHealthReason(
        l,
        controller.health.view(profile),
        harnessName: hosts?.harnessDisplayNameOf(profile) ?? unknownHarnessName,
        local: profile.isLocal,
      );
      if (reason == null) return;
      showAppSnackBar(
        ScaffoldMessenger.maybeOf(context),
        reason,
        action: SnackBarAction(
          label: l.settingsServersTitle,
          onPressed: () => context.push('/hosts'),
        ),
      );
    });
  }

  @override
  void dispose() {
    _controller?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The display choices that shape the workspace in place, reachable from the
/// chat without opening Settings.
Future<void> showWorkspaceDisplayMenu(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => const _WorkspaceDisplaySheet(),
    );

class _WorkspaceDisplaySheet extends StatelessWidget {
  const _WorkspaceDisplaySheet();

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferencesController?>();
    final l = context.v2L10n;
    if (preferences == null) return const SizedBox.shrink();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          key: const ValueKey('workspace-display-sheet'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(l.chatDisplayMenu)),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-thinking'),
                title: Text(l.settingsAppearanceThinkingBubbles),
                value: preferences.showReasoning,
                onChanged: preferences.setShowReasoning,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-tool-calls'),
                title: Text(l.settingsAppearanceToolCallBubbles),
                value: preferences.showToolCalls,
                onChanged: preferences.setShowToolCalls,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-expanded-tools'),
                title: Text(l.settingsAppearanceExpandedTools),
                value: preferences.expandedTools,
                onChanged: preferences.setExpandedTools,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-task-list'),
                title: Text(l.settingsAppearanceTaskList),
                value: preferences.showTaskList,
                onChanged: preferences.setShowTaskList,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-tps'),
                title: Text(l.settingsAppearanceTokensPerSecond),
                value: preferences.showTokensPerSecond,
                onChanged: preferences.setShowTokensPerSecond,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-deepseek-pricing'),
                title: Text(l.settingsAppearanceDeepSeekPricingWindow),
                value: preferences.showDeepSeekPricingWindow,
                onChanged: preferences.setShowDeepSeekPricingWindow,
              ),
              if (!kIsWeb)
                SwitchListTile.adaptive(
                  key: const ValueKey('display-toggle-link-favicons'),
                  title: Text(l.settingsAppearanceLinkFavicons),
                  value: preferences.showLinkFavicons,
                  onChanged: preferences.setShowLinkFavicons,
                ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-composer-tips'),
                title: Text(l.settingsAppearanceComposerTips),
                value: preferences.composerTips,
                onChanged: preferences.setComposerTips,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-recent-sessions'),
                title: Text(l.settingsAppearanceRecentSessions),
                value: preferences.showRecentSessions,
                onChanged: preferences.setShowRecentSessions,
              ),
              SwitchListTile.adaptive(
                key: const ValueKey('display-toggle-session-tabs'),
                title: Text(l.settingsAppearanceSessionTabs),
                value: preferences.showSessionTabs,
                onChanged: preferences.setShowSessionTabs,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
