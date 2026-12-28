import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide FormField;
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/audio_playback.dart';
import '../../shared/media/cue_sound.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/voice/read_aloud.dart';
import '../voice/read_aloud_actions.dart';
import '../voice/read_aloud_controller.dart';
import '../voice/voice_mode_controller.dart';
import 'session_finished_answer.dart';
import 'session_interaction_cards.dart';
import 'session_live_controller.dart';

/// The longest request title read aloud; the card shows the rest.
const _titleLimit = 300;

/// What the agent wants from the user, in words: never answered by them.
String voiceModeRequestText(V2Localizations l10n, InteractionRequest request) {
  String line(String text) {
    final words = redactCredentialText(
      text,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = words.runes;
    return runes.length <= _titleLimit
        ? words
        : '${String.fromCharCodes(runes.take(_titleLimit))}…';
  }

  final title = line(request.title);
  if (request.kind.known == InteractionKind.planApproval) {
    return '${l10n.voiceModePlan} ${l10n.voiceModeAnswerThere}';
  }
  if (!isFormRequest(request)) {
    return '${l10n.voiceModePermission(title)}\n${l10n.voiceModeAnswerThere}';
  }
  final asked = <String>[];
  for (final field in request.form?.fields ?? const <FormField>[]) {
    if (field.hidden) continue;
    final name = line(field.title ?? field.description ?? '');
    if (name.isNotEmpty && name != title) asked.add(name);
    if (field.options.isNotEmpty) {
      asked.add(
        l10n.voiceModeOptions(
          [for (final option in field.options) line(option.label)].join(', '),
        ),
      );
    }
  }
  return [
    l10n.voiceModeQuestion(title),
    ...asked,
    l10n.voiceModeAnswerThere,
  ].join('\n');
}

/// Something to read: [key] names it to the reader, [id] says it was heard.
typedef _Due = ({String key, String id, String text, bool asks, Duration wait});

/// The car and voice mode in one open conversation (#667): it tells the
/// agent when the mode changes, reads each final answer and each request
/// once, and plays the sounds. It derives what comes next from the
/// conversation as it is, so nothing waits in a queue of its own.
class SessionVoiceMode extends StatefulWidget {
  const SessionVoiceMode({super.key, required this.live, required this.child});

  final SessionLiveController live;
  final Widget child;

  /// How long a change of mind counts as one: only the last tap is told.
  static const settleSwitch = Duration(seconds: 1);

  /// How long what would be read must stay the same.
  static const settleText = Duration(milliseconds: 800);

  /// How long Allow all has to answer a request before it is read.
  static const settleAutomatic = Duration(seconds: 5);

  /// How often a reading the device refused, as during a call, is tried.
  static const retry = Duration(seconds: 5);

  @override
  State<SessionVoiceMode> createState() => _SessionVoiceModeState();
}

class _SessionVoiceModeState extends State<SessionVoiceMode>
    with WidgetsBindingObserver {
  VoiceModeController? _voice;
  ReadAloudController? _reader;
  AudioPlaybackPort? _player;
  StreamSubscription<AudioPlaybackState>? _playerUpdates;
  bool _playerBusy = false;

  bool _wasOn = false;

  /// The agent must be told about the last switch, once it can be.
  bool _noteDue = false;
  Timer? _noteTimer;

  /// Whether what was here when the mode turned on is known.
  bool _baselined = false;
  bool _ran = false;
  bool _wasRunning = false;
  ItemId? _heard;
  final _asked = <String>{};
  final _queued = <ItemId>{};

  Timer? _settle;
  (String, String)? _settling;
  Timer? _retry;

  /// The last reading this started, and whether its start is awaited.
  String? _mine;
  bool _reading = false;

  /// The app was hidden before the reading was heard: it is due again.
  bool _dropped = false;

  SessionLiveController get _live => widget.live;

  bool get _inert => _live.disposed || _live.isChild || _live.outbox == null;

  bool get _foreground => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _follow(widget.live);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final voice = context.read<VoiceModeController?>();
    if (!identical(voice, _voice)) {
      _voice?.removeListener(_check);
      _voice = voice?..addListener(_check);
      _wasOn = voice?.active ?? false;
    }
    final reader = context.read<ReadAloudController?>();
    if (!identical(reader, _reader)) {
      _reader?.removeListener(_check);
      _reader = reader?..addListener(_check);
    }
    final player = context.read<AudioPlaybackPort?>();
    if (!identical(player, _player)) {
      unawaited(_playerUpdates?.cancel());
      _player = player;
      _playerUpdates = player?.updates.listen(_playerChanged);
    }
    _check();
  }

  @override
  void didUpdateWidget(SessionVoiceMode old) {
    super.didUpdateWidget(old);
    if (identical(old.live, widget.live)) return;
    _unfollow(old.live);
    _forget();
    _baselined = false;
    _noteDue = false;
    _noteTimer?.cancel();
    _asked.clear();
    _queued.clear();
    _follow(widget.live);
  }

  @override
  void dispose() {
    _unfollow(widget.live);
    _voice?.removeListener(_check);
    _reader?.removeListener(_check);
    unawaited(_playerUpdates?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _noteTimer?.cancel();
    _retry?.cancel();
    _forget();
    super.dispose();
  }

  void _follow(SessionLiveController live) {
    live
      ..addListener(_check)
      ..micBusy.addListener(_check);
    live.composer
      ..addListener(_check)
      ..outcomes.addListener(_sent);
  }

  void _unfollow(SessionLiveController live) {
    live
      ..removeListener(_check)
      ..micBusy.removeListener(_check);
    if (live.disposed) return;
    live.composer
      ..removeListener(_check)
      ..outcomes.removeListener(_sent);
  }

  void _playerChanged(AudioPlaybackState state) {
    final busy =
        (state.status == AudioPlaybackStatus.playing ||
            state.status == AudioPlaybackStatus.loading) &&
        !(state.activeId?.startsWith('read-aloud:') ?? true);
    if (busy == _playerBusy) return;
    _playerBusy = busy;
    _check();
  }

  bool _checking = false;

  /// Something changed: looked at once the change is whole, and never while
  /// widgets build.
  void _check() {
    if (_checking || _voice == null) return;
    _checking = true;
    scheduleMicrotask(() {
      _checking = false;
      if (!mounted || _live.disposed) return;
      _switched();
      _observe();
      _tellAgent();
      _consider();
    });
  }

  void _switched() {
    final on = _voice!.active;
    if (on == _wasOn) return;
    _wasOn = on;
    _baselined = false;
    _noteDue = false;
    _noteTimer?.cancel();
    _noteTimer = Timer(SessionVoiceMode.settleSwitch, () {
      _noteDue = true;
      _check();
    });
    if (on) return;
    _forget();
    _retry?.cancel();
    // What it started to say ends with it.
    unawaited(_reader?.stopWhere((key) => key == _mine));
  }

  void _forget() {
    _settle?.cancel();
    _settle = null;
    _settling = null;
  }

  /// Sends the instruction alone, only for a switch made while this
  /// conversation shows; any other one goes with the next prompt.
  void _tellAgent() {
    if (!_noteDue || _inert) return;
    final timeline = _live.state?.timeline;
    if (timeline == null) return;
    if (_voice!.pendingFor(_live.session) == null ||
        !timeline.any((item) => item is UserInput)) {
      _noteDue = false;
      return;
    }
    if (_live.micBusy.value || !_live.composer.canSend) return;
    _noteDue = false;
    unawaited(_live.composer.sendVoiceInstruction());
  }

  bool get _current =>
      _live.phase == SessionLivePhase.live && _live.view?.stale != true;

  ({ItemId id, String text})? get _answer =>
      _live.turnActions?.state.staged == true
      ? null
      : finishedAnswer(_live.state, queued: _queued);

  void _observe() {
    if (_inert || !_voice!.active || !_current) return;
    final state = _live.state;
    for (final pending in state?.pending ?? const <PendingInput>[]) {
      if (pending.delivery.known == Delivery.queue) _queued.add(pending.id);
    }
    final running = sessionTurnRuns(state);
    if (!_baselined) {
      // What is here already was read, or was not meant to be.
      _baselined = true;
      _heard = _answer?.id;
      _ran = running;
    } else if (running) {
      _ran = true;
    } else if (_wasRunning &&
        state?.execution?.lastOutcome?.kind.known ==
            ExecutionOutcomeKind.failed) {
      _cue(CueSound.failed);
    }
    _wasRunning = running;
  }

  void _cue(CueSound sound) {
    if (!_live.micBusy.value) _voice?.cue(sound);
  }

  void _sent() {
    final voice = _voice;
    if (voice == null || !voice.active) return;
    final (_, taken) = _live.composer.outcomes.value;
    if (taken) {
      _ran = true;
      // The user moved on: an answer still waiting is not read over it.
      if (!_live.composer.aside) _heard = _answer?.id ?? _heard;
    }
    _cue(taken ? CueSound.sent : CueSound.failed);
  }

  _Due? get _next {
    final l10n = context.v2L10n;
    if (_live.supportsReplies) {
      for (final request
          in _live.state?.interactions ?? const <InteractionRequest>[]) {
        final id = request.identityKey;
        if (_asked.contains(id) ||
            !hasInteractionCard(request) ||
            _live
                .replyState(
                  request.id,
                  owner: interactionChildOf(_live.session, request),
                )
                .busy) {
          continue;
        }
        return (
          key: _requestKey(request),
          id: id,
          text: voiceModeRequestText(l10n, request),
          asks: true,
          wait:
              request.automaticChoice != null &&
                  _live.permissionModeState.answering
              ? SessionVoiceMode.settleAutomatic
              : SessionVoiceMode.settleText,
        );
      }
    }
    final answer = _ran ? _answer : null;
    if (answer == null || answer.id == _heard) return null;
    return (
      key: readAloudKey(_live.session, answer.id),
      id: answer.id.value,
      text: answer.text,
      asks: false,
      wait: SessionVoiceMode.settleText,
    );
  }

  String _requestKey(InteractionRequest request) =>
      '${readAloudSessionPrefix(_live.session)}ask:${request.identityKey}';

  void _consider() {
    final reader = _reader;
    if (reader == null) return;
    _endAnswered(reader);
    final composer = _live.composer;
    final waits =
        _inert ||
        !_voice!.active ||
        !_voice!.settings.readAnswers ||
        !reader.offered ||
        !_baselined ||
        !_current ||
        !_foreground ||
        _live.micBusy.value ||
        (composer.sending && !composer.aside) ||
        reader.active != null ||
        _reading ||
        _playerBusy ||
        (_retry?.isActive ?? false);
    final due = waits ? null : _next;
    if (due == null) return _forget();
    if (_settling == (due.key, due.text)) return;
    _forget();
    _settling = (due.key, due.text);
    _settle = Timer(due.wait, () {
      _forget();
      if (mounted) unawaited(_read(reader, due));
    });
  }

  /// A request answered while it is read has nothing more to say.
  void _endAnswered(ReadAloudController reader) {
    final reading = reader.active;
    if (reading == null || reading != _mine || !reading.contains('|ask:')) {
      return;
    }
    final open = _live.state?.interactions ?? const <InteractionRequest>[];
    if (open.any((request) => _requestKey(request) == reading)) return;
    unawaited(reader.stopWhere((key) => key == reading));
  }

  void _hear(_Due due) {
    if (due.asks) {
      _asked.add(due.id);
    } else {
      _heard = ItemId(due.id);
      _ran = sessionTurnRuns(_live.state);
    }
  }

  Future<void> _read(ReadAloudController reader, _Due due) async {
    _mine = due.key;
    _reading = true;
    _dropped = false;
    final l10n = context.v2L10n;
    // Heard once it plays, not once it is asked for.
    void started() {
      if (reader.phaseOf(due.key) == ReadAloudPhase.playing) _hear(due);
    }

    reader.addListener(started);
    var failure = await readAloudNow(
      context,
      reader,
      due.key,
      due.text,
      tail: l10n.voiceModeRestOnScreen,
      quiet: const {
        SpeechFailure.busy,
        SpeechFailure.noAudio,
        SpeechFailure.tooLong,
      },
    );
    if (mounted &&
        (failure == SpeechFailure.noAudio ||
            failure == SpeechFailure.tooLong)) {
      failure = await readAloudNow(
        context,
        reader,
        due.key,
        l10n.voiceModeOnScreen,
        quiet: const {SpeechFailure.busy},
      );
    }
    reader.removeListener(started);
    _reading = false;
    if (!mounted) return;
    if (failure == SpeechFailure.busy) {
      _retry = Timer(SessionVoiceMode.retry, _check);
    } else if (!_dropped) {
      _hear(due);
      if (failure != null) _cue(CueSound.failed);
    }
    _check();
  }

  /// A reading not heard yet waits for the app to be seen again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final reader = _reader;
    if (!_foreground &&
        _reading &&
        reader?.phaseOf(_mine ?? '') == ReadAloudPhase.preparing &&
        !(reader?.survivesBackground ?? false)) {
      _dropped = true;
      unawaited(reader?.stop());
    }
    _check();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
