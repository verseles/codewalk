import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_shapes.dart';

/// The few seconds to take back a send nobody pressed Send for (#669). It
/// knows nothing of what asked for it, nor of what is sent.
class ComposerSendCountdown extends ChangeNotifier {
  ComposerSendCountdown({required this.onSend, this.onLost});

  static const seconds = 3;

  final VoidCallback onSend;

  /// Told when the send will not go and nobody canceled it: it could not
  /// start, or what it needs is gone (#667).
  final VoidCallback? onLost;

  bool Function()? _current;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  int get secondsLeft => _left;
  int _left = 0;

  bool get running => _current != null;

  /// Counts down to [onSend] while [current] holds: what would be sent is
  /// still what it was, and can still go.
  void start(bool Function() current) {
    cancel();
    // Nothing goes out while nobody can see it, or stop it.
    if (const {
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.detached,
        }.contains(WidgetsBinding.instance.lifecycleState) ||
        !current()) {
      onLost?.call();
      return;
    }
    _current = current;
    _left = seconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _lifecycle = AppLifecycleListener(onHide: _lose, onPause: _lose);
    FocusManager.instance.addEarlyKeyEventHandler(_key);
    notifyListeners();
  }

  /// Escape cancels wherever the focus is, unless what covers the composer
  /// already ended the countdown: then the key is theirs.
  KeyEventResult _key(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    final holds = _current?.call() ?? false;
    cancel();
    return holds ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  void _tick() {
    if (_left > 1) {
      _left--;
      notifyListeners();
      return;
    }
    if (!(_current?.call() ?? false)) return _lose();
    cancel();
    onSend();
  }

  void _lose() {
    if (!running) return;
    cancel();
    onLost?.call();
  }

  /// Something changed: the countdown ends unless it still holds.
  void recheck() {
    if (!(_current?.call() ?? true)) _lose();
  }

  void cancel() {
    if (!running) return;
    _stop();
    notifyListeners();
  }

  void _stop() {
    if (!running) return;
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _timer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
    _current = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}

/// The running [countdown] above the field; a tap anywhere on it cancels.
class ComposerSendCountdownBar extends StatelessWidget {
  const ComposerSendCountdownBar({super.key, required this.countdown});

  final ComposerSendCountdown countdown;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: countdown,
    builder: (context, _) => countdown.running
        ? _Bar(countdown: countdown)
        : const SizedBox.shrink(),
  );
}

class _Bar extends StatefulWidget {
  const _Bar({required this.countdown});

  final ComposerSendCountdown countdown;

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A composer kept out of sight, as while messages are selected, sends
    // nothing; told once the tree is free.
    if (!TickerMode.valuesOf(context).enabled) {
      scheduleMicrotask(() {
        if (mounted) widget.countdown.cancel();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    final left = widget.countdown.secondsLeft;
    // A tap here is no tap outside the field, which keeps its focus.
    return TextFieldTapRegion(
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        key: const ValueKey('composer-send-countdown'),
        color: scheme.secondaryContainer,
        borderRadius: AppShapes.borderLarge,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: widget.countdown.cancel,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                const SizedBox(width: 16),
                SizedBox.square(
                  dimension: 20,
                  child: ExcludeSemantics(
                    child: CircularProgressIndicator(
                      value: left / ComposerSendCountdown.seconds,
                      strokeWidth: 3,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    container: true,
                    child: Text(
                      l10n.composerSendCountdown(left),
                      style: TextStyle(color: scheme.onSecondaryContainer),
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('composer-send-countdown-cancel'),
                  onPressed: widget.countdown.cancel,
                  child: Text(l10n.commonCancel),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
