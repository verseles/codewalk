import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_keyboard_shortcuts.dart';
import '../../app/app_preferences_controller.dart';
import '../../app/attention_controller.dart';
import '../../app/desktop_window_controller.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/releases/apk_update.dart';
import '../../shared/releases/play_build.dart';
import '../../shared/shortcuts/shortcut_action.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../hosts/hosts_filter_target.dart';
import '../push/push_controller.dart';
import '../quotas/provider_quota_controller.dart';
import '../quotas/provider_quota_widgets.dart';
import '../sessions/session_timeline_width.dart';
import '../sessions/sessions_controller.dart';
import '../sessions/workspace_draft_page.dart';
import '../setup/setup_assistant_controller.dart';
import '../setup/tour.dart';
import '../voice/read_aloud_controller.dart';
import '../voice/voice_mode_button.dart';
import '../voice/voice_mode_controller.dart';
import 'about_settings_page.dart';
import 'apk_update_controller.dart';
import 'appearance_settings_page.dart';
import 'behavior_settings_page.dart';
import 'diagnostics_settings_page.dart';
import 'experimental_settings_page.dart';
import 'notifications_settings_page.dart';
import 'read_aloud_settings_page.dart';
import 'release_news_card.dart';
import 'shortcuts_settings_page.dart';
import 'update_check_controller.dart';
import 'update_scheduler.dart';
import 'updates_settings_page.dart';
import 'voice_input_settings_page.dart';
import 'voice_mode_settings_page.dart';

enum SettingsSection {
  appearance,
  behavior,
  readAloud,
  shortcuts,
  logs,
  updates,
  about,
  providerQuotas,
  voiceInput,
  experimental,
  notifications,

  /// Car mode, or Voice mode on a computer (#667).
  voiceMode,
}

class SettingsShellPage extends StatefulWidget {
  const SettingsShellPage({
    super.key,
    this.initial,
    this.initialTab,
    this.playBuild = kPlayBuild,
  });

  /// The section a link opens, as `/settings?section=readAloud`.
  final SettingsSection? initial;

  /// The part of that section it opens at, where the section has parts.
  final String? initialTab;

  /// The Google Play build checks for no updates.
  final bool playBuild;

  @override
  State<SettingsShellPage> createState() => _SettingsShellPageState();
}

class _SettingsShellPageState extends State<SettingsShellPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _backFocus = FocusNode();
  final _detailKey = GlobalKey();
  final _sectionFocus = {
    for (final section in SettingsSection.values) section: FocusNode(),
  };
  SettingsSection? _selected;
  // Each selection is a new request; Version and updates opens at its
  // history only when a history shortcut made it.
  int _request = 0;
  bool _history = false;
  bool _wasWide = false;
  bool _opened = false;
  bool _initialShown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _checks = context.read<UpdateCheckController?>();
    if (!_opened) {
      _opened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<UpdateScheduler?>()?.settingsOpened();
      });
    }
    final wide = context.windowSizeClass.isAtLeastExpanded;
    if (!_initialShown) {
      _initialShown = true;
      // A link to Read aloud where no voice service can run opens nothing.
      final readAloud =
          context.read<ReadAloudController?>()?.providers.isNotEmpty ?? false;
      // Nor does one to Voice input where nothing can dictate.
      final unavailable =
          (widget.initial == SettingsSection.readAloud && !readAloud) ||
          (widget.initial == SettingsSection.voiceInput &&
              !_voiceInputOffered) ||
          (widget.initial == SettingsSection.notifications &&
              context.read<AttentionController?>() == null) ||
          (widget.initial == SettingsSection.voiceMode && !_voiceModeOffered);
      _selected ??= unavailable ? null : widget.initial;
    }
    if (wide) {
      _selected ??= SettingsSection.appearance;
    }
    if (_wasWide && !wide && _selected != null) {
      _focusDetail(_selected!);
    }
    _wasWide = wide;
  }

  /// The recognizers, the dictionary and the send words where the mic can use
  /// a local model (#625); on iOS and the Web the send words alone (#669).
  bool get _voiceInputOffered =>
      localSttPlatform ||
      (context.read<SpeechDictation?>()?.supported ?? false);

  bool get _voiceModeOffered =>
      context.read<VoiceModeController?>()?.available ?? false;

  UpdateCheckController? _checks;

  @override
  void dispose() {
    // News seen here is gone from the next visit (#552); told once the
    // tree is free.
    final checks = _checks;
    if (checks != null) scheduleMicrotask(checks.leaveNews);
    _search.dispose();
    _searchFocus.dispose();
    _backFocus.dispose();
    for (final node in _sectionFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _select(SettingsSection section, {bool history = false}) {
    _searchFocus.unfocus();
    setState(() {
      _selected = section;
      _request++;
      _history = history;
    });
    _focusDetail(section);
  }

  /// The release history lives under Version and updates (#519).
  void _showHistory() => _select(SettingsSection.updates, history: true);

  void _focusDetail(SettingsSection section) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _selected != section ||
          context.windowSizeClass.isAtLeastExpanded) {
        return;
      }
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null && focused.mounted) {
        if (ModalRoute.of(focused) is PopupRoute ||
            focused.findAncestorStateOfType<EditableTextState>() != null) {
          return;
        }
      }
      if (_backFocus.context?.mounted ?? false) _backFocus.requestFocus();
    });
  }

  void _back() {
    final previous = _selected;
    setState(() => _selected = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = _sectionFocus[previous];
      if (node?.context?.mounted ?? false) node!.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppPreferencesController>();
    final l = context.v2L10n;
    final wide = context.windowSizeClass.isAtLeastExpanded;
    final supportsShortcuts =
        kIsWeb ||
        p.hasPhysicalKeyboard ||
        const {
          TargetPlatform.linux,
          TargetPlatform.macOS,
          TargetPlatform.windows,
        }.contains(defaultTargetPlatform);
    final section = _selected;
    // Keep section form state and pending modal callbacks across reparenting.
    final detail = KeyedSubtree(
      key: _detailKey,
      child: switch (section) {
        SettingsSection.providerQuotas => const ProviderQuotaSettingsPage(),
        SettingsSection.behavior => const BehaviorSettingsPage(),
        SettingsSection.voiceMode => const VoiceModeSettingsPage(),
        SettingsSection.readAloud => const ReadAloudSettingsPage(),
        SettingsSection.shortcuts => const ShortcutsSettingsPage(),
        SettingsSection.logs => const DiagnosticsSettingsPage(),
        SettingsSection.updates => UpdatesSettingsPage(
          request: _request,
          history: _history,
          playBuild: widget.playBuild,
        ),
        SettingsSection.about => AboutSettingsPage(onHistory: _showHistory),
        SettingsSection.experimental => const ExperimentalSettingsPage(),
        SettingsSection.notifications => const NotificationsSettingsPage(),
        SettingsSection.voiceInput => VoiceInputSettingsPage(
          initialTab: section == widget.initial ? widget.initialTab : null,
        ),
        _ => const AppearanceSettingsPage(),
      },
    );
    // One bar on top, the only place with a back button and a title
    // (#551): a section open on a narrow window names it and goes back to
    // the list; otherwise it says Settings and leaves them. A wide window
    // titles its open section above it.
    final inSection = !wide && section != null;
    return KeyboardActionScope(
      handlers: {if (inSection) ShortcutAction.escape: _back},
      child: PopScope(
        canPop: !inSection,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && inSection) _back();
        },
        child: Scaffold(
          appBar: AppBar(
            leading: inSection
                ? IconButton(
                    key: const ValueKey('settings_detail_back'),
                    focusNode: _backFocus,
                    tooltip: l.settingsBack,
                    onPressed: _back,
                    icon: const Icon(Symbols.arrow_back),
                  )
                // A page opened from the list returns to it; one opened by a
                // link has nothing under it and goes to the list.
                : BackButton(
                    key: const ValueKey('workspace-back'),
                    onPressed: () => context.canPop()
                        ? context.pop()
                        : context.go('/sessions'),
                  ),
            title: Text(
              inSection ? _sectionTitle(l, section) : l.settingsTitle,
              key: const ValueKey('settings_title'),
            ),
          ),
          body: wide
              ? Row(
                  children: [
                    SizedBox(
                      width: 320,
                      child: _master(context, supportsShortcuts),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (section != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                              child: Text(
                                _sectionTitle(l, section),
                                key: const ValueKey('settings_section_title'),
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineSmall,
                              ),
                            ),
                          Expanded(child: detail),
                        ],
                      ),
                    ),
                  ],
                )
              : section == null
              ? _master(context, supportsShortcuts)
              : detail,
        ),
      ),
    );
  }

  /// The name of [section], as the list gives it.
  static String _sectionTitle(V2Localizations l, SettingsSection section) =>
      switch (section) {
        SettingsSection.providerQuotas => l.providerQuotaTitle,
        SettingsSection.appearance => l.settingsAppearanceTitle,
        SettingsSection.behavior => l.settingsBehaviorTitle,
        SettingsSection.readAloud => l.readAloudTitle,
        SettingsSection.shortcuts => l.settingsShortcutsTitle,
        SettingsSection.logs => l.logsAppLogs,
        SettingsSection.updates => l.settingsGroupVersionUpdates,
        SettingsSection.about => l.settingsAboutTitle,
        SettingsSection.experimental => l.settingsExperimentalTitle,
        SettingsSection.voiceInput => l.voiceInputTitle,
        SettingsSection.notifications => l.attentionTitle,
        SettingsSection.voiceMode => voiceModeName(l),
      };

  Widget _master(BuildContext context, bool supportsShortcuts) {
    final l = context.v2L10n;
    final checks = context.watch<UpdateCheckController?>();
    final install = context.watch<ApkUpdateController?>();
    final update = checks?.visibleCandidate;
    final query = _search.text.trim().toLowerCase();
    final window = context.watch<DesktopWindowController?>() != null;
    bool matches(String title, String description, String group) =>
        '$title $description $group'.toLowerCase().contains(query);
    final appearanceDescription =
        '${l.settingsAppearanceThemeDescription} ${l.settingsAppearanceDensityDescription}';
    final servers = matches(
      l.settingsServersTitle,
      '${l.chatAddServerToStart} ${l.serversSearchActiveHint}',
      l.settingsNavigationGroupSetup,
    );
    // Only where servers can hand out their provider logins (ADR-066).
    final quotas =
        (context.watch<ProviderQuotaController?>()?.available ?? false) &&
        matches(
          l.providerQuotaTitle,
          '${l.providerQuotaSettingsDescription} '
          '${l.providerQuotaSettingsIntro}',
          l.settingsNavigationGroupSetup,
        );
    final appearance = matches(
      l.settingsAppearanceTitle,
      '$appearanceDescription ${l.settingsAppearanceFontSize} '
      '${l.settingsAppearanceFonts} '
      '${l.settingsAppearanceQuotaBars} ${l.settingsAppearanceQuotaRing} '
      '${l.settingsAppearanceMathRendering} '
      '${l.settingsAppearanceThinkingBubbles} '
      '${l.settingsAppearanceToolCallBubbles} '
      '${l.settingsAppearanceComposerTips}',
      l.settingsNavigationGroupExperience,
    );
    final behavior = matches(
      l.settingsBehaviorTitle,
      '${l.settingsBehaviorChatRenderMode} '
      '${l.settingsBehaviorChatRenderModeDescription} '
      '${l.settingsBehaviorChatRenderModeLive} '
      '${l.settingsBehaviorChatRenderModeBlock} '
      '${l.settingsBehaviorComposerSpellCheck} '
      '${l.settingsBehaviorComposerSpellCheckDescription}'
      '${isDesktopTimelinePlatform() ? ' ${l.settingsBehaviorTimelineWidth} ${l.settingsBehaviorTimelineWidthDescription}' : ''}'
      '${window ? ' ${l.settingsBehaviorWindowChrome} ${l.settingsBehaviorWindowChromeDescription} ${l.settingsBehaviorWindowClose} ${l.settingsBehaviorWindowCloseDescription}' : ''}',
      l.settingsNavigationGroupExperience,
    );
    // Only where a notification can show.
    final notifications =
        context.watch<AttentionController?>() != null &&
        matches(
          l.attentionTitle,
          '${l.attentionDescription} ${l.attentionKindApproval} '
          '${l.attentionKindQuestion} ${l.attentionKindFailed} '
          '${l.attentionKindFinished} ${l.attentionHideContent}',
          l.settingsNavigationGroupExperience,
        );
    // Only where some voice service can run: never on the Web for now.
    final readAloud =
        (context.read<ReadAloudController?>()?.providers.isNotEmpty ?? false) &&
        matches(
          l.readAloudTitle,
          '${l.readAloudEnableDescription} ${l.readAloudProvider} '
          '${l.readAloudVoice} ${l.readAloudProviderEdge} '
          '${l.readAloudProviderOpenAi} ${l.readAloudProviderElevenLabs} '
          '${l.readAloudProviderNim}',
          l.settingsNavigationGroupExperience,
        );
    final voiceMode =
        _voiceModeOffered &&
        matches(
          voiceModeName(l),
          l.voiceModeDescription,
          l.settingsNavigationGroupExperience,
        );
    final voiceInputDescription = localSttPlatform
        ? l.voiceInputDescription
        : l.voiceSendWordsDescription;
    final voiceInput =
        _voiceInputOffered &&
        matches(
          l.voiceInputTitle,
          '$voiceInputDescription ${l.voiceSendWordsTitle}',
          l.settingsNavigationGroupInput,
        );
    final shortcuts =
        supportsShortcuts &&
        matches(
          l.settingsShortcutsTitle,
          l.settingsShortcutsDescription,
          l.settingsNavigationGroupInput,
        );
    final logs = matches(
      l.logsAppLogs,
      l.logsEnableLoggingDescription,
      l.settingsGroupHelp,
    );
    final updatesDescription = widget.playBuild
        ? l.releaseHistoryDescription
        : l.updatesDescription;
    final updates = matches(
      '${l.settingsGroupVersionUpdates} ${l.releaseHistoryTitle}',
      '$updatesDescription ${l.releaseHistoryDescription}',
      l.settingsGroupHelp,
    );
    final about = matches(
      l.settingsAboutTitle,
      '${l.settingsAboutDescription} ${l.aboutGitHub} ${l.aboutTelegram} '
      '${l.agentInstructionsTitle}',
      l.settingsGroupHelp,
    );
    final assistant =
        context.watch<SetupAssistantController?>() != null &&
        matches(
          l.setupAssistant,
          l.setupAssistantDescription,
          l.settingsGroupHelp,
        );
    final tour =
        context.watch<TourController?>() != null &&
        matches(l.tourTitle, l.tourDescription, l.settingsGroupHelp);
    final sessions = context.watch<SessionsController?>();
    final experimental = matches(
      l.settingsExperimentalTitle,
      '${l.settingsExperimentalDescription} '
      '${l.settingsExperimentalFileWrites} '
      '${l.settingsExperimentalFileWritesWarning}'
      '${context.read<PushController?>() == null ? '' : ' ${l.pushTitle} ${l.pushDescription}'}',
      l.settingsExperimentalTitle,
    );
    return ListView(
      key: const ValueKey('settings_destinations'),
      padding: const EdgeInsets.all(16),
      children: [
        if (update != null && checks?.target != null)
          UpdateCandidateCard(
            target: checks!.target!,
            showInstalled: true,
            candidate: install != null && install.status != ApkUpdateStatus.idle
                ? install.candidate ?? update
                : update,
            install: install,
            onDismiss: () async {
              final messenger = ScaffoldMessenger.maybeOf(context);
              if (!await checks.dismissCandidate()) {
                showAppSnackBar(messenger, l.settingsStorageError);
              }
            },
          ),
        if (update == null) ReleaseNewsCard(onHistory: _showHistory),
        TextField(
          key: const ValueKey('settings_navigation_search'),
          controller: _search,
          focusNode: _searchFocus,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: l.settingsNavigationSearchHint,
            prefixIcon: const Icon(Symbols.search),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: l.settingsSearchClear,
                    onPressed: () => setState(_search.clear),
                    icon: const Icon(Symbols.clear),
                  ),
          ),
        ),
        if (!servers &&
            !quotas &&
            !appearance &&
            !behavior &&
            !notifications &&
            !readAloud &&
            !voiceMode &&
            !voiceInput &&
            !shortcuts &&
            !logs &&
            !updates &&
            !about &&
            !assistant &&
            !tour &&
            !experimental)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l.settingsNavigationNoResults),
          ),
        if (servers) ...[
          _group(context, l.settingsNavigationGroupSetup),
          ListTile(
            key: const ValueKey('settings_destination_servers'),
            leading: const Icon(Symbols.dns),
            title: Text(l.settingsServersTitle),
            subtitle: Text(l.chatAddServerToStart),
            onTap: () => context.push(
              '/hosts',
              extra: query.isEmpty ? null : hostsSelectionFilterTarget,
            ),
          ),
        ],
        if (quotas) ...[
          if (!servers) _group(context, l.settingsNavigationGroupSetup),
          _destination(
            SettingsSection.providerQuotas,
            l.providerQuotaTitle,
            l.providerQuotaSettingsDescription,
            Symbols.data_usage,
          ),
        ],
        if (appearance || behavior || notifications || readAloud || voiceMode)
          _group(context, l.settingsNavigationGroupExperience),
        if (appearance)
          _destination(
            SettingsSection.appearance,
            l.settingsAppearanceTitle,
            appearanceDescription,
            Symbols.palette,
          ),
        if (behavior)
          _destination(
            SettingsSection.behavior,
            l.settingsBehaviorTitle,
            l.settingsBehaviorChatRenderModeDescription,
            Symbols.tune,
          ),
        if (notifications)
          _destination(
            SettingsSection.notifications,
            l.attentionTitle,
            l.attentionDescription,
            Symbols.notifications,
          ),
        if (readAloud)
          _destination(
            SettingsSection.readAloud,
            l.readAloudTitle,
            l.readAloudEnableDescription,
            Symbols.record_voice_over,
          ),
        if (voiceMode)
          _destination(
            SettingsSection.voiceMode,
            voiceModeName(l),
            l.voiceModeDescription,
            voiceModeIcon,
          ),
        if (shortcuts || voiceInput)
          _group(context, l.settingsNavigationGroupInput),
        if (voiceInput)
          _destination(
            SettingsSection.voiceInput,
            l.voiceInputTitle,
            voiceInputDescription,
            Symbols.mic,
          ),
        if (shortcuts) ...[
          _destination(
            SettingsSection.shortcuts,
            l.settingsShortcutsTitle,
            l.settingsShortcutsDescription,
            Symbols.keyboard,
          ),
        ],
        if (logs || updates || about || assistant || tour)
          _group(context, l.settingsGroupHelp),
        if (logs)
          _destination(
            SettingsSection.logs,
            l.logsAppLogs,
            l.logsEnableLoggingDescription,
            Symbols.receipt_long,
          ),
        if (updates)
          _destination(
            SettingsSection.updates,
            l.settingsGroupVersionUpdates,
            updatesDescription,
            Symbols.system_update_alt,
          ),
        if (about)
          _destination(
            SettingsSection.about,
            l.settingsAboutTitle,
            l.settingsAboutDescription,
            Symbols.info,
          ),
        if (assistant)
          ListTile(
            key: const ValueKey('settings_setup_assistant'),
            leading: const Icon(Symbols.assistant_navigation),
            title: Text(l.setupAssistant),
            subtitle: Text(l.setupAssistantDescription),
            onTap: () => context.push('/setup'),
          ),
        if (tour)
          ListTile(
            key: const ValueKey('settings_tour'),
            leading: const Icon(Symbols.tour),
            title: Text(l.tourTitle),
            subtitle: Text(l.tourDescription),
            // It shows itself on a new chat, which needs a server.
            enabled: sessions != null && canOpenWorkspaceDraft(sessions),
            onTap: () {
              context.read<TourController>().request();
              openWorkspaceDraft(context);
            },
          ),
        // Placed at the end so existing top-of-list destinations (Appearance,
        // Shortcuts, App Logs) never shift across compact viewports (#290).
        if (experimental) ...[
          _group(context, l.settingsExperimentalTitle),
          _destination(
            SettingsSection.experimental,
            l.settingsExperimentalTitle,
            l.settingsExperimentalDescription,
            Symbols.science,
          ),
        ],
      ],
    );
  }

  Widget _group(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _destination(
    SettingsSection section,
    String title,
    String description,
    IconData icon,
  ) => ListTile(
    key: ValueKey('settings_destination_${section.name}'),
    focusNode: _sectionFocus[section],
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(description, maxLines: 2, overflow: TextOverflow.ellipsis),
    selected: _selected == section,
    onTap: () => _select(section),
  );
}
