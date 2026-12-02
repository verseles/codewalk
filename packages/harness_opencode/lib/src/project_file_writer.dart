import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'project_file_reader.dart';
import 'session_reader.dart';

/// Maximum UTF-8 byte size for editing and overwriting an existing project file
/// (#290, ADR-067).
const openCodeMaxEditableFileBytes = 64 * 1024;

/// Finite failure categories for guarded OpenCode project file writes; never
/// exposes a path, URL, body, or credential.
enum OpenCodeProjectFileWriteFailure {
  invalidRequest,
  tooLarge,
  notFound,
  conflict,
  untrusted,
  unsupported,
  unauthorized,
  rateLimited,
  timeout,
  cancelled,
  stale,
  unavailable,
  incompatible,
  closed,
}

final class OpenCodeProjectFileWriteException implements Exception {
  const OpenCodeProjectFileWriteException(this.failure);
  final OpenCodeProjectFileWriteFailure failure;

  @override
  String toString() => 'OpenCodeProjectFileWriteException(${failure.name})';
}

/// Outcome of a guarded write of an existing project file.
final class OpenCodeProjectFileWriteResult {
  OpenCodeProjectFileWriteResult({
    required this.reconciled,
    required Uint8List writtenBytes,
  }) : writtenBytes = Uint8List.fromList(writtenBytes);

  /// True when the confined pre-check read showed the server already held
  /// [writtenBytes] verbatim, so no redundant POST was sent.
  final bool reconciled;

  /// Exact bytes confirmed written (or already present when [reconciled]).
  final Uint8List writtenBytes;
}

/// Guards and executes `POST /api/experimental/fs/write` for existing project
/// text files under ADR-067 (#290).
///
/// Upstream OpenCode's write endpoint is explicitly not server-confined. This
/// client enforces six sequential guards and never claims physical remote
/// symlink/TOCTOU confinement:
/// 1. Local size (`<= 64 KiB`), non-empty well-formed root, and lexical
///    relative path validation (`openCodeRelativeSegments`).
/// 2. Pre-read binding/lease validity check (`current()`).
/// 3. Confined `GET /api/fs/read/*` pre-check (64 KiB cap) confirming the
///    target exists inside the project under server read confinement, with
///    baseline byte comparison to reconcile equal writes or surface conflicts.
/// 4. Pre-POST binding/lease validity check (`current()`).
/// 5. Direct raw-body `POST /api/experimental/fs/write` (never queued/replayed).
/// 6. Strict lexical validation of echoed `location.directory` and `data.path`
///    against the requested root and relative path, plus post-response
///    binding/lease verification.
final class OpenCodeProjectFileWriter {
  OpenCodeProjectFileWriter(
    this.transport, {
    OpenCodeProjectFileReader? reader,
    this.deadline = const Duration(seconds: 20),
    this.maxResponseBytes = 64 * 1024,
  }) : _ownsReader = reader == null,
       _reader =
           reader ?? OpenCodeProjectFileReader(transport, deadline: deadline) {
    if (deadline <= Duration.zero || maxResponseBytes <= 0) {
      throw ArgumentError(
        'File write deadline and response cap must be positive.',
      );
    }
  }

  final EndpointHttpTransport transport;
  final OpenCodeProjectFileReader _reader;
  final bool _ownsReader;
  final Duration deadline;
  final int maxResponseBytes;
  bool _disposed = false;

  final _halts = <void Function(OpenCodeProjectFileWriteFailure)>{};

  Future<OpenCodeProjectFileWriteResult> write({
    required String directory,
    required String path,
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
    required bool Function() current,
    RequestCancellation? cancellation,
  }) async {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeProjectFileWriteException(
        OpenCodeProjectFileWriteFailure.closed,
      );
    }
    if (bytes.length > openCodeMaxEditableFileBytes) {
      throw const OpenCodeProjectFileWriteException(
        OpenCodeProjectFileWriteFailure.tooLarge,
      );
    }
    final windows = openCodeWindowsRoot(directory);
    final segments = openCodeRelativeSegments(path, windows: windows);
    if (directory.isEmpty ||
        !openCodeWellFormed(directory) ||
        segments == null) {
      throw const OpenCodeProjectFileWriteException(
        OpenCodeProjectFileWriteFailure.invalidRequest,
      );
    }
    if (cancellation?.isCancelled ?? false) {
      throw const OpenCodeProjectFileWriteException(
        OpenCodeProjectFileWriteFailure.cancelled,
      );
    }
    if (!current()) {
      throw const OpenCodeProjectFileWriteException(
        OpenCodeProjectFileWriteFailure.stale,
      );
    }

    final normalizedSegments = windows
        ? [for (final s in segments) ...s.split(r'\')]
        : segments;
    final canonicalPath = normalizedSegments.join('/');
    final payload = Uint8List.fromList(bytes);
    final baseline = expectedBaseline == null
        ? null
        : Uint8List.fromList(expectedBaseline);

    final token = RequestCancellation();
    final stop = Completer<Never>();
    stop.future.ignore();
    OpenCodeProjectFileWriteFailure? stopped;
    void halt(OpenCodeProjectFileWriteFailure reason) {
      if (stop.isCompleted) return;
      stopped = reason;
      token.cancel();
      stop.completeError(OpenCodeProjectFileWriteException(reason));
    }

    _halts.add(halt);
    final timer = Timer(
      deadline,
      () => halt(OpenCodeProjectFileWriteFailure.timeout),
    );
    final parent = cancellation?.onCancel.listen(
      (_) => halt(OpenCodeProjectFileWriteFailure.cancelled),
    );
    TransportResponse? response;
    try {
      // Guard 3: confined GET /api/fs/read/* pre-check (existence, read
      // confinement, 64 KiB cap, and baseline conflict/reconcile check).
      final OpenCodeProjectFile precheck;
      try {
        precheck = await Future.any<OpenCodeProjectFile>([
          _reader.read(
            directory: directory,
            path: canonicalPath,
            maxBytes: openCodeMaxEditableFileBytes,
            cancellation: token,
          ),
          stop.future,
        ]);
      } on OpenCodeSessionReadException catch (error) {
        if (stopped case final reason?) {
          throw OpenCodeProjectFileWriteException(reason);
        }
        throw OpenCodeProjectFileWriteException(_mapReadFailure(error.failure));
      }

      if (stopped case final reason?) {
        throw OpenCodeProjectFileWriteException(reason);
      }
      if (!current()) {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.stale,
        );
      }

      // If the server already holds the exact bytes we intend to write,
      // reconcile cleanly without issuing a redundant POST.
      if (_bytesEqual(precheck.bytes, payload)) {
        return OpenCodeProjectFileWriteResult(
          reconciled: true,
          writtenBytes: payload,
        );
      }
      if (!forceOverwrite &&
          baseline != null &&
          !_bytesEqual(precheck.bytes, baseline)) {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.conflict,
        );
      }

      // Guard 4 & 5: re-check binding/lease immediately before direct POST.
      if (!current()) {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.stale,
        );
      }
      final route = Uri(
        pathSegments: const ['api', 'experimental', 'fs', 'write'],
        queryParameters: {
          'location[directory]': directory,
          'path': canonicalPath,
        },
      ).toString();
      final sending = transport.send(
        TransportRequest(
          method: 'POST',
          path: route,
          headers: const {
            'Accept': 'application/json',
            'Content-Type': 'application/octet-stream',
          },
          body: payload,
          contentLength: payload.length,
        ),
        cancellation: token,
      );
      unawaited(
        sending.then((late) {
          if (stop.isCompleted) late.cancel();
        }, onError: (Object _) {}),
      );
      final currentResponse = response = await Future.any<TransportResponse>([
        sending,
        stop.future,
      ]);
      if (stopped case final reason?) {
        throw OpenCodeProjectFileWriteException(reason);
      }
      if (currentResponse.statusCode != 200) {
        throw OpenCodeProjectFileWriteException(
          _mapWriteStatus(currentResponse.statusCode),
        );
      }
      final bodyBytes = await Future.any<Uint8List>([
        currentResponse.readBytes(
          maxBytes: maxResponseBytes,
          inactivityTimeout: deadline,
        ),
        stop.future,
      ]);
      if (stopped case final reason?) {
        throw OpenCodeProjectFileWriteException(reason);
      }

      // Guard 6: validate JSON envelope, echoed root, and lexical path echo
      // (does not claim remote realpath/symlink proof).
      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bodyBytes));
      } on FormatException {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.untrusted,
        );
      }
      if (decoded is! Map<String, Object?>) {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.untrusted,
        );
      }
      final location = decoded['location'];
      final echoedDir = location is Map<String, Object?>
          ? location['directory']
          : null;
      final data = decoded['data'];
      final returnedPath = data is Map<String, Object?> ? data['path'] : null;
      if (echoedDir is! String ||
          returnedPath is! String ||
          !_sameDirectory(directory, echoedDir, windows: windows) ||
          !openCodeResolvedPathMatchesTarget(
            root: directory,
            relativePath: canonicalPath,
            returnedPath: returnedPath,
          )) {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.untrusted,
        );
      }
      if (!current()) {
        throw const OpenCodeProjectFileWriteException(
          OpenCodeProjectFileWriteFailure.stale,
        );
      }
      return OpenCodeProjectFileWriteResult(
        reconciled: false,
        writtenBytes: payload,
      );
    } on TransportException catch (error) {
      if (stopped case final reason?) {
        throw OpenCodeProjectFileWriteException(reason);
      }
      throw OpenCodeProjectFileWriteException(
        _mapReadFailure(openCodeTransportError(error).failure),
      );
    } finally {
      timer.cancel();
      _halts.remove(halt);
      unawaited(parent?.cancel());
      try {
        response?.cancel();
      } on Object {
        // Already released.
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final halt in _halts.toList()) {
      halt(OpenCodeProjectFileWriteFailure.closed);
    }
    if (_ownsReader) _reader.dispose();
  }

  static OpenCodeProjectFileWriteFailure _mapReadFailure(
    OpenCodeSessionReadFailure failure,
  ) => switch (failure) {
    OpenCodeSessionReadFailure.cancelled =>
      OpenCodeProjectFileWriteFailure.cancelled,
    OpenCodeSessionReadFailure.notFound =>
      OpenCodeProjectFileWriteFailure.notFound,
    OpenCodeSessionReadFailure.bodyTooLarge =>
      OpenCodeProjectFileWriteFailure.tooLarge,
    OpenCodeSessionReadFailure.authenticationRequired =>
      OpenCodeProjectFileWriteFailure.unauthorized,
    OpenCodeSessionReadFailure.rateLimited =>
      OpenCodeProjectFileWriteFailure.rateLimited,
    OpenCodeSessionReadFailure.timeout =>
      OpenCodeProjectFileWriteFailure.timeout,
    OpenCodeSessionReadFailure.unsupportedQuery ||
    OpenCodeSessionReadFailure.invalidScope ||
    OpenCodeSessionReadFailure.invalidCursor ||
    OpenCodeSessionReadFailure.invalidRequest =>
      OpenCodeProjectFileWriteFailure.invalidRequest,
    OpenCodeSessionReadFailure.incompatibleResponse ||
    OpenCodeSessionReadFailure.projectionBudget =>
      OpenCodeProjectFileWriteFailure.incompatible,
    OpenCodeSessionReadFailure.closed => OpenCodeProjectFileWriteFailure.closed,
    OpenCodeSessionReadFailure.unavailable ||
    OpenCodeSessionReadFailure.connection =>
      OpenCodeProjectFileWriteFailure.unavailable,
  };

  static OpenCodeProjectFileWriteFailure _mapWriteStatus(int statusCode) =>
      switch (statusCode) {
        400 => OpenCodeProjectFileWriteFailure.invalidRequest,
        401 || 403 => OpenCodeProjectFileWriteFailure.unauthorized,
        404 || 405 => OpenCodeProjectFileWriteFailure.unsupported,
        413 => OpenCodeProjectFileWriteFailure.tooLarge,
        429 => OpenCodeProjectFileWriteFailure.rateLimited,
        _ => OpenCodeProjectFileWriteFailure.unavailable,
      };
}

/// Whether [returnedPath] is a lexical absolute path under [root] whose
/// relative segments match [relativePath] segment-by-segment.
///
/// This is a lexical echo check only: on OpenCode it catches traversal and
/// outside absolute paths echoed by the server, but cannot prove physical
/// realpath containment when a remote symlink points outside [root].
bool openCodeResolvedPathMatchesTarget({
  required String root,
  required String relativePath,
  required String returnedPath,
}) {
  if (root.isEmpty ||
      returnedPath.isEmpty ||
      !openCodeWellFormed(root) ||
      !openCodeWellFormed(returnedPath)) {
    return false;
  }
  if (returnedPath.codeUnits.any((u) => u < 0x20 || u == 0x7f)) return false;
  final windows = openCodeWindowsRoot(root);
  final rawRelative = openCodeRelativeSegments(relativePath, windows: windows);
  if (rawRelative == null || rawRelative.isEmpty) return false;
  final expectedRelative = windows
      ? [for (final s in rawRelative) ...s.split(r'\')]
      : rawRelative;
  if (!_isAbsolutePath(returnedPath, windows: windows)) return false;

  final rootParts = _splitAbsolute(root, windows: windows);
  final returnedParts = _splitAbsolute(returnedPath, windows: windows);
  if (rootParts == null || returnedParts == null) return false;
  if (returnedParts.length != rootParts.length + expectedRelative.length) {
    return false;
  }
  for (var i = 0; i < rootParts.length; i++) {
    if (!_segmentEqual(rootParts[i], returnedParts[i], windows: windows)) {
      return false;
    }
  }
  for (var i = 0; i < expectedRelative.length; i++) {
    final returnedSegment = returnedParts[rootParts.length + i];
    if (returnedSegment == '.' || returnedSegment == '..') return false;
    if (windows) {
      final trimmed = returnedSegment.replaceAll(RegExp(r'[. ]+$'), '');
      if (trimmed.isEmpty || returnedSegment.contains(':')) return false;
    }
    if (!_segmentEqual(
      expectedRelative[i],
      returnedSegment,
      windows: windows,
    )) {
      return false;
    }
  }
  return true;
}

bool _isAbsolutePath(String value, {required bool windows}) {
  if (!windows) return value.startsWith('/');
  return RegExp(r'^([A-Za-z]:[\\/]|\\\\)').hasMatch(value);
}

List<String>? _splitAbsolute(String value, {required bool windows}) {
  if (!windows) {
    if (!value.startsWith('/')) return null;
    final parts = value.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.any((s) => s == '.' || s == '..')) return null;
    return parts;
  }
  if (value.startsWith(r'\\')) {
    final parts = value
        .substring(2)
        .replaceAll(r'\', '/')
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.length < 2 || parts.any((s) => s == '.' || s == '..')) {
      return null;
    }
    return ['\\\\', ...parts];
  }
  final driveMatch = RegExp(r'^([A-Za-z]:)[\\/](.*)$').firstMatch(value);
  if (driveMatch == null) return null;
  final drive = driveMatch.group(1)!;
  final tail = driveMatch
      .group(2)!
      .replaceAll(r'\', '/')
      .split('/')
      .where((s) => s.isNotEmpty)
      .toList();
  if (tail.any((s) => s == '.' || s == '..')) return null;
  return [drive, ...tail];
}

bool _sameDirectory(String expected, String actual, {required bool windows}) {
  final a = _splitAbsolute(expected, windows: windows);
  final b = _splitAbsolute(actual, windows: windows);
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_segmentEqual(a[i], b[i], windows: windows)) return false;
  }
  return true;
}

bool _segmentEqual(String a, String b, {required bool windows}) =>
    windows ? a.toLowerCase() == b.toLowerCase() : a == b;

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
