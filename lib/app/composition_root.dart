import 'dart:async';

import 'dart:ui' show AppExitType;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show ScaffoldMessenger;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../features/agent_rules/agent_rules_controller.dart';
import '../features/attention/attention_responder.dart';
import '../features/hosts/endpoint_health_controller.dart';
import '../features/hosts/hosts_controller.dart';
import '../features/pairing/pairing_controller.dart';
import '../features/push/push_controller.dart';
import '../features/push/push_receiver.dart';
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
import '../platform/agent/agent_rules_store.dart';
import '../platform/connectivity/network_changes.dart';
import '../platform/endpoints/connect_options.dart';
import '../platform/endpoints/local_detect.dart';
import '../platform/endpoints/local_installer.dart';
import '../platform/endpoints/pairing_factory.dart';
import '../platform/endpoints/probe_factory.dart';
import '../platform/manage/server_manage.dart';
import '../platform/media/attachment_picker_factory.dart';
import '../platform/media/audio_playback_factory.dart';
import '../platform/media/external_image_fetcher.dart';
import '../platform/media/file_export_factory.dart';
import '../platform/media/incoming_files_factory.dart';
import '../platform/media/location_fix_factory.dart';
import '../platform/media/media_controls_factory.dart';
import '../platform/media/message_image_sink_factory.dart';
import '../platform/media/video_playback_factory.dart';
import '../platform/notifications/attention_answer_store.dart';
import '../platform/pairing/native_pairing_links.dart';
import '../platform/pairing/qr_input.dart';
import '../platform/profiles/endpoint_profile_store.dart';
import '../platform/profiles/profile_catalogs.dart';
import '../platform/push/push_distributor.dart';
import '../platform/push/push_ledger.dart';
import '../platform/push/push_opencode.dart';
import '../platform/push/push_secrets.dart';
import '../platform/push/push_store.dart';
import '../platform/quotas/provider_quota_factory.dart';
import '../platform/releases/apk_platform_factory.dart';
import '../platform/releases/desktop_installer_factory.dart';
import '../platform/releases/release_source_factory.dart';
import '../platform/sessions/attachment_staging_store.dart';
import '../platform/sessions/goal_seen_store.dart';
import '../platform/sessions/model_preference_store.dart';
import '../platform/sessions/permission_mode_store.dart';
import '../platform/sessions/project_workspace_store.dart';
import '../platform/sessions/quick_reply_store.dart';
import '../platform/sessions/session_action_source.dart';
import '../platform/sessions/session_catalog_factory.dart';
import '../platform/sessions/session_draft_store.dart';
import '../platform/sessions/session_history_factory.dart';
import '../platform/sessions/session_live_factory.dart';
import '../platform/sessions/session_mute_store.dart';
import '../platform/sessions/session_snapshot_store.dart';
import '../platform/sessions/session_tab_icon_store.dart';
import '../platform/sessions/session_tabs_store.dart';
import '../platform/sessions/unrestricted_ownership_store.dart';
import '../platform/sessions/workspace_draft_store.dart';
import '../platform/sessions/workspace_store.dart';
import '../platform/ssh/ssh_runtime.dart';
import '../platform/storage/attachment_blob_store_factory.dart';
import '../platform/storage/credential_factory.dart';
import '../platform/storage/metadata_store.dart';
import '../platform/storage/payload_factory.dart';
import '../platform/storage/preferences_backend.dart';
import '../platform/voice/driving_sensors_factory.dart';
import '../platform/voice/local_speech_dictation.dart';
import '../platform/voice/speech_factory.dart';
import '../platform/voice/speech_focus_factory.dart';
import '../platform/voice/voice_dictionary_remote_factory.dart';
import '../platform/voice/voice_mode_device_factory.dart';
import '../platform/window/desktop_window_port.dart';
import '../shared/attention/attention.dart';
import '../shared/diagnostics/diagnostics_controller.dart';
import '../shared/diagnostics/switch_timing.dart';
import '../shared/l10n/generated/v2_localizations.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/manage/server_manage.dart';
import '../shared/media/attachment_picker.dart';
import '../shared/media/audio_playback.dart';
import '../shared/media/cue_sound.dart';
import '../shared/media/file_export.dart';
import '../shared/media/incoming_files.dart';
import '../shared/media/last_sound.dart';
import '../shared/media/last_video.dart';
import '../shared/media/location_fix_source.dart';
import '../shared/media/media_controls.dart';
import '../shared/media/media_controls_coordinator.dart';
import '../shared/media/message_image.dart';
import '../shared/media/video_playback.dart';
import '../shared/push/push_ports.dart';
import '../shared/quotas/provider_quota_source.dart';
import '../shared/releases/desktop_update.dart';
import '../shared/releases/play_build.dart';
import '../shared/releases/release_source.dart';
import '../shared/releases/update_selector.dart';
import '../shared/rendering/link_favicons.dart';
import '../shared/rendering/markdown_image_loader.dart';
import '../shared/sessions/command_ids.dart';
import '../shared/sessions/session_actions.dart';
import '../shared/sessions/session_attachments.dart';
import '../shared/sessions/session_catalog_source.dart';
import '../shared/sessions/session_history_source.dart';
import '../shared/sessions/session_live_source.dart';
import '../shared/storage/old_data.dart';
import '../shared/theme/conversation_font_loader.dart';
import '../shared/voice/local_stt.dart';
import '../shared/voice/speech_dictation.dart';
import '../shared/voice/speech_focus.dart';
import '../shared/voice/voice_dictionary.dart';
import '../shared/voice/voice_dictionary_sync.dart';
import '../shared/voice/voice_send_words.dart';
import '../shared/widgets/app_snack_bar.dart';
import 'app_dependencies.dart';
import 'app_navigation_controller.dart';
import 'app_preferences_controller.dart';
import 'app_router.dart';
import 'app_shell.dart';
import 'attention_controller.dart';
import 'desktop_window_controller.dart';
import 'live_wake.dart';
import 'performance_probe.dart';
import 'workspace_chrome_controller.dart';
import 'workspace_controller.dart';

/// Resolve the private graph before mounting widgets; never use the v1 locator.
AppDependencies createAppDependencies({
  Uri? initialLink,
  V2MetadataStore? metadataStore,
  EndpointProfileRepository? profileRepository,
  EndpointProber? endpointProber,
  EndpointPairing? endpointPairing,
  QrInput? qrInput,
  DiagnosticsController? diagnostics,
  ReleaseSource? releaseSource,
  ReleaseSource? updateSource,
  Future<String> Function()? installedVersion,
  DateTime Function()? releaseClock,
  SessionCatalogFactory? sessionCatalogFactory,
  ProviderQuotaSourceFactory? providerQuotaFactory,
  ServerManage? serverManage,
  SessionHistoryFactory? sessionHistoryFactory,
  DateTime Function()? sessionClock,
  SessionLiveDirectory? Function()? sessionLiveDirectory,
  PermissionModeStore? permissionModeStore,
  SessionActionFactory? sessionActionFactory,
  SessionTabsStore? tabsStore,
  SessionDraftStore? draftStore,
  ModelPreferenceStore? modelPreferenceStore,
  QuickReplyStore? quickReplyStore,
  WorkspaceStore? workspaceStore,
  ProjectWorkspaceStore? projectWorkspaceStore,
  WorkspaceDraftStore? workspaceDraftStore,
  Stream<Object?>? networkChanges,
  DesktopWindowPort? desktopWindow,
  SpeechDictation? speechDictation,
  AttachmentBlobRepository? attachmentBlobs,
  AttachmentStagingStore? attachmentStaging,
  AttachmentPickerPort? attachmentPicker,
  IncomingFilesPort? incomingFiles,
  AttachmentFileOpener? attachmentFileOpener,
  MapUriLauncher? mapUriLauncher,
  AudioPlaybackPort? audioPlayback,
  VideoPlaybackPort? videoPlayback,
  LocationFixSource? locationFixSource,
  MessageImageSink? messageImages,
  FileExportPort? fileExport,
  ConversationFontLoader? conversationFonts,
  ExternalImageFetcher? externalImageFetcher,
  LinkFavicons? linkFavicons,
  MarkdownImageCache? markdownImages,
  AttentionNoticePort? attentionNotices,
  PushDistributor? pushDistributor,
}) {
  WidgetsFlutterBinding.ensureInitialized();
  final locator = GetIt.asNewInstance();
  final navigator = GlobalKey<NavigatorState>();
  final metadata =
      metadataStore ?? V2MetadataStore(backend: PreferencesMetadataBackend());
  // Read the prior v2 footprint before graph initialization can create it.
  final footprint =
      Future.wait([
        metadata.read('${EndpointProfileStore.openCodeCatalog}.index'),
        metadata.read('${EndpointProfileStore.otherHarnessesCatalog}.index'),
        metadata.read('${EndpointProfileStore.localCatalog}.index'),
        metadata.read(UpdateCheckController.channelKey),
      ]).then<bool?>(
        (values) => values.any((value) => value != null),
        onError: (Object _) => null,
      );
  final existingV2Installation = footprint.then((found) => found ?? false);
  // The live slot consults this policy before answering anything on its own;
  // it is loaded before the graph is mounted (see loadAppDependencies).
  final permissionModes =
      permissionModeStore ?? PermissionModeStore(store: metadata);
  // Records the Unrestricted rules CodeWalk added, so only those are removed.
  final unrestrictedOwnership = UnrestrictedOwnershipStore(store: metadata);
  // What conversations and lists looked like, for the next start (#452).
  final snapshots = switch (createV2SnapshotPayloadStore(metadata)) {
    final store? => SessionSnapshotStore(store, now: sessionClock),
    null => null,
  };
  locator.registerSingleton<DiagnosticsController>(
    diagnostics ?? DiagnosticsController(),
  );
  final sshRuntime = createSshRuntime(
    diagnostics: locator<DiagnosticsController>(),
  );
  final performanceProbe = PerformanceProbe(
    diagnostics: locator<DiagnosticsController>(),
    openChannels: () => sshRuntime.openChannels,
  );
  final prober =
      endpointProber ??
      createEndpointProber(diagnostics: locator<DiagnosticsController>());
  final verificationProber =
      endpointProber ??
      createEndpointProber(
        fresh: true,
        diagnostics: locator<DiagnosticsController>(),
      );
  locator.registerSingleton<ReleaseHistoryController>(
    ReleaseHistoryController(
      source: releaseSource ?? createReleaseSource(),
      store: metadata,
      now: releaseClock,
      diagnostics: locator<DiagnosticsController>(),
    ),
  );
  final harnesses = createConnectOptions();
  locator.registerSingleton(
    HostsController(
      repository:
          profileRepository ??
          ProfileCatalogs(
            metadata: metadata,
            credentials: createV2EndpointCredentials(metadata),
          ),
      prober: prober,
      verificationProber: verificationProber,
      setupProber:
          endpointProber ??
          createEndpointProber(
            fresh: true,
            startServices: false,
            diagnostics: locator<DiagnosticsController>(),
          ),
      diagnostics: locator<DiagnosticsController>(),
      now: sessionClock,
      harnesses: harnesses,
      localHarnesses:
          harnesses.options.any(
            (option) => option.methods.contains(HarnessConnectMethod.local),
          )
          ? detectLocalHarnesses
          : null,
      installer: createHarnessInstaller(),
      openLocal:
          harnesses.options.any(
            (option) => option.methods.contains(HarnessConnectMethod.local),
          )
          ? prepareLocalEndpoint
          : null,
    ),
  );
  locator.registerSingleton(
    AppPreferencesController(
      store: metadataStore,
      diagnostics: locator<DiagnosticsController>(),
    ),
  );
  final endpointHealth = EndpointHealthController(
    hosts: locator<HostsController>(),
    now: sessionClock,
  );
  // One payload store for the outbox and the drafts, which use their own
  // keys.
  final payloads = createV2PayloadStore(metadata);
  final blobs = attachmentBlobs ?? createAttachmentBlobStore();
  final staging =
      attachmentStaging ??
      AttachmentStagingStore(payloads: payloads, blobs: blobs);
  // The live directory owns the endpoint's single event stream; the session
  // catalog listens to the same one, so the directory is created first and
  // the catalog borrows its feed.
  final liveDirectory =
      (sessionLiveDirectory ??
      () => createSessionLiveDirectory(
        payloads: payloads,
        blobs: blobs,
        permissionModes: permissionModes,
        unrestrictedOwnership: unrestrictedOwnership,
        snapshots: snapshots,
      ))();
  final actionFactory =
      sessionActionFactory ??
      (profile, credential) => createSessionActionSource(
        profile,
        credential,
        prober,
        creation: switch (liveDirectory) {
          final SessionCreationDirectory directory => directory.creationFor(
            profile,
            credential,
          ),
          _ => null,
        },
        localizations: locator<L10nBridge>(),
        onDeleted: (session) =>
            unawaited(snapshots?.forget(profile, 'session', session.nativeId)),
      );
  void Function()? disposeProfileBindings;
  if (liveDirectory != null) {
    final hosts = locator<HostsController>();
    void reconcileProfiles() {
      final profiles = hosts.profiles;
      final credentials = {
        for (final profile in profiles)
          profile.id: ?hosts.credentialFor(profile),
      };
      final available = hosts.loaded && !hosts.loading && !hosts.storageError;
      final complete = hosts.complete;
      liveDirectory.reconcileProfiles(
        profiles: profiles,
        credentials: credentials,
        available: available,
        complete: complete,
        changingProfile: hosts.pendingBindingChange,
      );
      sshRuntime.retainProfiles(
        profiles: profiles,
        credentials: credentials,
        available: available,
        complete: complete,
      );
    }

    hosts.addListener(reconcileProfiles);
    reconcileProfiles();
    disposeProfileBindings = () => hosts.removeListener(reconcileProfiles);
  }
  // Reconnects every open endpoint stream on a return from the background
  // or a network change, and retries the list and the conversations that
  // gave up (#467).
  LiveRecovery? liveRecovery;
  final resumeTiming = SwitchTiming(
    locator<DiagnosticsController>(),
    DiagnosticOperation.appResume,
    openChannels: () => sshRuntime.openChannels,
  );
  final liveWake = LiveWakeCoordinator(
    wake: (resumed) {
      if (resumed) resumeTiming.start(detail: DiagnosticDetail.warm);
      unawaited(
        sshRuntime.verifyAll().whenComplete(() {
          if (resumed) resumeTiming.complete();
        }),
      );
      liveDirectory?.wake(resumed: resumed);
      liveRecovery?.retry();
    },
    network: networkChanges,
    onNetworkChanged: (changed) {
      if (changed) unawaited(sshRuntime.verifyAll());
      endpointHealth.networkChanged(routeChanged: changed);
    },
  );
  locator.registerSingleton(
    SessionsController(
      hosts: locator<HostsController>(),
      sourceFactory:
          sessionCatalogFactory ??
          (profile, credential) => createSessionCatalogSource(
            profile,
            credential,
            snapshots: snapshots,
          ),
      actionFactory: actionFactory,
      now: sessionClock,
      changesFactory: liveDirectory == null
          ? null
          : (profile, credential) => liveDirectory.catalogChanges(
              profile: profile,
              credential: credential,
            ),
    ),
  );
  // The open projects of each server, their pins and the list preferences.
  final projectStore =
      projectWorkspaceStore ?? ProjectWorkspaceStore(store: metadata);
  // The open session tabs follow the list, which checks their sessions, and
  // the pins of the projects.
  final sessionTabs = SessionTabsController(
    store: tabsStore ?? SessionTabsStore(store: metadata),
    icons: SessionTabIconStore(store: metadata),
    catalog: locator<SessionsController>(),
    workspace: projectStore,
    now: sessionClock,
  );
  liveRecovery = LiveRecovery(
    health: endpointHealth,
    catalog: locator<SessionsController>(),
    tabs: sessionTabs,
  );
  // Brings back the server the workspace was left on.
  final workspaceState = workspaceStore ?? WorkspaceStore(store: metadata);
  final workspace = WorkspaceController(
    catalog: locator<SessionsController>(),
    health: endpointHealth,
    store: workspaceState,
    tabs: sessionTabs,
    diagnostics: locator<DiagnosticsController>(),
    openChannels: () => sshRuntime.openChannels,
  );
  final modelPreferences =
      modelPreferenceStore ?? ModelPreferenceStore(store: metadata);
  final workspaceDrafts = WorkspaceDraftController(
    catalog: locator<SessionsController>(),
    modelPreferences: modelPreferences,
    attachmentStaging: staging,
    projects: projectStore,
    health: endpointHealth,
    store:
        workspaceDraftStore ??
        WorkspaceDraftStore(payloads: payloads, index: metadata),
  );
  // The open projects of each server and the project the list shows.
  final projectContexts = ProjectContextsController(
    catalog: locator<SessionsController>(),
    store: projectStore,
    workspace: workspaceState,
    tabs: sessionTabs,
    drafts: workspaceDrafts,
  );
  locator.registerSingleton(AppNavigationController());
  locator.registerSingleton(L10nBridge());
  locator.registerSingleton(
    PairingController(
      pairing: endpointPairing ?? createEndpointPairing(),
      hosts: locator<HostsController>(),
      qr: qrInput ?? createQrInput(navigator),
    ),
  );
  final navigation = locator<AppNavigationController>();
  final platformLocation =
      WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  final initial =
      initialLink ?? Uri.tryParse(platformLocation) ?? Uri(path: '/');
  locator.registerSingleton<GoRouter>(
    createAppRouter(
      navigation: navigation,
      navigatorKey: navigator,
      initialLocation: navigation.prepareLink(initial),
    ),
  );
  final updates = UpdateCheckController(
    source: updateSource ?? createUpdateSource(),
    store: metadata,
    installedVersion:
        installedVersion ??
        () async => (await PackageInfo.fromPlatform()).version,
    target: currentUpdateTarget(),
    installedBuild: () async => (await PackageInfo.fromPlatform()).buildNumber,
  );
  // Constants, so that the Google Play build leaves the updater out (#737).
  final updateScheduler = kPlayBuild
      ? null
      : UpdateScheduler(checks: updates, store: metadata);
  final l10nBridge = locator<L10nBridge>();
  final apkUpdates =
      !kPlayBuild && currentUpdateTarget() == UpdateTarget.androidArm64
      ? ApkUpdateController(
          fetcher: createApkFetcher(),
          installer: createApkInstaller(),
          fileStore: createApkFileStore(),
          checks: updates,
          installedBuildNumber: () async =>
              (await PackageInfo.fromPlatform()).buildNumber,
          packageName: () async =>
              (await PackageInfo.fromPlatform()).packageName,
          isForeground: () =>
              WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed,
          notificationCopy: () {
            final l = l10nBridge.current;
            return (
              l.updatesNotificationTitle,
              l.updatesNotificationBody,
              l.settingsGroupVersionUpdates,
            );
          },
          mayPrefetch: () async {
            await updateScheduler!.start(); // The saved choice is known.
            return updateScheduler.enabled && await onUnmeteredWifi();
          },
        )
      : null;
  final sessionDrafts =
      draftStore ?? SessionDraftStore(payloads: payloads, index: metadata);
  final speechFocus = createSpeechFocus();
  final rawPlaybackFocus = createPlaybackFocus();
  final playbackFocusOwner = rawPlaybackFocus == null
      ? null
      : _SharedFocusOwner(rawPlaybackFocus);
  final cardPlaybackFocus = playbackFocusOwner?.lease('card');
  final readerPlaybackFocus = playbackFocusOwner?.lease('reader');
  final playback =
      audioPlayback ??
      createAudioPlaybackPort(playbackFocus: cardPlaybackFocus);
  final videos = videoPlayback ?? createVideoPlaybackPort();
  final lastVideo = videos == null ? null : LastVideo.of(videos, playback);
  final preferences = locator<AppPreferencesController>();
  late final ReadAloudController readAloud;
  late final VoiceModeController voiceMode;
  readAloud = ReadAloudController(
    metadata: metadata,
    keys: createSpeechKeyStore(),
    synthesizer: createSpeechSynthesizer,
    // Its availability comes from the native bridge, never from the platform
    // name; the settings list it once the bridge says it can speak.
    native: createNativeSpeechEngine(
      onAvailable: () => readAloud.nativeChanged(),
    ),
    player: playback,
    locale: () =>
        (preferences.locale ??
                WidgetsBinding.instance.platformDispatcher.locale)
            .toLanguageTag(),
    focus: () => voiceMode.active ? speechFocus : readerPlaybackFocus,
  );
  voiceMode = VoiceModeController(
    metadata: metadata,
    reader: readAloud,
    l10n: () => l10nBridge.current,
    device: createVoiceModeDevice(),
    sensors: createDrivingSensors(),
    cues: CuePlayer(
      playback,
      reading: () =>
          readAloud.active != null || (lastVideo?.holdsSound ?? false),
    ),
  );
  // The device's own voice speaks outside the audio player, so a reading and
  // a video tell each other (#736).
  lastVideo?.onPlay = () async {
    if (readAloud.active != null) await readAloud.stop();
  };
  readAloud.quieten = lastVideo?.quiet;
  Object? read;
  readAloud.addListener(() {
    final now = readAloud.active;
    if (now != null && now != read) lastVideo?.yieldSound();
    read = now;
  });
  // Injected players have no system to tell.
  final controls = audioPlayback == null && videoPlayback == null
      ? createMediaControlsPort()
      : null;
  final focusLossPermanent = StreamController<void>.broadcast();
  final focusLossSubs = <StreamSubscription<SpeechFocusChange>>[
    if (speechFocus != null)
      speechFocus.changes.listen((change) {
        if (change == SpeechFocusChange.lostPermanent) {
          focusLossPermanent.add(null);
        }
      }),
    if (rawPlaybackFocus != null)
      rawPlaybackFocus.changes.listen((change) {
        if (change == SpeechFocusChange.lostPermanent) {
          focusLossPermanent.add(null);
        }
      }),
  ];
  final mediaControls = controls == null
      ? null
      : MediaControlsCoordinator(
          controls,
          sound: playback.supported ? LastSound.of(playback) : null,
          video: lastVideo,
          fallbackTitle: (video) => video
              ? l10nBridge.current.modelInputVideo
              : l10nBridge.current.composerAttachAudio,
          stopLabel: () => l10nBridge.current.liveStop,
          hideTitles: () => preferences.attentionHideContent,
          reader: _ReadAloudControls(readAloud),
          readingTitle: (preparing) => preparing
              ? l10nBridge.current.readAloudPreparing
              : l10nBridge.current.readAloudAction,
          readingStopLabel: () => l10nBridge.current.readAloudStop,
          focusLostPermanent: focusLossPermanent.stream,
          onBackgroundFailed: readAloud.backgroundStartFailed,
          alsoFollow: Listenable.merge([readAloud, preferences]),
        );
  readAloud.keptAlive = () => mediaControls?.holding ?? false;
  if (mediaControls != null) {
    mediaControls.onDispose = () {
      for (final sub in focusLossSubs) {
        unawaited(sub.cancel());
      }
      unawaited(focusLossPermanent.close());
    };
  } else {
    for (final sub in focusLossSubs) {
      unawaited(sub.cancel());
    }
    unawaited(focusLossPermanent.close());
  }
  final voiceDictionary = VoiceDictionary(metadata: metadata);
  final dictionaryRemote = createVoiceDictionaryRemote();
  final mutes = SessionMuteStore(store: metadata);
  final ledger = PushLedger(store: metadata);
  final attention = attentionNotices == null
      ? null
      : AttentionController(
          port: attentionNotices,
          mutes: mutes,
          health: endpointHealth,
          catalog: locator<SessionsController>(),
          tabs: sessionTabs,
          preferences: preferences,
          localizations: l10nBridge,
          open: (route) =>
              locator<GoRouter>().go(navigation.prepareLink(Uri.parse(route))),
          pushed: ledger.shown,
          responder: liveDirectory == null
              ? null
              : AttentionResponder(
                  hosts: locator<HostsController>(),
                  directory: liveDirectory,
                  spent: AttentionAnswerStore(store: metadata),
                  locked: attentionNotices.locked,
                  commandIds: mintCommandId,
                ),
          tell: (message) async {
            // A button that opens the app may end before its first screen.
            for (var i = 0; i < 40; i++) {
              final context = navigator.currentContext;
              final messenger = context == null || !context.mounted
                  ? null
                  : ScaffoldMessenger.maybeOf(context);
              if (messenger != null) {
                showAppSnackBar(messenger, message);
                return;
              }
              await Future<void>.delayed(const Duration(milliseconds: 250));
            }
          },
          now: sessionClock,
        );
  final PushController? push;
  if (pushDistributor != null &&
      attention != null &&
      attentionNotices is PushNoticePort) {
    final store = PushStore(SecurePushSecrets());
    push = PushController(
      distributor: pushDistributor,
      servers: createPushServer,
      opener: const OpenCodePushOpener(),
      post: postPush,
      // Refused before, the settings of the system are the way.
      permit: () async {
        if (attention.permission != AttentionPermission.askable) return;
        await attention.requestPermission();
      },
      store: store,
      hosts: locator<HostsController>(),
      preferences: preferences,
      receiver: PushReceiver(
        store: store,
        ledger: ledger,
        opener: const OpenCodePushOpener(),
        port: attentionNotices as PushNoticePort,
        preferences: preferences,
        mutes: mutes,
        localizations: l10nBridge,
        shows: attention.shows,
        told: attention.told,
        shown: attention.pushShown,
      ),
    );
  } else {
    push = null;
  }
  final releaseAnnouncements = ReleaseAnnouncementsController(
    store: metadata,
    checks: updates,
    installedVersion:
        installedVersion ??
        () async => (await PackageInfo.fromPlatform()).version,
    existingInstallation: existingV2Installation,
  );
  final desktopUpdates = kPlayBuild
      ? null
      : DesktopUpdateController(
          createDesktopInstaller(),
          checks: updates,
          diagnostics: locator<DiagnosticsController>(),
          beforeRestart: () async {
            await sessionDrafts.flush();
            await workspaceDrafts.flush();
            await locator<AppPreferencesController>().flush();
            await metadata.flush();
          },
          afterRestart: () async {
            await ServicesBinding.instance.exitApplication(
              AppExitType.required,
            );
          },
        );
  final workspaceChrome = WorkspaceChromeController(
    health: endpointHealth,
    catalog: locator<SessionsController>(),
    tabs: sessionTabs,
    apkUpdates: apkUpdates,
    updates: updates,
  );
  final setup = SetupAssistantController(metadata);
  final tour = TourController();
  final agentRules = AgentRulesController(
    catalog: locator<SessionsController>(),
    health: endpointHealth,
    drafts: workspaceDrafts,
    chrome: workspaceChrome,
    directory: liveDirectory,
    store: AgentRulesStore(metadata),
    localizations: l10nBridge,
    gates: [updates, releaseAnnouncements, ?desktopUpdates, setup, tour],
    // The app's own notices come first, one thing at a time.
    blocked: () =>
        setup.active ||
        tour.busy ||
        !releaseAnnouncements.initialized ||
        (releaseAnnouncements.pendingAnnouncements?.isNotEmpty ?? false) ||
        updates.visibleCandidate != null ||
        updates.automaticNewsNotice != null ||
        (apkUpdates?.blocksNotices ?? false) ||
        (desktopUpdates != null &&
            (desktopUpdates.busy ||
                desktopUpdates.status == DesktopUpdateStatus.ready)),
  );
  final imageFetcher = externalImageFetcher ?? createExternalImageFetcher();
  return AppDependencies(
      preferences: locator<AppPreferencesController>(),
      navigation: navigation,
      localizations: l10nBridge,
      router: locator<GoRouter>(),
      hosts: locator<HostsController>(),
      endpointHealth: endpointHealth,
      workspaceChrome: workspaceChrome,
      agentRules: agentRules,
      setup: setup,
      tour: tour,
      sessions: locator<SessionsController>(),
      historyFactory:
          sessionHistoryFactory ??
          (profile, credential, session) => createSessionHistorySource(
            profile,
            credential,
            session,
            blobs: blobs,
          ),
      liveDirectory: liveDirectory,
      disposeProfileBindings: disposeProfileBindings,
      liveWake: liveWake,
      liveRecovery: liveRecovery,
      permissionModes: permissionModes,
      sessionTabs: sessionTabs,
      workspace: workspace,
      workspaceDrafts: workspaceDrafts,
      projectContexts: projectContexts,
      desktopWindow: desktopWindow == null
          ? null
          : DesktopWindowController(
              port: desktopWindow,
              preferences: locator<AppPreferencesController>(),
              quit: AppShell.closeApp,
            ),
      attention: attention,
      push: push,
      sessionDrafts: sessionDrafts,
      modelPreferences: modelPreferences,
      quickReplies: quickReplyStore ?? QuickReplyStore(store: metadata),
      goalsSeen: GoalSeenStore(store: metadata),
      // The recognizer chosen in Settings > Voice input (#640).
      speechDictation:
          speechDictation ??
          DictionarySpeechDictation(
            createLocalSpeechDictation(metadata) ?? NativeSpeechDictation(),
            voiceDictionary,
          ),
      voiceDictionary: voiceDictionary,
      voiceDictionarySync: dictionaryRemote == null
          ? null
          : VoiceDictionarySync(
              dictionary: voiceDictionary,
              remote: dictionaryRemote,
              metadata: metadata,
            ),
      voiceSendWords: VoiceSendWords(metadata: metadata),
      localStt: speechDictation == null ? LocalSttController.instance : null,
      attachmentBlobs: blobs,
      attachmentStaging: staging,
      attachmentPicker: attachmentPicker ?? createAttachmentPickerPort(),
      incomingFiles: incomingFiles ?? createIncomingFilesPort(),
      attachmentFileOpener:
          attachmentFileOpener ?? createAttachmentFileOpener(),
      mapUriLauncher: mapUriLauncher ?? createMapUriLauncher(),
      audioPlayback: playback,
      videoPlayback: videos,
      mediaControls: mediaControls,
      readAloud: readAloud,
      voiceMode: voiceMode,
      providerQuotas: ProviderQuotaController(
        hosts: locator<HostsController>(),
        store: metadata,
        factory: providerQuotaFactory ?? createProviderQuotaSource,
        supportsProfile: providerQuotaSupported,
      ),
      serverManage: serverManage ?? createServerManage(),
      locationFixSource: locationFixSource ?? createLocationFixSource(),
      messageImages: messageImages ?? createMessageImageSink(),
      fileExport: fileExport ?? createFileExportPort(),
      conversationFonts: conversationFonts,
      externalImageFetcher: imageFetcher,
      linkFavicons:
          linkFavicons ?? (kIsWeb ? null : LinkFavicons(fetcher: imageFetcher)),
      markdownImages: markdownImages ?? MarkdownImageCache(),
      unrestrictedOwnership: unrestrictedOwnership,
      pairing: locator<PairingController>(),
      diagnostics: locator<DiagnosticsController>(),
      sshRuntime: sshRuntime,
      performanceProbe: performanceProbe,
      releaseHistory: locator<ReleaseHistoryController>(),
      updates: updates,
      updateScheduler: updateScheduler,
      releaseAnnouncements: releaseAnnouncements,
      apkUpdates: apkUpdates,
      desktopUpdates: desktopUpdates,
    )
    // What cannot be read may well be there.
    ..existingInstallation = footprint.then((found) => found ?? true);
}

/// Production hydrates appearance before mounting; tests can inject a store.
Future<AppDependencies> loadAppDependencies({
  Uri? initialLink,
  V2MetadataStore? metadataStore,
  bool listenNativeLinks = false,
  bool listenNetwork = false,
  DesktopWindowPort? desktopWindow,
  AttentionNoticePort? attentionNotices,
  PushDistributor? pushDistributor,
  ConversationFontLoader? conversationFonts,
  WaitingOldData? waitingOldData,
}) async {
  final dependencies = createAppDependencies(
    initialLink: initialLink,
    metadataStore:
        metadataStore ?? V2MetadataStore(backend: PreferencesMetadataBackend()),
    networkChanges: listenNetwork ? platformNetworkChanges() : null,
    desktopWindow: desktopWindow,
    attentionNotices: attentionNotices,
    pushDistributor: pushDistributor,
    conversationFonts: conversationFonts,
  );
  dependencies.waitingOldData = waitingOldData;
  dependencies.preferences.skipFirstRunDefaults = waitingOldData != null;
  await dependencies.preferences.initialize();
  // After the preferences: App Logs, when on, take what it tells only once.
  unawaited(dependencies.desktopUpdates?.restore());
  // Only here, where the app itself starts: whether it is new is known before
  // the first frame, so the empty workspace never flashes under the assistant.
  await dependencies.setup?.prepare(
    existing: dependencies.existingInstallation ?? Future.value(true),
    oldDataWaiting: waitingOldData != null,
  );
  // Ready at the first frame, read while the rest loads; the Web would have
  // to download them, so it starts with the system's.
  final fonts = kIsWeb
      ? null
      : conversationFonts?.use(
          dependencies.preferences.textFont,
          dependencies.preferences.codeFont,
        );
  // The saved title bar choice is applied before the first frame shows the
  // window, so the system title bar never flashes.
  await dependencies.desktopWindow?.attach();
  // A cold read grants no approval authority: the policy is loaded before any
  // session can be watched, and a failed read stays explicit instead of
  // defaulting to Allow all.
  await dependencies.permissionModes?.initialize();
  await dependencies.unrestrictedOwnership?.initialize();
  await dependencies.modelPreferences?.initialize();
  await dependencies.quickReplies?.initialize();
  await dependencies.goalsSeen?.initialize();
  await dependencies.sessionDrafts?.initialize();
  await dependencies.voiceDictionary?.load();
  await dependencies.voiceDictionarySync?.load();
  await dependencies.voiceSendWords?.load();
  await dependencies.readAloud?.load();
  await dependencies.voiceMode?.load();
  await dependencies.sessionTabs?.initialize();
  await dependencies.workspace?.initialize();
  if (dependencies.attention case final attention?) {
    // The system names the channels before the first frame tells the language.
    dependencies.localizations.setLocale(
      dependencies.preferences.locale ??
          resolveV2LocaleList(
            WidgetsBinding.instance.platformDispatcher.locales,
            V2Localizations.supportedLocales,
          ),
    );
    final route = await attention.start();
    if (route != null) dependencies.openDeepLink(Uri.parse(route));
    // The channels exist by now, and what an earlier run left was sorted.
    dependencies.push?.start();
  }
  if (listenNativeLinks) {
    final links = dependencies.links = NativePairingLinks((uri) {
      if (dependencies.isDisposed) return;
      dependencies.pairing?.empty();
      final route = dependencies.navigation.prepareLink(uri);
      if (route == '/pair' && uri.hasQuery) {
        dependencies.pairing?.input(uri.toString());
      }
      dependencies.router.go(route);
    });
    await links.start();
  }
  // Copies of project files a run left behind may be large.
  unawaited(dependencies.fileExport?.sweep());
  unawaited(dependencies.videoPlayback?.sweep());
  await fonts;
  return dependencies;
}

final class _ReadAloudControls implements ReadingControls {
  _ReadAloudControls(this._controller);

  final ReadAloudController _controller;

  @override
  void addListener(VoidCallback listener) => _controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _controller.removeListener(listener);

  @override
  String? get active => _controller.active;

  @override
  ReadingPhase get phase => switch (_controller.phase) {
    ReadAloudPhase.idle => ReadingPhase.idle,
    ReadAloudPhase.preparing => ReadingPhase.preparing,
    ReadAloudPhase.playing => ReadingPhase.playing,
    ReadAloudPhase.paused => ReadingPhase.paused,
  };

  @override
  bool get yielded => _controller.yielded;

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> resume() => _controller.resume();

  @override
  Future<void> stop() => _controller.stop();
}

/// Ensures card audio completion or a cancelled card `take()` never releases
/// the shared Android playback focus after read aloud has claimed it (#756).
final class _SharedFocusOwner {
  _SharedFocusOwner(this._delegate);

  final SpeechFocus _delegate;
  String? _owner;
  int _seq = 0;

  SpeechFocus lease(String owner) => _OwnedSpeechFocus(this, owner);

  Future<bool> _take(String owner) async {
    final seq = ++_seq;
    _owner = owner;
    final granted = await _delegate.take();
    if (!granted && _seq == seq && _owner == owner) _owner = null;
    return granted;
  }

  Future<void> _release(String owner) async {
    if (_owner != owner) return;
    _owner = null;
    await _delegate.release();
  }
}

final class _OwnedSpeechFocus implements SpeechFocus {
  _OwnedSpeechFocus(this._parent, this._owner);

  final _SharedFocusOwner _parent;
  final String _owner;

  @override
  Stream<SpeechFocusChange> get changes => _parent._delegate.changes;

  @override
  Future<bool> take() => _parent._take(_owner);

  @override
  Future<void> release() => _parent._release(_owner);
}
