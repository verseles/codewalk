import 'dart:async';
import 'dart:io' as io;

import 'http_transport.dart';
import 'endpoint_target.dart';
import 'io_network_options.dart';

/// Per-endpoint HTTP on the Dart VM. It never follows redirects or retries.
/// TLS uses the system defaults; no certificate-verification bypass is exposed.
///
/// It asks for gzip and hands over the decoded entity, each part as soon as the
/// server flushes it, so a live event stream costs less data and is not held
/// back. A caller that sends its own `Accept-Encoding` gets the bytes as sent.
final class IoEndpointHttpTransport implements EndpointHttpTransport {
  IoEndpointHttpTransport({
    required Uri endpoint,
    EndpointHeaders? headers,
    Duration headerTimeout = const Duration(seconds: 30),
    Duration connectionTimeout = const Duration(seconds: 15),
    IoNetworkOptions networkOptions = const IoNetworkOptions(),
  }) : _targetPolicy = EndpointTarget(endpoint),
       _headers = headers,
       _headerTimeout = headerTimeout {
    if (headerTimeout <= Duration.zero || connectionTimeout <= Duration.zero) {
      throw ArgumentError('Transport timeouts must be positive.');
    }
    _client.connectionTimeout = connectionTimeout;
    _client.autoUncompress = false;
    networkOptions.apply(_client);
  }

  @override
  Uri get endpoint => _targetPolicy.endpoint;
  final EndpointTarget _targetPolicy;
  final EndpointHeaders? _headers;
  final Duration _headerTimeout;
  final _client = io.HttpClient();
  final _operations = <_Operation>{};
  bool _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) {
    if (_closed) {
      return Future.error(const TransportException(TransportFailure.closed));
    }
    if (cancellation?.isCancelled ?? false) {
      return Future.error(const TransportException(TransportFailure.cancelled));
    }
    try {
      final operation = _Operation(
        this,
        request,
        _targetPolicy.resolve(request.path),
      );
      _operations.add(operation);
      operation.start(cancellation);
      return operation.result.future;
    } on TransportException catch (error) {
      return Future.error(error);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final operation in _operations.toList()) {
      operation.finish(const TransportException(TransportFailure.closed));
    }
    _client.close(force: true);
  }
}

final class _Operation {
  _Operation(this.owner, this.input, this.target);

  final IoEndpointHttpTransport owner;
  final TransportRequest input;
  final Uri target;
  final result = Completer<TransportResponse>();
  io.HttpClientRequest? _request;
  io.HttpClientResponse? _response;
  StreamSubscription<void>? _cancellation;
  StreamSubscription<List<int>>? _upstream;
  StreamController<List<int>>? _body;
  io.RawZLibFilter? _inflater;
  Timer? _timer;
  bool _finished = false;

  /// The upstream waits while the last received chunk still has decoded output.
  bool _inflating = false;
  bool _inflateScheduled = false;

  void start(RequestCancellation? cancellation) {
    _timer = Timer(
      owner._headerTimeout,
      () => finish(const TransportException(TransportFailure.timeout)),
    );
    _cancellation = cancellation?.onCancel.listen(
      (_) => finish(const TransportException(TransportFailure.cancelled)),
    );
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      final boundHeaders = await owner._headers?.call(target) ?? const {};
      if (_finished) return;
      // Host is derived from the validated endpoint, never a caller override.
      if ([
        ...input.headers.keys,
        ...boundHeaders.keys,
      ].any((key) => key.toLowerCase() == 'host')) {
        finish(const TransportException(TransportFailure.invalidRequest));
        return;
      }
      final request = await owner._client.openUrl(input.method, target);
      if (_finished) {
        request.abort();
        return;
      }
      _request = request;
      request.done.ignore();
      request.followRedirects = false;
      // Only the coding decoded below; a caller header may still override it.
      request.headers.set(io.HttpHeaders.acceptEncodingHeader, 'gzip');
      for (final entry in input.headers.entries) {
        request.headers.set(entry.key, entry.value);
      }
      for (final entry in boundHeaders.entries) {
        request.headers.set(entry.key, entry.value);
      }
      if (input.body != null) {
        request.contentLength = input.body!.length;
        request.add(input.body!);
      } else if (input.bodyStream != null) {
        final expected = input.contentLength;
        request.contentLength = expected ?? -1;
        var written = 0;
        await for (final chunk in input.bodyStream!) {
          if (_finished) {
            request.abort();
            return;
          }
          if (chunk.isEmpty) continue;
          if (expected != null && written + chunk.length > expected) {
            finish(const TransportException(TransportFailure.invalidRequest));
            return;
          }
          request.add(chunk);
          written += chunk.length;
          // Active upload progress resets the inactivity header timer.
          _timer?.cancel();
          _timer = Timer(
            owner._headerTimeout,
            () => finish(const TransportException(TransportFailure.timeout)),
          );
        }
        if (expected != null && written != expected) {
          finish(const TransportException(TransportFailure.invalidRequest));
          return;
        }
      }
      final response = await request.close();
      if (_finished) {
        unawaited(response.listen((_) {}).cancel());
        return;
      }
      _response = response;
      _timer?.cancel();
      final headers = <String, List<String>>{};
      response.headers.forEach((name, values) {
        headers[name] = List.of(values);
      });
      if (![...input.headers.keys, ...boundHeaders.keys].any(
            (key) => key.toLowerCase() == io.HttpHeaders.acceptEncodingHeader,
          ) &&
          _isGzip(headers[io.HttpHeaders.contentEncodingHeader])) {
        _inflater = io.RawZLibFilter.inflateFilter(gzip: true);
        // Both describe the compressed entity, not the one handed over.
        headers
          ..remove(io.HttpHeaders.contentEncodingHeader)
          ..remove(io.HttpHeaders.contentLengthHeader);
      }
      final body = StreamController<List<int>>(
        onListen: () {
          if (_finished) return;
          _upstream = response.listen(
            _inflater == null ? (chunk) => _body!.add(chunk) : _inflate,
            onError: (Object error, StackTrace stack) =>
                finish(const TransportException(TransportFailure.connection)),
            onDone: () => finish(),
          );
        },
        onPause: () => _upstream?.pause(),
        onResume: () {
          _upstream?.resume();
          _drain();
        },
        onCancel: () => finish(),
      );
      _body = body;
      result.complete(
        TransportResponse(
          statusCode: response.statusCode,
          headers: headers,
          body: body.stream,
          cancel: () =>
              finish(const TransportException(TransportFailure.cancelled)),
        ),
      );
    } on Object {
      // Native errors can include a sensitive URL, header or argument value.
      finish(const TransportException(TransportFailure.connection));
    }
  }

  static bool _isGzip(List<String>? encodings) =>
      encodings?.length == 1 &&
      const {'gzip', 'x-gzip'}.contains(encodings!.single.trim().toLowerCase());

  void _inflate(List<int> chunk) {
    _upstream!.pause();
    _inflating = true;
    _inflater!.process(chunk, 0, chunk.length);
    _drain();
  }

  /// Hands over one decoded part per turn of the event loop, so the reader can
  /// pause, cancel or apply its own limit, and timers and frames still run,
  /// while a small chunk expands into something huge.
  void _drain() {
    if (!_inflating || _inflateScheduled || _finished || _body!.isPaused) {
      return;
    }
    final List<int>? part;
    try {
      part = _inflater!.processed(flush: false);
    } on FormatException {
      finish(const TransportException(TransportFailure.connection));
      return;
    }
    if (part == null) {
      _inflating = false;
      _upstream!.resume();
      return;
    }
    _body!.add(part);
    _inflateScheduled = true;
    Timer.run(() {
      _inflateScheduled = false;
      _drain();
    });
  }

  void finish([TransportException? error]) {
    if (_finished) return;
    _finished = true;
    _timer?.cancel();
    if (_cancellation != null) unawaited(_cancellation!.cancel());
    if (_upstream != null) unawaited(_upstream!.cancel());
    if (_upstream == null && _response != null) {
      unawaited(_response!.listen((_) {}).cancel());
    }
    if (error != null) {
      _request?.abort(error);
      if (!result.isCompleted) {
        result.completeError(error);
      } else {
        _body?.addError(error);
      }
    } else {
      // Subscription cancellation also releases an unread/paused HTTP body.
      _request?.abort();
    }
    if (_body != null) unawaited(_body!.close());
    owner._operations.remove(this);
  }
}
