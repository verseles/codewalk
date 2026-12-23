import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/voice/voice_send_words.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/route_covered.dart';
import 'composer_input.dart';
import 'composer_text_controller.dart';

/// The composer's mic (#307, native slice): a tap dictates into [text]
/// through the recognizer chosen in Settings, a second tap stops; held down,
/// it dictates until it is let go (#640). While it
/// listens the red ball behind the icon (v1's active mic) breathes slowly and
/// swells with the voice. Where the platform has no recognizer it stays off
/// and its tooltip says why.
class ComposerVoiceButton extends StatefulWidget {
  const ComposerVoiceButton({
    super.key,
    required this.text,
    this.enabled = true,
    this.onListening,
    this.onHeard,
    this.takesSend,
    this.onSendRequested,
    this.onSendLost,
    this.size = composerActionSize,
    this.stopSends = false,
  });

  /// The field the words go into, at its cursor.
  final TextEditingController text;

  /// False while the field takes no edits (a send in flight).
  final bool enabled;

  /// Told when a dictation starts and ends, so the composer opens for it.
  final ValueChanged<bool>? onListening;

  /// Told after each piece of dictated text lands in [text], so the field
  /// can show where it ends (#634): a change made by code never scrolls a
  /// field by itself.
  final VoidCallback? onHeard;

  /// Whether the composer would send [text] now; a send word (#669) stays an
  /// ordinary word while it would not.
  final bool Function(String text)? takesSend;

  /// Told once a dictation has ended whose last words were a send word, by
  /// then out of [text].
  final VoidCallback? onSendRequested;

  /// Told when the user stopped a dictation that [stopSends] and nothing of
  /// it can go: nothing was heard, or it failed.
  final VoidCallback? onSendLost;

  /// The mic's side; the car and voice mode's is larger, and filled like
  /// Send, whose place it takes (#667).
  final double size;

  /// Whether the user's own stop, by a tap or by letting go, asks to send
  /// what was dictated, as a send word does (#667).
  final bool stopSends;

  /// One slow breath while listening, in and out.
  static const breath = Duration(milliseconds: 1800);

  @override
  State<ComposerVoiceButton> createState() => ComposerVoiceButtonState();
}

/// The mic's state; a composer cancels a dictation through it, before it
/// reads the field to send.
class ComposerVoiceButtonState extends State<ComposerVoiceButton>
    with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(
    vsync: this,
    duration: ComposerVoiceButton.breath,
  )..addListener(_ease);

  SpeechDictation? _dictation;

  /// The local models: the mic shows a download of theirs as a ring.
  LocalSttController? _models;

  /// A download this mic asked for runs: it says so if it fails.
  bool _preparing = false;
  bool _listening = false;

  /// Stopped by the user, waiting for the final words: the ball holds still
  /// and the mic takes no tap until the session ends.
  bool _stopping = false;
  bool _closing = false;

  /// The user stopped this dictation, not a pause nor the recognizer.
  bool _stopAsked = false;

  /// Set once the device said it has no recognizer.
  bool _unavailable = false;

  /// The text around the words: what was before and after the cursor when
  /// the dictation started, and what this button last wrote.
  String _before = '';
  String _after = '';
  String? _written;

  /// Whether the draft had dictated words before this dictation (#659).
  bool _wasDictated = false;

  /// The latest words shown that are not final yet: a session that ends
  /// without final ones is checked for a send word with them (#669).
  String? _lastSpoken;

  /// The last words as heard, while the send word that ended them is out of
  /// the field: the send goes when the session ends well, and the word comes
  /// back when it does not.
  String? _sendCut;

  /// Runs while nothing follows a send word; the mic stops at its end.
  Timer? _sendPause;

  /// The voice level: the latest target (0 to 1) and what is drawn, eased
  /// toward it each frame.
  double _target = 0;
  final _level = ValueNotifier<double>(0);
  double? _floor;
  double? _peak;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dictation = context.read<SpeechDictation?>();
    final models = context.read<LocalSttController?>();
    if (!identical(models, _models)) {
      _models?.removeListener(_modelsChanged);
      _models = models?..addListener(_modelsChanged);
    }
  }

  @override
  void didUpdateWidget(covariant ComposerVoiceButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A dictation belongs to its field's text: another conversation's draft
    // ends it rather than take its words.
    if (oldWidget.text != widget.text) {
      oldWidget.text.removeListener(_edited);
      if (_listening) _drop();
    }
    // A field that stops taking edits (a send, the server offline) ends the
    // dictation into it.
    if (oldWidget.enabled && !widget.enabled) cancel();
  }

  /// Ends a dictation at once and drops anything it would still write.
  void cancel() {
    if (!_listening) return;
    _drop();
  }

  /// Lets go of the dictation: nothing it still hears is written or sent.
  void _drop() {
    _written = null;
    _forgetSend();
    _letGo(_dictation?.cancel());
  }

  void _forgetSend() {
    _sendPause?.cancel();
    _lastSpoken = null;
    _sendCut = null;
  }

  /// Keeps the plugin's cancel until it returns, so a start waits for it.
  void _letGo(Future<void>? cancelling) {
    if (cancelling == null) return;
    late final Future<void> settled;
    settled = cancelling.whenComplete(() {
      if (identical(_cancelling, settled)) _cancelling = null;
    });
    _cancelling = settled;
  }

  /// Whether the mic is held down to dictate until it is let go.
  bool _holding = false;

  /// How long a press is before it counts as held, short so that little of
  /// the first word is missed.
  static const _holdAfter = Duration(milliseconds: 250);

  Future<void> _hold() async {
    // Held while a tap's dictation runs: it stops, as another tap would.
    if (_listening) {
      if (!_stopping) await _toggle();
      return;
    }
    _holding = true;
    if (_cancelling != null) await cancelAndWait();
    if (!mounted || !_holding || !canStart || _cancelling != null) return;
    _onRefused = null;
    await _toggle();
  }

  void _letGoOfMic() {
    if (!_holding) return;
    _holding = false;
    if (_listening && !_stopping) unawaited(_toggle());
  }

  void _modelsChanged() {
    if (!mounted) return;
    final models = _models!;
    if (_preparing && !models.downloading) {
      _preparing = false;
      final model = models.model;
      if (models.usable) {
        // Ready: the next tap dictates.
        unawaited(HapticFeedback.mediumImpact());
      } else if (model != null &&
          models.stateOf(model) == LocalSttState.failed) {
        showAppSnackBar(
          ScaffoldMessenger.maybeOf(context),
          context.v2L10n.voiceInputFailed,
        );
      }
    }
    setState(() {});
  }

  /// Whether a dictation runs now.
  bool get listening => _listening;

  /// Whether [start] can begin a dictation now.
  bool get canStart => !_listening && _available;

  /// Whether a dictation runs, or the recognizer is still letting go of one.
  bool get busy => _listening || _cancelling != null;

  /// Ends a running dictation, dropping what it would still write, and
  /// completes once it has ended and the recognizer has let go (#621), so
  /// a dictation started next gets none of its late reports.
  Future<void> cancelAndWait() async {
    if (_listening) {
      final ended = _end ??= Completer<void>();
      cancel();
      await ended.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    await _cancelling?.timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  /// Starts a dictation at the field's cursor, as a tap on the mic does
  /// (#621): Quote speaking puts its quote in the field, then listens after
  /// it without the keyboard. Completes with whether the recognizer started.
  /// [onRefused] runs if the device refuses this dictation, at once or once
  /// it has begun (a browser asks for the microphone then), never after a
  /// stop or a send.
  Future<bool> start({VoidCallback? onRefused}) async {
    // A recognizer still letting go of the last dictation is waited for.
    if (_cancelling != null) await cancelAndWait();
    if (!mounted || !canStart || _cancelling != null) return false;
    _onRefused = onRefused;
    return _toggle();
  }

  /// Completed when the running dictation ends.
  Completer<void>? _end;

  /// The plugin's own cancel, until it returns.
  Future<void>? _cancelling;

  /// Runs once if the dictation [start] began is refused.
  VoidCallback? _onRefused;

  @override
  void dispose() {
    _closing = true;
    _onRefused = null;
    _sendPause?.cancel();
    final ended = _end;
    _end = null;
    if (ended != null && !ended.isCompleted) ended.complete();
    widget.text.removeListener(_edited);
    _models?.removeListener(_modelsChanged);
    if (_listening) unawaited(_dictation?.cancel());
    _breath.dispose();
    _level.dispose();
    super.dispose();
  }

  /// Whether this device can dictate at all.
  bool get _supported => !_unavailable && (_dictation?.supported ?? false);

  bool get _available => _supported && widget.enabled;

  Future<bool> _toggle({bool byUser = true}) async {
    final dictation = _dictation;
    if (dictation == null) return false;
    if (_listening) {
      // A stop is the user's: no error after it reopens the keyboard.
      _onRefused = null;
      _stopAsked = byUser;
      unawaited(HapticFeedback.selectionClick());
      setState(() => _stopping = true);
      _breath.stop();
      await dictation.stop();
      return false;
    }
    final value = widget.text.value;
    final at = value.selection.isValid
        ? value.selection.end.clamp(0, value.text.length)
        : value.text.length;
    _before = value.text.substring(0, at);
    _after = value.text.substring(at);
    _written = value.text;
    _wasDictated = widget.text.hasDictation;
    _stopAsked = false;
    _forgetSend();
    _target = 0;
    _level.value = 0;
    _floor = null;
    _peak = null;
    setState(() => _listening = true);
    widget.onListening?.call(true);
    widget.text.addListener(_edited);
    if (!MediaQuery.disableAnimationsOf(context)) {
      unawaited(_breath.repeat(reverse: true));
    }
    unawaited(HapticFeedback.selectionClick());
    return dictation.start(
      onWords: _heard,
      onLevel: _heardLevel,
      onEnd: _ended,
    );
  }

  /// The words heard so far take the place of the previous ones, at the
  /// cursor where the dictation started, spaced from the text around them.
  void _heard(String words, bool done) {
    if (!mounted || _written == null) return;
    // A page, sheet or dialog over the composer ends the dictation: nothing
    // is written into a field the user cannot see.
    if (routeCovered(context)) {
      cancel();
      return;
    }
    final heard = words.trim();
    var spoken = heard;
    if (done) {
      _forgetSend();
      if (_withoutSendWord(heard) case final rest?) {
        spoken = rest;
        _sendCut = heard;
      }
    } else if (heard.isNotEmpty) {
      _awaitPause(heard);
    }
    // An empty final text takes back the words shown (#640).
    if (spoken.isEmpty && (!done || _written == '$_before$_after')) return;
    // Words heard: the device took the mic, so no refusal comes now.
    _onRefused = null;
    _write(spoken);
  }

  void _write(String spoken) {
    final value = _with(spoken);
    _written = value.text;
    widget.text.hasDictation = spoken.isNotEmpty || _wasDictated;
    widget.text.value = value;
    widget.onHeard?.call();
  }

  /// The field with [spoken] at the cursor where the dictation started.
  TextEditingValue _with(String spoken) {
    final lead = _before.isEmpty || RegExp(r'\s$').hasMatch(_before) ? '' : ' ';
    final trail =
        spoken.isEmpty || _after.isEmpty || _after.startsWith(RegExp(r'\s'))
        ? ''
        : ' ';
    final head = spoken.isEmpty ? _before : '$_before$lead$spoken';
    return TextEditingValue(
      text: '$head$trail$_after',
      selection: TextSelection.collapsed(offset: head.length),
    );
  }

  /// [heard] without the send word that ends it (#669); null when it ends
  /// with none, or the composer would not send what is left.
  String? _withoutSendWord(String heard) {
    if (widget.onSendRequested == null) return null;
    final rest = context.read<VoiceSendWords?>()?.strip(heard);
    return rest != null && (widget.takesSend?.call(_with(rest).text) ?? false)
        ? rest
        : null;
  }

  /// Stops the mic once nothing follows a send word for a moment; the final
  /// words then decide. The same words again, as a recognizer that rewrites
  /// its punctuation reports, do not restart the wait.
  void _awaitPause(String heard) {
    final last = _lastSpoken;
    _lastSpoken = heard;
    if (last != null && VoiceSendWords.same(last, heard)) return;
    _sendPause?.cancel();
    if (_stopping || _withoutSendWord(heard) == null) return;
    _sendPause = Timer(VoiceSendWords.pause, () {
      // A held mic stops when it is let go.
      if (mounted && _listening && !_stopping && !_holding) {
        unawaited(_toggle(byUser: false));
      }
    });
  }

  /// Levels arrive in decibels on a scale each platform sets, so the button
  /// learns the room's quiet and the voice's peak as it listens.
  void _heardLevel(double level) {
    // A silent buffer may report minus infinity; it moves nothing.
    if (!level.isFinite) return;
    // A recognizer that writes only at the end (#625) still stops when a
    // page covers the composer.
    if (mounted && _written != null && routeCovered(context)) {
      cancel();
      return;
    }
    final floor = _floor = math.min(_floor ?? level, level);
    // The peak follows the voice up at once and settles back slowly, never
    // closer to the floor than a few decibels, so silence stays still.
    final peak = _peak = math.max(
      floor + 6,
      math.max(level, (_peak ?? level) - 0.05),
    );
    _target = ((level - floor) / (peak - floor)).clamp(0.0, 1.0);
    // With reduced motion the ball stays still; nothing eases it.
  }

  /// Eases the drawn level toward the latest one: quick to rise with the
  /// voice, slower to fall, so the ball moves like breath, not a meter.
  void _ease() {
    final shown = _level.value;
    final rate = _target > shown ? 0.35 : 0.12;
    _level.value = shown + (_target - shown) * rate;
  }

  /// A user's own edit while listening wins: the dictation stops and keeps
  /// their text, as does a send that clears the field.
  void _edited() {
    if (_listening && widget.text.text != _written) _drop();
  }

  void _ended(SpeechDictationEnd end) {
    widget.text.removeListener(_edited);
    final ended = _end;
    _end = null;
    if (ended != null && !ended.isCompleted) ended.complete();
    final refused = _onRefused;
    _onRefused = null;
    final finished = end == SpeechDictationEnd.finished;
    if (!finished) refused?.call();
    if (mounted && !_closing && _written != null) {
      if (_sendCut case final cut? when !finished) {
        _write(cut);
      } else if (_lastSpoken case final last?
          when finished && !routeCovered(context)) {
        if (_withoutSendWord(last) case final rest?) {
          _write(rest);
          _sendCut = last;
        }
      }
    }
    // Asked for by the stop, the words go as after a send word; let go of,
    // the dictation has none to send.
    final asked = widget.stopSends && _stopAsked && _written != null;
    final sends =
        finished &&
        (_sendCut != null ||
            (asked &&
                _written != '$_before$_after' &&
                (widget.takesSend?.call(widget.text.text) ?? false)));
    _forgetSend();
    // Words after the end, or after the user's own edit, never land.
    _written = null;
    if (_closing) return;
    _breath
      ..stop()
      ..value = 0;
    _target = 0;
    _level.value = 0;
    if (!mounted) return;
    setState(() {
      _listening = false;
      _stopping = false;
      if (end == SpeechDictationEnd.unavailable) _unavailable = true;
    });
    widget.onListening?.call(false);
    if (sends && !routeCovered(context)) {
      widget.onSendRequested?.call();
    } else if (asked) {
      widget.onSendLost?.call();
    }
    final l10n = context.v2L10n;
    final message = switch (end) {
      SpeechDictationEnd.finished => null,
      SpeechDictationEnd.denied => l10n.composerVoiceDenied,
      SpeechDictationEnd.unavailable => l10n.composerVoiceUnavailable,
      SpeechDictationEnd.failed => l10n.composerVoiceFailed,
      SpeechDictationEnd.needsSetup => null,
      SpeechDictationEnd.downloading => null,
      SpeechDictationEnd.keyRefused => l10n.voiceApiKeyRefused,
      SpeechDictationEnd.refused => l10n.voiceApiRefused,
      SpeechDictationEnd.rateLimited => l10n.voiceApiRateLimited,
      SpeechDictationEnd.serviceDown => l10n.voiceApiDown,
      SpeechDictationEnd.offline => l10n.voiceApiOffline,
      SpeechDictationEnd.nothingHeard => l10n.voiceApiNothingHeard,
      SpeechDictationEnd.tooLong => l10n.voiceApiTooLong,
    };
    if (end == SpeechDictationEnd.downloading) _preparing = true;
    // The local model is downloaded there first (#625).
    if (end == SpeechDictationEnd.needsSetup) {
      unawaited(
        GoRouter.maybeOf(context)?.push('/settings?section=voiceInput'),
      );
    }
    if (message != null) {
      showAppSnackBar(ScaffoldMessenger.maybeOf(context), message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    final tappable = _listening ? !_stopping : _available;
    // A mic that is only paused (a send, the server offline) still names
    // itself; only a device without a recognizer says it has none.
    final progress = !_listening && (_models?.downloading ?? false)
        ? _models!.progress
        : null;
    final tooltip = progress != null
        ? progress >= 1
              ? l10n.voiceInputUnpacking
              : l10n.voiceInputDownloading((progress * 100).floor())
        : _listening && !_stopping
        ? l10n.composerVoiceStop
        : _supported
        ? l10n.composerVoice
        : l10n.composerVoiceUnavailable;
    final scale = widget.size / composerActionSize;
    final large = scale > 1;
    return SizedBox.square(
      key: const ValueKey('composer-voice'),
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (_listening)
            IgnorePointer(
              child: AnimatedBuilder(
                key: const ValueKey('composer-voice-ball'),
                animation: Listenable.merge([_breath, _level]),
                builder: (context, _) {
                  final breath = Curves.easeInOut.transform(_breath.value);
                  final level = _level.value;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      // The halo carries the voice; the ball breathes.
                      Transform.scale(
                        scale: 1 + 0.06 * breath + 0.42 * level,
                        child: _Ball(
                          size: 34 * scale,
                          color: scheme.error.withValues(alpha: 0.22),
                        ),
                      ),
                      Transform.scale(
                        scale: 0.9 + 0.08 * breath + 0.12 * level,
                        child: _Ball(size: 34 * scale, color: scheme.error),
                      ),
                    ],
                  );
                },
              ),
            ),
          // All in: unpacking has no measure.
          if (progress != null && progress >= 1)
            IgnorePointer(
              child: AppIndeterminateRing(size: 34 * scale, strokeWidth: 3),
            )
          else if (progress != null)
            IgnorePointer(
              child: SizedBox.square(
                dimension: 34 * scale,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: progress),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  curve: Curves.easeOut,
                  builder: (context, value, _) => CircularProgressIndicator(
                    key: const ValueKey('composer-voice-download'),
                    value: value,
                    strokeWidth: 3,
                    strokeCap: StrokeCap.round,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
              ),
            ),
          _Held(
            after: _holdAfter,
            onHold: tappable ? () => unawaited(_hold()) : null,
            onRelease: _letGoOfMic,
            child: IconButton(
              key: const ValueKey('composer-voice-button'),
              tooltip: tooltip,
              onPressed: tappable ? () => unawaited(_toggle()) : null,
              padding: EdgeInsets.zero,
              isSelected: _listening,
              constraints: large
                  ? BoxConstraints.tight(Size.square(widget.size))
                  : null,
              style: large && !_listening
                  ? IconButton.styleFrom(
                      backgroundColor: scheme.primary,
                      foregroundColor: scheme.onPrimary,
                      disabledBackgroundColor: scheme.surfaceContainerHighest,
                    )
                  : null,
              icon: Icon(Symbols.mic, size: 22 * scale),
              selectedIcon: Icon(
                Symbols.mic,
                size: 22 * scale,
                fill: 1,
                color: scheme.onError,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tells when [child] is held down and let go; a shorter press is its tap.
class _Held extends StatelessWidget {
  const _Held({
    required this.after,
    required this.onHold,
    required this.onRelease,
    required this.child,
  });

  final Duration after;
  final VoidCallback? onHold;
  final VoidCallback onRelease;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    // A screen reader's long press ends as it begins; its tap dictates.
    excludeFromSemantics: true,
    gestures: {
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: after),
            (recognizer) => recognizer
              ..onLongPress = onHold
              ..onLongPressUp = onRelease
              ..onLongPressCancel = onRelease,
          ),
    },
    // The touch tooltip wants the same long press; a mouse still shows it.
    child: TooltipTheme(
      data: TooltipTheme.of(
        context,
      ).copyWith(triggerMode: TooltipTriggerMode.manual),
      child: child,
    ),
  );
}

class _Ball extends StatelessWidget {
  const _Ball({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}
