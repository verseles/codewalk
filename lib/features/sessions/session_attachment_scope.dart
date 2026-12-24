import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';

import '../../shared/sessions/session_output_media.dart';

/// Provides the session's attachment media reader ([facet]) and the way to
/// the files its work left on the server ([outputFile]) to timeline widgets
/// below it.
class SessionAttachmentScope extends InheritedWidget {
  const SessionAttachmentScope({
    super.key,
    required this.facet,
    this.outputFile,
    required super.child,
  });

  final AttachmentFacet? facet;

  /// Where a file named by a notice is read (#695); null where files are not
  /// read, as in the read-only history.
  final OutputMediaFile? Function(AttachmentRef ref)? outputFile;

  static SessionAttachmentScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionAttachmentScope>();

  static AttachmentFacet? maybeOf(BuildContext context) => of(context)?.facet;

  @override
  bool updateShouldNotify(SessionAttachmentScope oldWidget) =>
      !identical(facet, oldWidget.facet) || outputFile != oldWidget.outputFile;
}
