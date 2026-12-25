import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/prompt_outbox.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'project_contexts_controller.dart';
import 'project_picker_dialog.dart';
import 'session_live_controller.dart';
import 'session_move_actions.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';

/// Whether [ref] can be offered a move: its harness has it and the project
/// contexts, where its pin and its new project live, can be changed.
bool offersSessionMove(
  SessionsController catalog,
  ProjectContextsController? contexts,
  SessionRef ref,
) =>
    contexts != null &&
    contexts.available &&
    catalog.selectedProfile?.id == ref.host.value &&
    catalog.offersAction(SessionMoveCapabilities.move);

/// Asks for a folder and a confirmation, then moves [ref] there (#677) and
/// says how it ended. [from] is the folder the conversation is in, when known.
Future<void> moveSession(
  BuildContext context, {
  required SessionsController catalog,
  required ProjectContextsController contexts,
  required SessionRef ref,
  String? from,
}) async {
  // Taken before any wait: the menu's own row can leave meanwhile.
  final l10n = context.v2L10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final tabs = context.read<SessionTabsController?>();
  final profile = catalog.selectedProfile;
  final navigator = Navigator.of(context);
  final to = await chooseProjectFolder(
    context,
    catalog: catalog,
    contexts: contexts,
    excluded: from,
  );
  if (to == null || !navigator.mounted) return;
  final confirmed = await showDialog<bool>(
    context: navigator.context,
    builder: (context) => AlertDialog(
      key: const ValueKey('session-move-confirm'),
      scrollable: true,
      title: Text(l10n.sessionMoveTitle),
      content: Text(l10n.sessionMoveBody(_isolated(to))),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.sessionMoveConfirm),
        ),
      ],
    ),
  );
  final current = catalog.selectedProfile;
  if (confirmed != true ||
      profile == null ||
      current == null ||
      !profile.sameBinding(current)) {
    return;
  }
  SessionLiveController? live() => tabs?.warmViews
      .where((view) => view.session == ref && !view.disposed)
      .firstOrNull;
  final progress = showAppSnackBar(messenger, l10n.sessionMoveProgress);
  var shown = progress != null;
  unawaited(progress?.closed.then((_) => shown = false));
  // The result takes the place of the progress instead of waiting for it.
  void tell(String message) {
    if (shown && (messenger?.mounted ?? false)) {
      messenger!.removeCurrentSnackBar();
    }
    showAppSnackBar(messenger, message);
  }

  Future<bool>? followed;
  // Another client can have moved it elsewhere meanwhile: the record tells.
  var reached = to;
  final result = await catalog.moves.move(
    ref,
    to,
    blocked: () => switch (live()?.composer) {
      null => null,
      final composer
          when composer.sending || composer.entries.any(blocksSessionMove) =>
        SessionMoveResult.unsent,
      // Without a connection there is nothing to read, as in a missing folder,
      // which must not hold the way out.
      final composer when !composer.available => null,
      final composer =>
        composer.unreadable || !composer.ledgerRead
            ? SessionMoveResult.unchecked
            : null,
    },
    moved: (before, after) {
      reached = after.info.project?.canonicalDirectory ?? to;
      live()?.updateSummary(after);
      followed = contexts.followMove(before, after);
    },
  );
  final opened = await followed ?? true;
  final now = catalog.selectedProfile;
  if (result == SessionMoveResult.left ||
      now == null ||
      !profile.sameBinding(now)) {
    // The page shows another server, where this says nothing.
    if (shown && (messenger?.mounted ?? false)) {
      messenger!.removeCurrentSnackBar();
    }
    return;
  }
  if (!opened) {
    // The move stands; only its project could not be opened here.
    tell(
      contexts.notice == ProjectContextNotice.capacity
          ? l10n.projectsCapacity
          : l10n.projectsUnavailable,
    );
    return;
  }
  tell(sessionMoveText(l10n, result, _isolated(reached)));
}

/// The way out of a missing folder: moves the open conversation, its text kept.
/// Nothing where the harness cannot move it.
class SessionMoveButton extends StatelessWidget {
  const SessionMoveButton({required this.live, super.key});

  final SessionLiveController live;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<SessionsController?>();
    final contexts = context.watch<ProjectContextsController?>();
    if (catalog == null ||
        contexts == null ||
        live.summary.info.lineage.parent != null ||
        !offersSessionMove(catalog, contexts, live.session)) {
      return const SizedBox.shrink();
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
        key: const ValueKey('live-composer-move'),
        onPressed:
            catalog.actionSupport.available &&
                !live.endpointOffline &&
                !catalog.moves.moving(live.session)
            ? () => unawaited(
                moveSession(
                  context,
                  catalog: catalog,
                  contexts: contexts,
                  ref: live.session,
                  from: live.projectDirectory,
                ),
              )
            : null,
        child: Text(context.v2L10n.sessionMoveAction),
      ),
    );
  }
}

/// Whether [entry] may still reach the old folder: a message being sent, not
/// confirmed or waiting. One that was refused does not.
bool blocksSessionMove(OutboxEntry entry) => const {
  SubmissionKind.sending,
  SubmissionKind.uncertain,
}.contains(entry.state);

/// A path reads left to right inside any text.
String _isolated(String path) => '\u2066$path\u2069';

String sessionMoveText(
  V2Localizations l10n,
  SessionMoveResult result,
  String folder,
) => switch (result) {
  SessionMoveResult.moved => l10n.sessionMoveDone(folder),
  SessionMoveResult.busy => l10n.sessionMoveBusy,
  SessionMoveResult.queued => l10n.sessionMoveQueued,
  SessionMoveResult.moving => l10n.sessionMoveMoving,
  SessionMoveResult.unsent => l10n.sessionMoveUnsent,
  SessionMoveResult.unchecked => l10n.sessionMoveUnchecked,
  SessionMoveResult.unavailable ||
  SessionMoveResult.left => l10n.sessionsActionFailed,
  SessionMoveResult.gone => l10n.liveEvicted,
  SessionMoveResult.refused => l10n.sessionMoveRefused,
  SessionMoveResult.notYet => l10n.sessionMoveNotYet,
  SessionMoveResult.unconfirmed => l10n.sessionMoveUnconfirmed,
};
