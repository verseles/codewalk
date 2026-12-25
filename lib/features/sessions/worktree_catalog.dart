import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../platform/sessions/project_workspace_store.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_worktrees.dart';

/// Learns the worktrees of the open projects (#699) and keeps in [store]
/// which project each belongs to. One small read for each repository, each
/// time the server's projects were read again.
///
/// One that the server no longer lists stays known, as its conversations do;
/// [removed] tells it apart. A failed read changes nothing.
final class WorktreeCatalog {
  WorktreeCatalog({required this.store, required this.notify});

  final ProjectWorkspaceStore store;
  final void Function() notify;

  SessionWorktreeSource? _source;
  List<ProjectInfo>? _entries;
  Set<String> _open = const {};
  int _token = 0;

  /// The checkouts last listed for each repository, by its identity.
  final _listed = <String, List<Worktree>>{};

  /// The worktrees known when the last reads began. One learned since, made
  /// here, is not missing from their answers.
  Set<String> _asked = const {};
  final _settled = <String, Set<String>>{};

  /// The checkout each worktree was made from, asked once.
  final _origins = <String, String>{};

  /// The repository of each open project, as the server names it; empty for
  /// a folder that has none of its own.
  Map<String, String> _ids = const {};

  /// The open folders read as in no repository. The server also says so of
  /// one it is still loading, so they are asked about again with the next
  /// reads, a few times (#720).
  final _bare = <String, int>{};
  static const _bareReads = 3;

  static bool offers(SessionCatalogSource? source) =>
      source is SessionWorktreeSource &&
      ((source as SessionWorktreeSource)
              .worktreeCapabilities[WorktreeCapabilities.manage]
              ?.isAvailable ??
          false);

  /// Where the worktrees are managed, when the server lets them be.
  SessionWorktreeSource? get source => _source;

  /// The repository identity of the open project [directory], when known.
  String? projectId(String directory) => switch (_ids[directory]) {
    '' => null,
    final id => id,
  };

  /// The worktrees of the open project [origin] that can be removed.
  List<Worktree> removable(String profile, String origin) {
    final known = store.workspace(profile).checkouts[origin]?.directories;
    return [
      for (final tree in _listed[_ids[origin]] ?? const <Worktree>[])
        if (tree.removable && (known?.contains(tree.directory) ?? false)) tree,
    ];
  }

  /// Whether the server was asked in this run and no longer has [directory],
  /// a worktree of the open project [origin].
  bool removed(String origin, String directory) {
    final listed = _listed[_ids[origin]];
    return listed != null &&
        directory != origin &&
        (_settled[_ids[origin]]?.contains(directory) ?? false) &&
        !listed.any((tree) => tree.directory == directory);
  }

  /// Follows the selected server: [entries] are its projects as last read,
  /// a new list each time.
  void follow(
    String? profile,
    SessionCatalogSource? source,
    List<ProjectInfo> entries,
    List<String> open,
  ) {
    final next = offers(source) ? source! as SessionWorktreeSource : null;
    if (!identical(next, _source)) {
      _token++;
      _source = next;
      _entries = null;
      _open = const {};
      _ids = const {};
      _bare.clear();
      _listed.clear();
      _settled.clear();
      _origins.clear();
      _asked = const {};
    }
    if (next == null || profile == null || entries.isEmpty) return;
    final added = open.any((directory) => !_open.contains(directory));
    final made = _known(
      profile,
    ).any((directory) => !_asked.contains(directory));
    _open = open.toSet();
    if (identical(entries, _entries) && !added && !made) return;
    _entries = entries;
    unawaited(_reading = _read(next, profile, open, entries));
  }

  Set<String> _known(String profile) => {
    for (final kept in store.workspace(profile).checkouts.values)
      ...kept.directories,
  };

  /// Reads the worktrees again, as after one was removed here. False when
  /// those of the open project [origin] could not be read. A newer read that
  /// takes over answers for this one.
  Future<bool> refresh(String profile, [String? origin]) async {
    final source = _source;
    final entries = _entries;
    if (source == null || entries == null) return false;
    final open = store.workspace(profile).open;
    var read = await (_reading = _read(source, profile, open, entries));
    for (var last = _reading; read == null && last != null; last = _reading) {
      read = await last;
      if (identical(last, _reading)) break;
    }
    return read != null &&
        identical(source, _source) &&
        (origin == null || read.contains(_ids[origin]));
  }

  Future<Set<String>?>? _reading;

  /// Returns the repositories whose worktrees were read, or null when a newer
  /// read or another server took over.
  Future<Set<String>?> _read(
    SessionWorktreeSource source,
    String profile,
    List<String> open,
    List<ProjectInfo> entries,
  ) async {
    final token = ++_token;
    final asked = _asked = _known(profile);
    bool current() => token == _token;
    final known = {
      for (final entry in entries)
        if (entry.ref.upstreamProjectId case final id? when id.isNotEmpty)
          entry.ref.canonicalDirectory: id,
    };
    final ids = <String, String>{};
    await Future.wait([
      for (final directory in open)
        if (known[directory] ??
                ((_bare[directory] ?? _bareReads) < _bareReads
                    ? null
                    : _ids[directory])
            case final id?)
          Future.sync(() => ids[directory] = id)
        else
          // Only a folder the server does not list as a project is asked
          // about. Below the top of a checkout it has no worktrees of its own.
          source.checkout(directory).then<void>((info) {
            ids[directory] = info.startsWorktrees ? info.projectId : '';
            if (token != _token) return;
            if (info.repository) {
              _bare.remove(directory);
            } else {
              _bare[directory] = (_bare[directory] ?? 0) + 1;
            }
          }, onError: (_) {}),
    ]);
    if (!current()) return null;
    _ids = ids;
    // A folder that could not be read may be the one a worktree came from.
    final unsure = open.any((directory) => !ids.containsKey(directory));
    final read = <String>{};
    for (final id in ids.values.toSet()..remove('')) {
      final List<Worktree> listed;
      try {
        listed = await source.worktrees(id);
      } on Object {
        if (!current()) return null;
        continue;
      }
      if (!current()) return null;
      read.add(id);
      _listed[id] = listed;
      _settled[id] = asked;
      final roots = [
        for (final directory in open)
          if (ids[directory] == id) directory,
      ];
      final all = {for (final tree in listed) tree.directory};
      final owned = <String, List<String>>{};
      final kept = store.workspace(profile).checkouts;
      for (final Worktree(:directory, :removable) in listed) {
        // A checkout the user made is a project of its own.
        if (!removable || roots.contains(directory)) continue;
        final keeper = kept.entries
            .where((entry) => entry.value.directories.contains(directory))
            .firstOrNull
            ?.key;
        // With two open clones of one repository, a worktree belongs to the
        // one it was made from; one whose clone is not open, to the first.
        String? origin;
        if (roots.length > 1 || unsure) {
          origin = _origins[directory];
          if (origin == null) {
            try {
              origin = _origins[directory] =
                  (await source.worktreeOrigin(directory))?.origin ?? '';
            } on Object {
              // Not guessed: it is asked again with the next read.
              if (!current()) return null;
              continue;
            }
            if (!current()) return null;
          }
        }
        if (unsure && !roots.contains(origin)) continue;
        final owner = roots.contains(origin) ? origin! : keeper ?? roots.first;
        if (owner != keeper) (owned[owner] ??= []).add(directory);
      }
      for (final MapEntry(key: origin, value: trees) in owned.entries) {
        _asked = {..._asked, ...trees};
        await store.addCheckouts(
          profile,
          origin,
          id,
          trees,
          move: true,
          listed: all,
        );
        if (!current()) return null;
      }
    }
    if (read.isNotEmpty) notify();
    return read;
  }

  /// The project of [directory], a folder this device knows nothing of: the
  /// checkout it is a worktree of, or null when it is none. Throws when it
  /// could not be read. [from] is asked instead of the followed server, before
  /// one is.
  Future<({String projectId, String origin})?> originOf(
    String directory, [
    SessionCatalogSource? from,
  ]) async {
    final source = from == null
        ? _source
        : offers(from)
        ? from as SessionWorktreeSource
        : null;
    return await source?.worktreeOrigin(directory);
  }

  void dispose() {
    _token++;
    _source = null;
  }
}
