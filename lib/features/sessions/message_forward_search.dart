import 'package:codewalk_core/codewalk_core.dart';

import 'message_forward.dart';
import 'session_server_search.dart';

export 'session_server_search.dart' show sessionSearchSupported;

/// The server-wide search of the Forward dialog (#555): with text typed, the
/// conversations of the whole server that can receive a forward from the
/// message's own. Nothing without the capability, so the dialog keeps listing
/// only the open projects.
final class ForwardServerSearch extends SessionServerSearch {
  ForwardServerSearch({
    required super.source,
    required SessionRef from,
    super.delay,
    super.limit,
  }) : super(allowed: (row) => forwardTargetAllowed(row, from));
}
