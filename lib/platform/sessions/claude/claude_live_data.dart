import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

/// Process-local knowledge of a server's runs beyond one slot lifetime.
final class ClaudeLiveData {
  ClaudeInitialize? catalog;
  final created = <String, SessionSummary>{};
}
