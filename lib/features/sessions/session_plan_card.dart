import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/canonical_message_body.dart';
import '../../shared/rendering/file_path_markdown.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/sessions/session_permission_reply.dart';
import '../../shared/theme/chat_appearance.dart';
import 'session_interaction_cards.dart';
import 'session_live_controller.dart';
import 'session_permission_card.dart' show permissionNoticeText;
import 'session_request_details.dart';
import 'session_selection_chip.dart' show permissionPolicyLabel;
import 'session_timeline_tile.dart'
    show conversationBodyStyle, copyConversationText;

typedef _OpenFile = void Function(String path, int? line, int? column);

/// Cards for the plans an agent wants approved before it works on them. The
/// timeline has a row for one only once it was answered.
class SessionPlanCards extends StatelessWidget {
  const SessionPlanCards({
    super.key,
    required this.live,
    this.maxHeight = 300,
    this.onTapFilePath,
  });

  final SessionLiveController live;

  /// See [SessionInteractionCards.maxHeight].
  final double maxHeight;
  final void Function(String path, int? line, int? column)? onTapFilePath;

  @override
  Widget build(BuildContext context) => SessionInteractionCards(
    live: live,
    shows: (request) => request.kind.known == InteractionKind.planApproval,
    maxHeight: maxHeight,
    scales: true,
    cardBuilder: (request, keyId) => _PlanCard(
      key: ValueKey('live-plan-$keyId'),
      live: live,
      request: request,
      keyId: keyId,
      maxHeight: maxHeight,
      onTapFilePath: onTapFilePath,
    ),
  );
}

String? _planOf(InteractionRequest request) => switch (request.subject?.value) {
  {'plan': final String plan} when plan.trim().isNotEmpty => plan.trim(),
  _ => null,
};

bool _partial(InteractionRequest request) => switch (request.subject?.value) {
  {'partial': true} => true,
  _ => false,
};

class _PlanCard extends StatefulWidget {
  const _PlanCard({
    super.key,
    required this.live,
    required this.request,
    required this.keyId,
    required this.maxHeight,
    required this.onTapFilePath,
  });

  final SessionLiveController live;
  final InteractionRequest request;
  final String keyId;
  final double maxHeight;
  final _OpenFile? onTapFilePath;

  @override
  State<_PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends State<_PlanCard> {
  final _note = TextEditingController();
  final _scroll = ScrollController();

  /// The choice whose note is being written.
  String? _noting;

  SessionRef? get _child =>
      interactionChildOf(widget.live.session, widget.request);

  /// See the permission card: a request no session owns shares neither the
  /// note nor the reply state of the shown session's requests.
  bool get _foreign => widget.request.owner is! SessionOwner;

  /// Like every reply client, none when any of them is not understood.
  List<ApprovalChoice> get _choices =>
      widget.request.choices.every((choice) => choice.isKnown)
      ? widget.request.choices
      : const [];

  @override
  void initState() {
    super.initState();
    if (_foreign) return;
    _note.text = widget.live.permissionNote(widget.request.id, owner: _child);
    if (_note.text.isEmpty) return;
    _noting = _choices.where((choice) => choice.acceptsNote).firstOrNull?.id;
  }

  @override
  void dispose() {
    _note.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _keepNote(String value) {
    if (_foreign) return;
    widget.live.setPermissionNote(widget.request.id, value, owner: _child);
  }

  void _reply(ApprovalChoice choice, {String? note}) => unawaited(
    widget.live.replyToPermission(
      request: widget.request,
      response: ApprovalResponse(choice.id, note: note),
    ),
  );

  String _label(ApprovalChoice choice) {
    final l10n = context.v2L10n;
    if (choice.permissionPolicy case final policy? when choice.allows) {
      return l10n.livePlanApproveMode(
        permissionPolicyLabel(policy, l10n) ?? policy,
      );
    }
    // Only one choice of each side has a name of its own here.
    final first = _choices.firstWhere((c) => c.allows == choice.allows);
    if (!identical(first, choice)) return choice.label;
    return choice.allows ? l10n.livePlanApprove : l10n.livePlanKeepPlanning;
  }

  Widget _button(ApprovalChoice choice, bool enabled) {
    final key = ValueKey('live-plan-${choice.id}-${widget.keyId}');
    final onPressed = !enabled
        ? null
        : choice.acceptsNote
        ? () => setState(() => _noting = choice.id)
        : () => _reply(choice);
    final label = Text(_label(choice));
    return choice.allows && choice.permissionPolicy == null
        ? FilledButton(key: key, onPressed: onPressed, child: label)
        : OutlinedButton(key: key, onPressed: onPressed, child: label);
  }

  Widget _noteEditor(ApprovalChoice choice, bool enabled, bool busy) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      TextField(
        key: ValueKey('live-plan-note-${widget.keyId}'),
        controller: _note,
        enabled: !busy,
        minLines: 1,
        maxLines: 3,
        decoration: InputDecoration(
          hintText: context.v2L10n.livePlanNoteHint,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: _keepNote,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            key: ValueKey('live-plan-note-send-${widget.keyId}'),
            onPressed: enabled
                ? () {
                    final note = _note.text.trim();
                    _reply(choice, note: note.isEmpty ? null : note);
                  }
                : null,
            child: Text(_label(choice)),
          ),
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    _noting = null;
                    _note.clear();
                    _keepNote('');
                  }),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final live = widget.live;
    final keyId = widget.keyId;
    final child = _child;
    final state = _foreign
        ? const SessionPermissionReplyState()
        : live.replyState(widget.request.id, owner: child);
    final enabled = live.canReply(widget.request) && !state.busy;
    final choices = _choices;
    final noting = choices.where((choice) => choice.id == _noting).firstOrNull;
    final plan = _planOf(widget.request);
    Widget card(BuildContext context, BoxConstraints box) {
      final room = _planRoom(context, box.maxWidth, noting);
      final inline = room >= 64;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (child != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: 4),
              child: InteractionChildBadge(
                key: ValueKey('live-plan-child-$keyId'),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.livePlanTitle,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (plan != null && inline)
                IconButton(
                  key: ValueKey('live-plan-read-$keyId'),
                  tooltip: l10n.livePlanRead,
                  icon: const Icon(Symbols.open_in_full),
                  onPressed: () => _read(plan),
                ),
            ],
          ),
          if (plan == null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.livePlanMissing,
                key: ValueKey('live-plan-missing-$keyId'),
              ),
            )
          else if (inline)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room),
              child: Scrollbar(
                controller: _scroll,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  key: ValueKey('live-plan-scroll-$keyId'),
                  controller: _scroll,
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: _PlanText(
                    key: ValueKey('live-plan-text-$keyId'),
                    plan: plan,
                    onTapFilePath: widget.onTapFilePath,
                  ),
                ),
              ),
            )
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: ValueKey('live-plan-read-$keyId'),
                icon: const Icon(Symbols.open_in_full),
                label: Text(l10n.livePlanRead),
                onPressed: () => _read(plan),
              ),
            ),
          RequestNotices(
            partial: _partial(widget.request),
            redacted: plan?.contains(credentialRedaction) ?? false,
            keyId: keyId,
          ),
          const SizedBox(height: 8),
          if (noting != null)
            _noteEditor(noting, enabled, state.busy)
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final choice in choices) _button(choice, enabled),
              ],
            ),
          InteractionReplyStatus(
            state: state,
            notice: permissionNoticeText(l10n, state),
            noticeKey: ValueKey('live-plan-notice-$keyId'),
          ),
        ],
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(builder: card),
      ),
    );
  }

  /// The height the plan may take so that the card's title and buttons stay
  /// within what the page gives. Too little for a few lines leaves the plan
  /// to its own window.
  double _planRoom(BuildContext context, double width, ApprovalChoice? noting) {
    final scaler = MediaQuery.textScalerOf(context);
    final labels = noting == null
        ? [for (final choice in _choices) _label(choice)]
        : [_label(noting), MaterialLocalizations.of(context).cancelButtonLabel];
    var buttons = 0.0;
    for (final label in labels) {
      buttons +=
          TextPainter.computeWidth(
            text: TextSpan(
              text: label,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
          ) +
          56;
    }
    final rows = buttons - 8 > width ? labels.length : 1;
    return widget.maxHeight -
        max(1, scaler.scale(14) / 14) *
            (88 +
                rows * 56 +
                (noting == null ? 0 : 64) +
                (_child == null ? 0 : 20) +
                (_partial(widget.request) ? 40 : 0) +
                (_planOf(widget.request)?.contains(credentialRedaction) ?? false
                    ? 40
                    : 0));
  }

  Future<void> _read(String plan) => showProposedPlan(
    context,
    plan: plan,
    title: context.v2L10n.livePlanTitle,
    onTapFilePath: widget.onTapFilePath,
  );
}

/// Opens [plan] whole in a window of its own.
Future<void> showProposedPlan(
  BuildContext context, {
  required String plan,
  required String title,
  void Function(String path, int? line, int? column)? onTapFilePath,
}) {
  // The window opens above the conversation, out of its link scope.
  final links = FileLinkScope.maybeOf(context);
  return showDialog<void>(
    context: context,
    builder: (_) {
      final dialog = _PlanDialog(
        plan: plan,
        title: title,
        onTapFilePath: onTapFilePath,
      );
      return links == null ? dialog : links.around(dialog);
    },
  );
}

/// The plan as the conversation renders an answer.
class _PlanText extends StatelessWidget {
  const _PlanText({super.key, required this.plan, required this.onTapFilePath});

  final String plan;
  final _OpenFile? onTapFilePath;

  @override
  Widget build(BuildContext context) => ConversationTextScale(
    child: SelectionArea(
      child: CanonicalMessageBody(
        source: plan,
        complete: true,
        bodyStyle: conversationBodyStyle(context),
        onTapLink: (_, href, _) =>
            unawaited(openExternalMarkdownLink(context, href)),
        onTapFilePath: onTapFilePath,
        onCopyInlineCode: (code) => copyConversationText(context, code),
      ),
    ),
  );
}

/// The whole plan in a window of its own, full screen where space is short.
class _PlanDialog extends StatelessWidget {
  const _PlanDialog({
    required this.plan,
    required this.title,
    required this.onTapFilePath,
  });

  final String plan;
  final String title;
  final _OpenFile? onTapFilePath;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final size = MediaQuery.sizeOf(context);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                key: const ValueKey('live-plan-copy'),
                tooltip: l10n.serversCopy,
                icon: const Icon(Symbols.content_copy),
                onPressed: () => copyConversationText(context, plan),
              ),
              IconButton(
                key: const ValueKey('live-plan-close'),
                tooltip: l10n.chatClose,
                icon: const Icon(Symbols.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: _PlanText(plan: plan, onTapFilePath: onTapFilePath),
            ),
          ),
        ),
      ],
    );
    return size.width < 600 || size.height < 480
        ? Dialog.fullscreen(child: SafeArea(child: content))
        : Dialog(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: content,
            ),
          );
  }
}
