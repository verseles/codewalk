import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_permission_reply.dart';
import 'session_interaction_cards.dart';
import 'session_live_controller.dart';
import 'session_request_details.dart';
import 'session_selection_chip.dart' show permissionPolicyLabel;

/// Manual permission cards for the live session's resident requests. Each
/// deliberate tap is one reply through the lease; 204 never removes a card,
/// only the stream does. Never imports harness code.
class SessionPermissionCards extends StatelessWidget {
  const SessionPermissionCards({
    super.key,
    required this.live,
    this.maxHeight = 300,
  });
  final SessionLiveController live;

  /// Height the viewer budgeted for these cards; the page derives it from the
  /// body so cards and composer never overrun a short viewport between them.
  final double maxHeight;

  @override
  Widget build(BuildContext context) => SessionInteractionCards(
    live: live,
    shows: (request) => request.kind.known == InteractionKind.permission,
    maxHeight: maxHeight,
    cardBuilder: (request, keyId) => _PermissionCard(
      key: ValueKey('live-permission-$keyId'),
      live: live,
      request: request,
    ),
  );
}

/// Finite copy for a reply state; pure and unit-tested. Never raw server text.
String? permissionNoticeText(
  V2Localizations l10n,
  SessionPermissionReplyState state,
) => switch (state.phase) {
  SessionPermissionReplyPhase.ready || SessionPermissionReplyPhase.idle => null,
  SessionPermissionReplyPhase.requesting => l10n.livePermissionSending,
  SessionPermissionReplyPhase.requested => l10n.livePermissionSent,
  SessionPermissionReplyPhase.unconfirmed => l10n.livePermissionUnconfirmed,
  SessionPermissionReplyPhase.refused =>
    switch (state.receipt?.error?.rawType) {
      'UnauthorizedError' => l10n.hostsAuthRequired,
      'RateLimited' => l10n.sessionsRateLimited,
      // Native first-reply-wins: someone else answered, or it is gone.
      'NotFoundError' => l10n.livePermissionAnsweredElsewhere,
      _ => l10n.livePermissionRefused,
    },
};

ApprovalChoice? _offered(InteractionRequest request, String id) {
  for (final choice in request.choices) {
    if (choice.id == id) return choice;
  }
  return null;
}

List<String> _patterns(ApprovalChoice choice) {
  final preview = choice.scopePreview?.value;
  if (preview is! Map<String, Object?>) return const [];
  final patterns = preview['patterns'];
  if (patterns is! List) return const [];
  return [
    for (final p in patterns)
      if (p is String) p,
  ];
}

/// Mirrors the reply client's pattern bound, so the card never offers a
/// persistent grant the client would refuse as a non-native choice.
bool _boundedPattern(String value) =>
    value.length <= _pathLimit &&
    utf8.encode(value).length <= _pathLimit &&
    utf8.decode(utf8.encode(value)) == value;

const int _pathLimit = 4096;

/// A choice the reply client treats as native (`_nativeChoice`): anything else
/// makes every response for the request unsupported, so it is never offered.
bool _native(ApprovalChoice choice) => switch (choice.id) {
  'once' =>
    choice.allows &&
        !choice.acceptsNote &&
        choice.scope.known == ApprovalScope.once &&
        choice.resolutionScope.known == ResolutionScope.request,
  'always' =>
    choice.allows &&
        !choice.acceptsNote &&
        choice.scope.known == ApprovalScope.persistentProject &&
        choice.resolutionScope.known == ResolutionScope.project &&
        _savePreview(choice),
  'reject' =>
    !choice.allows &&
        choice.acceptsNote &&
        choice.scope.known == ApprovalScope.once &&
        choice.resolutionScope.known == ResolutionScope.session,
  _ => false,
};

/// The choices of a harness with other answers than once, project and reject
/// with a note: each is offered by what it allows and how far it reaches.
/// Empty when any of them is not understood whole. A refusal may accept a note
/// (Claude Code's does); it is sent without one here.
List<ApprovalChoice> _scopedChoices(InteractionRequest request) =>
    request.choices.every(
      (choice) =>
          choice.isKnown &&
          (!choice.acceptsNote || !choice.allows) &&
          !const {'once', 'always', 'reject'}.contains(choice.id) &&
          (choice.scope.known != ApprovalScope.persistentRule &&
                  choice.scope.known != ApprovalScope.persistentProject ||
              _savePreview(choice)),
    )
    ? request.choices
    : const [];

String _scopedLabel(V2Localizations l10n, ApprovalChoice choice) =>
    choice.allows
    ? switch (choice.permissionPolicy) {
        final policy? => l10n.livePermissionAllowMode(
          permissionPolicyLabel(policy, l10n) ?? policy,
        ),
        null => _scopeLabel(l10n, choice),
      }
    // A refusal that reaches past its request also ends the turn.
    : choice.resolutionScope.known == ResolutionScope.request
    ? l10n.livePermissionReject
    : l10n.livePermissionRejectStop;

String _scopeLabel(V2Localizations l10n, ApprovalChoice choice) =>
    switch (choice.scope.known) {
      ApprovalScope.session => l10n.livePermissionAllowSession,
      ApprovalScope.persistentProject => l10n.livePermissionAlwaysProject,
      ApprovalScope.persistentRule => l10n.livePermissionAllowRule,
      ApprovalScope.once || null => l10n.livePermissionAllowOnce,
    };

bool _savePreview(ApprovalChoice choice) {
  final patterns = _patterns(choice);
  return patterns.isNotEmpty &&
      patterns.every((p) => p.isNotEmpty && _boundedPattern(p));
}

class _PermissionCard extends StatefulWidget {
  const _PermissionCard({super.key, required this.live, required this.request});
  final SessionLiveController live;
  final InteractionRequest request;

  @override
  State<_PermissionCard> createState() => _PermissionCardState();
}

class _PermissionCardState extends State<_PermissionCard> {
  final _note = TextEditingController();
  bool _showNote = false;

  /// Made once per request: the page rebuilds often and a request may be long.
  late RequestDetails _details;
  late Map<String, List<String>> _shownPatterns;

  /// The lasting choices whose patterns do not show whole: never offered.
  late Set<String> _unseen;

  void _read() {
    _details = RequestDetails.of(widget.request);
    _shownPatterns = {
      for (final choice in widget.request.choices)
        choice.id: [
          for (final pattern in _patterns(choice))
            isolateRightToLeft(requestText(pattern)),
        ],
    };
    _unseen = {
      for (final MapEntry(:key, :value) in _shownPatterns.entries)
        if (value.any((pattern) => pattern.contains(credentialRedaction))) key,
    };
  }

  SessionRef? get _child =>
      interactionChildOf(widget.live.session, widget.request);

  /// A request owned by anything other than a session is never answerable, so
  /// its card must not share the viewed session's reply and note slots with a
  /// coincident own request.
  bool get _foreign => widget.request.owner is! SessionOwner;

  @override
  void initState() {
    super.initState();
    _read();
    // The controller keeps the draft for this request, so a lease that lost its
    // state (retry/re-open) still shows the note the user already typed.
    _note.text = _foreign
        ? ''
        : widget.live.permissionNote(widget.request.id, owner: _child);
    _showNote = _note.text.isNotEmpty;
  }

  @override
  void didUpdateWidget(covariant _PermissionCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.request, widget.request)) _read();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _reply(ApprovalResponse response) => widget.live
      .replyToPermission(request: widget.request, response: response);

  String? _notice(V2Localizations l10n, SessionPermissionReplyState state) =>
      permissionNoticeText(l10n, state);

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final request = widget.request;
    final l10n = context.v2L10n;
    final child = interactionChildOf(live.session, request);
    final keyId = interactionKeyOf(live.session, request);
    // Same independence as the draft above: a foreign card never reflects
    // the viewed session's reply progress or notice.
    final state = _foreign
        ? const SessionPermissionReplyState()
        : live.replyState(request.id, owner: child);
    final busy = state.busy;
    final enabled = live.canReply(request) && !busy;
    final once = _offered(request, 'once');
    final always = _offered(request, 'always');
    final reject = _offered(request, 'reject');
    // The reply client refuses every response for a request carrying any
    // non-native choice (`unsupportedChoice`), so such a request is not
    // answerable: only its information is shown, never a doomed action.
    final answerable = request.choices.every(_native);
    final onceUsable = answerable && once != null;
    final alwaysUsable =
        answerable && always != null && !_unseen.contains(always.id);
    final notes = answerable && reject != null;
    final alwaysPatterns = alwaysUsable
        ? _shownPatterns[always.id]!
        : const <String>[];
    final scoped = answerable
        ? const <ApprovalChoice>[]
        : [
            for (final choice in _scopedChoices(request))
              if (!_unseen.contains(choice.id)) choice,
          ];
    final rules = [
      for (final choice in scoped)
        if (choice.allows && choice.scope.known != ApprovalScope.once)
          ..._shownPatterns[choice.id]!,
    ];
    final details = _details;
    final reason = details.reason;
    final grants = [...alwaysPatterns, ...rules].join(', ');
    final notice = _notice(l10n, state);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (child != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: 4),
                child: InteractionChildBadge(
                  key: ValueKey('live-permission-child-$keyId'),
                ),
              ),
            RequestTitle(details: details),
            RequestBlocks(details: details, keyId: keyId),
            if (reason != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  reason,
                  key: ValueKey('live-permission-reason-$keyId'),
                ),
              ),
            if (grants.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  grants,
                  textDirection: TextDirection.ltr,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (alwaysPatterns.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.livePermissionProjectHint,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (scoped.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  child == null
                      ? l10n.livePermissionBatchScope
                      : l10n.livePermissionChildBatchScope,
                  key: ValueKey('live-permission-batch-$keyId'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            RequestNotices(
              partial: details.partial,
              redacted: details.redacted,
              keyId: keyId,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final choice in scoped)
                  if (choice.allows && choice.scope.known == ApprovalScope.once)
                    FilledButton(
                      key: ValueKey('live-permission-${choice.id}-$keyId'),
                      onPressed: enabled
                          ? () => _reply(ApprovalResponse(choice.id))
                          : null,
                      child: Text(_scopedLabel(l10n, choice)),
                    )
                  else if (choice.allows)
                    OutlinedButton(
                      key: ValueKey('live-permission-${choice.id}-$keyId'),
                      onPressed: enabled
                          ? () => _reply(ApprovalResponse(choice.id))
                          : null,
                      child: Text(_scopedLabel(l10n, choice)),
                    )
                  else
                    TextButton(
                      key: ValueKey('live-permission-${choice.id}-$keyId'),
                      onPressed: enabled
                          ? () => _reply(ApprovalResponse(choice.id))
                          : null,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      child: Text(_scopedLabel(l10n, choice)),
                    ),
                if (onceUsable)
                  FilledButton(
                    key: ValueKey('live-permission-allow-$keyId'),
                    onPressed: enabled
                        ? () => _reply(ApprovalResponse('once'))
                        : null,
                    child: Text(l10n.livePermissionAllowOnce),
                  ),
                if (alwaysPatterns.isNotEmpty)
                  OutlinedButton(
                    key: ValueKey('live-permission-always-$keyId'),
                    onPressed: enabled
                        ? () => _reply(ApprovalResponse('always'))
                        : null,
                    child: Text(l10n.livePermissionAlwaysProject),
                  ),
                if (notes)
                  OutlinedButton(
                    key: ValueKey('live-permission-reject-note-$keyId'),
                    onPressed: enabled
                        ? () => setState(() => _showNote = !_showNote)
                        : null,
                    child: Text(l10n.livePermissionRejectNote),
                  ),
                if (notes)
                  TextButton(
                    key: ValueKey('live-permission-reject-stop-$keyId'),
                    onPressed: enabled
                        ? () => _reply(ApprovalResponse('reject'))
                        : null,
                    style: TextButton.styleFrom(foregroundColor: scheme.error),
                    child: Text(l10n.livePermissionRejectStop),
                  ),
              ],
            ),
            if (_showNote && notes) ...[
              const SizedBox(height: 8),
              TextField(
                key: ValueKey('live-permission-note-$keyId'),
                controller: _note,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(
                  hintText: l10n.livePermissionNoteHint,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (value) {
                  if (!_foreign) {
                    widget.live.setPermissionNote(
                      request.id,
                      value,
                      owner: child,
                    );
                  }
                  setState(() {});
                },
              ),
              const SizedBox(height: 8),
              // Wrap, not Row: the confirm/cancel labels are long and the card
              // is narrow on phones (and in RTL/large text), where a Row
              // overflows horizontally.
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      _showNote = false;
                      _note.clear();
                      if (!_foreign) {
                        widget.live.setPermissionNote(
                          request.id,
                          '',
                          owner: child,
                        );
                      }
                    }),
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                    ),
                  ),
                  FilledButton(
                    key: ValueKey('live-permission-note-send-$keyId'),
                    onPressed: enabled && _note.text.isNotEmpty
                        ? () => _reply(
                            ApprovalResponse('reject', note: _note.text),
                          )
                        : null,
                    child: Text(l10n.livePermissionRejectSend),
                  ),
                ],
              ),
            ],
            InteractionReplyStatus(
              state: state,
              notice: notice,
              noticeKey: ValueKey('live-permission-notice-$keyId'),
            ),
          ],
        ),
      ),
    );
  }
}
