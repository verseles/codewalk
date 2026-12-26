// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/l10n_context.dart';
import '../theme/chat_appearance.dart';
import '../theme/conversation_fonts.dart';
import 'markdown_content.dart';
import 'markdown_media_source.dart';
import 'message_render_budget.dart';
import 'render_stream_throttle.dart';
import 'reply_code.dart';

/// Canonical-bound rich body for v2 timeline items (V2-071A).
///
/// Binds only to plain source strings from canonical `TimelineItem`s:
/// - `UserInput` → rich without basic HTML (raw tags stay literal)
/// - `AssistantText`/`Reasoning` → rich with basic HTML
/// - Over-budget (>64k runes) → plain truncated text + localized notice
/// - Empty → `SizedBox.shrink()`
/// The `prefixMissing` ellipsis (`…`) is rendered outside the parsed source,
/// never fed to the parser. Tool/shell/notice/outcome/unknown markers stay
/// minimized in the tile and never use this widget.
class CanonicalMessageBody extends StatelessWidget {
  const CanonicalMessageBody({
    super.key,
    required this.source,
    required this.complete,
    this.prefixMissing = false,
    this.allowBasicHtml = true,
    this.onTapLink,
    this.onTapFilePath,
    this.onCopyCode,
    this.bodyStyle,
    this.onCopyInlineCode,
    this.onReply,
    this.trailingText,
    this.trailingStyle,
    this.onTapTrailing,
    this.trailingSemanticsLabel,
    this.dictationIcon = false,
  });

  final String source;
  final bool complete;
  final bool prefixMissing;
  final bool allowBasicHtml;
  final void Function(String text, String href, String? title)? onTapLink;
  final void Function(String path, int? line, int? col)? onTapFilePath;
  final ValueChanged<String>? onCopyCode;

  /// The style of running text, see [MarkdownContent.bodyStyle].
  final TextStyle? bodyStyle;

  /// See [MarkdownContent.onCopyInlineCode].
  final ValueChanged<String>? onCopyInlineCode;

  /// Sends a reply the agent offered (#635); null where replies copy.
  final ValueChanged<String>? onReply;

  /// See [MarkdownContent.trailingText]; a source over the rich budget does
  /// not show it.
  final String? trailingText;
  final TextStyle? trailingStyle;
  final VoidCallback? onTapTrailing;
  final String? trailingSemanticsLabel;

  /// See [MarkdownContent.dictationIcon]; a source over the rich budget keeps
  /// the emoji.
  final bool dictationIcon;

  Widget _rich(BuildContext context, String verbatimSource, TextStyle? style) {
    final body = MarkdownContent(
      // Named after the body's key, the message part, so the code blocks
      // and galleries of each message keep their own state (#623).
      key: switch (key) {
        ValueKey(:final value) => ValueKey('$value/body'),
        _ => null,
      },
      source: verbatimSource,
      allowBasicHtml: allowBasicHtml,
      enableMath: ChatAppearance.mathRenderingOf(context),
      enableMermaid: true,
      enableSvg: true,
      enableCodeHighlight: true,
      enableImages: true,
      autoLoadStandaloneImages: complete,
      onLink: onTapLink != null
          ? (text, href, title) => onTapLink!(text, href, title)
          : null,
      onFile: onTapFilePath != null
          ? (match) =>
                onTapFilePath!(match.path, match.lineNumber, match.columnNumber)
          : null,
      onCopyCode: onCopyCode,
      bodyStyle: style,
      codeFont: ConversationCodeFont.of(context),
      onCopyInlineCode: onCopyInlineCode,
      onReply: onReply,
      trailingText: trailingText,
      trailingStyle: trailingStyle,
      onTapTrailing: onTapTrailing,
      trailingSemanticsLabel: trailingSemanticsLabel,
      dictationIcon: dictationIcon,
    );
    return ConversationFonts(child: body);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final style = bodyStyle == null
        ? null
        : conversationTextStyle(context, bodyStyle!);
    // Text drawn outside the Markdown, whose own default is the same.
    final plain =
        style ??
        conversationTextStyle(context, Theme.of(context).textTheme.bodyMedium!);
    final decision = MessageRenderBudget.decide(source);
    switch (decision.kind) {
      case RenderDecisionKind.empty:
        return const SizedBox.shrink();
      case RenderDecisionKind.plainTruncated:
        final truncated = String.fromCharCodes(
          source.runes.take(MessageRenderBudget.richRenderMaxChars),
        ).replaceAll(replyCodeMark, '');
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${prefixMissing ? '…' : ''}$truncated',
              style: plain,
              maxLines: MessageRenderBudget.plainFallbackMaxLines,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              l10n.chatMessageLargeMessageTruncated,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Text(
              l10n.chatMessageTruncatedChars(decision.truncatedChars, ''),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      case RenderDecisionKind.rich:
        final platform = Theme.of(context).platform;
        final isDesktop =
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS;
        // Around a complete body too, so that the one that streamed, and
        // the audio playing in it, stays when it completes.
        final body = RenderStreamThrottle(
          text: source,
          complete: complete,
          isDesktop: isDesktop,
          builder: (rendered) => _rich(
            context,
            complete ? rendered : withoutOpenUnderline(rendered),
            style,
          ),
        );
        if (!prefixMissing) return body;
        // Ellipsis outside the parser so line-leading block constructs
        // (#, -, >, |, ```, $$) still parse.
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('…', style: plain, maxLines: 1, overflow: TextOverflow.clip),
            body,
          ],
        );
    }
  }
}
