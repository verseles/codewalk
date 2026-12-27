import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/agent/agent_instructions.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/route_covered.dart';
import '../sessions/session_tab_strip.dart';
import 'agent_rules_controller.dart';
import 'agent_rules_run.dart';

/// Holds the invite's card above the chat [child], where it takes room of its
/// own (#744), and tells the controller whether that place is free: nothing
/// is over the chat and no text field has the keyboard.
class AgentRulesHost extends StatefulWidget {
  const AgentRulesHost({super.key, required this.child});

  final Widget child;

  @override
  State<AgentRulesHost> createState() => _AgentRulesHostState();
}

class _AgentRulesHostState extends State<AgentRulesHost> {
  AgentRulesController? _controller;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_schedule);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = context.read<AgentRulesController?>();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_schedule);
    _controller?.leave(this);
    super.dispose();
  }

  void _schedule() {
    if (_scheduled || _controller == null) return;
    _scheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        if (!mounted) return;
        final field = FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>();
        _controller?.report(
          this,
          free: field == null && !routeCovered(context),
        );
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    // A page or a dialog over this one rebuilds it.
    ModalRoute.isCurrentOf(context);
    _schedule();
    final card = context.select<AgentRulesController?, AgentRulesCardView?>(
      (controller) => controller?.card,
    );
    return Column(
      children: [
        if (card != null) AgentRulesCard(view: card, controller: _controller!),
        Expanded(key: const ValueKey('agent_rules_chat'), child: widget.child),
      ],
    );
  }
}

class AgentRulesCard extends StatelessWidget {
  const AgentRulesCard({
    super.key,
    required this.view,
    required this.controller,
  });

  final AgentRulesCardView view;
  final AgentRulesController controller;

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = context.v2L10n;
    await Clipboard.setData(ClipboardData(text: agentInstructionsRequest(l)));
    showAppSnackBar(messenger, l.commonCopiedToClipboard);
    await controller.asked();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final progress = view.progress;
    final light = view.light;
    final fallback = view.fallback;
    final text = switch (progress) {
      null => view.update ? l.agentRulesUpdateInvite : l.agentRulesInvite,
      AgentRulesProgress.running => l.agentRulesRunning,
      AgentRulesProgress.needsAnswer => l.agentRulesNeedsAnswer,
      AgentRulesProgress.done => l.agentRulesDone,
      AgentRulesProgress.failed => l.agentRulesFailed,
      AgentRulesProgress.unknown => l.agentRulesUnknown,
    };
    final details = progress == AgentRulesProgress.done
        ? const <String>[]
        : [
            if (light != null)
              l.agentRulesModel(light.label)
            else if (fallback != null)
              l.agentRulesDefaultModel(fallback),
            if (light?.free ?? false) l.agentRulesFreePrivacy,
            if (progress == null && !view.update) l.agentRulesAlready,
          ];
    final again =
        progress == AgentRulesProgress.failed ||
        progress == AgentRulesProgress.unknown;
    final actions = [
      if (progress == null)
        FilledButton(
          key: const ValueKey('agent_rules_accept'),
          onPressed: () => unawaited(controller.accept()),
          child: Text(view.update ? l.agentRulesUpdate : l.agentRulesInstall),
        ),
      if (progress == null && view.canAlways)
        OutlinedButton(
          key: const ValueKey('agent_rules_always'),
          onPressed: () => unawaited(controller.accept(always: true)),
          child: Text(l.agentRulesAlways),
        ),
      if (view.session case final session?
          when progress != AgentRulesProgress.done)
        FilledButton.tonal(
          key: const ValueKey('agent_rules_view'),
          onPressed: () => context.go(sessionTabLocation(session)),
          child: Text(l.agentRulesView),
        ),
      if (again)
        OutlinedButton(
          key: const ValueKey('agent_rules_retry'),
          onPressed: () => unawaited(controller.accept()),
          child: Text(l.chatRetry),
        ),
      if (progress == AgentRulesProgress.failed)
        TextButton(
          key: const ValueKey('agent_rules_copy'),
          onPressed: () => unawaited(_copy(context)),
          child: Text(l.agentInstructionsCopy),
        ),
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 720,
        // Large text on a small screen scrolls instead of taking the chat.
        maxHeight: MediaQuery.sizeOf(context).height * 0.45,
      ),
      child: Card(
        key: const ValueKey('agent_rules_card'),
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        color: colors.secondaryContainer,
        elevation: 0,
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        text,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('agent_rules_close'),
                    tooltip: l.chatClose,
                    color: colors.onSecondaryContainer,
                    onPressed: () => unawaited(controller.close()),
                    icon: const Icon(Symbols.close),
                  ),
                ],
              ),
              if (progress == AgentRulesProgress.running)
                const Padding(
                  padding: EdgeInsetsDirectional.only(end: 12, bottom: 4),
                  child: AppIndeterminateBar(),
                ),
              if (details.isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Text(
                    details.join(' '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                ),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 8, end: 12),
                  child: Wrap(spacing: 8, runSpacing: 4, children: actions),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
