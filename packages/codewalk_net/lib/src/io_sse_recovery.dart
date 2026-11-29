import 'io_isolate_sse.dart';
import 'streaming_sse_recovery.dart';

/// [SseRecovery] parsing in a worker isolate, so a large stream never stalls
/// the UI isolate.
final class IoSseRecovery extends SseRecovery {
  IoSseRecovery(
    super.transport,
    super.path, {
    super.headers,
    super.policy,
    super.connectedWhen,
    super.random,
    super.now,
  }) : super(parser: parseSseInIsolate);
}
