import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'browser_reach.dart';
import 'endpoint_target.dart';
import 'http_transport.dart';
import 'web_endpoint_transport.dart';
import 'websocket_transport.dart';

/// Browser WebSocket transport for one endpoint origin (#291).
///
/// Browser WebSockets cannot attach arbitrary HTTP headers (such as Basic auth);
/// callers authorize connections with a short-lived ticket in the path query
/// and must pass empty [headers]. Error messages never include the resolved URL
/// or query string so single-use tickets cannot leak into diagnostics.
final class WebEndpointWebSocketTransport
    implements EndpointWebSocketTransport {
  WebEndpointWebSocketTransport({
    required Uri endpoint,
    this.handshakeTimeout = const Duration(seconds: 30),
    this.maxMessageBytes = defaultTransportByteLimit,
    Uri? page,
    bool? localNetworkAccess,
  }) : _targetPolicy = EndpointTarget(endpoint) {
    if (handshakeTimeout <= Duration.zero || maxMessageBytes <= 0) {
      throw ArgumentError('Transport limits must be positive.');
    }
    reach = browserReachFor(
      page: page ?? Uri.base,
      endpoint: _targetPolicy.endpoint,
      localNetworkAccess:
          localNetworkAccess ?? browserSupportsLocalNetworkAccess(),
    );
  }

  final Duration handshakeTimeout;
  final int maxMessageBytes;
  late final BrowserReach reach;

  final EndpointTarget _targetPolicy;
  final _attempts = <_WebUpgrade>{};
  final _sessions = <_WebWebSocketSession>{};
  bool _closed = false;

  @override
  Uri get endpoint => _targetPolicy.endpoint;

  @override
  bool get isClosed => _closed;

  @override
  Future<EndpointWebSocket> connect(
    String path, {
    Map<String, String> headers = const {},
    RequestCancellation? cancellation,
  }) {
    if (_closed) {
      return Future.error(const TransportException(TransportFailure.closed));
    }
    if (cancellation?.isCancelled ?? false) {
      return Future.error(const TransportException(TransportFailure.cancelled));
    }
    if (reach == BrowserReach.blocked || headers.isNotEmpty) {
      return Future.error(
        const TransportException(TransportFailure.invalidTarget),
      );
    }
    try {
      final resolved = _targetPolicy.resolve(path);
      final wsUri = resolved.replace(
        scheme: resolved.scheme == 'https' ? 'wss' : 'ws',
      );
      final attempt = _WebUpgrade(this, wsUri);
      _attempts.add(attempt);
      attempt.start(cancellation);
      return attempt.result.future;
    } on TransportException catch (error) {
      return Future.error(error);
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    for (final attempt in _attempts.toList()) {
      attempt.fail(TransportFailure.closed);
    }
    for (final session in _sessions.toList()) {
      session.fail(TransportFailure.closed);
    }
  }
}

final class _WebUpgrade {
  _WebUpgrade(this._transport, this._wsUri);

  final WebEndpointWebSocketTransport _transport;
  final Uri _wsUri;
  final result = Completer<EndpointWebSocket>();
  web.WebSocket? _socket;
  Timer? _timer;
  StreamSubscription<void>? _cancelSub;
  bool _settled = false;

  void start(RequestCancellation? cancellation) {
    _cancelSub = cancellation?.onCancel.listen((_) {
      fail(TransportFailure.cancelled);
    });
    if (_settled) return;
    _timer = Timer(_transport.handshakeTimeout, () {
      fail(TransportFailure.timeout);
    });
    final web.WebSocket socket;
    try {
      socket = web.WebSocket(_wsUri.toString())..binaryType = 'arraybuffer';
    } on Object {
      fail(TransportFailure.connection);
      return;
    }
    _socket = socket;
    socket.onopen = ((JSAny? _) {
      if (_settled) return;
      _settled = true;
      _timer?.cancel();
      unawaited(_cancelSub?.cancel());
      _transport._attempts.remove(this);
      final session = _WebWebSocketSession(_transport, socket);
      _transport._sessions.add(session);
      result.complete(session);
    }).toJS;
    socket.onerror = ((JSAny? _) {
      fail(TransportFailure.connection);
    }).toJS;
    socket.onclose = ((web.CloseEvent event) {
      fail(TransportFailure.connection);
    }).toJS;
  }

  void fail(TransportFailure failure) {
    if (_settled) return;
    _settled = true;
    _timer?.cancel();
    unawaited(_cancelSub?.cancel());
    _transport._attempts.remove(this);
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      socket.onopen = null;
      socket.onerror = null;
      socket.onclose = null;
      try {
        socket.close(1000);
      } on Object {
        // Ignore close errors during failed handshake teardown.
      }
    }
    if (!result.isCompleted) {
      result.completeError(TransportException(failure));
    }
  }
}

final class _WebWebSocketSession implements EndpointWebSocket {
  _WebWebSocketSession(this._transport, this._socket) {
    _socket.onopen = null;
    _socket.onmessage = ((web.MessageEvent event) {
      if (_closed) return;
      final data = event.data;
      if (data.isA<JSString>()) {
        final text = (data as JSString).toDart;
        if (utf8.encode(text).length > _transport.maxMessageBytes) {
          _protocolFail(TransportFailure.bodyTooLarge, closeCode: 1009);
          return;
        }
        _messages.add(WebSocketText(text));
        return;
      }
      if (data.isA<JSArrayBuffer>()) {
        final bytes = (data as JSArrayBuffer).toDart.asUint8List();
        if (bytes.length > _transport.maxMessageBytes) {
          _protocolFail(TransportFailure.bodyTooLarge, closeCode: 1009);
          return;
        }
        _messages.add(WebSocketBinary(bytes));
      }
    }).toJS;
    _socket.onerror = ((JSAny? _) {
      if (!_closed) _sawError = true;
    }).toJS;
    _socket.onclose = ((web.CloseEvent event) {
      _closeCode = event.code;
      if (_closed) return;
      _finish(error: _sawError ? TransportFailure.connection : null);
    }).toJS;
  }

  final WebEndpointWebSocketTransport _transport;
  final web.WebSocket _socket;
  final _messages = StreamController<WebSocketMessage>();
  bool _closed = false;
  bool _sawError = false;
  int? _closeCode;

  @override
  Stream<WebSocketMessage> get messages => _messages.stream;

  @override
  bool get isClosed => _closed;

  @override
  int? get closeCode => _closeCode;

  @override
  Future<void> sendText(String text) async {
    if (_closed || _socket.readyState != web.WebSocket.OPEN) {
      throw const TransportException(TransportFailure.closed);
    }
    try {
      _socket.send(text.toJS);
    } on Object {
      throw const TransportException(TransportFailure.connection);
    }
  }

  @override
  Future<void> sendBytes(List<int> bytes) async {
    if (_closed || _socket.readyState != web.WebSocket.OPEN) {
      throw const TransportException(TransportFailure.closed);
    }
    try {
      _socket.send(Uint8List.fromList(bytes).toJS);
    } on Object {
      throw const TransportException(TransportFailure.connection);
    }
  }

  @override
  Future<void> close({int code = 1000, String reason = ''}) async {
    if (_closed) return;
    _closeCode ??= code;
    try {
      _socket.close(code, reason);
    } on Object {
      // Ignore browser close errors on an already closing socket.
    }
    _finish();
  }

  void fail(TransportFailure failure) {
    if (_closed) return;
    try {
      _socket.close(1000);
    } on Object {
      // Ignore teardown close errors.
    }
    _finish(error: failure);
  }

  void _protocolFail(TransportFailure failure, {required int closeCode}) {
    if (_closed) return;
    _closeCode ??= closeCode;
    try {
      _socket.close(closeCode);
    } on Object {
      // Ignore close errors.
    }
    _finish(error: failure);
  }

  void _finish({TransportFailure? error}) {
    if (_closed) return;
    _closed = true;
    _transport._sessions.remove(this);
    _socket.onmessage = null;
    _socket.onerror = null;
    _socket.onclose = null;
    if (error != null && !_messages.isClosed) {
      _messages.addError(TransportException(error));
    }
    if (!_messages.isClosed) {
      unawaited(_messages.close());
    }
  }
}
