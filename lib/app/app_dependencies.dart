import 'dart:async';

import 'package:go_router/go_router.dart';

import '../features/agent_rules/agent_rules_controller.dart';
import '../features/hosts/endpoint_health_controller.dart';
import '../features/hosts/hosts_controller.dart';
import '../features/pairing/pairing_controller.dart';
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
import '../platform/pairing/native_pairing_links.dart';
import '../platform/sessions/attachment_staging_store.dart';
import '../platform/sessions/goal_seen_store.dart';
import '../platform/sessions/model_preference_store.dart';
import '../platform/sessions/permission_mode_store.dart';
import '../platform/sessions/quick_reply_store.dart';
import '../platform/sessions/session_draft_store.dart';
import '../platform/sessions/unrestricted_ownership_store.dart';
import '../platform/ssh/ssh_runtime.dart';
import '../shared/diagnostics/diagnostics_controller.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/manage/server_manage.dart';
import '../shared/media/attachment_picker.dart';
import '../shared/media/audio_playback.dart';
import '../shared/media/file_export.dart';
import '../shared/media/incoming_files.dart';
import '../shared/media/location_fix_source.dart';
import '../shared/media/media_controls_coordinator.dart';
import '../shared/media/message_image.dart';
import '../shared/media/video_playback.dart';
import '../shared/rendering/link_favicons.dart';
import '../shared/rendering/markdown_image_loader.dart';
import '../shared/sessions/session_attachments.dart';
import '../shared/sessions/session_history_source.dart';
import '../shared/sessions/session_live_source.dart';
import '../shared/storage/old_data.dart';
import '../shared/theme/conversation_font_loader.dart';
import '../shared/voice/local_stt.dart';
import '../shared/voice/speech_dictation.dart';
import '../shared/voice/voice_dictionary.dart';
import '../shared/voice/voice_dictionary_sync.dart';
import '../shared/voice/voice_send_words.dart';
import 'app_navigation_controller.dart';
import 'app_preferences_controller.dart';
import 'attention_controller.dart';
import 'desktop_window_controller.dart';
import 'live_wake.dart';
import 'performance_probe.dart';
import 'workspace_chrome_controller.dart';
import 'workspace_controller.dart';

/// Explicit graph passed to the app, with one owner for its lifetime.
class AppDependencies {
  AppDependencies({
    required this.preferences,
    required this.navigation,
    required this.localizations,
    required this.router,
    required this.hosts,
    this.endpointHealth,
    this.workspaceChrome,
    this.agentRules,
    this.setup,
    this.tour,
    this.pairing,
    this.diagnostics,
    this.sshRuntime,
    this.performanceProbe,
    this.releaseHistory,
    this.releaseAnnouncements,
    this.updates,
    this.updateScheduler,
    this.apkUpdates,
    this.desktopUpdates,
    this.sessions,
    this.historyFactory,
    this.liveDirectory,
    this.disposeProfileBindings,
    this.liveWake,
    this.liveRecovery,
    this.permissionModes,
    this.unrestrictedOwnership,
    this.sessionTabs,
    this.workspace,
    this.sessionDrafts,
    this.modelPreferences,
    this.quickReplies,
    this.goalsSeen,
    this.speechDictation,
    this.voiceDictionary,
    this.voiceDictionarySync,
    this.voiceSendWords,
    this.localStt,
    this.attachmentBlobs,
    this.attachmentStaging,
    this.attachmentPicker,
    this.incomingFiles,
    this.attachmentFileOpener,
    this.mapUriLauncher,
    this.audioPlayback,
    this.videoPlayback,
    this.mediaControls,
    this.locationFixSource,
    this.messageImages,
    this.fileExport,
    this.conversationFonts,
    this.externalImageFetcher,
    this.linkFavicons,
    this.markdownImages,
    this.readAloud,
    this.voiceMode,
    this.providerQuotas,
    this.serverManage,
    this.workspaceDrafts,
    this.projectContexts,
    this.desktopWindow,
    this.attention,
    this.push,
  }) {
    // Track the settled route from routerDelegate (including system back /
    // Navigator pops that do not notify routeInformationProvider, #569),
    // falling back to routeInformationProvider before a Router attaches.
    router.routeInformationProvider.addListener(_routeIntentChanged);
    router.routerDelegate.addListener(_routeConfigChanged);
    _routeIntentChanged();
  }

  void _routeIntentChanged() {
    final config = router.routerDelegate.currentConfiguration;
    if (config.isNotEmpty || config.isError) return;
    _locationChanged(router.routeInformationProvider.value.uri.path);
  }

  void _routeConfigChanged() {
    final config = router.routerDelegate.currentConfiguration;
    if (config.isNotEmpty) {
      _locationChanged(router.state.uri.path);
    } else if (config.isError) {
      _locationChanged(config.uri.path);
    }
  }

  void _locationChanged(String location) {
    workspaceDrafts?.locationChanged(location);
    workspaceChrome?.locationChanged(location);
    attention?.locationChanged(location);
    // The home shows the list or the draft of the active project.
    if (location == '/' || location == '/sessions') {
      projectContexts?.recordHome();
    }
  }

  final WorkspaceDraftController? workspaceDrafts;

  /// The project contexts of the selected server and the list preferences.
  final ProjectContextsController? projectContexts;

  /// The Linux window; null on Android, the Web and in tests that do not
  /// stand in for it.
  final DesktopWindowController? desktopWindow;

  /// The system notifications (#309); null where nothing can show them.
  final AttentionController? attention;

  /// The notifications while the app is closed (#688); null where no
  /// distributor carries them.
  final PushController? push;

  final AppPreferencesController preferences;
  final AppNavigationController navigation;
  final L10nBridge localizations;
  final GoRouter router;
  final HostsController hosts;
  final EndpointHealthController? endpointHealth;
  final WorkspaceChromeController? workspaceChrome;

  /// The invite to teach the user's agent about CodeWalk (#744).
  final AgentRulesController? agentRules;

  /// The first-run assistant and the optional tour (#766).
  final SetupAssistantController? setup;
  final TourController? tour;

  /// Whether v2 was used here before this run; known to the graph alone.
  Future<bool>? existingInstallation;
  final SessionsController? sessions;
  final SessionHistoryFactory? historyFactory;
  final SessionLiveDirectory? liveDirectory;
  final void Function()? disposeProfileBindings;

  /// Reconnects [liveDirectory] on a return from the background or a network
  /// change.
  final LiveWakeCoordinator? liveWake;

  /// Retries the list and the conversations that gave up when the server
  /// answers again (#467).
  final LiveRecovery? liveRecovery;

  /// CodeWalk's permission policy (ADR-059). The session chip and its settings
  /// surface belong to V2-047B; the live slot consults it already.
  final PermissionModeStore? permissionModes;

  /// CodeWalk's own Unrestricted insertions, loaded with the policy.
  final UnrestrictedOwnershipStore? unrestrictedOwnership;

  /// The open session tabs and the live views they keep open.
  final SessionTabsController? sessionTabs;

  /// The server and the project the workspace returns to.
  final WorkspaceController? workspace;

  /// The unsent prompt of each session, saved on this device.
  final SessionDraftStore? sessionDrafts;

  /// The favorite and recent models, kept on this device.
  final ModelPreferenceStore? modelPreferences;

  /// The user's saved texts for the composer (#620).
  final QuickReplyStore? quickReplies;
  final GoalSeenStore? goalsSeen;

  /// Dictation through the platform's own speech recognizer (#307).
  final SpeechDictation? speechDictation;

  /// What the mic writes in place of what it hears (#640).
  final VoiceDictionary? voiceDictionary;

  /// Null where nothing keeps it in step, as on the Web (#703).
  final VoiceDictionarySync? voiceDictionarySync;

  /// The words that send a dictated message (#669).
  final VoiceSendWords? voiceSendWords;

  /// The local speech models, whose download the mic shows (#640); it lives
  /// as long as the app.
  final LocalSttController? localStt;
  final AttachmentBlobRepository? attachmentBlobs;
  final AttachmentStagingStore? attachmentStaging;
  final AttachmentPickerPort? attachmentPicker;

  /// Files dragged in from other apps (#738).
  final IncomingFilesPort? incomingFiles;
  final AttachmentFileOpener? attachmentFileOpener;
  final MapUriLauncher? mapUriLauncher;
  final AudioPlaybackPort? audioPlayback;

  /// Plays videos in the app (#736).
  final VideoPlaybackPort? videoPlayback;

  /// The system's media controls (#750); null where it has none.
  final MediaControlsCoordinator? mediaControls;
  final LocationFixSource? locationFixSource;

  /// Shares or saves a message's image (#540).
  final MessageImageSink? messageImages;

  /// Saves, shares or opens a project file (#692).
  final FileExportPort? fileExport;

  /// Loads the conversation's bundled fonts; without it they count as ready.
  final ConversationFontLoader? conversationFonts;

  /// Fetches uncredentialed external Markdown timeline images (#561).
  final ExternalImageFetcher? externalImageFetcher;

  /// Native external link favicon loader and bounded cache (#748); null on Web.
  final LinkFavicons? linkFavicons;

  /// Shared bounded memory LRU cache for Markdown timeline images (#561).
  final MarkdownImageCache? markdownImages;

  /// Reads messages aloud (#541).
  final ReadAloudController? readAloud;

  /// The car and voice mode (#667).
  final VoiceModeController? voiceMode;

  /// Reads the quotas of the services a server connected (#558).
  final ProviderQuotaController? providerQuotas;

  /// What each server lets the user manage; null in tests without it.
  final ServerManage? serverManage;
  final PairingController? pairing;
  final DiagnosticsController? diagnostics;
  final SshRuntime? sshRuntime;
  final PerformanceProbe? performanceProbe;
  final ReleaseHistoryController? releaseHistory;
  final ReleaseAnnouncementsController? releaseAnnouncements;
  final UpdateCheckController? updates;
  final UpdateScheduler? updateScheduler;
  final ApkUpdateController? apkUpdates;
  final DesktopUpdateController? desktopUpdates;
  NativePairingLinks? links;

  /// Data of an older build the user started without (#249).
  WaitingOldData? waitingOldData;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  void openDeepLink(Uri link) => router.go(navigation.prepareLink(link));

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    disposeProfileBindings?.call();
    // No wake may reach a directory that is closing.
    liveWake?.dispose();
    liveRecovery?.dispose();
    links?.dispose();
    router.routeInformationProvider.removeListener(_routeIntentChanged);
    router.routerDelegate.removeListener(_routeConfigChanged);
    // It listens to the chrome, so it leaves first.
    agentRules?.dispose();
    setup?.dispose();
    tour?.dispose();
    workspaceChrome?.dispose();
    // It listens to the tabs, the list and the preferences.
    push?.dispose();
    attention?.dispose();
    // It listens to the list and drives the drafts, so it leaves first.
    projectContexts?.dispose();
    workspaceDrafts?.dispose();
    router.dispose();
    pairing?.dispose();
    navigation.dispose();
    // It listens to the preferences, so it leaves first.
    desktopWindow?.dispose();
    // It listens to the tabs and the list, so it leaves first.
    workspace?.dispose();
    // The tabs close their live views before the list and the directory.
    sessionTabs?.dispose();
    // What was typed and not yet written is written now.
    unawaited(sessionDrafts?.flush());
    sessionDrafts?.dispose();
    markdownImages?.dispose();
    linkFavicons?.dispose();
    // These ask the reader what it is doing, so they leave first.
    mediaControls?.dispose();
    voiceMode?.dispose();
    readAloud?.dispose();
    conversationFonts?.dispose();
    // It listens to the server list, so it leaves before it.
    providerQuotas?.dispose();
    unawaited(audioPlayback?.dispose());
    unawaited(videoPlayback?.dispose());
    sessions?.dispose();
    unawaited(liveDirectory?.close());
    endpointHealth?.dispose();
    hosts.dispose();
    preferences.dispose();
    permissionModes?.dispose();
    modelPreferences?.dispose();
    quickReplies?.dispose();
    goalsSeen?.dispose();
    voiceDictionarySync?.dispose();
    voiceDictionary?.dispose();
    voiceSendWords?.dispose();
    releaseHistory?.dispose();
    releaseAnnouncements?.dispose();
    updateScheduler?.dispose();
    updates?.dispose();
    apkUpdates?.dispose();
    desktopUpdates?.dispose();
    performanceProbe?.dispose();
    sshRuntime?.dispose();
    diagnostics?.dispose();
  }
}
