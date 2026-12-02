import 'package:flutter/foundation.dart';

/// Actions of the shown chat, also reached from the pane and app bar.
final class WorkspaceActions {
  VoidCallback? _focus;
  bool Function()? _closeTab;
  VoidCallback? _toggleTerminal;
  bool Function()? _terminalBack;

  /// Makes [focus] the way to the shown composer until it is released.
  void claimComposer(VoidCallback focus) => _focus = focus;

  /// Lets [focus] go, unless another composer claimed the place since.
  void releaseComposer(VoidCallback focus) {
    if (_focus == focus) _focus = null;
  }

  /// Focuses the shown composer; false when none is shown.
  bool focusComposer() {
    final focus = _focus;
    focus?.call();
    return focus != null;
  }

  void claimTab(bool Function() close) => _closeTab = close;

  void releaseTab(bool Function() close) {
    if (_closeTab == close) _closeTab = null;
  }

  /// False only when the shown route has no eligible local tab to close.
  bool closeTab() => _closeTab?.call() ?? false;

  /// Registers the active session page's terminal toggle (#291).
  void claimTerminal(VoidCallback toggle, bool Function() back) {
    _toggleTerminal = toggle;
    _terminalBack = back;
  }

  void releaseTerminal(VoidCallback toggle) {
    if (_toggleTerminal == toggle) {
      _toggleTerminal = null;
      _terminalBack = null;
    }
  }

  bool handleTerminalBack() => _terminalBack?.call() ?? false;

  /// Toggles the active session's interactive terminal; false when none claims it.
  bool toggleTerminal() {
    final toggle = _toggleTerminal;
    toggle?.call();
    return toggle != null;
  }
}
