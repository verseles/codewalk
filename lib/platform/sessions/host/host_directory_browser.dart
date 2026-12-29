import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_catalog_source.dart';
import 'host_files.dart';

/// Finds a project directory on the machine of a harness that has no such
/// command: the reads of `SessionCatalogSource` about places, not sessions.
final class HostDirectoryBrowser {
  const HostDirectoryBrowser({
    required this.harness,
    required this.open,
    required this.guard,
  });

  final HarnessRef harness;

  /// Opens the files of the machine, once it answers.
  final Future<HostPickerFiles> Function() open;

  /// Runs a read and turns its failure into a `SessionCatalogException`.
  final Future<T> Function<T>(Future<T> Function() run) guard;

  SessionCatalogRead<ProjectRef> location({
    String? directory,
  }) => HostJob(() async {
    return guard(() async {
      final files = await open();
      try {
        if (directory != null) {
          final clean = hostCleanAbsolute(directory);
          if (clean == null) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          final real = await files.canonical(clean);
          if (real == null || await files.isDirectory(real) != true) {
            throw const SessionCatalogException(SessionCatalogFailure.notFound);
          }
          return ProjectRef(harness.host, clean);
        }
        final home = await files.home();
        final clean = home == null ? null : hostCleanAbsolute(home);
        if (clean == null) {
          throw const SessionCatalogException(SessionCatalogFailure.notFound);
        }
        return ProjectRef(harness.host, clean);
      } finally {
        await files.close();
      }
    });
  });

  SessionCatalogRead<List<FileEntry>> listDirectory(
    String directory, {
    String? path,
  }) => HostJob(() async {
    return guard(() async {
      final base = hostCleanAbsolute(directory);
      if (base == null) {
        throw const SessionCatalogException(SessionCatalogFailure.notFound);
      }
      final files = await open();
      try {
        return await _listDirectory(files, base, path);
      } finally {
        await files.close();
      }
    });
  });

  Future<List<FileEntry>> _listDirectory(
    HostPickerFiles files,
    String base,
    String? path,
  ) async {
    final realBase = await files.canonical(base);
    if (realBase == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final target = _resolveBrowse(base, path);
    if (target == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final realAt = await files.canonical(target.at);
    if (realAt == null ||
        (!target.absolute && !hostPathInside(realBase, realAt)) ||
        await files.isDirectory(realAt) != true) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final entries = await files.list(realAt);
    if (entries == null) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final prefix = hostEntryPrefix(base, target.at);
    final project = ProjectRef(harness.host, base);
    final rows = <FileEntry>[];
    for (final entry in entries) {
      final name = entry.name;
      if (name.isEmpty ||
          name.contains('/') ||
          name.startsWith('.') ||
          entry.isSymbolicLink) {
        continue;
      }
      rows.add(
        FileEntry(
          ref: FileRef(project: project, path: '$prefix$name'),
          kind: OpenValue.known(
            entry.isDirectory ? FileKind.directory : FileKind.file,
          ),
        ),
      );
    }
    rows.sort(
      (a, b) => a.ref.path.toLowerCase().compareTo(b.ref.path.toLowerCase()),
    );
    return rows;
  }

  ({String at, bool absolute})? _resolveBrowse(String base, String? path) {
    if (path == null || path.isEmpty) {
      return (at: base, absolute: false);
    }
    if (path.startsWith('/')) {
      final clean = hostCleanAbsolute(path);
      return clean == null ? null : (at: clean, absolute: true);
    }
    final relative = hostCleanRelative(path);
    if (relative == null) return null;
    if (relative.isEmpty) return (at: base, absolute: false);
    return (
      at: base == '/' ? '/$relative' : '$base/$relative',
      absolute: false,
    );
  }

  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => HostJob.cancellable((cancelled) async {
    return guard(() async {
      final base = hostCleanAbsolute(directory);
      if (base == null) {
        throw const SessionCatalogException(SessionCatalogFailure.notFound);
      }
      final needle = query.trim().toLowerCase();
      if (needle.isEmpty) return const <FileEntry>[];
      final files = await open();
      try {
        return await _findDirectories(files, base, needle, cancelled);
      } finally {
        await files.close();
      }
    });
  });

  Future<List<FileEntry>> _findDirectories(
    HostPickerFiles files,
    String base,
    String needle,
    bool Function() cancelled,
  ) async {
    final realBase = await files.canonical(base);
    if (realBase == null || await files.isDirectory(realBase) != true) {
      throw const SessionCatalogException(SessionCatalogFailure.notFound);
    }
    final queue = <({String absolute, String relative, int depth})>[
      (absolute: realBase, relative: '', depth: 0),
    ];
    final found = <({String path, String name})>[];
    var scanned = 0;
    const maxDepth = 8;
    const maxScanned = 4000;
    const maxFound = 200;
    while (queue.isNotEmpty &&
        found.length < maxFound &&
        scanned < maxScanned &&
        !cancelled()) {
      final current = queue.removeAt(0);
      final entries = await files.list(current.absolute);
      if (entries == null) continue;
      if (cancelled()) break;
      final sorted = [...entries]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      for (final entry in sorted) {
        if (scanned >= maxScanned || found.length >= maxFound || cancelled()) {
          break;
        }
        final name = entry.name;
        if (name.isEmpty ||
            name.contains('/') ||
            name.startsWith('.') ||
            entry.isSymbolicLink ||
            !entry.isDirectory) {
          continue;
        }
        scanned++;
        final relative = current.relative.isEmpty
            ? name
            : '${current.relative}/$name';
        final absolute = current.absolute == '/'
            ? '/$name'
            : '${current.absolute}/$name';
        if (name.toLowerCase().contains(needle) ||
            relative.toLowerCase().contains(needle)) {
          found.add((path: relative, name: name));
        }
        if (current.depth < maxDepth) {
          queue.add((
            absolute: absolute,
            relative: relative,
            depth: current.depth + 1,
          ));
        }
      }
    }
    int rank(String name, String path) {
      final lowerName = name.toLowerCase();
      final lowerPath = path.toLowerCase();
      if (lowerName == needle) return 0;
      if (lowerName.startsWith(needle)) return 1;
      if (lowerPath.startsWith(needle)) return 2;
      if (lowerName.contains(needle)) return 3;
      return 4;
    }

    final matching = [...found]
      ..sort((a, b) {
        final byRank = rank(a.name, a.path).compareTo(rank(b.name, b.path));
        return byRank != 0 ? byRank : a.path.compareTo(b.path);
      });
    final project = ProjectRef(harness.host, base);
    return [
      for (final entry in matching.take(50))
        FileEntry(
          ref: FileRef(project: project, path: entry.path),
          kind: const OpenValue.known(FileKind.directory),
        ),
    ];
  }
}

/// A read whose result no longer matters once cancelled; the scripts finish
/// their one shot on the server.
final class HostJob<T> implements SessionCatalogRead<T> {
  HostJob(Future<T> Function() run) : this._((_) => run());

  HostJob.cancellable(Future<T> Function(bool Function() cancelled) run)
    : this._(run);

  HostJob._(Future<T> Function(bool Function() cancelled) run) {
    unawaited(
      run(() => _done.isCompleted).then(
        (value) {
          if (!_done.isCompleted) _done.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (_done.isCompleted) return;
          _done.completeError(
            error is SessionCatalogException
                ? error
                : const SessionCatalogException(
                    SessionCatalogFailure.incompatibleResponse,
                  ),
            stack,
          );
        },
      ),
    );
  }
  final _done = Completer<T>();
  @override
  Future<T> get result => _done.future;
  @override
  void cancel() {
    if (_done.isCompleted) return;
    _done.completeError(
      const SessionCatalogException(SessionCatalogFailure.cancelled),
    );
  }
}

final class HostListTask extends HostJob<Page<SessionSummary>>
    implements SessionCatalogTask {
  HostListTask(super.run);
}

final class HostReadTask extends HostJob<SessionSummary>
    implements SessionReadTask {
  HostReadTask(super.run);
}
