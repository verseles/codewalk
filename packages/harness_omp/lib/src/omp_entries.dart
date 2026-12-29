import 'dart:convert';

import 'package:codewalk_core/projection_json.dart';

/// A saved session file: the turns of its active branch, oldest first.
final class OmpSessionFile {
  OmpSessionFile._({
    required this.entries,
    required this.id,
    required this.parentSession,
    required this.directory,
    required this.title,
    required this.lastEntryId,
    required this.partial,
  });

  /// Reads the file's [text]. Lines that are cut, malformed or of an unknown
  /// type never hide the others. [partial] says its start was left out.
  factory OmpSessionFile.parse(String text, {bool partial = false}) {
    Json header = const {};
    String? title, leaf, last;
    final byId = <String, Json>{};
    final before = <String, String?>{};
    for (final line in const LineSplitter().convert(text)) {
      final Object? value;
      try {
        value = jsonDecode(line);
      } on FormatException {
        continue;
      }
      if (value is! Json) continue;
      switch (value['type']) {
        case 'session':
          header = value;
          continue;
        case 'title':
          title = nonempty(value['title']);
          continue;
        case 'title_change':
          title = nonempty(value['title']) ?? title;
      }
      final id = nonempty(value['id']);
      if (id == null) continue;
      byId[id] = value;
      before[id] = last;
      last = id;
      // An entry kept for a branch that is no longer active names the leaf.
      leaf = value.containsKey('activeLeafId')
          ? nonempty(value['activeLeafId'])
          : id;
    }
    final branch = <Json>[];
    final seen = <String>{};
    for (var at = leaf; at != null && seen.add(at);) {
      final entry = byId[at];
      if (entry == null) break;
      branch.add(entry);
      final parent = nonempty(entry['parentId']);
      // A parent whose line was lost: go on from the line before.
      at = parent == null || byId.containsKey(parent) ? parent : before[at];
    }
    return OmpSessionFile._(
      entries: List.unmodifiable(branch.reversed),
      id: nonempty(header['id']),
      parentSession: nonempty(header['parentSession']),
      directory: nonempty(header['cwd']),
      title: title,
      lastEntryId: last,
      partial: partial,
    );
  }

  final List<Json> entries;
  final String? id, parentSession, directory, title;

  /// The last entry of the file, on any branch.
  final String? lastEntryId;
  final bool partial;

  String? get model => _last('model_change', 'model');
  String? get thinkingLevel => _last('thinking_level_change', 'thinkingLevel');

  String? _last(String type, String key) => nonempty(
    entries.where((entry) => entry['type'] == type).lastOrNull?[key],
  );
}
