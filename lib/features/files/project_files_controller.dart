import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/server_path.dart';
import '../../shared/sessions/session_project_files.dart';
import 'project_file_text.dart';

/// One folder of the tree: its children once read, or why they are not.
final class ProjectFolder {
  const ProjectFolder({this.loading = false, this.entries, this.failure});
  final bool loading;
  final List<FileEntry>? entries;
  final ProjectFileFailure? failure;
}

/// The file shown in the viewer.
final class ProjectFileView {
  const ProjectFileView({
    required this.path,
    this.loading = false,
    this.text,
    this.failure,
  });
  final String path;
  final bool loading;
  final ProjectFileText? text;
  final ProjectFileFailure? failure;
}

/// The read-only browser of one session's project files (#289): a lazy tree,
/// Quick Open by name and one file shown at a time. Every read it starts is
/// cancelled when a newer one replaces it or the browser closes.
class ProjectFilesController extends ChangeNotifier {
  ProjectFilesController(
    this.files, {
    this.searchDelay = const Duration(milliseconds: 250),
    Iterable<String> expanded = const [],
  }) {
    _expanded.addAll(expanded);
  }

  final ProjectFiles files;
  final Duration searchDelay;

  /// Whether the project lives on Windows, where `\` also separates names.
  late final bool windows = !files.root.startsWith('/');

  final _folders = <String?, ProjectFolder>{};
  final _expanded = <String>{};
  final _folderReads = <String?, ProjectFileRead<List<FileEntry>>>{};
  bool _disposed = false;

  /// The folder at [path] (the root when null), unread until opened.
  ProjectFolder folder(String? path) =>
      _folders[_key(path)] ?? const ProjectFolder();
  bool expanded(String path) => _expanded.contains(_key(path));

  /// Every open folder, also inside a closed one, but those that are gone.
  List<String> get openFolders => [
    for (final folder in _expanded)
      if (_folders[folder]?.failure != ProjectFileFailure.notFound) folder,
  ];

  /// One spelling per folder: `/` between names, no trailing separator.
  String? _key(String? path) {
    if (path == null) return null;
    final value = windows ? path.replaceAll(r'\', '/') : path;
    return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
  }

  /// Reads the root once.
  void start() {
    if (_folders.containsKey(null)) return;
    _load(null);
  }

  /// Opens or closes [path]; its children are read the first time.
  void toggle(String path) {
    final key = _key(path)!;
    if (_expanded.remove(key)) {
      // Closed before a refresh read it again: read it when it next opens.
      if (_stale.remove(key)) _forget(key);
    } else {
      _expanded.add(key);
      final known = _folders[key];
      if (known == null || known.failure != null) _load(key);
    }
    _notify();
  }

  /// Whether a folder is being read.
  bool get reading => _folderReads.isNotEmpty;

  /// Reads [path] (the root when null) again after a failure.
  void retry(String? path) => _load(_key(path));

  void _load(String? key) {
    _folderReads.remove(key)?.cancel();
    _stale.remove(key);
    final read = files.list(path: key);
    _folderReads[key] = read;
    // A folder read again keeps its rows on screen until the answer.
    _folders[key] = ProjectFolder(
      loading: true,
      entries: _folders[key]?.entries,
    );
    _notify();
    unawaited(
      read.result.then(
        (entries) {
          if (!identical(_folderReads[key], read) || _disposed) return;
          _folderReads.remove(key);
          _folders[key] = ProjectFolder(entries: _sorted(entries));
          _respellReveal(key, entries);
          _notify();
          _readOpenFolder();
        },
        onError: (Object error) {
          if (!identical(_folderReads[key], read) || _disposed) return;
          _folderReads.remove(key);
          _folders[key] = ProjectFolder(failure: _failure(error));
          _notify();
          // A failed folder waits for Retry; the other open ones go on.
          _readOpenFolder();
        },
      ),
    );
  }

  /// Folders first, then files, each by name as the server spelled it.
  List<FileEntry> _sorted(List<FileEntry> entries) {
    int rank(FileEntry e) => e.kind.known == FileKind.directory ? 0 : 1;
    String name(FileEntry e) =>
        projectFileName(e.ref.path, windows: windows).toLowerCase();
    return [...entries]..sort((a, b) {
      final byKind = rank(a) - rank(b);
      return byKind != 0 ? byKind : name(a).compareTo(name(b));
    });
  }

  /// The most folders above a file that [reveal] opens the tree for.
  static const maxRevealDepth = 64;

  String? _revealed;
  bool _revealedFile = false;

  /// Whether [path] is the folder last shown from Quick Open, or the file
  /// last opened from outside the list.
  bool revealed(String path) {
    final revealed = _revealed;
    if (revealed == null) return false;
    final key = _key(path)!;
    // A Windows link may still wait for the listed letter case.
    return windows
        ? key.toLowerCase() == revealed.toLowerCase()
        : key == revealed;
  }

  /// Whether the revealed path is a file opened from outside the list.
  bool get revealedIsFile => _revealedFile;

  /// Whether [path] (the root when null) is on the way to that folder.
  bool onRevealPath(String? path) {
    final target = _revealed;
    final key = _key(path);
    return target != null &&
        (key == null || target == key || target.startsWith('$key/'));
  }

  /// Shows the folder at [path] in the tree, opened with every folder above
  /// it, and leaves Quick Open. A [file] opened from outside the list (#587)
  /// opens only the folders above it.
  void reveal(String path, {bool file = false}) {
    final key = _key(path)!;
    final names = key.split('/');
    // A link can name a path of any depth; a file under more folders than
    // any real tree has is opened without being shown in the list. A folder
    // comes from a listing, so it has no such limit.
    if (file && names.length - 1 > maxRevealDepth) return;
    _revealed = key;
    _revealedFile = file;
    final folders = [
      for (var i = 1; i <= names.length - (file ? 1 : 0); i++)
        names.take(i).join('/'),
    ];
    _expanded.addAll(folders);
    _clearSearch();
    _notify();
    // A reveal asked for while the root is being listed, or after it
    // failed, waits for it: the root's read then reads the way down (see
    // _readOpenFolder).
    final root = _folders[null];
    if (root != null && root.entries == null) return;
    // The first folder on the way not read yet; each read then reads the
    // next one, one listing at a time.
    for (final folder in folders) {
      final known = _folders[folder];
      if (known == null || known.failure != null) return _load(folder);
      if (known.loading) return;
    }
  }

  /// On Windows a link may spell a path in another case than the server
  /// lists it. As each folder on the way is listed, the reveal takes the
  /// listed spelling of its next name, so the folders open and the row is
  /// marked whatever the link's case (#587).
  void _respellReveal(String? parent, List<FileEntry> entries) {
    final revealed = _revealed;
    if (!windows || revealed == null) return;
    final prefix = parent == null ? '' : '$parent/';
    if (!revealed.startsWith(prefix)) return;
    final rest = revealed.substring(prefix.length);
    final cut = rest.indexOf('/');
    final asked = '$prefix${cut < 0 ? rest : rest.substring(0, cut)}';
    String? listed;
    for (final entry in entries) {
      final key = _key(entry.ref.path)!;
      if (key == asked) return;
      if (key.toLowerCase() == asked.toLowerCase()) listed ??= key;
    }
    if (listed == null) return;
    final spelled = listed;
    String respell(String path) => path == asked || path.startsWith('$asked/')
        ? '$spelled${path.substring(asked.length)}'
        : path;
    _revealed = respell(revealed);
    final expanded = _expanded.map(respell).toList();
    _expanded
      ..clear()
      ..addAll(expanded);
  }

  /// Reads again the root and every open folder already read, keeping what
  /// is open: files the agent created, renamed or deleted show up.
  /// The rows already shown stay until each answer arrives, the reads go
  /// one at a time from the root, and a closed folder is read again only
  /// when it is opened. The results on screen are searched again.
  void refresh() {
    final query = _query;
    if (query.isNotEmpty) {
      _query = '';
      search(query);
    }
    final closed = {
      ..._folders.keys,
      ..._folderReads.keys,
    }.whereType<String>().where((key) => !_expanded.contains(key)).toList();
    closed.forEach(_forget);
    _stale
      ..clear()
      ..addAll([
        for (final folder in _expanded)
          if (_folders.containsKey(folder)) folder,
      ]);
    _load(null);
  }

  /// Open folders a refresh still has to read again.
  final _stale = <String>{};

  /// Drops what is known of a closed folder, and its read, so it is read
  /// again when it opens.
  void _forget(String key) {
    _folderReads.remove(key)?.cancel();
    _folders.remove(key);
  }

  /// Drops the mark of a file revealed from outside once another file is
  /// opened from the list, so one file row stays marked.
  void forgetRevealedFile() {
    if (!_revealedFile) return;
    _revealed = null;
    _revealedFile = false;
    _notify();
  }

  /// Reads an open folder never read whose parent was read, those on the
  /// way to the folder last revealed first, so the folders opened from
  /// Quick Open, or below a retried one, fill in one listing at a time.
  void _readOpenFolder() {
    String? next;
    for (final folder in _expanded) {
      if (_folders.containsKey(folder)) continue;
      final cut = folder.lastIndexOf('/');
      final parent = cut < 0 ? null : folder.substring(0, cut);
      if (_folders[parent]?.entries == null) continue;
      if (onRevealPath(folder)) return _load(folder);
      next ??= folder;
    }
    // Then the open folders a refresh reads again, below a folder read.
    if (next == null) {
      _stale.removeWhere((folder) => !_expanded.contains(folder));
      for (final folder in _stale) {
        final cut = folder.lastIndexOf('/');
        final parent = cut < 0 ? null : folder.substring(0, cut);
        if (_folderReads.containsKey(folder) ||
            _folders[parent]?.entries == null ||
            _folders[parent]!.loading) {
          continue;
        }
        next = folder;
        break;
      }
    }
    if (next != null) _load(next);
  }

  // --- Quick Open ---

  String _query = '';
  String get query => _query;
  List<FileEntry>? _results;
  List<FileEntry>? get results => _results;
  bool _searching = false;
  bool get searching => _searching;
  ProjectFileFailure? _searchFailure;
  ProjectFileFailure? get searchFailure => _searchFailure;
  Timer? _searchTimer;
  ProjectFileRead<List<FileEntry>>? _search;

  /// Searches names for [value] after a short pause; an empty query shows
  /// the tree again.
  void search(String value) {
    final query = value.trim();
    if (query == _query) return;
    _clearSearch();
    _query = query;
    if (query.isEmpty || !files.canFind) {
      _notify();
      return;
    }
    _searching = true;
    _notify();
    _searchTimer = Timer(searchDelay, () {
      final read = _search = files.find(query);
      unawaited(
        read.result.then(
          (entries) {
            if (!identical(_search, read) || _disposed) return;
            _search = null;
            _searching = false;
            _results = entries;
            _notify();
          },
          onError: (Object error) {
            if (!identical(_search, read) || _disposed) return;
            _search = null;
            _searching = false;
            _results = null;
            _searchFailure = _failure(error);
            _notify();
          },
        ),
      );
    });
  }

  void _clearSearch() {
    _searchTimer?.cancel();
    _search?.cancel();
    _search = null;
    _query = '';
    _results = null;
    _searching = false;
    _searchFailure = null;
  }

  // --- Viewer ---

  ProjectFileView? _file;
  ProjectFileView? get file => _file;
  ProjectFileRead<ProjectFileBytes>? _fileRead;

  /// Shows the file at [path], read again each time it opens.
  void open(String path) {
    _fileRead?.cancel();
    final read = _fileRead = files.read(
      path,
      maxBytes: ProjectFileText.maxBytes,
    );
    _file = ProjectFileView(path: path, loading: true);
    _notify();
    unawaited(
      read.result.then(
        (bytes) {
          if (!identical(_fileRead, read) || _disposed) return;
          _fileRead = null;
          _file = ProjectFileView(
            path: path,
            text: ProjectFileText.decode(
              projectFileName(path, windows: windows),
              bytes.bytes,
            ),
          );
          _notify();
        },
        onError: (Object error) {
          if (!identical(_fileRead, read) || _disposed) return;
          _fileRead = null;
          _file = ProjectFileView(path: path, failure: _failure(error));
          _notify();
        },
      ),
    );
  }

  /// Leaves the viewer, back to the tree or the results.
  void closeFile() {
    _fileRead?.cancel();
    _fileRead = null;
    _file = null;
    _notify();
  }

  static ProjectFileFailure _failure(Object error) =>
      error is ProjectFileException
      ? error.failure
      : ProjectFileFailure.unavailable;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Drops every read and the pending search; what was read stays.
  void halt() {
    _searchTimer?.cancel();
    _search?.cancel();
    _search = null;
    _fileRead?.cancel();
    _fileRead = null;
    for (final read in _folderReads.values) {
      read.cancel();
    }
    _folderReads.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    halt();
    super.dispose();
  }
}

/// The path on the server of the project file or folder at [path], spelled as
/// its [root] is and without a folder's trailing separator.
String projectServerPath(String root, String path) {
  // On POSIX `\` is part of a name.
  if (!root.startsWith('/')) return resolveServerPath(root, path);
  final base = root.endsWith('/') ? root : '$root/';
  return path.endsWith('/')
      ? '$base${path.substring(0, path.length - 1)}'
      : '$base$path';
}

/// The last name of a project path, without a folder's trailing separator;
/// `\` separates names only in a project on Windows.
String projectFileName(String path, {bool windows = false}) {
  final value = windows ? path.replaceAll(r'\', '/') : path;
  final trimmed = value.endsWith('/')
      ? value.substring(0, value.length - 1)
      : value;
  return trimmed.split('/').last;
}
