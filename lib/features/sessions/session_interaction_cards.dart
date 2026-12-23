import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_permission_reply.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../voice/voice_mode_cards.dart';
import 'session_live_controller.dart';

/// Whether [request] is one the conversation shows a card for.
bool hasInteractionCard(InteractionRequest request) =>
    isFormRequest(request) ||
    switch (request.kind.known) {
      InteractionKind.permission || InteractionKind.planApproval => true,
      _ => false,
    };

/// Whether [request] is answered by filling fields. A harness calls it a form
/// or a question; without fields, there is nothing to answer here.
bool isFormRequest(InteractionRequest request) => switch (request.kind.known) {
  InteractionKind.form => true,
  InteractionKind.question => request.form != null,
  _ => false,
};

/// The child session that owns [request] when it is a sub-agent request shown
/// in [session]; null for the session's own requests.
SessionRef? interactionChildOf(SessionRef session, InteractionRequest request) {
  final owner = request.owner;
  return owner is SessionOwner && owner.session != session
      ? owner.session
      : null;
}

/// Widget key part unique across the session and its children, whose native
/// ids live in separate scopes. A request owned by anything other than the
/// very session it is shown in (a different project's request, a global one)
/// shares no id namespace with it either, so the owning scope disambiguates.
String interactionKeyOf(SessionRef session, InteractionRequest request) {
  final child = interactionChildOf(session, request);
  if (child != null) return '${child.nativeId}/${request.id.value}';
  final owner = request.owner;
  return owner is SessionOwner
      ? request.id.value
      : '${owner.scopeKey}/${request.id.value}';
}

/// The cards of the live session's resident requests that [shows] picks.
class SessionInteractionCards extends StatelessWidget {
  const SessionInteractionCards({
    super.key,
    required this.live,
    required this.shows,
    required this.maxHeight,
    required this.cardBuilder,
    this.scales = false,
  });

  final SessionLiveController live;
  final bool Function(InteractionRequest request) shows;

  /// Height the viewer budgeted for these cards; the page derives it from the
  /// body so cards and composer never overrun a short viewport between them.
  final double maxHeight;

  /// Builds one card; the string is its [interactionKeyOf].
  final Widget Function(InteractionRequest request, String keyId) cardBuilder;

  /// Whether the cards already follow the conversation's text size.
  final bool scales;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: live,
    builder: (context, _) {
      // Only a lease without a reply port keeps the read-only contract; the
      // needs-you line still signals. A resident card stays mounted while the
      // lease is not current (actions disabled) instead of dropping the note.
      final all = [
        for (final request
            in live.state?.interactions ?? const <InteractionRequest>[])
          if (live.supportsReplies && shows(request)) request,
      ];
      // The session's own requests first, then sub-agent requests grouped by
      // child in order of first appearance.
      final children = <SessionRef>[];
      for (final request in all) {
        final child = interactionChildOf(live.session, request);
        if (child != null && !children.contains(child)) children.add(child);
      }
      final requests = [
        for (final r in all)
          if (interactionChildOf(live.session, r) == null) r,
        for (final child in children)
          for (final r in all)
            if (interactionChildOf(live.session, r) == child) r,
      ];
      if (requests.isEmpty) return const SizedBox.shrink();
      return VoiceModeCards(
        requests: {
          for (final request in live.state!.interactions)
            if (hasInteractionCard(request)) request.identityKey,
        },
        scales: scales,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final request in requests)
                  cardBuilder(request, interactionKeyOf(live.session, request)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Marks a card whose request comes from a sub-agent.
class InteractionChildBadge extends StatelessWidget {
  const InteractionChildBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(
          Symbols.subdirectory_arrow_right,
          size: 16,
          color: scheme.onSecondaryContainer,
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            context.v2L10n.livePermissionChildBadge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: scheme.onSecondaryContainer,
            ),
          ),
        ),
      ],
    );
  }
}

/// The progress and outcome of a card's reply; empty before one is sent.
class InteractionReplyStatus extends StatelessWidget {
  const InteractionReplyStatus({
    super.key,
    required this.state,
    required this.notice,
    required this.noticeKey,
  });

  final SessionPermissionReplyState state;
  final String? notice;
  final Key noticeKey;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (state.busy)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: AppIndeterminateBar(),
        ),
      if (notice case final notice?)
        Semantics(
          container: true,
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(notice, key: noticeKey),
          ),
        ),
    ],
  );
}
