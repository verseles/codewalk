import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'session_reader.dart';

/// One file of a project as the endpoint sent it: its bytes untouched and
/// the media type it declared, a hint only.
final class OpenCodeProjectFile {
  OpenCodeProjectFile({required Uint8List bytes, this.mediaType})
    : bytes = Uint8List.fromList(bytes);
  final Uint8List bytes;
  final String? mediaType;
}

/// Reads a file of a session's project by its path relative to the project
/// root (`GET api/fs/read/<path>?location[directory]=<root>`, #289). Each call
/// names its own byte cap, so a viewer and an image (#561) share it; a body
/// over the cap fails instead of arriving cut. Failures are the finite
/// [OpenCodeSessionReadException] of the session reads: never a path, URL,
/// body or credential.
final class OpenCodeProjectFileReader {
  OpenCodeProjectFileReader(
    this.transport, {
    this.deadline = const Duration(seconds: 20),
  }) {
    if (deadline <= Duration.zero) {
      throw ArgumentError('Project file read deadline must be positive.');
    }
  }

  final EndpointHttpTransport transport;

  /// How long the answer may take to start, and then how long it may stay
  /// silent: a large file on a slow link takes as long as it needs (#690).
  final Duration deadline;
  bool _disposed = false;

  /// Stops each read in flight; disposing stops them all.
  final _halts = <void Function(OpenCodeSessionReadFailure)>{};

  Future<OpenCodeProjectFile> read({
    required String directory,
    required String path,
    required int maxBytes,
    RequestCancellation? cancellation,
  }) async {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
    final segments = openCodeRelativeSegments(
      path,
      windows: openCodeWindowsRoot(directory),
    );
    if (maxBytes <= 0 || segments == null || !_validRoot(directory)) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    if (cancellation?.isCancelled ?? false) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.cancelled,
      );
    }
    final token = RequestCancellation();
    final stop = Completer<Never>();
    stop.future.ignore();
    OpenCodeSessionReadFailure? stopped;
    void halt(OpenCodeSessionReadFailure reason) {
      if (stop.isCompleted) return;
      stopped = reason;
      token.cancel();
      stop.completeError(OpenCodeSessionReadException(reason));
    }

    _halts.add(halt);
    final timer = Timer(
      deadline,
      () => halt(OpenCodeSessionReadFailure.timeout),
    );
    final parent = cancellation?.onCancel.listen(
      (_) => halt(OpenCodeSessionReadFailure.cancelled),
    );
    TransportResponse? response;
    try {
      final sending = transport.send(
        TransportRequest(
          method: 'GET',
          path: Uri(
            pathSegments: ['api', 'fs', 'read', ...segments],
            queryParameters: {'location[directory]': directory},
          ).toString(),
          headers: const {'Accept': '*/*'},
        ),
        cancellation: token,
      );
      // An answer that arrives after the read stopped is let go.
      unawaited(
        sending.then((late) {
          if (stop.isCompleted) late.cancel();
        }, onError: (Object _) {}),
      );
      final current = response = await Future.any<TransportResponse>([
        sending,
        stop.future,
      ]);
      // A stop that raced the answer wins over what the answer says.
      if (stopped case final reason?) {
        throw OpenCodeSessionReadException(reason);
      }
      if (current.statusCode != 200) {
        throw openCodeStatusError(current.statusCode);
      }
      timer.cancel();
      // A declared length over the cap fails before any byte is kept.
      final declared = int.tryParse(current.header('content-length') ?? '');
      if (declared != null && declared > maxBytes) {
        throw const OpenCodeSessionReadException(
          OpenCodeSessionReadFailure.bodyTooLarge,
        );
      }
      final bytes = await Future.any<Uint8List>([
        current.readBytes(maxBytes: maxBytes, inactivityTimeout: deadline),
        stop.future,
      ]);
      if (stopped case final reason?) {
        throw OpenCodeSessionReadException(reason);
      }
      final type = current
          .header('content-type')
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      return OpenCodeProjectFile(
        bytes: bytes,
        mediaType: type == null || type.isEmpty ? null : type,
      );
    } on TransportException catch (error) {
      if (stopped case final reason?) {
        throw OpenCodeSessionReadException(reason);
      }
      throw openCodeTransportError(error);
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
    _disposed = true;
    for (final halt in _halts.toList()) {
      halt(OpenCodeSessionReadFailure.closed);
    }
  }

  static bool _validRoot(String directory) =>
      directory.isNotEmpty && openCodeWellFormed(directory);
}

/// Whether [value] is well-formed text of at most 4 KiB in UTF-8: a lone
/// surrogate would be sent as U+FFFD and name another file.
bool openCodeWellFormed(String value) {
  final List<int> encoded;
  try {
    encoded = utf8.encode(value);
  } on Object {
    return false;
  }
  if (encoded.length > 4096) return false;
  try {
    return utf8.decode(encoded) == value;
  } on FormatException {
    return false;
  }
}

/// Whether a project root is a Windows path (a drive or a share), whose
/// names take either separator and ignore trailing dots and spaces.
bool openCodeWindowsRoot(String root) => !root.startsWith('/');

/// The segments of a path relative to a project root, or null when it is
/// empty, absolute, too long, or steps out of or around the root. On a
/// Windows root ([windows]) a backslash also separates, a drive or stream
/// (`:`) is refused, and a name is read as Windows does, without trailing dots
/// and spaces, so `.. ` cannot pass for a name; on a POSIX root a backslash is
/// a plain character of the name.
List<String>? openCodeRelativeSegments(String path, {bool windows = false}) {
  if (path.isEmpty || path.startsWith('/') || !openCodeWellFormed(path)) {
    return null;
  }
  if (path.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f)) return null;
  var trimmed = path;
  if (trimmed.endsWith('/') || (windows && trimmed.endsWith(r'\'))) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  final segments = trimmed.split('/');
  for (final segment in segments) {
    if (segment.isEmpty || segment == '.' || segment == '..') return null;
    if (!windows) continue;
    for (final part in segment.split(r'\')) {
      final name = part.replaceAll(RegExp(r'[. ]+$'), '');
      if (part.isEmpty || name.isEmpty || part.contains(':')) return null;
    }
  }
  if (windows && path.startsWith(r'\')) return null;
  return segments;
}
