import 'package:codewalk_core/codewalk_core.dart';

/// The sessions whose last command's answer was lost, each until a read of its
/// project that began after that answers: a second command could repeat one
/// the endpoint already applied (#666).
final class SessionUnresolvedCommands {
  /// Each session's project directory, and whether a read of it began since.
  final _waiting = <SessionRef, ({String? directory, bool reading})>{};

  bool get isEmpty => _waiting.isEmpty;

  bool contains(SessionRef ref) => _waiting.containsKey(ref);

  /// [directory] is the project whose reads list [row].
  void add(SessionSummary row, String? directory) =>
      _waiting[row.info.ref] = (directory: directory, reading: false);

  /// A read of [directory] begins; null is the whole server.
  void reading(String? directory) => _waiting.updateAll(
    (_, wait) => _in(wait.directory, directory)
        ? (directory: wait.directory, reading: true)
        : wait,
  );

  /// The last read of [directory] answered.
  void answered(String? directory) => _waiting.removeWhere(
    (_, wait) => wait.reading && _in(wait.directory, directory),
  );

  /// Forgets the sessions of the projects that left [open].
  void keepOpen(Set<String> open) =>
      _waiting.removeWhere((_, wait) => !open.contains(wait.directory));

  void clear() => _waiting.clear();

  static bool _in(String? directory, String? read) =>
      read == null || directory == read;
}
