import 'package:flutter/widgets.dart';

import '../rendering/link_favicons.dart';
import 'conversation_fonts.dart';

/// How assistant responses reach the timeline: as they stream, or each
/// block once it is finished.
enum ChatRenderMode { live, block }

/// Conversation display preferences for timeline and composer surfaces.
///
/// Absent in isolated widgets, where math renders, text keeps its scale
/// and the platform's fonts, responses render live, reasoning and tool calls show and composers spell
/// check.
class ChatAppearance extends InheritedWidget {
  const ChatAppearance({
    super.key,
    required this.mathRendering,
    required this.conversationTextScale,
    this.textFont = ConversationTextFont.system,
    this.codeFont = ConversationCodeFont.system,
    this.renderMode = ChatRenderMode.live,
    this.showReasoning = true,
    this.showToolCalls = true,
    this.expandedTools = false,
    this.showTokensPerSecond = false,
    this.showDeepSeekPricingWindow = true,
    this.showLinkFavicons = true,
    this.linkFavicons,
    this.composerSpellCheck = true,
    this.composerTips = true,
    this.timelineWidth = 0,
    this.wrapCode = false,
    this.onWrapCode,
    required super.child,
  });

  final bool mathRendering;
  final double conversationTextScale;

  /// The fonts of the conversation's text and code (#714).
  final ConversationTextFont textFont;
  final ConversationCodeFont codeFont;
  final ChatRenderMode renderMode;

  /// Desktop timeline widening beyond its default reading width (#578).
  final double timelineWidth;

  /// Whether code blocks wrap their long lines instead of scrolling sideways.
  final bool wrapCode;

  /// Changes [wrapCode] from a code block; null offers no control there.
  final ValueChanged<bool>? onWrapCode;

  /// Whether reasoning and tool-call rows show in the timeline.
  final bool showReasoning;
  final bool showToolCalls;

  /// Whether a stretch of work still running shows each step instead of its
  /// summary (#537). The app starts with summaries; an isolated widget,
  /// without this appearance, shows each step.
  final bool expandedTools;

  /// Whether final turn answers display a discreet tokens-per-second indicator.
  final bool showTokensPerSecond;

  /// Whether a DeepSeek model of any provider shows OFF-PEAK / PEAK 2x
  /// beside the composer chip (#576) and on its picker rows (#671).
  final bool showDeepSeekPricingWindow;

  /// Whether external links in conversations display website favicons (#748).
  final bool showLinkFavicons;

  /// Native favicon loader and bounded cache (#748); null on Web or in tests.
  final LinkFavicons? linkFavicons;

  /// Whether composer fields use the platform's native spell check.
  final bool composerSpellCheck;

  /// Whether the composer's status slot rotates tips while the assistant
  /// works.
  final bool composerTips;

  static ChatAppearance? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatAppearance>();

  static bool mathRenderingOf(BuildContext context) =>
      maybeOf(context)?.mathRendering ?? true;

  static bool showTokensPerSecondOf(BuildContext context) =>
      maybeOf(context)?.showTokensPerSecond ?? false;

  static bool showDeepSeekPricingWindowOf(BuildContext context) =>
      maybeOf(context)?.showDeepSeekPricingWindow ?? true;

  static bool showLinkFaviconsOf(BuildContext context) =>
      maybeOf(context)?.showLinkFavicons ?? true;

  static LinkFavicons? linkFaviconsOf(BuildContext context) =>
      maybeOf(context)?.linkFavicons;

  @override
  bool updateShouldNotify(ChatAppearance oldWidget) =>
      mathRendering != oldWidget.mathRendering ||
      conversationTextScale != oldWidget.conversationTextScale ||
      textFont != oldWidget.textFont ||
      codeFont != oldWidget.codeFont ||
      renderMode != oldWidget.renderMode ||
      showReasoning != oldWidget.showReasoning ||
      showToolCalls != oldWidget.showToolCalls ||
      expandedTools != oldWidget.expandedTools ||
      showTokensPerSecond != oldWidget.showTokensPerSecond ||
      showDeepSeekPricingWindow != oldWidget.showDeepSeekPricingWindow ||
      showLinkFavicons != oldWidget.showLinkFavicons ||
      !identical(linkFavicons, oldWidget.linkFavicons) ||
      composerSpellCheck != oldWidget.composerSpellCheck ||
      composerTips != oldWidget.composerTips ||
      timelineWidth != oldWidget.timelineWidth ||
      wrapCode != oldWidget.wrapCode ||
      onWrapCode != oldWidget.onWrapCode;
}

/// Scales only its subtree by the conversation text size, on top of the
/// inherited (system) scaler.
class ConversationTextScale extends StatelessWidget {
  const ConversationTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final factor = ChatAppearance.maybeOf(context)?.conversationTextScale ?? 1;
    if (factor == 1) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: MultipliedTextScaler(media.textScaler, factor),
      ),
      child: child,
    );
  }
}

/// Multiplies an inherited scaler, keeping platform nonlinear font scaling.
@immutable
class MultipliedTextScaler extends TextScaler {
  const MultipliedTextScaler(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(1);

  @override
  bool operator ==(Object other) =>
      other is MultipliedTextScaler &&
      other.base == base &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
