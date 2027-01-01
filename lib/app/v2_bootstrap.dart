import 'dart:async';
import 'dart:math';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../features/agent_rules/agent_rules_controller.dart';
import '../features/files/project_files_memory.dart';
import '../features/hosts/endpoint_health_controller.dart';
import '../features/push/push_controller.dart';
import '../features/quotas/provider_quota_controller.dart';
import '../features/sessions/project_contexts_controller.dart';
import '../features/sessions/session_tabs_controller.dart';
import '../features/sessions/sessions_controller.dart';
import '../features/sessions/workspace_draft_controller.dart';
import '../features/settings/apk_update_controller.dart';
import '../features/settings/desktop_update_controller.dart';
import '../features/settings/release_announcements_controller.dart';
import '../features/settings/release_history_controller.dart';
import '../features/settings/update_check_controller.dart';
import '../features/settings/update_scheduler.dart';
import '../features/setup/setup_assistant_controller.dart';
import '../features/setup/tour.dart';
import '../features/voice/read_aloud_controller.dart';
import '../features/voice/voice_mode_controller.dart';
import '../platform/appearance/dynamic_color_adapter.dart';
import '../platform/sessions/attachment_staging_store.dart';
import '../platform/sessions/goal_seen_store.dart';
import '../platform/sessions/model_preference_store.dart';
import '../platform/sessions/quick_reply_store.dart';
import '../platform/sessions/session_draft_store.dart';
import '../shared/diagnostics/diagnostics_controller.dart';
import '../shared/l10n/generated/v2_localizations.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/manage/server_manage.dart';
import '../shared/media/attachment_picker.dart';
import '../shared/media/audio_playback.dart';
import '../shared/media/file_export.dart';
import '../shared/media/incoming_files.dart';
import '../shared/media/location_fix_source.dart';
import '../shared/media/message_image.dart';
import '../shared/media/video_playback.dart';
import '../shared/rendering/markdown_image_loader.dart';
import '../shared/sessions/permission_mode.dart';
import '../shared/sessions/session_attachments.dart';
import '../shared/sessions/session_history_source.dart';
import '../shared/sessions/session_live_source.dart';
import '../shared/storage/old_data.dart';
import '../shared/theme/app_theme.dart';
import '../shared/theme/appearance_theme_resolver.dart';
import '../shared/theme/chat_appearance.dart';
import '../shared/theme/conversation_font_loader.dart';
import '../shared/voice/local_stt.dart';
import '../shared/voice/speech_dictation.dart';
import '../shared/voice/voice_dictionary.dart';
import '../shared/voice/voice_dictionary_sync.dart';
import '../shared/voice/voice_send_words.dart';
import 'app_dependencies.dart';
import 'app_keyboard_shortcuts.dart';
import 'app_preferences_controller.dart';
import 'attention_controller.dart';
import 'desktop_window_controller.dart';
import 'workspace_actions.dart';
import 'workspace_chrome_controller.dart';
import 'workspace_controller.dart';

/// Owns a composed v2 graph; widgets receive typed dependencies, not a locator.
class CodeWalkV2Bootstrap extends StatefulWidget {
  const CodeWalkV2Bootstrap({
    super.key,
    required this.dependencies,
    this.dynamicColors = platformDynamicColors,
  });

  final AppDependencies dependencies;
  final DynamicColorSource dynamicColors;

  @override
  State<CodeWalkV2Bootstrap> createState() => _CodeWalkV2BootstrapState();
}

class _CodeWalkV2BootstrapState extends State<CodeWalkV2Bootstrap>
    with WidgetsBindingObserver {
  final _workspaceActions = WorkspaceActions();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.dependencies.preferences.initialize());
    unawaited(_startFonts());
    _startHealth();
    unawaited(widget.dependencies.updateScheduler?.start());
    unawaited(widget.dependencies.releaseAnnouncements?.start());
    widget.dependencies.agentRules?.start();
  }

  /// The preferences whose font choices are followed.
  AppPreferencesController? _fontChoices;

  Future<void> _startFonts() async {
    // The Web downloads them, only once its first frame is on the screen;
    // elsewhere they were read before the app started.
    if (kIsWeb) await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (mounted) _followFonts(widget.dependencies);
  }

  void _followFonts(AppDependencies dependencies) {
    _fontChoices?.removeListener(_useFonts);
    _fontChoices = dependencies.preferences..addListener(_useFonts);
    _useFonts();
  }

  void _useFonts() {
    final preferences = widget.dependencies.preferences;
    unawaited(
      widget.dependencies.conversationFonts?.use(
        preferences.textFont,
        preferences.codeFont,
      ),
    );
  }

  bool _visible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  void _startHealth() {
    final visible = _visible(WidgetsBinding.instance.lifecycleState);
    widget.dependencies.endpointHealth?.start(foreground: visible);
    widget.dependencies.sshRuntime?.setForeground(visible);
    widget.dependencies.performanceProbe?.setForeground(visible);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _visible(state);
    widget.dependencies.liveWake?.lifecycle(state);
    widget.dependencies.endpointHealth?.setForeground(visible);
    widget.dependencies.sshRuntime?.setForeground(visible);
    widget.dependencies.performanceProbe?.setForeground(visible);
    widget.dependencies.attention?.lifecycle(state);
    widget.dependencies.mediaControls?.lifecycle(state);
    if (state == AppLifecycleState.resumed) {
      widget.dependencies.push?.refresh();
    }
    // The app may be killed once it leaves the foreground: what was typed
    // and not yet written is written now.
    if (state != AppLifecycleState.resumed) {
      unawaited(_writeDrafts());
    }
  }

  Future<void> _writeDrafts() async {
    await Future.wait([
      ?widget.dependencies.sessionDrafts?.flush(leaving: true),
      ?widget.dependencies.workspaceDrafts?.flush(leaving: true),
    ]);
  }

  /// The app is closing: what was typed and not yet written is written first
  /// (#743). Never longer than this, so a stuck disk cannot hold the window.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _writeDrafts().timeout(const Duration(seconds: 2), onTimeout: () {});
    return AppExitResponse.exit;
  }

  @override
  void didUpdateWidget(CodeWalkV2Bootstrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.dependencies, widget.dependencies)) {
      // Not yet following: the first frame starts it, with these.
      if (_fontChoices != null) _followFonts(widget.dependencies);
      oldWidget.dependencies.dispose();
      _startHealth();
      unawaited(widget.dependencies.updateScheduler?.start());
      unawaited(widget.dependencies.releaseAnnouncements?.start());
      widget.dependencies.agentRules?.start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fontChoices?.removeListener(_useFonts);
    widget.dependencies.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dependencies = widget.dependencies;
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: dependencies.preferences),
        ChangeNotifierProvider.value(value: dependencies.navigation),
        ChangeNotifierProvider.value(value: dependencies.hosts),
        ListenableProvider<EndpointHealthController?>.value(
          value: dependencies.endpointHealth,
        ),
        ListenableProvider<DesktopWindowController?>.value(
          value: dependencies.desktopWindow,
        ),
        ListenableProvider<WorkspaceChromeController?>.value(
          value: dependencies.workspaceChrome,
        ),
        ListenableProvider<AgentRulesController?>.value(
          value: dependencies.agentRules,
        ),
        ListenableProvider<SetupAssistantController?>.value(
          value: dependencies.setup,
        ),
        ListenableProvider<TourController?>.value(value: dependencies.tour),
        ListenableProvider<AttentionController?>.value(
          value: dependencies.attention,
        ),
        ListenableProvider<PushController?>.value(value: dependencies.push),
        Provider<WaitingOldData?>.value(value: dependencies.waitingOldData),
        Provider<SessionHistoryFactory?>.value(
          value: dependencies.historyFactory,
        ),
        Provider.value(value: _workspaceActions),
        Provider<SessionLiveDirectory?>.value(
          value: dependencies.liveDirectory,
        ),
        ListenableProvider<SessionDraftStore?>.value(
          value: dependencies.sessionDrafts,
        ),
        Provider<SpeechDictation?>.value(value: dependencies.speechDictation),
        Provider<AttachmentBlobRepository?>.value(
          value: dependencies.attachmentBlobs,
        ),
        Provider<AttachmentStagingStore?>.value(
          value: dependencies.attachmentStaging,
        ),
        Provider<AttachmentPickerPort?>.value(
          value: dependencies.attachmentPicker,
        ),
        Provider<IncomingFilesPort?>.value(value: dependencies.incomingFiles),
        Provider<AttachmentFileOpener?>.value(
          value: dependencies.attachmentFileOpener,
        ),
        Provider<MapUriLauncher?>.value(value: dependencies.mapUriLauncher),
        Provider<AudioPlaybackPort?>.value(value: dependencies.audioPlayback),
        Provider<VideoPlaybackPort?>.value(value: dependencies.videoPlayback),
        Provider<MessageImageSink?>.value(value: dependencies.messageImages),
        Provider<FileExportPort?>.value(value: dependencies.fileExport),
        Provider<ProjectFilesMemory?>(
          create: (_) => ProjectFilesMemory(dependencies.hosts),
          dispose: (_, memory) => memory?.dispose(),
        ),
        Provider<ExternalImageFetcher?>.value(
          value: dependencies.externalImageFetcher,
        ),
        Provider<MarkdownImageCache?>.value(value: dependencies.markdownImages),
        ChangeNotifierProvider<ReadAloudController?>.value(
          value: dependencies.readAloud,
        ),
        ListenableProvider<ConversationFontLoader?>.value(
          value: dependencies.conversationFonts,
        ),
        ListenableProvider<VoiceModeController?>.value(
          value: dependencies.voiceMode,
        ),
        ChangeNotifierProvider<ProviderQuotaController?>.value(
          value: dependencies.providerQuotas,
        ),
        Provider<ServerManage?>.value(value: dependencies.serverManage),
        Provider<LocationFixSource?>.value(
          value: dependencies.locationFixSource,
        ),
        ListenableProvider<ModelPreferenceStore?>.value(
          value: dependencies.modelPreferences,
        ),
        ListenableProvider<LocalSttController?>.value(
          value: dependencies.localStt,
        ),
        ListenableProvider<VoiceDictionary?>.value(
          value: dependencies.voiceDictionary,
        ),
        ListenableProvider<VoiceDictionarySync?>.value(
          value: dependencies.voiceDictionarySync,
        ),
        ListenableProvider<VoiceSendWords?>.value(
          value: dependencies.voiceSendWords,
        ),
        ListenableProvider<QuickReplyStore?>.value(
          value: dependencies.quickReplies,
        ),
        ListenableProvider<GoalSeenStore?>.value(value: dependencies.goalsSeen),
        if (dependencies.permissionModes case final modes?)
          ChangeNotifierProvider<EditablePermissionModePolicy>.value(
            value: modes,
          ),
        if (dependencies.sessions case final sessions?)
          ChangeNotifierProvider<SessionsController>.value(value: sessions),
        if (dependencies.sessionTabs case final tabs?)
          ChangeNotifierProvider<SessionTabsController>.value(value: tabs),
        if (dependencies.workspace case final workspace?)
          ChangeNotifierProvider<WorkspaceController>.value(value: workspace),
        if (dependencies.workspaceDrafts case final drafts?)
          ChangeNotifierProvider<WorkspaceDraftController>.value(value: drafts),
        if (dependencies.projectContexts case final contexts?)
          ChangeNotifierProvider<ProjectContextsController>.value(
            value: contexts,
          ),
        if (dependencies.diagnostics case final diagnostics?)
          ChangeNotifierProvider<DiagnosticsController>.value(
            value: diagnostics,
          ),
        if (dependencies.releaseHistory case final history?)
          ChangeNotifierProvider<ReleaseHistoryController>.value(
            value: history,
          ),
        if (dependencies.releaseAnnouncements case final announcements?)
          ChangeNotifierProvider<ReleaseAnnouncementsController>.value(
            value: announcements,
          ),
        if (dependencies.updates case final updates?)
          ChangeNotifierProvider<UpdateCheckController>.value(value: updates),
        if (dependencies.updateScheduler case final scheduler?)
          ChangeNotifierProvider<UpdateScheduler>.value(value: scheduler),
        if (dependencies.apkUpdates case final apkUpdates?)
          ChangeNotifierProvider<ApkUpdateController>.value(value: apkUpdates),
        if (dependencies.desktopUpdates case final desktopUpdates?)
          ChangeNotifierProvider<DesktopUpdateController>.value(
            value: desktopUpdates,
          ),
        if (dependencies.pairing case final pairing?)
          ChangeNotifierProvider.value(value: pairing),
        Provider.value(value: dependencies.localizations),
      ],
      child: Consumer<AppPreferencesController>(
        builder: (context, preferences, child) => widget.dynamicColors((
          light,
          dark,
        ) {
          final available = light != null || dark != null;
          if (available != preferences.dynamicColorAvailable) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && identical(widget.dependencies, dependencies)) {
                preferences.setDynamicColorAvailable(available);
              }
            });
          }
          final themes = resolveAppearanceThemes(
            preset: preferences.themePreset,
            customColorSeed: preferences.customColorSeed,
            contrastLevel: preferences.contrastLevel,
            useDynamicColor: preferences.useDynamicColor,
            useAmoledDark: preferences.useAmoledDark,
            density: preferences.density,
            lightDynamic: light,
            darkDynamic: dark,
          );
          return MaterialApp.router(
            title: 'CodeWalk',
            routerConfig: dependencies.router,
            theme: themes.light,
            darkTheme: themes.dark,
            themeMode: preferences.themeMode,
            locale: preferences.locale,
            supportedLocales: V2Localizations.supportedLocales,
            localizationsDelegates: V2Localizations.localizationsDelegates,
            localeListResolutionCallback: resolveV2LocaleList,
            builder: (context, child) {
              dependencies.localizations.update(V2Localizations.of(context));
              final media = MediaQuery.of(context);
              final systemScale = preferences.systemTextScale;
              final voice = context.watch<VoiceModeController?>();
              final fonts = context.watch<ConversationFontLoader?>();
              return MediaQuery(
                data: systemScale == 1
                    ? media
                    : media.copyWith(
                        textScaler: MultipliedTextScaler(
                          media.textScaler,
                          systemScale,
                        ),
                      ),
                child: ChatAppearance(
                  mathRendering: preferences.mathRendering,
                  conversationTextScale: min(
                    2.0,
                    preferences.conversationTextScale * (voice?.scale ?? 1),
                  ),
                  textFont:
                      fonts?.text(preferences.textFont) ?? preferences.textFont,
                  codeFont:
                      fonts?.code(preferences.codeFont) ?? preferences.codeFont,
                  renderMode: preferences.chatRenderMode,
                  showReasoning: preferences.showReasoning,
                  showToolCalls: preferences.showToolCalls,
                  expandedTools: preferences.expandedTools,
                  showTokensPerSecond: preferences.showTokensPerSecond,
                  showDeepSeekPricingWindow:
                      preferences.showDeepSeekPricingWindow,
                  showLinkFavicons: preferences.showLinkFavicons,
                  linkFavicons: dependencies.linkFavicons,
                  composerSpellCheck: preferences.composerSpellCheck,
                  composerTips: preferences.composerTips,
                  timelineWidth: preferences.timelineWidth,
                  wrapCode: preferences.wrapCode,
                  onWrapCode: preferences.setWrapCode,
                  child: Theme(
                    data: AppTheme.withResponsiveSnackBars(
                      Theme.of(context),
                      media,
                      textDirection: Directionality.of(context),
                    ),
                    child: AppKeyboardShortcuts(
                      preferences: preferences,
                      // Opened over the current page, like the gear, so the
                      // system back returns to it; never twice in a row.
                      openSettings: () {
                        final router = dependencies.router;
                        if (router.state.uri.path != '/settings') {
                          router.push('/settings');
                        }
                      },
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              );
            },
          );
        }),
      ),
    );
  }
}
