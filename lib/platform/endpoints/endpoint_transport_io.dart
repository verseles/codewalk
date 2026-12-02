import 'package:codewalk_net/codewalk_net_io.dart';

EndpointHttpTransport createEndpointTransport({
  required Uri endpoint,
  EndpointHeaders? headers,
  Duration? connectionTimeout,
  Duration headerTimeout = const Duration(seconds: 30),
}) => IoEndpointHttpTransport(
  endpoint: endpoint,
  headers: headers,
  connectionTimeout: connectionTimeout ?? const Duration(seconds: 15),
  headerTimeout: headerTimeout,
);

RecoveringSseConnection createRecoveringSse(
  EndpointHttpTransport transport,
  String path, {
  bool Function(SseFrame)? connectedWhen,
  SseRecoveryPolicy policy = const SseRecoveryPolicy(),
}) => IoSseRecovery(
  transport,
  path,
  connectedWhen: connectedWhen,
  policy: policy,
);

/// A native app reaches any address it can route to.
bool endpointBlockedByBrowser(Uri endpoint) => false;

EndpointWebSocketTransport createEndpointWebSocketTransport({
  required Uri endpoint,
  EndpointHeaders? headers,
  Duration handshakeTimeout = const Duration(seconds: 30),
}) => IoEndpointWebSocketTransport(
  endpoint: endpoint,
  headers: headers,
  handshakeTimeout: handshakeTimeout,
);
