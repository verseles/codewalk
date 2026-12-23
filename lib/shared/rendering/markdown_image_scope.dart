// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../sessions/session_project_files.dart';
import 'markdown_image_loader.dart';

/// Callback to launch a validated external image URL outside the app.
typedef MarkdownImageExternalOpener = Future<void> Function(Uri uri);

/// Provides the session's read-only [projectFiles], shared bounded image
/// [cache], and uncredentialed [externalFetcher] to Markdown timeline images
/// below it (#561).
class MarkdownImageScope extends InheritedWidget {
  const MarkdownImageScope({
    super.key,
    required this.cache,
    this.projectFiles,
    this.folder,
    this.externalFetcher,
    this.onOpenExternal,
    required super.child,
  });

  /// Read-only files of the active session's project; null when the harness
  /// cannot read files or in surfaces without a live project lease.
  final ProjectFiles? projectFiles;

  /// The project folder relative sources start at, when the text below is a
  /// document of the project (#689); null for the project's root.
  final String? folder;

  /// Shared bounded memory cache and in-flight deduplicator.
  final MarkdownImageCache? cache;

  /// Uncredentialed external HTTP(S) image fetcher; null disables network
  /// image fetches (for example, in hermetic widget tests).
  final ExternalImageFetcher? externalFetcher;

  /// Launches an external image URL in the system browser when requested.
  final MarkdownImageExternalOpener? onOpenExternal;

  static MarkdownImageScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarkdownImageScope>();

  @override
  bool updateShouldNotify(MarkdownImageScope oldWidget) =>
      !identical(oldWidget.projectFiles, projectFiles) ||
      oldWidget.projectFiles?.root != projectFiles?.root ||
      oldWidget.folder != folder ||
      !identical(oldWidget.cache, cache) ||
      !identical(oldWidget.externalFetcher, externalFetcher);
}
