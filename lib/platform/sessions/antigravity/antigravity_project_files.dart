import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_project_files.dart';
import '../sftp_file_download.dart';
import 'antigravity_files.dart';
import 'antigravity_servers.dart';
import 'antigravity_support.dart';
import 'antigravity_workspace_sftp.dart';

/// Read and guarded overwrite ports for one session project.
final class AntigravityProjectFiles
    implements ProjectFiles, ProjectFileWriter, ProjectFileExporter {
  AntigravityProjectFiles(
    this.project,
    this._usable,
    this._open, {
    String? configRoot,
    String? Function()? configRootOf,
  }) : _configRoot =
           configRootOf ?? (configRoot == null ? null : () => configRoot);

  AntigravityProjectFiles.forServer(
    AntigravityServer server,
    String root,
    bool Function() usable, {
    String? configRoot,
  }) : this(
         ProjectRef(server.harness.host, root),
         usable,
         () => openAntigravityWorkspaceSftp(server),
         configRoot: configRoot,
       );

  final ProjectRef project;
  final bool Function() _usable;
  final AntigravityWorkspaceSftpOpener _open;
  final String? Function()? _configRoot;
  String? _canonicalRoot;
  Future<void> _previousWrite = Future.value();

  static const maxWriteBytes = 8 * 1024 * 1024;
  static const _fileDeadline = Duration(minutes: 2);
  static const _invalid = ProjectFileException(ProjectFileFailure.invalid);
  static const _missing = ProjectFileException(ProjectFileFailure.notFound);
  static const _large = ProjectFileException(ProjectFileFailure.tooLarge);
  static const _stagingAgeSeconds = 300;
  static final _stagingName = RegExp(r'^\.codewalk-cmd_[0-9a-f]{32}$');

  @override
  String get root => project.canonicalDirectory;

  @override
  bool get canFind => true;

  Map<String, Capability> get fileCapabilities => {
    if (_usable())
      for (final key in const [FileCapabilities.write, FileCapabilities.export])
        key: Capability(
          support: const OpenValue.known(Support.native),
          verified: true,
        ),
  };

  static String? _relative(String path) {
    final name = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    if (name.contains('\u0000') ||
        name
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      return null;
    }
    return name;
  }

  static bool _isFile(AntigravityWorkspaceStat? stat) =>
      stat?.kind == AntigravityWorkspaceFileKind.file;

  static bool _isDir(AntigravityWorkspaceStat? stat) =>
      stat?.kind == AntigravityWorkspaceFileKind.directory;

  Future<String> _root(AntigravityWorkspaceSftp files) async {
    final clean = antigravityCleanAbsolute(root);
    if (clean == null) throw _invalid;
    final at = await files.canonical(clean);
    if (at == null || !_isDir(await files.lstat(at))) throw _missing;
    if (antigravityCleanAbsolute(at) != at) throw _invalid;
    if ((_canonicalRoot ??= at) != at) {
      throw const ProjectFileException(ProjectFileFailure.stale);
    }
    return at;
  }

  Future<String> _inside(
    AntigravityWorkspaceSftp files,
    String base,
    String path, {
    ProjectFileException outside = _invalid,
    Set<String> denied = const {},
  }) async {
    final real = await files.canonical(path);
    if (real == null) throw _missing;
    if (antigravityCleanAbsolute(real) != real ||
        !antigravityPathInside(base, real) ||
        _isDenied(denied, real)) {
      throw outside;
    }
    return real;
  }

  static String? _antigravityJsonSibling(String root) {
    if (root == '/.antigravity' || root.endsWith('/.antigravity')) {
      return '$root.json';
    }
    return null;
  }

  /// Absolute [raw] with `.` and `..` resolved lexically, or null when it is
  /// not an absolute path or carries NUL.
  static String? _cleanConfigRoot(String raw) {
    if (raw.isEmpty || !raw.startsWith('/') || raw.contains('\u0000')) {
      return null;
    }
    final parts = <String>[];
    for (final part in raw.split('/').skip(1)) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(part);
    }
    return parts.isEmpty ? '/' : '/${parts.join('/')}';
  }

  /// Canonical paths this project must never expose: CodeWalk's own
  /// Antigravity state directory on the server, when it exists. Nothing of the
  /// CLI's credentials lives there, so a missing directory hides nothing.
  Future<Set<String>> _denied(AntigravityWorkspaceSftp files) async {
    String? raw;
    try {
      raw = _configRoot?.call();
    } on FormatException {
      raw = null;
    }
    if (raw == null) return const <String>{};
    final cleaned = _cleanConfigRoot(raw);
    if (cleaned == null) return const <String>{};
    final canonical = await files.canonical(raw);
    if (canonical == null) return const <String>{};
    if (antigravityCleanAbsolute(canonical) != canonical) {
      throw const ProjectFileException(ProjectFileFailure.unavailable);
    }
    final roots = <String>{cleaned, canonical};
    final denied = <String>{...roots};
    for (final root in roots) {
      final sibling = _antigravityJsonSibling(root);
      if (sibling == null) continue;
      denied.add(sibling);
      final realSibling = await files.canonical(sibling);
      if (realSibling != null) denied.add(realSibling);
    }
    return denied;
  }

  static bool _isDenied(Set<String> denied, String real) {
    if (denied.isEmpty) return false;
    for (final path in denied) {
      if (real == path || antigravityPathInside(path, real)) return true;
    }
    return false;
  }

  static bool _isStagingName(String name) => _stagingName.hasMatch(name);

  static bool _isOldStaging(AntigravityWorkspaceStat stat) {
    final modified = stat.modifiedAt;
    if (modified == null) return false;
    return DateTime.now().millisecondsSinceEpoch ~/ 1000 - modified >=
        _stagingAgeSeconds;
  }

  Future<void> _reapStagingPath(
    AntigravityWorkspaceSftp files,
    String path,
  ) async {
    try {
      final stat = await files.lstat(path);
      if (stat?.kind != AntigravityWorkspaceFileKind.directory ||
          stat?.permissions != 0x1C0 ||
          await files.canonical(path) != path) {
        return;
      }
      final entries = <({String name, AntigravityWorkspaceStat stat})>[];
      await for (final entry in files.entries(path)) {
        if (entry.name == '.' || entry.name == '..') continue;
        entries.add(entry);
      }
      if (entries.length > 1) return;
      if (entries.length == 1) {
        final only = entries.single;
        if (only.name != 'edit' ||
            only.stat.kind != AntigravityWorkspaceFileKind.file) {
          return;
        }
        await files
            .removeFile(antigravityWorkspaceChild(path, 'edit'))
            .onError((_, _) {});
      }
      await files.removeDirectory(path).onError((_, _) {});
    } on Object {
      // A staging directory that cannot be listed or removed is left alone.
    }
  }

  Future<void> _reapStagingIn(
    AntigravityWorkspaceSftp files,
    String directory,
  ) async {
    final stale = <String>[];
    try {
      await for (final child in files.entries(directory)) {
        if (!_isStagingName(child.name)) continue;
        if (_isOldStaging(child.stat)) {
          stale.add(antigravityWorkspaceChild(directory, child.name));
        }
      }
    } on Object {
      return;
    }
    for (final path in stale) {
      await _reapStagingPath(files, path);
    }
  }

  FileEntry _entry(String path, AntigravityWorkspaceStat stat) => FileEntry(
    ref: FileRef(project: project, path: path),
    kind: OpenValue.known(_isDir(stat) ? FileKind.directory : FileKind.file),
  );

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) =>
      _read((job, files) async {
        final name = path == null ? null : _relative(path);
        if (path != null && name == null) throw _invalid;
        final base = await _root(files);
        final denied = await _denied(files);
        if (_isDenied(denied, base)) throw _invalid;
        final directory = name == null
            ? base
            : await _inside(
                files,
                base,
                antigravityWorkspaceChild(base, name),
                denied: denied,
              );
        if (!_isDir(await files.lstat(directory))) throw _missing;
        final entries = <FileEntry>[];
        await for (final entry in files.entries(directory)) {
          job.check();
          if (!_validName(entry.name)) continue;
          if (name == null && entry.name == '.git') continue;
          final child = antigravityWorkspaceChild(directory, entry.name);
          if (_isStagingName(entry.name)) continue;
          var stat = entry.stat;
          if (stat.kind == AntigravityWorkspaceFileKind.link) {
            final real = await files.canonical(child);
            if (real == null ||
                !antigravityPathInside(base, real) ||
                _isDenied(denied, real)) {
              continue;
            }
            final target = await files.lstat(real);
            if (target == null) continue;
            stat = target;
          } else if (_isDenied(denied, child)) {
            continue;
          }
          if (_isFile(stat) || _isDir(stat)) {
            entries.add(
              _entry(name == null ? entry.name : '$name/${entry.name}', stat),
            );
          }
        }
        return entries;
      });

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _search(query, limit: 200, mentions: false);

  ProjectFileRead<List<FileEntry>> findMentions(
    String query, {
    required int limit,
  }) => _search(query, limit: limit.clamp(0, 200), mentions: true);

  static bool _validName(String name) =>
      !name.contains('/') && _relative(name) != null;

  static const _largeTrees = {
    '.git',
    '.dart_tool',
    '.venv',
    'build',
    'dist',
    'node_modules',
    'target',
  };
  static final _binaryExtension = RegExp(
    r'\.(?:7z|a|apk|bin|class|dll|exe|gif|gz|ico|jpe?g|mp[34]|o|pdf|png|so|wav|webp|zip)$',
    caseSensitive: false,
  );
  static final _mentionControl = RegExp(r'[\x00-\x1f\x7f]');

  ProjectFileRead<List<FileEntry>> _search(
    String query, {
    required int limit,
    required bool mentions,
  }) => _read((job, files) async {
    if (limit == 0) return const [];
    final base = await _root(files);
    final denied = await _denied(files);
    if (_isDenied(denied, base)) throw _invalid;
    final needle = query.trim().toLowerCase();
    final queue = Queue<({String relative, int depth})>()
      ..add((relative: '', depth: 0));
    final found = <({FileEntry entry, int rank})>[];
    var scanned = 0;
    var directories = 0;
    while (queue.isNotEmpty && scanned < 4000 && directories++ < 128) {
      job.check();
      final current = queue.removeFirst();
      final relative = current.relative;
      final directory = relative.isEmpty
          ? base
          : antigravityWorkspaceChild(base, relative);
      // Search skips directories replaced by links during the walk.
      if (relative.isNotEmpty &&
          await files.canonical(directory) != directory) {
        continue;
      }
      try {
        await for (final child in files.entries(directory)) {
          job.check();
          if (++scanned > 4000) break;
          final name = child.name;
          if (!_validName(name) || name == '.git') continue;
          final childPath = antigravityWorkspaceChild(directory, name);
          if (_isStagingName(name)) continue;
          final stat = child.stat;
          final isDirectory = _isDir(stat);
          if (!isDirectory && !_isFile(stat)) {
            continue; // Never walk or suggest links.
          }
          if (_isDenied(denied, childPath)) continue;
          final path = relative.isEmpty ? name : '$relative/$name';
          if (mentions &&
              (_mentionControl.hasMatch(path) ||
                  (isDirectory
                      ? _largeTrees.contains(name)
                      : (stat.size ?? 0) > maxWriteBytes ||
                            _binaryExtension.hasMatch(name)))) {
            continue;
          }
          // A large tree is found by its name but not walked: its files
          // would spend the whole budget.
          if (isDirectory &&
              needle.isNotEmpty &&
              current.depth < 8 &&
              !_largeTrees.contains(name)) {
            queue.add((relative: path, depth: current.depth + 1));
          }
          final lowerName = name.toLowerCase();
          final lowerPath = path.toLowerCase();
          final rank = switch ((lowerName, lowerPath)) {
            (final n, _) when n == needle => 0,
            (final n, _) when n.startsWith(needle) => 1,
            (_, final p) when p.startsWith(needle) => 2,
            (final n, _) when n.contains(needle) => 3,
            (_, final p) when p.contains(needle) => 4,
            _ => null,
          };
          if (rank != null) found.add((entry: _entry(path, stat), rank: rank));
        }
      } on AntigravityWorkspaceSftpException catch (error) {
        if (relative.isEmpty ||
            error.failure == AntigravityWorkspaceSftpFailure.unavailable) {
          rethrow;
        }
        // A subtree might be unreadable or vanish while the search is running.
      }
    }
    found.sort((a, b) {
      final rank = a.rank.compareTo(b.rank);
      return rank != 0 ? rank : a.entry.ref.path.compareTo(b.entry.ref.path);
    });
    return [for (final match in found.take(limit)) match.entry];
  });

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _read((job, files) async {
    if (maxBytes < 0 || maxBytes >= 0x7FFFFFFFFFFFFFFF) throw _invalid;
    final (at, stat) = await _locate(files, path);
    job.check();
    return ProjectFileBytes(bytes: await _bounded(files, at, stat, maxBytes));
  });

  /// The file at [path], inside the project and none of the denied ones.
  Future<(String, AntigravityWorkspaceStat)> _locate(
    AntigravityWorkspaceSftp files,
    String path,
  ) async {
    final name = _relative(path);
    if (name == null) throw _invalid;
    final base = await _root(files);
    final denied = await _denied(files);
    if (_isDenied(denied, base)) throw _invalid;
    final at = await _inside(
      files,
      base,
      antigravityWorkspaceChild(base, name),
      denied: denied,
    );
    final stat = await files.lstat(at);
    if (!_isFile(stat)) throw _missing;
    return (at, stat!);
  }

  @override
  int? get maxExportBytes => null;

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) => SftpFileDownload(
    maxBytes: maxBytes,
    usable: _usable,
    open: _open,
    locate: (files) async {
      final (at, stat) = await _locate(files, path);
      return (path: at, size: stat.size);
    },
    read: (files, at) => files.openRead(at, limit: maxBytes + 1),
    close: (files) => files.close(),
    failure: (error) => _failure(error, false) as ProjectFileException,
  );

  Future<Uint8List> _bounded(
    AntigravityWorkspaceSftp files,
    String at,
    AntigravityWorkspaceStat stat,
    int maxBytes,
  ) async {
    if ((stat.size ?? 0) > maxBytes) {
      throw ProjectFileException(ProjectFileFailure.tooLarge, size: stat.size);
    }
    final bytes = await files.read(at, limit: maxBytes + 1);
    if (bytes.length > maxBytes) throw _large;
    return bytes;
  }

  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) {
    const invalid = ProjectFileWriteException(ProjectFileWriteFailure.invalid);
    const untrusted = ProjectFileWriteException(
      ProjectFileWriteFailure.untrusted,
    );
    const conflict = ProjectFileWriteException(
      ProjectFileWriteFailure.conflict,
    );
    final payload = bytes.length <= maxWriteBytes
        ? Uint8List.fromList(bytes)
        : null;
    final baseline =
        expectedBaseline == null || expectedBaseline.length > maxWriteBytes
        ? null
        : Uint8List.fromList(expectedBaseline);
    final previous = _previousWrite;
    final operation = _job((job, files) async {
      await previous;
      job.check();
      final name = _relative(path);
      if (name == null) throw invalid;
      if (payload == null) throw _large;
      final base = await _root(files);
      final denied = await _denied(files);
      if (_isDenied(denied, base)) throw invalid;
      final slash = name.lastIndexOf('/');
      Future<(String, AntigravityWorkspaceStat)> resolve() async {
        const outside = ProjectFileException(ProjectFileFailure.unauthorized);
        final parent = slash < 0
            ? base
            : await _inside(
                files,
                base,
                antigravityWorkspaceChild(base, name.substring(0, slash)),
                outside: outside,
                denied: denied,
              );
        final requested = antigravityWorkspaceChild(
          parent,
          name.substring(slash + 1),
        );
        final original = await files.lstat(requested);
        if (original?.kind == AntigravityWorkspaceFileKind.link) {
          throw untrusted;
        }
        if (original == null) throw _missing;
        if (!_isFile(original) || original.permissions == null) throw invalid;
        final at = await _inside(
          files,
          base,
          requested,
          outside: outside,
          denied: denied,
        );
        if (at != requested || original.permissions! > 0x1FF) throw untrusted;
        return (at, original);
      }

      final (at, stat) = await resolve();
      final now = await _bounded(files, at, stat, maxWriteBytes);
      if (listEquals(now, payload)) {
        return ProjectFileWriteReceipt(reconciled: true, bytes: payload);
      }
      if (!forceOverwrite &&
          expectedBaseline != null &&
          !listEquals(now, baseline)) {
        throw conflict;
      }
      final parent = at.substring(0, at.lastIndexOf('/'));
      await _reapStagingIn(files, parent);
      final staging = '$parent/.codewalk-${mintCommandId().value}';
      final temp = '$staging/edit';
      job.check();
      await files.checkWritable(at);
      await files.mkdirPrivate(staging);
      var moved = false;
      try {
        final stage = await files.lstat(staging);
        if (!_isDir(stage) ||
            stage?.permissions != 0x1C0 ||
            await files.canonical(staging) != staging) {
          throw untrusted;
        }
        await files.createFile(temp, payload, mode: stat.permissions!);
        final (latestPath, latestStat) = await resolve();
        if (latestPath != at ||
            latestStat.permissions != stat.permissions ||
            !listEquals(
              await _bounded(files, at, latestStat, maxWriteBytes),
              now,
            )) {
          throw conflict;
        }
        job.commit();
        await files.rename(temp, at);
        moved = true;
        final (writtenPath, writtenStat) = await resolve();
        if (writtenPath != at ||
            !listEquals(
              await _bounded(files, at, writtenStat, maxWriteBytes),
              payload,
            )) {
          throw conflict;
        }
        return ProjectFileWriteReceipt(reconciled: false, bytes: payload);
      } finally {
        if (!moved) await files.removeFile(temp).onError((_, _) {});
        await files.removeDirectory(staging).onError((_, _) {});
      }
    }, write: true);
    _previousWrite = operation.settled;
    return _Write(operation);
  }

  _FileJob<T> _read<T>(
    Future<T> Function(_FileJob<T>, AntigravityWorkspaceSftp) run,
  ) => _job(run, write: false);

  _FileJob<T> _job<T>(
    Future<T> Function(_FileJob<T>, AntigravityWorkspaceSftp) run, {
    required bool write,
  }) => _FileJob(_usable, _open, run, write: write);

  static Object _failure(Object error, bool write) {
    if (error is ProjectFileWriteException) return error;
    if (!write && error is ProjectFileException) return error;
    if (write &&
        error is AntigravityWorkspaceSftpException &&
        error.failure == AntigravityWorkspaceSftpFailure.denied) {
      return const ProjectFileWriteException(
        ProjectFileWriteFailure.unauthorized,
      );
    }
    final failure = switch (error) {
      ProjectFileException(:final failure) => failure,
      AntigravityWorkspaceSftpException(:final failure) => switch (failure) {
        AntigravityWorkspaceSftpFailure.missing => ProjectFileFailure.notFound,
        AntigravityWorkspaceSftpFailure.denied =>
          ProjectFileFailure.unavailable,
        AntigravityWorkspaceSftpFailure.unavailable =>
          ProjectFileFailure.unavailable,
      },
      _ => switch (antigravityFailureKind(error, null)) {
        AntigravityFailureKind.notFound => ProjectFileFailure.notFound,
        AntigravityFailureKind.timeout => ProjectFileFailure.timeout,
        AntigravityFailureKind.incompatibleResponse =>
          ProjectFileFailure.incompatible,
        _ => ProjectFileFailure.unavailable,
      },
    };
    if (!write) return ProjectFileException(failure);
    return ProjectFileWriteException(switch (failure) {
      ProjectFileFailure.invalid => ProjectFileWriteFailure.invalid,
      ProjectFileFailure.notFound => ProjectFileWriteFailure.notFound,
      ProjectFileFailure.tooLarge => ProjectFileWriteFailure.tooLarge,
      ProjectFileFailure.unauthorized => ProjectFileWriteFailure.untrusted,
      ProjectFileFailure.rateLimited => ProjectFileWriteFailure.rateLimited,
      ProjectFileFailure.unavailable => ProjectFileWriteFailure.unavailable,
      ProjectFileFailure.timeout => ProjectFileWriteFailure.timeout,
      ProjectFileFailure.cancelled => ProjectFileWriteFailure.cancelled,
      ProjectFileFailure.stale => ProjectFileWriteFailure.stale,
      ProjectFileFailure.unknownSize ||
      ProjectFileFailure.incompatible => ProjectFileWriteFailure.incompatible,
    });
  }
}

final class _Write implements ProjectFileWriteOperation {
  _Write(this._job);
  final _FileJob<ProjectFileWriteReceipt> _job;

  @override
  Future<ProjectFileWriteReceipt> get result => _job.result;

  @override
  void cancel() => _job.cancel();
}

final class _FileJob<T> implements ProjectFileRead<T> {
  _FileJob(
    this._usable,
    AntigravityWorkspaceSftpOpener open,
    Future<T> Function(_FileJob<T>, AntigravityWorkspaceSftp) run, {
    required this.write,
  }) {
    final deadline = Timer(AntigravityProjectFiles._fileDeadline, () {
      _abort(ProjectFileFailure.timeout);
    });
    unawaited(() async {
      try {
        check();
        final files = _files = await open();
        check();
        final value = await run(this, files);
        if (!_committed) check();
        if (!_done.isCompleted) _done.complete(value);
      } on Object catch (error, stack) {
        if (!_done.isCompleted) {
          _done.completeError(
            AntigravityProjectFiles._failure(error, write),
            stack,
          );
        }
      } finally {
        deadline.cancel();
        try {
          await _close();
        } finally {
          _settled.complete();
        }
      }
    }());
  }

  final bool Function() _usable;
  final bool write;
  final _done = Completer<T>();
  final _settled = Completer<void>();
  AntigravityWorkspaceSftp? _files;
  ProjectFileFailure? _aborted;
  bool _committed = false;

  @override
  Future<T> get result => _done.future;
  Future<void> get settled => _settled.future;

  void check() {
    if (_aborted case final reason?) throw ProjectFileException(reason);
    if (!_usable()) throw const ProjectFileException(ProjectFileFailure.stale);
  }

  void commit() {
    check();
    _committed = true;
  }

  @override
  void cancel() {
    if (!_committed) _abort(ProjectFileFailure.cancelled);
  }

  void _abort(ProjectFileFailure failure) {
    if (_done.isCompleted) return;
    _aborted = failure;
    _done.completeError(
      AntigravityProjectFiles._failure(ProjectFileException(failure), write),
    );
    // For a write still staging, let its finally block remove the temp file.
    if (!write || _committed || failure == ProjectFileFailure.timeout) {
      unawaited(_close());
    }
  }

  Future<void> _close() async {
    final files = _files;
    _files = null;
    await files?.close();
  }
}
