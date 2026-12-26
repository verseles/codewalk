import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/message_render_budget.dart';
import '../../shared/rendering/render_code_block.dart';
import '../../shared/rendering/render_highlight_theme.dart';
import '../../shared/theme/conversation_fonts.dart';
import '../../shared/theme/opencode_theme_presets.dart';
import 'session_request_details.dart';

/// The calls a script made (#686), those that failed first; a tap on one
/// shows its arguments.
class ScriptCalls extends StatelessWidget {
  const ScriptCalls({super.key, required this.calls});

  final NestedCalls calls;

  static int _rank(NestedCall call) => switch (call.status) {
    ItemStatus.failed => 0,
    ItemStatus.interrupted => 1,
    ItemStatus.pending || ItemStatus.streaming => 2,
    ItemStatus.completed => 3,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final ordered = [...calls.calls]
      ..sort((a, b) {
        final rank = _rank(a).compareTo(_rank(b));
        return rank != 0 ? rank : a.index.compareTo(b.index);
      });
    final more = calls.total - ordered.length;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.chatMessageToolCallsTitle,
            style: theme.textTheme.labelLarge,
          ),
          for (final call in ordered)
            _ScriptCall(key: ValueKey('script-call-${call.index}'), call: call),
          if (more > 0)
            Text(
              l10n.chatMessageToolChainMore(more),
              key: const ValueKey('script-calls-more'),
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

class _ScriptCall extends StatefulWidget {
  const _ScriptCall({super.key, required this.call});

  final NestedCall call;

  @override
  State<_ScriptCall> createState() => _ScriptCallState();
}

class _ScriptCallState extends State<_ScriptCall> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final call = widget.call;
    final input = call.input;
    final failed = call.status == ItemStatus.failed;
    final name = requestText(call.name);
    final status = _statusLabel(call.status, l10n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: input != null,
          expanded: input == null ? null : _open,
          label: '$name, $status',
          excludeSemantics: true,
          onTap: input == null ? null : _toggle,
          child: InkWell(
            onTap: input == null ? null : _toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        name,
                        style: conversationCodeStyle(
                          context,
                          theme.textTheme.bodyMedium,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    status,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: failed
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (input != null)
                    Icon(
                      _open ? Symbols.expand_less : Symbols.expand_more,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_open && input != null)
          RequestBlock(
            label: l10n.chatMessageToolInput,
            part: RequestPart(
              requestText(
                const JsonEncoder.withIndent('  ').convert(input.value),
              ),
            ),
            moreKey: ValueKey('script-call-more-${call.index}'),
            codeFont: ConversationCodeFont.of(context),
          ),
      ],
    );
  }

  void _toggle() => setState(() => _open = !_open);

  static String _statusLabel(ItemStatus status, V2Localizations l10n) =>
      switch (status) {
        ItemStatus.pending => l10n.composerQueued,
        ItemStatus.streaming => l10n.toolRunning,
        ItemStatus.completed => l10n.liveToolDone,
        ItemStatus.failed => l10n.statusFailed,
        ItemStatus.interrupted => l10n.liveToolInterrupted,
      };
}

/// The [code] of a script, highlighted unless it is long.
class ScriptCode extends StatelessWidget {
  const ScriptCode(
    this.code, {
    super.key,
    required this.language,
    required this.style,
  });

  final String code;
  final String language;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plain = style.copyWith(backgroundColor: Colors.transparent);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: code.length > MessageRenderBudget.codeHighlightMaxChars
          ? Text(code, style: plain)
          : HighlightedCode(
              code,
              language: language,
              theme: buildV2HighlightTheme(
                tokens:
                    theme.extension<OpenCodeThemeTokens>() ??
                    classicThemeTokensFrom(theme.colorScheme),
                brightness: theme.brightness,
                baseStyle: plain,
              ),
              style: plain,
            ),
    );
  }
}
