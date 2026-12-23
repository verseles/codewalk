import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'project_file_reader.dart';
import 'session_reader.dart';

/// The current branch and the default one, once a folder's version control is
/// known.
typedef _Names = ({bool versioned, String? current, String? main});

/// Reads what changed in a session's folder (`GET api/vcs/*`, #694). The
/// endpoint sends the diff of every file or none, so the uncommitted files can
/// be listed without their diffs. Failures are the finite
/// [OpenCodeSessionReadException] of the session reads.
final class OpenCodeProjectChangesReader {
  OpenCodeProjectChangesReader(
    this.transport, {
    this.deadline = const Duration(seconds: 60),
    this.maxBodyBytes = 16 * 1024 * 1024,
    this.readyDelay = const Duration(seconds: 1),
  }) : _endpoint = transport.endpoint {
    if (deadline <= Duration.zero || maxBodyBytes <= 0) {
      throw ArgumentError('Change read limits must be positive.');
    }
  }

  final EndpointHttpTransport transport;

  /// Longer than other reads have: a large diff over a slow link.
  final Duration deadline;

  /// The server keeps patches within 10 MB; escaping and the rest fit here.
  final int maxBodyBytes;

  /// How long version control may take to be known after a folder loads.
  final Duration readyDelay;
  final Uri _endpoint;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  bool _disposed = false;

  /// The checkout each folder is in, once told.
  final _checkouts = <String, String>{};

  /// The changes of [scope] in [directory], with paths relative to it. The
  /// diffs come with [patches], and always for a branch.
  Future<ChangeSet> read({
    required String directory,
    required ChangeScope scope,
    required bool patches,
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (directory.isEmpty || !openCodeWellFormed(directory)) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final folder = _Folder(directory, await _checkout(directory, cancellation));
    var names = await _names(directory, cancellation);
    Future<ChangeSet> changes() => switch (scope) {
      ChangeScope.uncommitted => _uncommitted(
        folder,
        patches: patches,
        cancellation: cancellation,
      ),
      ChangeScope.branch => _branch(folder, cancellation),
    };
    var set = await changes();
    if (!names.versioned) {
      // Right after a folder loads its version control is not known yet, and
      // the answers may be empty for that alone.
      final empty = set.files.isEmpty && set.gap == null;
      if (empty) await _pause(cancellation);
      names = await _names(directory, cancellation);
      if (empty && names.versioned) set = await changes();
    }
    final gap =
        set.gap ??
        (names.versioned || set.files.isNotEmpty
            ? null
            : ChangesGap.noVersionControl);
    return ChangeSet(
      files: set.files,
      patches: set.patches,
      branch: names.current,
      // A base is only named when something was compared with it.
      base: scope == ChangeScope.branch && gap == null
          ? set.base ?? names.main
          : null,
      gap: gap,
    );
  }

  Future<ChangeSet> _uncommitted(
    _Folder folder, {
    required bool patches,
    RequestCancellation? cancellation,
  }) async {
    if (!patches) {
      final files = await _files(
        'api/vcs/status',
        folder,
        const {},
        cancellation,
      );
      if (files.isNotEmpty) return ChangeSet(files: files, patches: false);
      // An empty status also stands for a failed one; the diff tells them
      // apart.
    }
    return ChangeSet(
      files: await _files('api/vcs/diff', folder, const {
        'mode': 'working',
        'context': '3',
      }, cancellation),
    );
  }

  Future<ChangeSet> _branch(
    _Folder folder,
    RequestCancellation? cancellation,
  ) async {
    final base = await _base(folder.directory, cancellation);
    try {
      return ChangeSet(
        files: await _files('api/vcs/diff', folder, {
          'mode': 'branch',
          'context': '3',
          'base': ?base?.ref,
        }, cancellation),
        base: base?.name,
      );
    } on OpenCodeSessionReadException catch (error) {
      // With a base sent, the endpoint had one and failed for another reason.
      if (error.statusCode != 503 || base != null) rethrow;
      return ChangeSet(gap: ChangesGap.noBase);
    }
  }

  /// What the endpoint would compare a branch with; null when it cannot tell,
  /// as for a branch made by hand, and the diff then falls back by itself.
  Future<({String name, String ref})?> _base(
    String directory,
    RequestCancellation? cancellation,
  ) async {
    try {
      return await _get('api/vcs/base', directory, const {}, (data) {
        if (data == null) return null;
        final base = _object(data);
        return (name: _text(base['name']), ref: _text(base['ref']));
      }, cancellation);
    } on OpenCodeSessionReadException catch (error) {
      if (error.failure != OpenCodeSessionReadFailure.unavailable) rethrow;
      return null;
    }
  }

  Future<_Names> _names(String directory, RequestCancellation? cancellation) =>
      _get('api/vcs', directory, const {}, (data) {
        final vcs = _object(data);
        final branch = _object(vcs['branch'] ?? const <String, Object?>{});
        String? name(String key) =>
            branch[key] == null ? null : _text(branch[key]);
        final current = name('current');
        return (
          versioned: vcs['provider'] != null || current != null,
          current: current,
          main: name('default'),
        );
      }, cancellation);

  /// The root of the checkout [directory] is in, where the paths of an answer
  /// start; null when it could not be read.
  Future<String?> _checkout(
    String directory,
    RequestCancellation? cancellation,
  ) async {
    if (_checkouts[directory] case final known?) return known;
    try {
      return _checkouts[directory] = await _reads.read(
        _path('api/location', directory, const {}),
        (value) => _text(_object(_object(value)['project'])['directory']),
        cancellation,
        maxBytes: _smallBody,
      );
    } on OpenCodeSessionReadException {
      if (cancellation?.isCancelled ?? false) rethrow;
      _checkOpen();
      return null;
    }
  }

  Future<List<FileChange>> _files(
    String path,
    _Folder folder,
    Map<String, String> query,
    RequestCancellation? cancellation,
  ) => _get(
    path,
    folder.directory,
    query,
    (data) {
      if (data is! List) throw const FormatException('Malformed changes.');
      return [
        for (final row in data)
          // A row that only says more files changed names none.
          if (_object(row) case final row when row['more'] != true)
            folder.change(row),
      ];
    },
    cancellation,
    maxBytes: maxBodyBytes,
  );

  /// The `data` of an answer, which must be of [directory].
  Future<T> _get<T>(
    String path,
    String directory,
    Map<String, String> query,
    T Function(Object? data) project,
    RequestCancellation? cancellation, {
    int maxBytes = _smallBody,
  }) {
    _checkOpen();
    return _reads.read(
      _path(path, directory, query),
      (value) {
        final answer = _object(value);
        if (_object(answer['location'])['directory'] != directory) {
          throw const FormatException('Changes of another location.');
        }
        return project(answer['data']);
      },
      cancellation,
      maxBytes: maxBytes,
    );
  }

  static const _smallBody = 1024 * 1024;

  static String _path(
    String path,
    String directory,
    Map<String, String> query,
  ) => Uri(
    path: path,
    queryParameters: {'location[directory]': directory, ...query},
  ).toString();

  Future<void> _pause(RequestCancellation? cancellation) async {
    final done = Completer<void>();
    void end() {
      if (!done.isCompleted) done.complete();
    }

    final timer = Timer(readyDelay, end);
    final cancelled = cancellation?.onCancel.listen((_) => end());
    await done.future;
    timer.cancel();
    await cancelled?.cancel();
  }

  /// Disposes owned reads, never the borrowed transport or caller signal.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  void _checkOpen() {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
    if (transport.endpoint != _endpoint) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
  }
}

/// A session's folder in its checkout: answers cover the folder, but name
/// files from the root of the checkout.
final class _Folder {
  _Folder(this.directory, String? checkout)
    : _windows = openCodeWindowsRoot(directory),
      _below = checkout == null ? null : _segmentsBelow(checkout, directory);

  final String directory;
  final bool _windows;

  /// The folder's own segments below the checkout; null when it is not below,
  /// or the checkout is unknown.
  final List<String>? _below;

  static List<String>? _segmentsBelow(String checkout, String directory) {
    final windows = openCodeWindowsRoot(directory);
    if (windows != openCodeWindowsRoot(checkout)) return null;
    List<String> names(String path) => path
        .split(windows ? RegExp(r'[\\/]') : '/')
        .where((name) => name.isNotEmpty)
        .toList();
    final root = names(checkout);
    final folder = names(directory);
    return _startsWith(folder, root, windows: windows)
        ? folder.sublist(root.length)
        : null;
  }

  static bool _startsWith(
    List<String> names,
    List<String> start, {
    required bool windows,
  }) {
    String same(String name) => windows ? name.toLowerCase() : name;
    return names.length >= start.length &&
        start.indexed.every((entry) => same(names[entry.$1]) == same(entry.$2));
  }

  /// [path] as this folder names it, or null outside the project's files.
  String? _relative(String path) {
    final below = _below;
    if (below == null) return null;
    final names = path.split('/');
    if (!_startsWith(names, below, windows: _windows)) return null;
    final own = names.sublist(below.length).join('/');
    return openCodeRelativeSegments(own, windows: _windows) == null
        ? null
        : own;
  }

  FileChange change(Map<String, Object?> row) {
    final file = row['file'];
    final status = row['status'];
    final patch = row['patch'];
    final additions = row['additions'];
    final deletions = row['deletions'];
    if (file is! String ||
        file.isEmpty ||
        status is! String ||
        status.isEmpty ||
        patch is! String? ||
        additions is! int ||
        additions < 0 ||
        deletions is! int ||
        deletions < 0) {
      throw const FormatException('Malformed changed file.');
    }
    final own = _relative(file);
    return FileChange(
      path: own ?? file,
      kind: OpenValue.parse(status, FileChangeKind.values),
      additions: additions,
      deletions: deletions,
      patch: patch == null ? null : _patch(patch),
      folder: file.endsWith('/'),
      inProject: own != null,
    );
  }

  /// Git colors its diff when the user's settings say so.
  static final _colors = RegExp('\x1B\\[[0-9;]*[mK]');

  /// A colored diff colors its headers, so a line starts with the escape. In a
  /// plain one the escape can only be content, after the line's marker.
  static final _colored = RegExp('^\x1B', multiLine: true);
  static final _content = RegExp(
    '^(?:@@ |diff --git |Submodule )',
    multiLine: true,
  );

  /// The diff without colors, or null for the bare header the endpoint sends
  /// where it has no diff to give.
  static String? _patch(String patch) {
    final plain = _colored.hasMatch(patch)
        ? patch.replaceAll(_colors, '')
        : patch;
    return _content.hasMatch(plain) ? plain : null;
  }
}

Map<String, Object?> _object(Object? value) => value is Map<String, Object?>
    ? value
    : throw const FormatException('Malformed changes object.');

String _text(Object? value) =>
    value is String && value.isNotEmpty && openCodeWellFormed(value)
    ? value
    : throw const FormatException('Malformed changes text.');
