// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import '../theme/chat_appearance.dart';
import '../theme/opencode_theme_presets.dart';

/// A code or text block over the whole app, to read it (#749); closed by its
/// button, Esc or back.
class CodeFullscreenPage extends StatefulWidget {
  const CodeFullscreenPage({
    super.key,
    required this.title,
    required this.themeTokens,
    required this.onCopy,
    required this.child,
  });

  final Widget title;
  final OpenCodeThemeTokens themeTokens;

  /// Copies the block, as its own button does.
  final VoidCallback onCopy;
  final Widget child;

  @override
  State<CodeFullscreenPage> createState() => _CodeFullscreenPageState();
}

class _CodeFullscreenPageState extends State<CodeFullscreenPage> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();

  /// Starts as the blocks are and changes only here: the conversation behind
  /// would move out of place.
  bool? _wrap;

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  void _scroll(ScrollController controller, double by) {
    if (!controller.hasClients) return;
    final position = controller.position;
    controller.jumpTo(
      (position.pixels + by).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final wrap = _wrap ??= ChatAppearance.maybeOf(context)?.wrapCode ?? false;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        // The app gives the arrow keys to focus; here they read the code.
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _scroll(_vertical, -80),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _scroll(_vertical, 80),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _scroll(_horizontal, -80),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _scroll(_horizontal, 80),
      },
      // The page keys scroll the code.
      child: PrimaryScrollController(
        controller: _vertical,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: const ValueKey('code-fullscreen'),
            backgroundColor: widget.themeTokens.codeBlockBackground,
            appBar: AppBar(
              leading: IconButton(
                key: const ValueKey('code-fullscreen-exit'),
                icon: const Icon(Symbols.close),
                tooltip: l10n.mermaidExitFullscreen,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              title: widget.title,
              actions: [
                IconButton(
                  key: const ValueKey('code-fullscreen-wrap'),
                  icon: const Icon(Symbols.wrap_text),
                  color: wrap ? Theme.of(context).colorScheme.primary : null,
                  tooltip: wrap ? l10n.codeUnwrapLines : l10n.codeWrapLines,
                  onPressed: () => setState(() => _wrap = !wrap),
                ),
                IconButton(
                  key: const ValueKey('code-fullscreen-copy'),
                  icon: const Icon(Symbols.content_copy),
                  tooltip: l10n.mermaidCopySourceTooltip,
                  onPressed: widget.onCopy,
                ),
              ],
            ),
            body: SafeArea(
              child: ConversationTextScale(
                child: SelectionArea(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: LayoutBuilder(
                      builder: (context, box) => _code(box, wrap: wrap),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Both bars stay at the edges of the screen, however long the code is.
  Widget _code(BoxConstraints box, {required bool wrap}) => Scrollbar(
    controller: _vertical,
    notificationPredicate: (notification) =>
        notification.metrics.axis == Axis.vertical,
    child: Scrollbar(
      controller: _horizontal,
      notificationPredicate: (notification) =>
          notification.metrics.axis == Axis.horizontal,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          controller: _horizontal,
          primary: false,
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            controller: _vertical,
            primary: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: box.maxWidth,
                maxWidth: wrap ? box.maxWidth : double.infinity,
                minHeight: box.maxHeight,
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
