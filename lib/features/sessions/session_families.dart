import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

/// The worktrees whose conversations are read with each open project (#699).
final class SessionFamilies {
  SessionFamilies({
    required this.shown,
    required this.shownChanged,
    required this.othersChanged,
  });

  final String? Function() shown;

  /// The project shown, or another one, has to be read again.
  final void Function() shownChanged;
  final void Function() othersChanged;
  Map<String, SessionFamily> _of = const {};

  SessionFamily? of(String? directory) => _of[directory];

  /// How many worktrees have their pending requests read.
  static const maxActive = 16;

  /// The worktrees that hold one of [rows], whose requests the server lists
  /// by their own folder.
  Iterable<String> active(Iterable<SessionSummary> rows) => {
    for (final row in rows)
      if (row.info.project?.canonicalDirectory case final directory?
          when homeOf(directory) != directory)
        directory,
  }.take(maxActive);

  /// The open project [directory] is listed in: the one it is a worktree of,
  /// else itself.
  String? homeOf(String? directory) {
    for (final MapEntry(:key, :value) in _of.entries) {
      if (value.checkouts.contains(directory)) return key;
    }
    return directory;
  }

  /// The project [row] is listed in.
  String? home(SessionSummary row) =>
      homeOf(row.info.project?.canonicalDirectory);

  /// The projects [rows] are listed in, in the order they first appear.
  List<String> homes(Iterable<SessionSummary> rows) =>
      {for (final row in rows) ?home(row)}.toList();

  /// The project [row] is listed in, as a reference.
  ProjectRef? projectOf(SessionSummary row) {
    final own = row.info.project;
    final at = home(row);
    return own == null || at == null || at == own.canonicalDirectory
        ? own
        : ProjectRef(own.host, at);
  }

  /// Takes [next] and has the projects whose worktrees changed read again.
  void replace(Map<String, SessionFamily> next) {
    final before = _of;
    _of = next;
    final changed = {
      for (final directory in {...before.keys, ...next.keys})
        if (!setEquals(
          before[directory]?.checkouts,
          next[directory]?.checkouts,
        ))
          directory,
    };
    if (changed.remove(shown())) shownChanged();
    if (changed.isNotEmpty) othersChanged();
  }

  void clear() => _of = const {};
}
