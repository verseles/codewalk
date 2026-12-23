// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/sessions/session_project_files.dart';

String readFailureText(V2Localizations l, ProjectFileFailure failure) =>
    switch (failure) {
      ProjectFileFailure.tooLarge => l.filesTooLarge,
      ProjectFileFailure.notFound => l.filesNotFound,
      ProjectFileFailure.incompatible => l.filesIncompatible,
      _ => l.filesReadFailed,
    };

/// Whether reading again can end otherwise.
bool readMayPass(ProjectFileFailure failure) => switch (failure) {
  ProjectFileFailure.notFound ||
  ProjectFileFailure.tooLarge ||
  ProjectFileFailure.incompatible ||
  ProjectFileFailure.invalid => false,
  _ => true,
};

/// Why a project's picture is not shown (#690).
String pictureFailureText(V2Localizations l, MarkdownImageFailure failure) =>
    switch (failure) {
      MarkdownImageFailure.tooLarge => l.markdownImageTooLarge,
      MarkdownImageFailure.tooManyPixels => l.attachmentPreviewUnavailable,
      _ => l.markdownImageUnavailable,
    };

/// What the viewer says in place of a file.
class ProjectFileNotice extends StatelessWidget {
  const ProjectFileNotice({
    super.key,
    required this.text,
    this.onRetry,
    this.actions,
  });
  final String text;
  final VoidCallback? onRetry;

  /// What can still be done with the file (#692).
  final Widget? actions;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey('files-retry-file'),
              onPressed: onRetry,
              child: Text(context.v2L10n.filesRetry),
            ),
          ],
          if (actions case final actions?) ...[
            const SizedBox(height: 8),
            actions,
          ],
        ],
      ),
    ),
  );
}
