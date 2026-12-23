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
    final (exchange, response) = await _send(
      directory: directory,
      path: path,
      maxBytes: maxBytes,
      cancellation: cancellation,
    );
    try {
      final bytes = await Future.any<Uint8List>([
        response.readBytes(maxBytes: maxBytes, inactivityTimeout: deadline),
        exchange.stop.future,
      ]);
      exchange.check();
      final type = response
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
      exchange.check();
      throw openCodeTransportError(error);
    } finally {
      exchange.release();
    }
  }

  /// Opens a file to copy it in pieces (#692). The bytes have one listener,
  /// and arrive until the end, a failure, a cancel (of the listener or of
  /// [cancellation]) or the disposal of this reader; more than [maxBytes], or
  /// fewer than the endpoint declared, fail. [length] is what it declared.
  Future<({Stream<List<int>> bytes, int? length})> open({
    required String directory,
    required String path,
    required int maxBytes,
    RequestCancellation? cancellation,
  }) async {
    final (exchange, response) = await _send(
      directory: directory,
      path: path,
      maxBytes: maxBytes,
      cancellation: cancellation,
      // The bytes as they are, so the declared length is the file's.
      headers: const {'Accept-Encoding': 'identity'},
    );
    final length = _declared(response);
    return (
      bytes: _pieces(exchange, response, maxBytes: maxBytes, length: length),
      length: length,
    );
  }

  Stream<List<int>> _pieces(
    _Exchange exchange,
    TransportResponse response, {
    required int maxBytes,
    required int? length,
  }) {
    final out = StreamController<List<int>>();
    StreamSubscription<List<int>>? body;
    Timer? silence;
    var received = 0;
    void end([Object? error]) {
      if (out.isClosed) return;
      silence?.cancel();
      body?.cancel().ignore();
      exchange.release();
      if (error != null) out.addError(error);
      unawaited(out.close());
    }

    void listen() {
      silence?.cancel();
      silence = Timer(
        deadline,
        () => end(
          const OpenCodeSessionReadException(
            OpenCodeSessionReadFailure.timeout,
          ),
        ),
      );
    }

    exchange.stop.future.then<void>((_) {}, onError: end);
    out
      ..onListen = () {
        listen();
        body = response.body.listen(
          (piece) {
            received += piece.length;
            if (received > maxBytes) {
              return end(
                const OpenCodeSessionReadException(
                  OpenCodeSessionReadFailure.bodyTooLarge,
                ),
              );
            }
            listen();
            out.add(piece);
          },
          onError: (Object error) => end(
            error is TransportException
                ? openCodeTransportError(error)
                : const OpenCodeSessionReadException(
                    OpenCodeSessionReadFailure.connection,
                  ),
          ),
          onDone: () => end(
            // A body decoded on the way may be longer, never shorter.
            length != null && received < length
                ? const OpenCodeSessionReadException(
                    OpenCodeSessionReadFailure.connection,
                  )
                : null,
          ),
        );
      }
      ..onPause = () {
        silence?.cancel();
        body?.pause();
      }
      ..onResume = () {
        listen();
        body?.resume();
      }
      ..onCancel = () {
        silence?.cancel();
        body?.cancel().ignore();
        exchange.release();
      };
    return out.stream;
  }

  static int? _declared(TransportResponse response) =>
      int.tryParse(response.header('content-length') ?? '');

  /// Asks for the file and waits for an answer that has it, within its cap.
  /// The caller releases the exchange once it is done with the body.
  Future<(_Exchange, TransportResponse)> _send({
    required String directory,
    required String path,
    required int maxBytes,
    required RequestCancellation? cancellation,
    Map<String, String> headers = const {},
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
    final exchange = _Exchange(_halts, cancellation);
    final timer = Timer(
      deadline,
      () => exchange.halt(OpenCodeSessionReadFailure.timeout),
    );
    var opened = false;
    try {
      final sending = transport.send(
        TransportRequest(
          method: 'GET',
          path: Uri(
            pathSegments: ['api', 'fs', 'read', ...segments],
            queryParameters: {'location[directory]': directory},
          ).toString(),
          headers: {'Accept': '*/*', ...headers},
        ),
        cancellation: exchange.token,
      );
      // An answer that arrives after the read stopped is let go.
      unawaited(
        sending.then((late) {
          if (exchange.stopped != null) late.cancel();
        }, onError: (Object _) {}),
      );
      final response = exchange.response = await Future.any<TransportResponse>([
        sending,
        exchange.stop.future,
      ]);
      // A stop that raced the answer wins over what the answer says.
      exchange.check();
      if (response.statusCode != 200) {
        throw openCodeStatusError(response.statusCode);
      }
      // A declared length over the cap fails before any byte is kept.
      final declared = _declared(response);
      if (declared != null && declared > maxBytes) {
        throw OpenCodeSessionReadException(
          OpenCodeSessionReadFailure.bodyTooLarge,
          size: declared,
        );
      }
      opened = true;
      return (exchange, response);
    } on TransportException catch (error) {
      exchange.check();
      throw openCodeTransportError(error);
    } finally {
      timer.cancel();
      if (!opened) exchange.release();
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

/// One request for a file, from its first byte sent to its last received.
final class _Exchange {
  _Exchange(this._halts, RequestCancellation? cancellation) {
    stop.future.ignore();
    _halts.add(halt);
    _parent = cancellation?.onCancel.listen(
      (_) => halt(OpenCodeSessionReadFailure.cancelled),
    );
  }

  final Set<void Function(OpenCodeSessionReadFailure)> _halts;
  StreamSubscription<void>? _parent;
  final token = RequestCancellation();

  /// Fails once the read is stopped from outside.
  final stop = Completer<Never>();
  OpenCodeSessionReadFailure? stopped;
  TransportResponse? response;

  void halt(OpenCodeSessionReadFailure reason) {
    if (stop.isCompleted) return;
    stopped = reason;
    token.cancel();
    stop.completeError(OpenCodeSessionReadException(reason));
  }

  void check() {
    if (stopped case final reason?) throw OpenCodeSessionReadException(reason);
  }

  void release() {
    _halts.remove(halt);
    unawaited(_parent?.cancel());
    try {
      response?.cancel();
    } on Object {
      // Already released.
    }
  }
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
