import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/manage/server_manage.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'manage_screen.dart';
import 'mcp_sign_in_controller.dart';

/// Follows one sign-in: names the site it opens, takes the address the
/// browser ended at and closes once the server has the account.
class McpSignInDialog extends StatefulWidget {
  const McpSignInDialog({
    super.key,
    required this.controller,
    required this.name,
    this.launcher,
  });

  /// Owned by the caller, which cancels the sign-in by disposing it.
  final McpSignInController controller;
  final String name;
  final MarkdownExternalUrlLauncher? launcher;

  @override
  State<McpSignInDialog> createState() => _McpSignInDialogState();
}

class _McpSignInDialogState extends State<McpSignInDialog>
    with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _field = FocusNode();
  bool _closed = false;

  McpSignInController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_changed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_changed);
    _address.dispose();
    _field.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _controller.setVisible(
        state == AppLifecycleState.resumed ||
            state == AppLifecycleState.inactive,
      );

  void _changed() {
    if (_closed || _controller.step != McpSignInStep.done) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  Future<void> _paste() async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted) return;
      if (text != null) {
        _address.text = text;
        return;
      }
    } on Object {
      // The platform refused; the field takes a paste of its own.
    }
    if (mounted) _field.requestFocus();
  }

  void _send() {
    // The field lets go of the address before anything waits.
    final address = _address.text;
    _address.clear();
    unawaited(_controller.finish(address));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final l10n = context.v2L10n;
      final step = _controller.step;
      final waiting = step == McpSignInStep.waiting;
      return AlertDialog(
        scrollable: true,
        title: Text(l10n.manageMcpSignInTitle(widget.name)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: waiting
              ? _waiting(context)
              : step.ended
              ? [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _endText(l10n),
                      key: const ValueKey('mcp-sign-in-end'),
                    ),
                  ),
                ]
              : [
                  const Center(child: AppIndeterminateRing()),
                  if (step != McpSignInStep.starting) ...[
                    const SizedBox(height: 12),
                    Text(l10n.manageMcpFinishing, textAlign: TextAlign.center),
                  ],
                ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('mcp-sign-in-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              step.ended
                  ? MaterialLocalizations.of(context).closeButtonLabel
                  : l10n.commonCancel,
            ),
          ),
          if (waiting)
            FilledButton(
              key: const ValueKey('mcp-sign-in-open'),
              onPressed: () => unawaited(
                openExternalMarkdownLink(
                  context,
                  '${_controller.attempt!.authorization}',
                  launcher: widget.launcher,
                ),
              ),
              child: Text(l10n.manageMcpOpenBrowser),
            ),
        ],
      );
    },
  );

  String _endText(V2Localizations l10n) => switch (_controller.step) {
    McpSignInStep.refused => [
      _controller.refusal?.outcome == ManageOutcome.uncertain
          ? l10n.manageMcpBeginUnknown
          : l10n.manageMcpNotBegun,
      if (_controller.refusal?.detail case final detail?) manageProse(detail),
    ].join('\n'),
    McpSignInStep.expired => l10n.manageMcpExpired,
    _ => l10n.manageMcpSignInFailed,
  };

  List<Widget> _waiting(BuildContext context) {
    final l10n = context.v2L10n;
    final attempt = _controller.attempt!;
    final style = Theme.of(context).textTheme.bodySmall;
    return [
      Text(l10n.manageMcpOpens(manageName(attempt.authorization.host))),
      if (attempt.notice case final notice?) ...[
        const SizedBox(height: 8),
        Text(manageProse(notice), style: style),
      ],
      const SizedBox(height: 12),
      if (attempt.takesReturnAddress) ...[
        Text(l10n.manageMcpReturn),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('mcp-sign-in-address'),
          controller: _address,
          focusNode: _field,
          // It may hold a one-time code: nothing reads, learns or keeps it.
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          autofillHints: null,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _send(),
          decoration: InputDecoration(
            labelText: l10n.manageMcpAddress,
            errorMaxLines: 5,
            errorText: switch (_controller.problem) {
              McpAddressProblem.wrong => l10n.manageMcpAddressWrong,
              McpAddressProblem.refused => l10n.manageMcpAddressRefused,
              null => null,
            },
            suffixIcon: IconButton(
              key: const ValueKey('mcp-sign-in-paste'),
              icon: const Icon(Symbols.content_paste),
              tooltip: l10n.filesMenuPaste,
              onPressed: () => unawaited(_paste()),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: ValueListenableBuilder(
            valueListenable: _address,
            builder: (context, value, _) => TextButton(
              key: const ValueKey('mcp-sign-in-send'),
              onPressed: value.text.trim().isEmpty ? null : _send,
              child: Text(l10n.composerSend),
            ),
          ),
        ),
      ] else
        Text(
          l10n.manageMcpHereOnly,
          key: const ValueKey('mcp-sign-in-here-only'),
        ),
    ];
  }
}
