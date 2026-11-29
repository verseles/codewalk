import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'browser_reach.dart';
import 'endpoint_target.dart';
import 'http_transport.dart';

/// Per-endpoint HTTP in a browser, over Fetch. Like the IO transport, it never
/// follows a redirect or retries, and it sends credentials only as the
/// explicit headers bound to this endpoint: no cookies, no referrer, no cache.
///
/// The browser hides why a request failed (CORS, DNS, TLS, a refused
/// connection or a denied network permission all look alike), so every such
/// failure is [TransportFailure.connection]. A plain HTTP endpoint the page
/// could only reach as blocked mixed content fails with
/// [TransportFailure.invalidTarget] before anything is sent.
final class WebEndpointHttpTransport implements EndpointHttpTransport {
  WebEndpointHttpTransport({
    required Uri endpoint,
    EndpointHeaders? headers,
    Duration headerTimeout = const Duration(seconds: 30),
    this.maxBufferedUploadBytes = defaultTransportByteLimit,
    this.uploadTimeout = const Duration(minutes: 5),
    Uri? page,
    bool? localNetworkAccess,
  }) : _targetPolicy = EndpointTarget(endpoint),
       _headers = headers,
       _headerTimeout = headerTimeout {
    if (headerTimeout <= Duration.zero ||
        uploadTimeout <= Duration.zero ||
        maxBufferedUploadBytes <= 0) {
      throw ArgumentError('Transport limits must be positive.');
    }
    reach = browserReachFor(
      page: page ?? Uri.base,
      endpoint: _targetPolicy.endpoint,
      localNetworkAccess:
          localNetworkAccess ?? browserSupportsLocalNetworkAccess(),
    );
  }

  /// Uploads are sent whole: a streamed request body needs HTTP/2, which a
  /// plain `opencode serve` does not speak.
  final int maxBufferedUploadBytes;

  /// How long a gathered upload may take to send and be answered. The
  /// browser does not report upload progress, so the header timeout, which
  /// IO re-arms on every written chunk, cannot bound it.
  final Duration uploadTimeout;

  /// How this page reaches the endpoint, fixed for the transport's life.
  late final BrowserReach reach;

  @override
  Uri get endpoint => _targetPolicy.endpoint;
  final EndpointTarget _targetPolicy;
  final EndpointHeaders? _headers;
  final Duration _headerTimeout;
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
    if (reach == BrowserReach.blocked) {
      return Future.error(
        const TransportException(TransportFailure.invalidTarget),
      );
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
  }
}

/// Whether this browser knows Chromium's Local Network Access request option,
/// which lets an HTTPS page reach plain HTTP on a private address.
bool browserSupportsLocalNetworkAccess() {
  try {
    final request = web.Request(
      'about:blank'.toJS,
      web.RequestInit(targetAddressSpace: 'local'),
    );
    return (request as JSObject)
            .getProperty<JSAny?>('targetAddressSpace'.toJS)
            ?.dartify() ==
        'local';
  } on Object {
    return false;
  }
}

// Headers the browser owns or would reject; the transport drops them.
const _browserHeaders = {'accept-encoding', 'content-length', 'connection'};

final class _Operation {
  _Operation(this.owner, this.input, this.target);

  final WebEndpointHttpTransport owner;
  final TransportRequest input;
  final Uri target;
  final result = Completer<TransportResponse>();
  final _abort = web.AbortController();
  StreamSubscription<void>? _cancellation;
  StreamSubscription<List<int>>? _upload;
  Completer<Uint8List?>? _uploadDone;
  StreamController<List<int>>? _body;
  web.ReadableStreamDefaultReader? _reader;
  Timer? _timer;
  bool _finished = false;
  bool _reading = false;

  void _arm([Duration? timeout]) {
    _timer?.cancel();
    _timer = Timer(
      timeout ?? owner._headerTimeout,
      () => finish(const TransportException(TransportFailure.timeout)),
    );
  }

  void start(RequestCancellation? cancellation) {
    _arm();
    _cancellation = cancellation?.onCancel.listen(
      (_) => finish(const TransportException(TransportFailure.cancelled)),
    );
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      final boundHeaders = await owner._headers?.call(target) ?? const {};
      if (_finished) return;
      final headers = web.Headers();
      for (final entry in [...input.headers.entries, ...boundHeaders.entries]) {
        final name = entry.key.toLowerCase();
        // Host and cookies come from the browser, never from a caller.
        if (name == 'host' || name == 'cookie') {
          finish(const TransportException(TransportFailure.invalidRequest));
          return;
        }
        if (_browserHeaders.contains(name)) continue;
        headers.set(entry.key, entry.value);
      }
      final body = input.body ?? await _buffered();
      if (_finished) return;
      if (input.bodyStream != null) _arm(owner.uploadTimeout);
      final init = web.RequestInit(
        method: input.method,
        headers: headers,
        mode: 'cors',
        credentials: 'omit',
        redirect: 'manual',
        cache: 'no-store',
        referrerPolicy: 'no-referrer',
        signal: _abort.signal,
      );
      // A request's own body is a read-only view, which the browser cannot
      // take as is; buffered bodies are already plain bytes.
      if (body != null) {
        init.body = (input.body == null ? body : Uint8List.fromList(body)).toJS;
      }
      switch (owner.reach) {
        case BrowserReach.local:
          init.targetAddressSpace = 'local';
        case BrowserReach.direct ||
            BrowserReach.loopback ||
            BrowserReach.blocked:
          break;
      }
      final response = await web.window
          .fetch(target.toString().toJS, init)
          .toDart;
      if (_finished) return;
      if (response.type == 'opaqueredirect') {
        // Nothing is followed and no credential leaves this endpoint.
        finish(const TransportException(TransportFailure.invalidResponse));
        return;
      }
      _timer?.cancel();
      final stream = response.body;
      if (stream != null) {
        _reader = stream.getReader() as web.ReadableStreamDefaultReader;
      }
      final controller = StreamController<List<int>>(
        onListen: () => unawaited(_pump()),
        onResume: () => unawaited(_pump()),
        onCancel: () => finish(),
      );
      _body = controller;
      result.complete(
        TransportResponse(
          statusCode: response.status,
          headers: _headersOf(response.headers),
          body: controller.stream,
          cancel: () =>
              finish(const TransportException(TransportFailure.cancelled)),
        ),
      );
    } on TransportException catch (error) {
      finish(error);
    } on Object {
      // A browser error may carry the URL; only the failure kind is kept.
      finish(const TransportException(TransportFailure.connection));
    }
  }

  // The whole body is gathered before Fetch starts. Each chunk re-arms the
  // timer, as the IO transport does while it writes, so a slow but moving
  // upload is not cut off; finish() cancels the source while it waits. A
  // declared length is filled in place; otherwise chunks are copied.
  Future<Uint8List?> _buffered() async {
    final source = input.bodyStream;
    if (source == null) return null;
    final expected = input.contentLength;
    final limit = owner.maxBufferedUploadBytes;
    if (expected != null && expected > limit) {
      throw const TransportException(TransportFailure.bodyTooLarge);
    }
    final exact = expected == null ? null : Uint8List(expected);
    final copies = expected == null ? BytesBuilder() : null;
    var length = 0;
    final done = _uploadDone = Completer<Uint8List?>();
    void fail(TransportException error) {
      if (!done.isCompleted) done.completeError(error);
      _cancelUpload();
    }

    final subscription = source.listen(
      (chunk) {
        if (_finished || done.isCompleted || chunk.isEmpty) return;
        if (length + chunk.length > limit) {
          fail(const TransportException(TransportFailure.bodyTooLarge));
          return;
        }
        if (expected != null && length + chunk.length > expected) {
          fail(const TransportException(TransportFailure.invalidRequest));
          return;
        }
        if (exact != null) {
          exact.setRange(length, length + chunk.length, chunk);
        } else {
          copies!.add(chunk);
        }
        length += chunk.length;
        _arm();
      },
      onError: (Object error) => fail(
        error is TransportException
            ? error
            : const TransportException(TransportFailure.connection),
      ),
      onDone: () {
        if (done.isCompleted) return;
        if (expected != null && length != expected) {
          done.completeError(
            const TransportException(TransportFailure.invalidRequest),
          );
        } else {
          done.complete(exact ?? copies!.takeBytes());
        }
      },
    );
    _upload = subscription;
    // A source that emits while it is being listened to may have settled
    // the upload before the subscription existed.
    if (done.isCompleted || _finished) _cancelUpload();
    try {
      return await done.future;
    } finally {
      // Nothing keeps the gathered bytes once the run has them.
      _upload = null;
      _uploadDone = null;
    }
  }

  void _cancelUpload() {
    final upload = _upload;
    _upload = null;
    if (upload != null) {
      unawaited(Future.sync(upload.cancel).catchError((Object _) {}));
    }
  }

  // One read at a time, and none while the consumer is paused.
  Future<void> _pump() async {
    final controller = _body;
    if (_reading || controller == null) return;
    final reader = _reader;
    if (reader == null) {
      finish();
      return;
    }
    _reading = true;
    try {
      while (!_finished && !controller.isPaused) {
        final chunk = await reader.read().toDart;
        if (_finished) return;
        if (chunk.done) {
          finish();
          return;
        }
        final value = chunk.value;
        if (value != null) controller.add((value as JSUint8Array).toDart);
      }
    } on Object {
      finish(const TransportException(TransportFailure.connection));
    } finally {
      _reading = false;
    }
  }

  void finish([TransportException? error]) {
    if (_finished) return;
    _finished = true;
    _timer?.cancel();
    if (_cancellation != null) unawaited(_cancellation!.cancel());
    _cancelUpload();
    if (_uploadDone?.isCompleted == false) _uploadDone!.complete(null);
    _abort.abort();
    final reader = _reader;
    if (reader != null) {
      unawaited(reader.cancel().toDart.catchError((_) => null));
    }
    if (error != null) {
      if (!result.isCompleted) {
        result.completeError(error);
      } else {
        _body?.addError(error);
      }
    }
    if (_body != null) unawaited(_body!.close());
    owner._operations.remove(this);
  }
}

extension on web.Headers {
  external void forEach(JSFunction callback);
}

/// Only the headers the server exposes to this origin are visible.
Map<String, List<String>> _headersOf(web.Headers headers) {
  final result = <String, List<String>>{};
  headers.forEach(
    ((JSString value, JSString name) {
      result.putIfAbsent(name.toDart.toLowerCase(), () => []).add(value.toDart);
    }).toJS,
  );
  return result;
}
