import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:provider/provider.dart';

import '../../platform/sessions/attachment_staging_store.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/attachment_sniff.dart';
import '../../shared/media/incoming_files.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'composer_attachments_controller.dart';

/// Stages files in the composer, wherever they come from: the picker (#473),
/// another app (#738) or the clipboard (#739), whose pictures without a name
/// are called [unnamed]. They stay with the conversation shown now; what was
/// left out is told in one message, also from another page. [coming] is
/// released once, whatever happens. It takes its turn, and Send waits, from
/// the call on; until [decided] it may still turn out to hold none.
Future<void> stageIncoming(
  BuildContext context,
  ComposerAttachmentsController attachments,
  Future<IncomingBatch> coming, {
  String? unnamed,
  Future<void>? decided,
}) async {
  final l10n = context.v2L10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final view = View.of(context);
  final direction = Directionality.of(context);
  final blobs = context.read<AttachmentBlobRepository?>();
  final staging = context.read<AttachmentStagingStore?>();
  IncomingBatch? batch;
  AttachmentStageOutcome outcome;
  final arrived = coming.then((value) => batch = value);
  try {
    outcome = blobs == null
        ? throw StateError('No attachment store')
        : await attachments.stagePickedFiles(
            arrived.then((batch) => batch.files),
            blobs,
            storeOverride: staging,
            unnamed: unnamed,
            decided: decided,
          );
  } on Object {
    outcome = (
      added: 0,
      failures: const {AttachmentStageFailure.readFailed},
      cut: false,
    );
  } finally {
    // A composer already gone may answer before the files are here.
    unawaited(arrived.then((batch) => batch.release()).catchError((_) {}));
  }
  final problems = outcome.cut
      ? {l10n.composerAttachLeft}
      : {
          for (final refusal in batch?.refused ?? const <IncomingRefusal>{})
            refusalText(l10n, refusal),
          for (final failure in outcome.failures)
            attachmentFailureText(l10n, failure),
        };
  if (problems.isNotEmpty) {
    showAppSnackBar(
      messenger,
      problems.length == 1
          ? problems.single
          : l10n.composerAttachSome(problems.first),
    );
  }
  if (outcome.added > 0) {
    unawaited(
      SemanticsService.sendAnnouncement(
        view,
        l10n.composerAttachAdded(outcome.added),
        direction,
      ),
    );
  }
}

String refusalText(V2Localizations l10n, IncomingRefusal refusal) =>
    switch (refusal) {
      IncomingRefusal.folder => l10n.composerAttachFolder,
      IncomingRefusal.notAFile => l10n.composerAttachNotAFile,
      IncomingRefusal.unreadable => l10n.composerAttachReadFailed,
      IncomingRefusal.notNow => l10n.composerAttachNotNow,
      IncomingRefusal.left => l10n.composerAttachLeft,
    };

String attachmentFailureText(
  V2Localizations l10n,
  AttachmentStageFailure failure,
) => switch (failure) {
  AttachmentStageFailure.tooMany => l10n.composerAttachTooMany(
    maxComposerAttachments,
  ),
  AttachmentStageFailure.tooLarge => l10n.composerAttachTooLarge,
  AttachmentStageFailure.emptyFile => l10n.composerAttachEmpty,
  AttachmentStageFailure.readFailed ||
  AttachmentStageFailure.storageFailed => l10n.composerAttachReadFailed,
};
