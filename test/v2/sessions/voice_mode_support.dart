import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/features/voice/voice_mode_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/audio_playback.dart';
import 'package:codewalk/shared/media/cue_sound.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/voice/driving_sensors.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/speech_dictation.dart';
import 'package:codewalk/shared/voice/voice_send_words.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import '../voice/read_aloud_controller_test.dart' show FakePlayer, FakeSynth;
import '../voice/read_aloud_focus_test.dart' show FakeFocus;
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final en = lookupV2Localizations(const Locale('en'));

/// A live conversation with the car and voice mode around it (#667), over
/// fakes: no audio plays and nothing leaves the test.
class VoiceModeRig {
  late CatalogRig catalog;
  late SessionLiveController live;
  late LiveHandle handle;
  late ReadAloudController reader;
  late VoiceModeController voice;
  final synth = FakeSynth();
  final player = FakePlayer();
  final focus = FakeFocus();
  late final FakeDictation dictation;
  final outbox = FakeOutbox();
  final words = VoiceSendWords();
  bool asksFocus = false;

  SessionRef get ref => live.session;

  static Future<VoiceModeRig> mount(
    WidgetTester tester, {
    bool on = false,
    bool child = false,
    bool sends = true,
    bool dictates = true,
    Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double textScale = 1,
    DrivingSensors? sensors,
    EditablePermissionModePolicy? permissions,
    SessionState Function(SessionRef ref)? state,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = VoiceModeRig()..dictation = FakeDictation(supported: dictates);
    rig.catalog = CatalogRig();
    await rig.catalog.save('a');
    await rig.catalog.sessions.initialize();
    final directory = LiveDirectory();
    rig.reader = ReadAloudController(
      metadata: null,
      keys: MemorySpeechKeys(),
      synthesizer: (provider) => provider.name == 'edge' ? rig.synth : null,
      locale: () => 'en',
      player: rig.player,
      focus: () => rig.asksFocus && rig.voice.active ? rig.focus : null,
    );
    rig.voice = VoiceModeController(
      metadata: V2MetadataStore(backend: FakeMetadataBackend()),
      reader: rig.reader,
      l10n: () => en,
      cues: CuePlayer(rig.player, reading: () => rig.reader.active != null),
      sensors: sensors,
    );
    if (sensors != null) await rig.voice.load();
    if (on) rig.voice.setActive(true);
    final summary = CatalogSource(
      profile('a'),
    ).row('one', parent: child ? 'parent' : null);
    rig.live = SessionLiveController(
      hosts: rig.catalog.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
      permissionModes: permissions,
      voiceMode: rig.voice,
    );
    addTearDown(rig.catalog.dispose);
    addTearDown(rig.live.dispose);
    addTearDown(rig.reader.dispose);
    addTearDown(rig.voice.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    final opening = rig.live.start();
    rig.handle = directory.grant(rig.ref, outbox: sends ? rig.outbox : null)
      ..replyAvailable = true;
    await opening;
    rig.show(
      state?.call(rig.ref) ?? rig.rest([rig.prompt('u0'), rig.text('a0')]),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ReadAloudController?>.value(value: rig.reader),
          ListenableProvider<VoiceModeController?>.value(value: rig.voice),
          Provider<AudioPlaybackPort?>.value(value: rig.player),
          Provider<SpeechDictation?>.value(value: rig.dictation),
          ListenableProvider<VoiceSendWords?>.value(value: rig.words),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          builder: (context, page) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: page!,
          ),
          home: SessionLivePage(controller: rig.live, ownsController: false),
        ),
      ),
    );
    await rig.pass(tester);
    return rig;
  }

  /// A conversation nobody wrote in yet.
  static SessionState empty(SessionRef ref) => liveState(
    ref,
    execution: const ExecutionState(kind: OpenValue.known(ExecutionKind.idle)),
  );

  /// [items] at rest, with a sub-agent the robot stands for.
  SessionState withRobot(List<TimelineItem> items) => liveState(
    ref,
    items: items,
    execution: const ExecutionState(kind: OpenValue.known(ExecutionKind.idle)),
    work: [
      WorkItem(
        id: const WorkId('w1'),
        owner: SessionOwner(
          SessionRef(ref.host, ref.harness, 'child'),
          origin: ref,
        ),
        child: SessionRef(ref.host, ref.harness, 'child'),
        parent: ref,
        status: const OpenValue.known(WorkStatus.running),
        completionScope: const OpenValue.known(CompletionScope.child),
        title: 'child',
      ),
    ],
  );

  UserInput prompt(String id, {String? text, bool waits = false}) => UserInput(
    meta: liveMeta(ref, id),
    text: text ?? 'ask $id',
    confirmed: !waits,
    delivery: OpenValue.known(
      waits ? DeliveryState.queued : DeliveryState.delivered,
    ),
  );

  AssistantText text(String id, {String? says, bool complete = true}) =>
      AssistantText(
        meta: liveMeta(ref, id),
        text: says ?? 'Answer $id.',
        complete: complete,
      );

  TurnOutcome end(String id, [OutcomeKind kind = OutcomeKind.succeeded]) =>
      TurnOutcome(meta: liveMeta(ref, id), kind: OpenValue.known(kind));

  SessionState rest(
    List<TimelineItem> items, {
    ExecutionOutcomeKind? outcome,
    List<InteractionRequest> asks = const [],
  }) => liveState(
    ref,
    items: items,
    interactions: asks,
    execution: ExecutionState(
      kind: const OpenValue.known(ExecutionKind.idle),
      lastOutcome: outcome == null
          ? null
          : ExecutionOutcome(OpenValue.known(outcome)),
    ),
  );

  SessionState run(
    List<TimelineItem> items, {
    List<PendingInput> pending = const [],
    List<InteractionRequest> asks = const [],
  }) => liveState(
    ref,
    items: items,
    pending: pending,
    interactions: asks,
    execution: const ExecutionState(
      kind: OpenValue.known(ExecutionKind.running),
    ),
  );

  void show(SessionState state, {bool stale = false}) => handle.emit(
    SessionLiveView(
      session: ref,
      phase: SessionLivePhase.live,
      lastSyncedAt: DateTime.utc(2026, 12, 23),
      stale: stale,
      state: state,
    ),
  );

  /// Lets what follows a change happen, short of any wait.
  Future<void> pass(
    WidgetTester tester, [
    Duration wait = Duration.zero,
  ]) async {
    await tester.pump(wait);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Long enough for a due reading to start.
  Future<void> settle(WidgetTester tester) =>
      pass(tester, const Duration(milliseconds: 850));

  /// The audio of the reading plays to its end.
  Future<void> finish(WidgetTester tester) async {
    player.emit(
      player.current.copyWith(
        status: AudioPlaybackStatus.paused,
        completed: true,
      ),
    );
    await pass(tester);
  }

  List<String> get read => [for (final r in synth.requests) r.text];

  List<String> get cues => [
    for (final id in player.played)
      if (id.startsWith('cue:')) id.substring(4).split('#').first,
  ];

  List<String> get sent => [for (final draft in outbox.drafts) draft.text];
}
