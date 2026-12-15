import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import 'session_live_controller.dart';

/// Manages composer `!` one-shot shell mode state, draft sibling-flag
/// persistence, `!` entry on an empty field, and Escape/Backspace exit (#291).
final class SessionComposerShellMode extends ChangeNotifier {
  SessionComposerShellMode({required this.live, required this.text})
    : _lastText = text.text {
    text.addListener(_onTextChanged);
    live.addListener(_onLiveChanged);
    unawaited(_hydrate());
  }

  final SessionLiveController live;
  final TextEditingController text;

  bool _active = false;
  bool _userTouched = false;
  bool _updatingText = false;
  bool _disposed = false;
  String _lastText;

  bool get supported {
    if (live.shellRun?.canRun == true) return true;
    final cap = live.terminalCapabilities[TerminalCapabilities.userShell];
    return cap?.isAvailable == true;
  }

  bool get active => _active && supported;

  Future<void> _hydrate() async {
    final drafts = live.drafts;
    if (drafts == null) return;
    final stored = await drafts.readShellMode(live.session);
    if (_disposed || _userTouched) return;
    if (stored && !_active) {
      _active = true;
      notifyListeners();
    }
  }

  void _onLiveChanged() {
    if (!_disposed) notifyListeners();
  }

  void _onTextChanged() {
    if (_disposed || _updatingText) return;
    final value = text.value;
    if (!_active &&
        live.shellRun?.canRun == true &&
        _lastText.isEmpty &&
        value.text == '!' &&
        value.composing.isCollapsed) {
      _updatingText = true;
      try {
        text.value = const TextEditingValue(
          text: '',
          selection: TextSelection.collapsed(offset: 0),
        );
      } finally {
        _updatingText = false;
      }
      _lastText = '';
      enter();
      return;
    }
    _lastText = value.text;
  }

  /// Runs [change], whose text is the app's: a `!` in it was not typed, so it
  /// does not enter shell mode (#620).
  void writing(VoidCallback change) {
    _updatingText = true;
    try {
      change();
    } finally {
      _updatingText = false;
      _lastText = text.text;
    }
  }

  void enter() {
    if (_disposed || live.shellRun?.canRun != true) return;
    _userTouched = true;
    if (_active) return;
    _active = true;
    unawaited(live.drafts?.saveShellMode(live.session, true));
    notifyListeners();
  }

  void exit() {
    if (_disposed) return;
    _userTouched = true;
    if (!_active) return;
    _active = false;
    unawaited(live.drafts?.saveShellMode(live.session, false));
    notifyListeners();
  }

  void toggle() {
    if (active) {
      exit();
    } else {
      enter();
    }
  }

  /// Handles Escape (any time) and Backspace (when input is empty) to exit
  /// shell mode cleanly before `/` command or double-Escape stop handlers run.
  KeyEventResult handleKey(KeyEvent event, TextEditingValue value) {
    if (!active || event is! KeyDownEvent || !value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final kb = HardwareKeyboard.instance;
    if (kb.isControlPressed ||
        kb.isAltPressed ||
        kb.isMetaPressed ||
        kb.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      exit();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace &&
        value.text.isEmpty) {
      exit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    text.removeListener(_onTextChanged);
    live.removeListener(_onLiveChanged);
    super.dispose();
  }
}

/// Visual indicator and exit control shown above the composer field while `!`
/// shell mode is active (#291).
class SessionComposerShellBadge extends StatelessWidget {
  const SessionComposerShellBadge({
    super.key,
    required this.onExit,
    required this.hasStagedAttachments,
  });

  final VoidCallback onExit;
  final bool hasStagedAttachments;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            key: const ValueKey('live-composer-shell'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.terminal,
                  size: 14,
                  color: scheme.onTertiaryContainer,
                ),
                const SizedBox(width: 4),
                Text(
                  l10n.composerShellMode,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  key: const ValueKey('live-composer-shell-exit'),
                  onTap: onExit,
                  borderRadius: BorderRadius.circular(10),
                  child: Tooltip(
                    message: l10n.composerShellExit,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Symbols.close,
                        size: 14,
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (hasStagedAttachments)
            Text(
              l10n.composerShellAttachmentsIgnored,
              key: const ValueKey('live-composer-shell-attachments-note'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
