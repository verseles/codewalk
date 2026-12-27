import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../platform/sessions/attachment_staging_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/attachment_picker.dart';
import '../../shared/media/attachment_sniff.dart';
import '../../shared/media/incoming_files.dart';
import '../../shared/media/location_fix_source.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'composer_attachments_controller.dart';
import 'composer_extras.dart';
import 'composer_extras_panel.dart';
import 'composer_goal.dart';
import 'composer_goal_icon.dart';
import 'composer_goal_pane.dart';
import 'composer_incoming.dart';
import 'composer_input.dart';
import 'location_picker_dialog.dart';

/// The composer's + (#473): opens what can be attached and, where the page
/// gives its [extras], the quick replies (#620). The panel it opens takes no
/// focus, so a phone's keyboard stays as it is and nothing moves.
///
/// Its icon follows the conversation's [goal] (#641), which the panel then
/// opens on; a goal can be read there also while nothing can be attached.
class ComposerAttachButton extends StatefulWidget {
  const ComposerAttachButton({
    super.key,
    required this.attachments,
    this.enabled = true,
    this.supportsAudio = true,
    this.extras,
    this.goal,
    this.onlyGoal = false,
  });

  final ComposerAttachmentsController attachments;
  final bool enabled;
  final bool supportsAudio;

  /// The panel the page floats over its composer; alone, the button floats
  /// one of its own.
  final ComposerExtrasController? extras;
  final ComposerGoal? goal;
  final bool onlyGoal;

  @override
  State<ComposerAttachButton> createState() => _ComposerAttachButtonState();
}

class _ComposerAttachButtonState extends State<ComposerAttachButton> {
  ComposerExtrasController? _own;
  ComposerExtrasController get _extras =>
      widget.extras ?? (_own ??= ComposerExtrasController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final extras = _extras;
    final button = ListenableBuilder(
      listenable: Listenable.merge([widget.attachments, extras, widget.goal]),
      builder: (context, _) {
        final picking = widget.attachments.preparing;
        final goal = widget.goal;
        final set = goal?.goal;
        final sign = goal?.sign ?? ComposerGoalSign.none;
        final active = (widget.enabled || set != null) && !picking;
        if (!active && extras.open) {
          WidgetsBinding.instance.addPostFrameCallback((_) => extras.close());
        }
        return SizedBox.square(
          key: const ValueKey('composer-attach'),
          dimension: composerActionSize,
          child: TapRegion(
            groupId: extras,
            child: IconButton(
              focusNode: extras.plus,
              tooltip: widget.onlyGoal
                  ? l10n.goalTitle
                  : set == null
                  ? l10n.composerAttach
                  : '${l10n.composerAttach}, ${goalStatusLabel(l10n, set)}',
              padding: EdgeInsets.zero,
              isSelected: extras.open,
              onPressed: !active
                  ? null
                  : () {
                      extras.open
                          ? extras.close()
                          : extras.show(goal: sign != ComposerGoalSign.none);
                      goal?.acknowledge();
                    },
              icon: picking
                  ? const AppIndeterminateRing(size: 18, strokeWidth: 2)
                  : ComposerGoalIcon(
                      sign: sign,
                      breathing: goal?.current ?? false,
                    ),
            ),
          ),
        );
      },
    );
    if (widget.extras != null) return button;
    return ComposerExtras(
      controller: extras,
      panel: (_, room) => ComposerExtrasPanel(
        controller: extras,
        room: room,
        supportsAudio: widget.supportsAudio,
        supportsAttachments: !widget.onlyGoal,
        goal: widget.goal,
        goalOnly: widget.onlyGoal,
        onAttach: (choice) {
          extras.close();
          unawaited(attachToComposer(context, widget.attachments, choice));
        },
      ),
      child: button,
    );
  }
}

/// Asks for the file or place of [choice] and stages it in [attachments].
/// [context] is the page's: the panel is gone by then.
Future<void> attachToComposer(
  BuildContext context,
  ComposerAttachmentsController attachments,
  ComposerAttachChoice choice,
) async {
  final staging = context.read<AttachmentStagingStore?>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final cut = context.v2L10n.composerAttachLeft;
  // Another conversation may take the composer while something is chosen.
  final scope = attachments.scopeKey;
  bool left() => !context.mounted || attachments.scopeKey != scope;
  if (choice == ComposerAttachChoice.location) {
    final locationSource = context.read<LocationFixSource?>();
    final point = await showLocationPickerDialog(
      context,
      locationSource: locationSource,
    );
    if (point == null) return;
    if (left()) {
      showAppSnackBar(messenger, cut);
      return;
    }
    final failure = await attachments.addLocation(
      point,
      storeOverride: staging,
    );
    if (failure != null && context.mounted) {
      _showFailure(context, failure);
    }
    return;
  }

  final picker = context.read<AttachmentPickerPort?>();
  final blobs = context.read<AttachmentBlobRepository?>();
  if (picker == null || blobs == null) {
    if (context.mounted) {
      _showFailure(context, AttachmentStageFailure.readFailed);
    }
    return;
  }
  final category = switch (choice) {
    ComposerAttachChoice.image => AttachmentPickCategory.image,
    ComposerAttachChoice.file => AttachmentPickCategory.file,
    ComposerAttachChoice.audio => AttachmentPickCategory.audio,
    ComposerAttachChoice.location => AttachmentPickCategory.file,
  };
  List<PickedAttachmentFile> picked;
  try {
    picked = await picker.pick(category, maxBytes: maxAttachmentFileBytes);
  } on Object {
    if (context.mounted) {
      _showFailure(context, AttachmentStageFailure.readFailed);
    }
    return;
  }
  if (picked.isEmpty) return;
  if (left() || !context.mounted) {
    showAppSnackBar(messenger, cut);
    return;
  }
  await stageIncoming(
    context,
    attachments,
    Future.value(IncomingBatch(files: picked)),
  );
}

void _showFailure(BuildContext context, AttachmentStageFailure failure) =>
    showAppSnackBar(
      ScaffoldMessenger.maybeOf(context),
      attachmentFailureText(context.v2L10n, failure),
    );
