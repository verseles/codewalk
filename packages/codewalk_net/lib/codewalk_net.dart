/// Platform-neutral HTTP and SSE primitives for harness adapters.
///
/// IO implementations are exposed separately by `codewalk_net_io.dart`.
library;

export 'src/http_transport.dart';
export 'src/sse_decoder.dart';
export 'src/sse_http.dart';
export 'src/endpoint_auth.dart';
export 'src/websocket_transport.dart';
export 'src/sse_recovery.dart';
export 'src/sse_batches.dart';
export 'src/streaming_sse_recovery.dart';
