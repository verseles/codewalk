import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

/// Process-local knowledge of a server's runs beyond one slot lifetime.
final class ClaudeLiveData {
  ClaudeInitialize? catalog;
  final created = <String, SessionSummary>{};

  /// Incremented whenever a session create, fork, rename or delete was
  /// accepted or left uncertain, so the catalog bypasses its cached snapshot.
  int revision = 0;

  /// The sessions of the live slot currently serving this server, when one
  /// was started; actions on a screen use it instead of their own watch.
  ClaudeSessions? liveSessions;

  void changed() => revision++;
}
