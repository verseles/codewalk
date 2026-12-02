import 'package:codewalk_net/codewalk_net_web.dart';
import 'package:harness_opencode/harness_opencode.dart';

/// The browser has no separate connect phase, so a [connectionTimeout] a
/// caller asks for (a probe that should fail fast) bounds the whole wait for
/// response headers. Uploads are held in memory before they are sent, up to
/// the largest attachment OpenCode accepts.
EndpointHttpTransport createEndpointTransport({
  required Uri endpoint,
  EndpointHeaders? headers,
  Duration? connectionTimeout,
  Duration headerTimeout = const Duration(seconds: 30),
}) => WebEndpointHttpTransport(
  endpoint: endpoint,
  headers: headers,
  maxBufferedUploadBytes: openCodeMaxUploadBytes,
  headerTimeout: connectionTimeout != null && connectionTimeout < headerTimeout
      ? connectionTimeout
      : headerTimeout,
);

RecoveringSseConnection createRecoveringSse(
  EndpointHttpTransport transport,
  String path, {
  bool Function(SseFrame)? connectedWhen,
  SseRecoveryPolicy policy = const SseRecoveryPolicy(),
}) => SseRecovery(
  transport,
  path,
  parser: parseSseBatches,
  connectedWhen: connectedWhen,
  policy: policy,
);

/// Plain HTTP that this HTTPS page could only reach as blocked mixed content.
bool endpointBlockedByBrowser(Uri endpoint) =>
    browserReachFor(
      page: Uri.base,
      endpoint: endpoint,
      localNetworkAccess: browserSupportsLocalNetworkAccess(),
    ) ==
    BrowserReach.blocked;

/// Browser WebSocket transport; callers authenticate with a one-time ticket in
/// the query string because browser WebSockets cannot set custom headers.
EndpointWebSocketTransport createEndpointWebSocketTransport({
  required Uri endpoint,
  EndpointHeaders? headers,
  Duration handshakeTimeout = const Duration(seconds: 30),
}) => WebEndpointWebSocketTransport(
  endpoint: endpoint,
  handshakeTimeout: handshakeTimeout,
);
