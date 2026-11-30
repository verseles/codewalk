// No dart:io here, so the same file runs on the VM and in a browser.
import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net.dart';
import 'package:test/test.dart';

String frames(int count, {String prefix = 'f'}) => [
  for (var index = 0; index < count; index++) 'data: $prefix$index\n\n',
].join();

Future<List<List<SseFrame>>> batches(
  List<List<int>> chunks, {
  int maxChunkBytes = 64 * 1024,
  int maxBatchFrames = 64,
  int maxBatchBytes = defaultTransportByteLimit,
}) => parseSseBatches(
  Stream.fromIterable(chunks),
  maxChunkBytes: maxChunkBytes,
  maxBatchFrames: maxBatchFrames,
  maxBatchBytes: maxBatchBytes,
).toList();

void main() {
  test(
    'frames match the decoder, in order, in batches of the frame cap',
    () async {
      final source = utf8.encode(frames(10));
      final expected = await Stream<List<int>>.value(
        source,
      ).transform(SseDecoder()).map((f) => f.data).toList();
      final result = await batches([source], maxBatchFrames: 4);
      expect(result.map((b) => b.length), [4, 4, 2]);
      expect(result.expand((b) => b).map((f) => f.data), expected);
    },
  );

  test('a batch never exceeds its byte cap', () async {
    final result = await batches([
      utf8.encode(frames(6, prefix: 'xxxx')),
    ], maxBatchBytes: 12);
    for (final batch in result) {
      expect(
        batch.map(sseFrameBytes).fold<int>(0, (a, b) => a + b),
        lessThanOrEqualTo(12),
      );
    }
    expect(result.expand((b) => b), hasLength(6));
  });

  test('one chunk is parsed in slices with the same frames', () async {
    final source = utf8.encode(frames(500));
    final whole = await batches([source]);
    final sliced = await batches([source], maxChunkBytes: 7);
    expect(
      sliced.expand((b) => b).map((f) => f.data),
      whole.expand((b) => b).map((f) => f.data),
    );
  });

  test('a frame above the batch byte cap fails as too large', () async {
    await expectLater(
      batches([utf8.encode('data: ${'x' * 40}\n\n')], maxBatchBytes: 16),
      throwsA(
        isA<TransportException>().having(
          (e) => e.failure,
          'failure',
          TransportFailure.bodyTooLarge,
        ),
      ),
    );
  });

  test(
    'a decoder failure passes through, another input error is a connection failure',
    () async {
      await expectLater(
        parseSseBatches(
          Stream.value(utf8.encode('data: ${'x' * 40}\n\n')),
          maxLineBytes: 8,
        ).toList(),
        throwsA(isA<SseException>()),
      );
      await expectLater(
        parseSseBatches(Stream<List<int>>.error(StateError('reset'))).toList(),
        throwsA(
          isA<TransportException>().having(
            (e) => e.failure,
            'failure',
            TransportFailure.connection,
          ),
        ),
      );
    },
  );

  test(
    'pausing the batches pauses the input and cancelling cancels it',
    () async {
      var cancelled = false;
      final input = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final received = <List<SseFrame>>[];
      final subscription = parseSseBatches(input.stream).listen(received.add);
      input.add(utf8.encode(frames(1)));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      subscription.pause();
      input.add(utf8.encode(frames(1)));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(input.isPaused, isTrue);
      subscription.resume();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(2));
      await subscription.cancel();
      expect(cancelled, isTrue);
    },
  );

  // One taken chunk sliced in ten-byte steps: a valid frame, then a frame
  // over its cap that fails the parse only if slicing goes on.
  List<int> poisoned() => utf8.encode('${frames(1)}data: ${'x' * 40}\n\n');

  test('a paused consumer stops the slicing of a taken chunk', () async {
    var cancelled = false;
    final input = StreamController<List<int>>(onCancel: () => cancelled = true);
    final received = <List<SseFrame>>[];
    final errors = <Object>[];
    late final StreamSubscription<List<SseFrame>> subscription;
    subscription =
        parseSseBatches(
          input.stream,
          maxChunkBytes: 10,
          maxFrameBytes: 16,
        ).listen((batch) {
          received.add(batch);
          subscription.pause();
        }, onError: errors.add);
    input.add(poisoned());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(received, hasLength(1));
    expect(errors, isEmpty);
    expect(cancelled, isFalse);
    subscription.resume();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(errors, hasLength(1));
    expect(cancelled, isTrue);
  });

  test('cancelling while a taken chunk waits releases the input', () async {
    var cancelled = false;
    final input = StreamController<List<int>>(onCancel: () => cancelled = true);
    late final StreamSubscription<List<SseFrame>> subscription;
    subscription = parseSseBatches(
      input.stream,
      maxChunkBytes: 10,
    ).listen((_) => subscription.pause());
    input.add(utf8.encode(frames(6)));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await subscription.cancel().timeout(const Duration(seconds: 2));
    expect(cancelled, isTrue);
  });

  test('a failing input cancel does not escape a parse error', () async {
    final input = StreamController<List<int>>(
      onCancel: () => throw StateError('cleanup failed'),
    );
    final errors = <Object>[];
    final closed = Completer<void>();
    parseSseBatches(
      input.stream,
      maxChunkBytes: 10,
      maxFrameBytes: 16,
    ).listen((_) {}, onError: errors.add, onDone: closed.complete);
    input.add(poisoned());
    await closed.future.timeout(const Duration(seconds: 2));
    expect(errors, hasLength(1));
    expect(errors.single, isNot(isA<StateError>()));
  });

  test('an input that fails while it is listened to is released', () async {
    final released = Completer<void>();
    final errors = <Object>[];
    final closed = Completer<void>();
    parseSseBatches(
      _EagerStream(poisoned(), onCancel: () => released.complete()),
      maxFrameBytes: 16,
    ).listen((_) {}, onError: errors.add, onDone: closed.complete);
    await closed.future.timeout(const Duration(seconds: 2));
    await released.future.timeout(const Duration(seconds: 2));
    expect(errors, hasLength(1));
  });

  test('chunks and the end delivered during listen keep their order', () async {
    final received = await parseSseBatches(
      _EagerStream.ending(utf8.encode(frames(5)), [
        utf8.encode(frames(2, prefix: 'g')),
      ]),
      maxChunkBytes: 10,
    ).expand((batch) => batch).map((frame) => frame.data).toList();
    expect(received, ['f0', 'f1', 'f2', 'f3', 'f4', 'g0', 'g1']);
  });

  test('an input error during listen follows the frames before it', () async {
    final received = <String>[];
    final errors = <Object>[];
    final closed = Completer<void>();
    parseSseBatches(
      _EagerStream.ending(
        utf8.encode(frames(3)),
        const [],
        error: const TransportException(TransportFailure.connection),
      ),
      maxChunkBytes: 10,
    ).listen(
      (batch) => received.addAll(batch.map((frame) => frame.data)),
      onError: errors.add,
      onDone: closed.complete,
    );
    await closed.future.timeout(const Duration(seconds: 2));
    expect(received, ['f0', 'f1', 'f2']);
    expect(errors, hasLength(1));
  });

  test('limits must be positive', () {
    expect(
      () => parseSseBatches(const Stream.empty(), maxChunkBytes: 0),
      throwsArgumentError,
    );
  });
}

/// A stream that delivers its chunk from inside listen(), before the caller
/// holds the subscription, as a custom source may.
final class _EagerStream extends Stream<List<int>> {
  _EagerStream(this.chunk, {required this.onCancel})
    : more = const [],
      end = false;
  _EagerStream.ending(this.chunk, this.more, {this.error})
    : onCancel = _none,
      end = error == null;
  final List<int> chunk;
  final List<List<int>> more;
  final void Function() onCancel;
  final bool end;
  Object? error;
  static void _none() {}

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    onData?.call(chunk);
    for (final next in more) {
      onData?.call(next);
    }
    final failure = error;
    if (failure != null && onError is void Function(Object)) onError(failure);
    if (end) onDone?.call();
    return StreamController<List<int>>(onCancel: onCancel).stream.listen(null);
  }
}
