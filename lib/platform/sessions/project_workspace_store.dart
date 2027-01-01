import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../storage/metadata_store.dart';
import '../storage/storage_support.dart';

/// What the session list shows, across servers and projects: the search query.
@immutable
final class SessionListPreferences {
  const SessionListPreferences({this.query = ''});
  final String query;

  @override
  bool operator ==(Object other) =>
      other is SessionListPreferences && other.query == query;

  @override
  int get hashCode => query.hashCode;
}

/// The worktrees known of an open project (#699): the repository's identity
/// and their folders, kept so their conversations stay in the project after a
/// restart and after a worktree is removed.
@immutable
final class ProjectCheckouts {
  const ProjectCheckouts({required this.projectId, required this.directories});
  final String projectId;
  final Set<String> directories;

  @override
  bool operator ==(Object other) =>
      other is ProjectCheckouts &&
      other.projectId == projectId &&
      setEquals(other.directories, directories);

  @override
  int get hashCode => Object.hash(projectId, directories.length);
}

/// The project contexts of one server: the open ones in their order, the
/// active one, the closed history (most recent first), the pinned sessions
/// of each open context and when each open context was last in use.
@immutable
final class ProjectWorkspace {
  const ProjectWorkspace({
    this.open = const [],
    this.active,
    this.closed = const [],
    this.pins = const {},
    this.shown = const {},
    this.checkouts = const {},
    this.closedCheckouts = const {},
  });
  static const empty = ProjectWorkspace();

  /// The open directories, in the order the user opened them.
  final List<String> open;
  final String? active;
  final List<String> closed;

  /// The pinned session storage keys of each open directory.
  final Map<String, Set<String>> pins;

  /// When each open directory was last shown, in milliseconds since the
  /// epoch on the device clock: stamped when the active context changes,
  /// the one left and the one shown. Only the drawer's order reads it
  /// (#534); a directory never stamped has no entry.
  final Map<String, int> shown;

  /// The worktrees known of each open directory.
  final Map<String, ProjectCheckouts> checkouts;

  /// Those of the closed ones, back when they are opened again: the server
  /// does not tell of a removed worktree.
  final Map<String, ProjectCheckouts> closedCheckouts;

  /// The open project [directory] belongs to: itself when open, else the one
  /// it is a worktree of, else itself.
  String homeOf(String directory) {
    if (open.contains(directory)) return directory;
    for (final MapEntry(:key, :value) in checkouts.entries) {
      if (value.directories.contains(directory)) return key;
    }
    return directory;
  }

  ProjectWorkspace _with({
    String? active,
    Map<String, Set<String>>? pins,
    Map<String, ProjectCheckouts>? checkouts,
    Map<String, ProjectCheckouts>? closedCheckouts,
  }) => ProjectWorkspace(
    open: open,
    active: active ?? this.active,
    closed: closed,
    pins: pins ?? this.pins,
    shown: shown,
    checkouts: checkouts ?? this.checkouts,
    closedCheckouts: closedCheckouts ?? this.closedCheckouts,
  );

  bool isPinned(String directory, String storageKey) =>
      pins[directory]?.contains(storageKey) ?? false;
}

/// Why a project change was not saved.
enum ProjectStoreResult {
  saved,

  /// The change was already in place.
  unchanged,

  /// The store was not read, or could not be.
  unavailable,

  /// A bound was reached; nothing is dropped to make room.
  capacity,

  /// The only open context of a server stays open.
  soleContext,

  /// The context is not open.
  notOpen,

  /// The write could not be acknowledged.
  failed,
}

typedef _Record = ({
  Map<String, Object?> raw,
  Map<String, ProjectWorkspace> servers,
  SessionListPreferences list,
});

/// The project contexts of every server and the session list preferences,
/// a local state the endpoint never sees.
///
/// Directories are the server's own strings. A state that could not be read
/// is never overwritten, so an unreadable record loses no open project or
/// pin; and a bound refuses the change instead of dropping a choice.
final class ProjectWorkspaceStore extends ChangeNotifier {
  ProjectWorkspaceStore({required V2MetadataStore store}) : _store = store;

  static const key = 'cw2.workspace.projects';
  static const _version = 1;
  static const maxServers = 64;
  static const maxOpen = 32;

  /// The closed history keeps its most recent entries.
  static const maxClosed = 64;
  static const maxPins = 512;

  /// The worktrees kept of one project; past it the oldest that the server no
  /// longer lists is forgotten first.
  static const maxCheckouts = 256;

  /// Kept past the bound until the server's list says which to forget.
  static const _checkoutSlack = 32;
  static const maxQueryChars = 256;
  static const _maxPathBytes = 4096;

  /// The latest stamp a [DateTime] can hold, in milliseconds (#534).
  static const maxShownMs = 8640000000000000;
  static const _clockSlackMs = Duration.millisecondsPerDay;

  final V2MetadataStore _store;
  final _executor = KeySerialExecutor();
  Map<String, Object?> _raw = {};

  /// What is stored as this tab last read or wrote it, and the same as this
  /// store writes it.
  Object? _text;
  String _payload = '';
  final _servers = <String, ProjectWorkspace>{};
  SessionListPreferences _list = const SessionListPreferences();
  bool _loaded = false;
  bool _unreadable = false;
  bool _persistenceError = false;
  bool _disposed = false;

  bool get loaded => _loaded;
  bool get unreadable => _unreadable;
  bool get hasPersistenceError => _persistenceError;
  SessionListPreferences get listPreferences => _list;

  /// The project contexts of [profile].
  ProjectWorkspace workspace(String profile) =>
      _servers[profile] ?? ProjectWorkspace.empty;

  Future<void> initialize() async {
    if (_loaded || _disposed) return;
    await _executor.run(key, () async {
      if (_loaded) return;
      try {
        _apply(await _store.read(key));
      } on Object {
        _reset(unreadable: true);
      }
      _loaded = true;
      _notify();
    });
  }

  /// Opens [directory] for [profile], or reopens it from the history, and
  /// makes it active unless [activate] is false. With [nowMs], a change of
  /// the active context stamps when the contexts were shown.
  Future<ProjectStoreResult> open(
    String profile,
    String directory, {
    bool activate = true,
    int? nowMs,
  }) => _change(profile, (state) {
    if (!_validPath(directory)) return ProjectStoreResult.unavailable;
    final opened = state.open.contains(directory);
    if (!opened && state.open.length >= maxOpen) {
      return ProjectStoreResult.capacity;
    }
    final open = opened ? state.open : [...state.open, directory];
    final active = activate || state.active == null ? directory : state.active;
    return ProjectWorkspace(
      open: open,
      active: active,
      closed: [...state.closed.where((d) => d != directory)],
      pins: state.pins,
      shown: _stamped(state, open, active, nowMs),
      checkouts: {
        ...state.checkouts,
        directory: ?state.closedCheckouts[directory],
      },
      closedCheckouts: Map.of(state.closedCheckouts)..remove(directory),
    );
  });

  /// Makes the open [directory] the active context of [profile]. With
  /// [nowMs], a change of the active context stamps when the contexts were
  /// shown.
  Future<ProjectStoreResult> activate(
    String profile,
    String directory, {
    int? nowMs,
  }) => _change(profile, (state) {
    if (!state.open.contains(directory)) return ProjectStoreResult.notOpen;
    return ProjectWorkspace(
      open: state.open,
      active: directory,
      closed: state.closed,
      pins: state.pins,
      shown: _stamped(state, state.open, directory, nowMs),
      checkouts: state.checkouts,
      closedCheckouts: state.closedCheckouts,
    );
  });

  /// The stamps after [active] replaces the state's active context: the
  /// context left keeps the moment it stopped being shown and [active]
  /// comes right after, both later than every stamp already kept, so a
  /// coarse or rewound clock never ties or inverts them. Without a usable
  /// clock, or when the active context does not change, the stamps stay as
  /// they are (only the open contexts keep theirs).
  ///
  /// When stamping, a stamp more than a day ahead of the clock is dropped
  /// rather than carried into every later stamp: it came from a clock that
  /// jumped ahead. A clock set back by more than a day drops the stamps the
  /// same way; they only order the drawer, which then follows replies until
  /// the projects are shown again (#534).
  static Map<String, int> _stamped(
    ProjectWorkspace state,
    List<String> open,
    String? active,
    int? nowMs,
  ) {
    final kept = {
      for (final MapEntry(:key, :value) in state.shown.entries)
        if (open.contains(key)) key: value,
    };
    if (nowMs == null ||
        nowMs < 0 ||
        active == null ||
        active == state.active) {
      return kept;
    }
    kept.removeWhere((_, value) => value > nowMs + _clockSlackMs);
    final latest = kept.values.fold<int>(-1, (a, b) => a > b ? a : b);
    final at = nowMs > latest ? nowMs : latest + 1;
    if (at + 1 > maxShownMs) return kept;
    final left = state.active;
    return {
      ...kept,
      if (left != null && open.contains(left)) left: at,
      active: at + 1,
    };
  }

  /// Closes [directory] and drops its pins in the same write. A closed
  /// active context hands over to the first remaining open one.
  Future<ProjectStoreResult> close(String profile, String directory) =>
      _change(profile, (state) {
        if (!state.open.contains(directory)) return ProjectStoreResult.notOpen;
        if (state.open.length == 1) return ProjectStoreResult.soleContext;
        final open = [...state.open.where((d) => d != directory)];
        final closed = [
          directory,
          ...state.closed.where((d) => d != directory),
        ].take(maxClosed).toList();
        return ProjectWorkspace(
          open: open,
          active: state.active == directory ? open.first : state.active,
          closed: closed,
          pins: Map.of(state.pins)..remove(directory),
          shown: Map.of(state.shown)..remove(directory),
          checkouts: Map.of(state.checkouts)..remove(directory),
          closedCheckouts: {
            for (final MapEntry(:key, :value) in state.closedCheckouts.entries)
              if (closed.contains(key)) key: value,
            directory: ?state.checkouts[directory],
          },
        );
      });

  /// Removes [directory] from the closed history until it is opened again.
  Future<ProjectStoreResult> forgetClosed(String profile, String directory) =>
      _change(profile, (state) {
        if (!state.closed.contains(directory)) {
          return ProjectStoreResult.unchanged;
        }
        return ProjectWorkspace(
          open: state.open,
          active: state.active,
          closed: [...state.closed.where((d) => d != directory)],
          pins: state.pins,
          shown: state.shown,
          checkouts: state.checkouts,
          closedCheckouts: Map.of(state.closedCheckouts)..remove(directory),
        );
      });

  /// Pins or unpins a session of the open [directory].
  Future<ProjectStoreResult> setPinned(
    String profile,
    String directory,
    String storageKey, {
    required bool pinned,
  }) => _change(profile, (state) {
    if (!state.open.contains(directory)) return ProjectStoreResult.notOpen;
    if (storageKey.isEmpty) return ProjectStoreResult.unavailable;
    final current = state.pins[directory] ?? const <String>{};
    if (current.contains(storageKey) == pinned) {
      return ProjectStoreResult.unchanged;
    }
    final total = state.pins.values.fold<int>(0, (sum, s) => sum + s.length);
    if (pinned && total >= maxPins) return ProjectStoreResult.capacity;
    final next = pinned
        ? {...current, storageKey}
        : ({...current}..remove(storageKey));
    final pins = Map.of(state.pins);
    if (next.isEmpty) {
      pins.remove(directory);
    } else {
      pins[directory] = next;
    }
    return state._with(pins: pins);
  });

  /// Takes the pin of a moved conversation from [from] to [to] (#677) in one
  /// write. Without a pin in [from] nothing changes; [to] must be open.
  Future<ProjectStoreResult> movePin(
    String profile,
    String from,
    String to,
    String storageKey,
  ) => _change(profile, (state) {
    if (from == to || !state.isPinned(from, storageKey)) {
      return ProjectStoreResult.unchanged;
    }
    if (!state.open.contains(to)) return ProjectStoreResult.notOpen;
    final left = {...state.pins[from]!}..remove(storageKey);
    final pins = Map.of(state.pins);
    if (left.isEmpty) {
      pins.remove(from);
    } else {
      pins[from] = left;
    }
    pins[to] = {...?pins[to], storageKey};
    return state._with(pins: pins);
  });

  /// Adds [directories] to the worktrees known of the open [origin] (#699).
  /// One stays known when the server no longer has it, and belongs to a single
  /// project: the one that knew it first, unless [move] says that this one is
  /// proven. With no room left the oldest is forgotten, one not in [listed]
  /// before any other.
  Future<ProjectStoreResult> addCheckouts(
    String profile,
    String origin,
    String projectId,
    Iterable<String> directories, {
    bool move = false,
    Set<String> listed = const {},
  }) => _change(profile, (state) {
    if (!state.open.contains(origin)) return ProjectStoreResult.notOpen;
    if (projectId.isEmpty) return ProjectStoreResult.unavailable;
    final known = state.checkouts[origin];
    final taken = {
      if (!move)
        for (final MapEntry(:key, :value) in state.checkouts.entries)
          if (key != origin) ...value.directories,
    };
    final next = {
      ...?known?.directories,
      for (final directory in directories)
        if (directory != origin &&
            _validPath(directory) &&
            !taken.contains(directory))
          directory,
    };
    final added = next.difference({...?known?.directories});
    final bound = listed.isEmpty ? maxCheckouts + _checkoutSlack : maxCheckouts;
    while (next.length > bound) {
      next.remove(
        next.firstWhere(
          (directory) =>
              !listed.contains(directory) && !added.contains(directory),
          orElse: () => next.first,
        ),
      );
    }
    final value = ProjectCheckouts(projectId: projectId, directories: next);
    if (next.isEmpty || value == known) return ProjectStoreResult.unchanged;
    // Each is of one project, open or closed.
    Map<String, ProjectCheckouts> others(Map<String, ProjectCheckouts> all) => {
      for (final MapEntry(:key, :value) in all.entries)
        if (key != origin)
          if (value.directories.difference(added) case final left
              when left.isNotEmpty)
            key: ProjectCheckouts(
              projectId: value.projectId,
              directories: left,
            ),
    };
    return state._with(
      checkouts: {...others(state.checkouts), origin: value},
      closedCheckouts: others(state.closedCheckouts),
    );
  });

  /// Saves what the session list shows.
  Future<ProjectStoreResult> setListPreferences(SessionListPreferences next) {
    if (next.query.length > maxQueryChars) {
      return Future.value(ProjectStoreResult.capacity);
    }
    return _write(() => next == _list ? null : (Map.of(_servers), next));
  }

  /// Forgets what is kept for a removed server.
  Future<ProjectStoreResult> forget(String profile) => _write(
    () => _servers.containsKey(profile)
        ? (Map.of(_servers)..remove(profile), _list)
        : null,
  );

  /// Applies [change] to the settled state of [profile]: it returns the next
  /// state, or the [ProjectStoreResult] that refuses the change.
  Future<ProjectStoreResult> _change(
    String profile,
    Object Function(ProjectWorkspace state) change,
  ) {
    if (profile.isEmpty) return Future.value(ProjectStoreResult.unavailable);
    ProjectStoreResult? refused;
    return _write(() {
      final state = workspace(profile);
      final next = change(state);
      if (next is ProjectStoreResult) {
        refused = next;
        return null;
      }
      if (!_servers.containsKey(profile) && _servers.length >= maxServers) {
        refused = ProjectStoreResult.capacity;
        return null;
      }
      return (Map.of(_servers)..[profile] = next as ProjectWorkspace, _list);
    }).then((result) => refused ?? result);
  }

  /// Serializes acknowledgment as well as writes, so an uncertain result
  /// cannot let the next mutation overwrite committed state from a stale
  /// cache.
  Future<ProjectStoreResult> _write(
    (Map<String, ProjectWorkspace>, SessionListPreferences)? Function() next,
  ) async {
    if (_disposed || !_loaded || _unreadable) {
      return ProjectStoreResult.unavailable;
    }
    var result = ProjectStoreResult.unavailable;
    await _executor.exclusive(key, () async {
      if (_disposed || !_loaded || _unreadable) return;
      bool merged;
      try {
        merged = _merge(await _store.read(key));
      } on Object {
        // Kept as it is, and so is what this tab shows.
        result = ProjectStoreResult.failed;
        _persistenceError = true;
        _notify();
        return;
      }
      // The change is computed here, after earlier writes settle.
      final state = next();
      final payload = state == null ? _payload : _encode(state.$1, state.$2);
      if (payload == _payload ||
          payload.length > V2MetadataStore.maxPreferenceChars) {
        result = payload == _payload
            ? ProjectStoreResult.unchanged
            : ProjectStoreResult.capacity;
        // Asked for here and stored by another tab already.
        if (state != null &&
            payload == _payload &&
            _encode(_servers, _list) != _payload) {
          _apply(_text);
          merged = true;
        }
        if (merged) _notify();
        return;
      }
      try {
        await _store.write(key, payload);
      } on Object {
        try {
          final actual = await _store.read(key);
          if (actual == payload) {
            _apply(actual);
            result = ProjectStoreResult.saved;
          } else {
            _merge(actual);
          }
        } on Object {
          _reset(unreadable: true);
        }
        if (result != ProjectStoreResult.saved) {
          result = ProjectStoreResult.failed;
        }
        _persistenceError = result != ProjectStoreResult.saved;
        _notify();
        return;
      }
      _apply(payload);
      _persistenceError = false;
      result = ProjectStoreResult.saved;
      _notify();
    });
    return result;
  }

  String _encode(
    Map<String, ProjectWorkspace> servers,
    SessionListPreferences list,
  ) {
    final previous = _raw['servers'];
    final rawServers = previous is Map<String, Object?> ? previous : const {};
    return jsonEncode({
      ..._raw,
      'v': _version,
      'list': {
        ...?(_raw['list'] as Map<String, Object?>?),
        'query': list.query,
      },
      'servers': {
        for (final MapEntry(key: profile, value: state) in servers.entries)
          profile: {
            ...?(rawServers[profile] as Map<String, Object?>?),
            'open': state.open,
            'active': state.active,
            'closed': state.closed,
            'pins': {
              for (final MapEntry(:key, :value) in state.pins.entries)
                key: value.toList(),
            },
            'shown': state.shown,
            for (final (name, all) in [
              ('checkouts', state.checkouts),
              ('closedCheckouts', state.closedCheckouts),
            ])
              name: {
                for (final MapEntry(:key, :value) in all.entries)
                  key: {
                    'project': value.projectId,
                    'dirs': value.directories.toList(),
                  },
              },
          },
      },
    });
  }

  void _reset({required bool unreadable}) {
    _raw = {};
    _servers.clear();
    _list = const SessionListPreferences();
    _unreadable = unreadable;
  }

  /// Takes what another tab stored since, true when there was something. The
  /// project and the search on screen here stay: for these the last tab to
  /// write wins (#788).
  bool _merge(Object? raw) {
    if (raw == _text) return false;
    final stored = _parse(raw);
    final active = {
      for (final MapEntry(:key, :value) in _servers.entries) key: value.active,
    };
    final list = _list;
    _take(raw, stored);
    for (final MapEntry(:key, :value) in active.entries) {
      final state = _servers[key];
      if (value != null && state != null && state.open.contains(value)) {
        _servers[key] = state._with(active: value);
      }
    }
    _list = list;
    return true;
  }

  void _apply(Object? raw) {
    try {
      _take(raw, _parse(raw));
    } on Object {
      _reset(unreadable: true);
    }
  }

  void _take(Object? raw, _Record stored) {
    _reset(unreadable: false);
    _raw = stored.raw;
    _servers.addAll(stored.servers);
    _list = stored.list;
    _text = raw;
    _payload = _encode(_servers, _list);
  }

  /// Throws for a record that is not this store's, or a newer version's.
  static _Record _parse(Object? raw) {
    if (raw == null) {
      return (raw: {}, servers: {}, list: const SessionListPreferences());
    }
    if (raw is! String || raw.isEmpty) throw const FormatException();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, Object?> || decoded['v'] != _version) {
      throw const FormatException();
    }
    final servers = decoded['servers'] ?? const <String, Object?>{};
    if (servers is! Map<String, Object?> ||
        servers.length > maxServers ||
        servers.containsKey('')) {
      throw const FormatException();
    }
    return (
      raw: decoded,
      servers: servers.map((key, value) => MapEntry(key, _workspace(value))),
      list: _preferences(decoded['list']),
    );
  }

  static SessionListPreferences _preferences(Object? value) {
    if (value == null) return const SessionListPreferences();
    if (value is! Map<String, Object?>) throw const FormatException();
    final query = value['query'] ?? '';
    if (query is! String || query.length > maxQueryChars) {
      throw const FormatException();
    }
    // Legacy filter/sort keys and unknown future keys are ignored.
    return SessionListPreferences(query: query);
  }

  static ProjectWorkspace _workspace(Object? value) {
    if (value is! Map<String, Object?>) throw const FormatException();
    final open = _paths(value['open'], maxOpen);
    final closed = _paths(value['closed'], maxClosed);
    final active = value['active'];
    if ((active != null && (active is! String || !open.contains(active))) ||
        (active == null && open.isNotEmpty) ||
        closed.any(open.contains)) {
      throw const FormatException();
    }
    final rawPins = value['pins'] ?? const <String, Object?>{};
    if (rawPins is! Map<String, Object?>) throw const FormatException();
    final pins = <String, Set<String>>{};
    var total = 0;
    for (final MapEntry(:key, :value) in rawPins.entries) {
      if (!open.contains(key) || value is! List || value.isEmpty) {
        throw const FormatException();
      }
      final keys = <String>{};
      for (final entry in value) {
        if (entry is! String || entry.isEmpty || !keys.add(entry)) {
          throw const FormatException();
        }
      }
      total += keys.length;
      pins[key] = keys;
    }
    if (total > maxPins) throw const FormatException();
    return ProjectWorkspace(
      open: List.unmodifiable(open),
      active: active as String?,
      closed: List.unmodifiable(closed),
      pins: Map.unmodifiable(pins),
      shown: Map.unmodifiable(_shown(value['shown'], open)),
      checkouts: Map.unmodifiable(_checkouts(value['checkouts'], open)),
      closedCheckouts: Map.unmodifiable(
        _checkouts(value['closedCheckouts'], closed),
      ),
    );
  }

  /// The shown stamps of the open directories. Unlike the pins, a bad entry
  /// (not an int, negative, past what a [DateTime] holds, or of a project
  /// not open) is dropped rather than making the record unreadable: they
  /// only order the drawer, and an older build that closes a project leaves
  /// its stamp behind.
  static Map<String, int> _shown(Object? value, List<String> open) {
    if (value is! Map<String, Object?>) return const {};
    return {
      for (final MapEntry(:key, :value) in value.entries)
        if (open.contains(key) &&
            value is int &&
            value >= 0 &&
            value <= maxShownMs)
          key: value,
    };
  }

  /// The worktrees of the directories [open]. A bad entry is dropped, as with
  /// the stamps: the server lists its worktrees again.
  static Map<String, ProjectCheckouts> _checkouts(
    Object? value,
    List<String> open,
  ) {
    if (value is! Map<String, Object?>) return const {};
    final taken = <String>{};
    final result = <String, ProjectCheckouts>{};
    for (final MapEntry(:key, :value) in value.entries) {
      if (value case {
        'project': final String project,
        'dirs': final List<Object?> dirs,
      } when open.contains(key) && project.isNotEmpty) {
        final kept = {
          for (final directory in dirs.take(maxCheckouts + _checkoutSlack))
            if (directory is String &&
                directory != key &&
                _validPath(directory) &&
                taken.add(directory))
              directory,
        };
        if (kept.isNotEmpty) {
          result[key] = ProjectCheckouts(
            projectId: project,
            directories: Set.unmodifiable(kept),
          );
        }
      }
    }
    return result;
  }

  static List<String> _paths(Object? value, int limit) {
    value ??= const <Object?>[];
    if (value is! List || value.length > limit) throw const FormatException();
    final paths = <String>[];
    for (final entry in value) {
      if (entry is! String || !_validPath(entry) || paths.contains(entry)) {
        throw const FormatException();
      }
      paths.add(entry);
    }
    return paths;
  }

  static bool _validPath(String path) =>
      path.isNotEmpty && utf8.encode(path).length <= _maxPathBytes;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
