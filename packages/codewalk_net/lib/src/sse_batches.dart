import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'http_transport.dart';
import 'sse_decoder.dart';

/// Parses SSE on the caller's event loop, for platforms without isolates.
///
/// Input is taken one chunk at a time and parsed in slices of at most
/// [maxChunkBytes], yielding to the event loop between slices so one large
/// chunk cannot hold the UI. Batches follow the isolate parser's limits.
/// Pausing the result pauses the input and the slicing of a chunk already
/// taken, and cancelling it cancels the input at once, even while no chunk is
/// arriving.
Stream<List<SseFrame>> parseSseBatches(
  Stream<List<int>> input, {
  int maxFrameBytes = defaultTransportByteLimit,
  int maxLineBytes = defaultTransportByteLimit,
  int maxChunkBytes = 64 * 1024,
  int maxBatchFrames = 64,
  int maxBatchBytes = defaultTransportByteLimit,
}) {
  if ([
    maxFrameBytes,
    maxLineBytes,
    maxChunkBytes,
    maxBatchFrames,
    maxBatchBytes,
  ].any((limit) => limit <= 0)) {
    throw ArgumentError('SSE parse limits must be positive.');
  }
  final parser = SseFrameParser(
    maxFrameBytes: maxFrameBytes,
    maxLineBytes: maxLineBytes,
  );
  late final StreamController<List<SseFrame>> output;
  StreamSubscription<List<int>>? source;
  var batch = <SseFrame>[];
  var bytes = 0;
  var busy = false;
  var finished = false;
  Completer<void>? resumed;
  // Chunks are parsed strictly in order, one at a time, and the end of the
  // input, or its error, waits for them: an input may deliver several
  // chunks, then end or fail, while a chunk is still being sliced (for
  // example from inside listen()).
  final queued = Queue<List<int>>();
  var ended = false;
  Object? inputError;
  Future<void>? released;

  // The input is cancelled once, by whoever ends first; the error a parse
  // reports is the outcome, so a failing cancel adds nothing to it.
  // Before the subscription exists there is nothing to cancel yet, and
  // nothing is memoized: onListen releases it once listen() returns.
  Future<void> release() {
    final subscription = source;
    if (subscription == null) return Future.value();
    return released ??= Future.sync(
      subscription.cancel,
    ).catchError((Object _) {});
  }

  void wake() {
    final waiting = resumed;
    resumed = null;
    waiting?.complete();
  }

  // The input runs only while a slice is not being parsed and the output is
  // not paused; one pause at most, so the counts never drift.
  void sync() {
    final subscription = source;
    if (subscription == null || finished) return;
    final hold = busy || output.isPaused;
    if (hold && !subscription.isPaused) subscription.pause();
    if (!hold && subscription.isPaused) subscription.resume();
  }

  void add(SseFrame frame) {
    final length = sseFrameBytes(frame);
    if (length > maxBatchBytes) {
      throw const TransportException(TransportFailure.bodyTooLarge);
    }
    if (batch.length == maxBatchFrames || length > maxBatchBytes - bytes) {
      output.add(batch);
      batch = [];
      bytes = 0;
    }
    batch.add(frame);
    bytes += length;
  }

  void flush() {
    if (batch.isEmpty) return;
    output.add(batch);
    batch = [];
    bytes = 0;
  }

  void fail(Object error) {
    if (finished) return;
    finished = true;
    output.addError(
      error is SseException || error is TransportException
          ? error
          : const TransportException(TransportFailure.connection),
    );
    queued.clear();
    wake();
    unawaited(release());
    unawaited(output.close());
  }

  void done() {
    if (finished) return;
    try {
      final last = parser.finish();
      if (last != null) add(last);
      flush();
    } on Object catch (error) {
      fail(error);
      return;
    }
    finished = true;
    unawaited(output.close());
  }

  Future<void> drain() async {
    if (busy) return;
    busy = true;
    sync();
    try {
      var first = true;
      while (queued.isNotEmpty && !finished) {
        if (!first) {
          await Future<void>.delayed(Duration.zero);
          while (output.isPaused && !finished) {
            await (resumed ??= Completer<void>()).future;
          }
          if (finished || queued.isEmpty) break;
        }
        first = false;
        final chunk = queued.removeFirst();
        for (var offset = 0; offset < chunk.length; offset += maxChunkBytes) {
          if (finished) return;
          final end = min(offset + maxChunkBytes, chunk.length);
          parser.add(chunk.sublist(offset, end)).forEach(add);
          flush();
          if (end < chunk.length) {
            await Future<void>.delayed(Duration.zero);
            // The rest of a taken chunk waits too while the output is paused.
            while (output.isPaused && !finished) {
              await (resumed ??= Completer<void>()).future;
            }
          }
        }
      }
    } on Object catch (error) {
      fail(error);
      return;
    } finally {
      busy = false;
    }
    final error = inputError;
    if (error != null) {
      fail(error);
    } else if (ended) {
      done();
    } else {
      sync();
    }
  }

  output = StreamController<List<SseFrame>>(
    onListen: () {
      source = input.listen(
        (chunk) {
          if (finished || inputError != null) return;
          queued.add(chunk);
          unawaited(drain());
        },
        onError: (Object error) {
          if (busy) {
            inputError ??= error;
          } else {
            fail(error);
          }
        },
        onDone: () {
          ended = true;
          if (!busy) done();
        },
      );
      // An input that emitted, failed or ended while it was being listened
      // to is held or released now that its subscription exists.
      if (finished) {
        unawaited(release());
      } else {
        sync();
      }
    },
    onPause: sync,
    onResume: () {
      sync();
      wake();
    },
    onCancel: () {
      finished = true;
      queued.clear();
      wake();
      return release();
    },
  );
  return output.stream;
}
