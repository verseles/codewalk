@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net_web.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

late StreamChannel<Object?> fixture;
late Stream<Object?> replies;
late Uri server;

WebEndpointHttpTransport transport({
  EndpointHeaders? headers,
  Duration headerTimeout = const Duration(seconds: 10),
}) {
  final result = WebEndpointHttpTransport(
    endpoint: server,
    headers: headers,
    headerTimeout: headerTimeout,
  );
  addTearDown(result.close);
  return result;
}

Future<Map<String, Object?>> echo(
  WebEndpointHttpTransport client,
  TransportRequest request,
) async {
  final response = await client.send(request);
  return jsonDecode(utf8.decode(await response.readBytes()))
      as Map<String, Object?>;
}

TypeMatcher<TransportException> failure(TransportFailure kind) =>
    isA<TransportException>().having((e) => e.failure, 'failure', kind);

void main() {
  setUpAll(() async {
    fixture = spawnHybridUri('support/browser_fixture_server.dart');
    replies = fixture.stream.asBroadcastStream();
    final ready = await replies.first as Map;
    server = Uri.parse('http://127.0.0.1:${ready['port']}/');
  });

  tearDownAll(() => fixture.sink.close());

  test('sends the bound headers, the body and no cookie or referrer', () async {
    final reply = await echo(
      transport(headers: (_) => {'Authorization': 'Basic c2VjcmV0'}),
      TransportRequest(
        method: 'POST',
        path: 'echo',
        headers: {'x-custom': 'one', 'content-type': 'text/plain'},
        body: utf8.encode('hello'),
      ),
    );
    expect(reply['method'], 'POST');
    expect(reply['authorization'], 'Basic c2VjcmV0');
    expect(reply['custom'], 'one');
    expect(reply['body'], 'hello');
    expect(reply['cookie'], isNull);
    expect(reply['referer'], isNull);
  });

  test('a streamed body is sent whole and must match its length', () async {
    final client = transport();
    final reply = await echo(
      client,
      TransportRequest(
        method: 'PUT',
        path: 'echo',
        bodyStream: Stream.fromIterable([utf8.encode('ab'), utf8.encode('c')]),
        contentLength: 3,
      ),
    );
    expect(reply['body'], 'abc');
    await expectLater(
      client.send(
        TransportRequest(
          method: 'PUT',
          path: 'echo',
          bodyStream: Stream.value(utf8.encode('abcd')),
          contentLength: 3,
        ),
      ),
      throwsA(failure(TransportFailure.invalidRequest)),
    );
  });

  test(
    'only the headers the server exposes are visible, in lower case',
    () async {
      final response = await transport().send(
        TransportRequest(method: 'GET', path: 'echo'),
      );
      expect(response.statusCode, 200);
      expect(response.header('X-Exposed'), 'yes');
      expect(response.headers.containsKey('x-hidden'), isFalse);
      response.cancel();
    },
  );

  test('a host or cookie header is refused before anything is sent', () async {
    for (final name in ['Host', 'cookie']) {
      await expectLater(
        transport().send(
          TransportRequest(method: 'GET', path: 'echo', headers: {name: 'x'}),
        ),
        throwsA(failure(TransportFailure.invalidRequest)),
      );
    }
  });

  test('a redirect is refused and its target is never reached', () async {
    await expectLater(
      transport(
        headers: (_) => {'Authorization': 'Basic c2VjcmV0'},
      ).send(TransportRequest(method: 'GET', path: 'redirect')),
      throwsA(failure(TransportFailure.invalidResponse)),
    );
    final hits = replies.first;
    fixture.sink.add('targetHits');
    expect(await hits, 0);
  });

  test(
    'a response the server does not open to this origin is a connection failure',
    () async {
      await expectLater(
        transport().send(TransportRequest(method: 'GET', path: 'no-cors')),
        throwsA(failure(TransportFailure.connection)),
      );
    },
  );

  test('cancelling, timing out and closing each end the request', () async {
    final cancellation = RequestCancellation();
    final pending = transport().send(
      TransportRequest(method: 'GET', path: 'slow'),
      cancellation: cancellation,
    );
    cancellation.cancel();
    await expectLater(pending, throwsA(failure(TransportFailure.cancelled)));

    await expectLater(
      transport(
        headerTimeout: const Duration(milliseconds: 200),
      ).send(TransportRequest(method: 'GET', path: 'slow')),
      throwsA(failure(TransportFailure.timeout)),
    );

    final client = transport();
    final open = client.send(TransportRequest(method: 'GET', path: 'slow'));
    client.close();
    await expectLater(open, throwsA(failure(TransportFailure.closed)));
    await expectLater(
      client.send(TransportRequest(method: 'GET', path: 'echo')),
      throwsA(failure(TransportFailure.closed)),
    );
  });

  test('a body over the read cap fails as too large', () async {
    final response = await transport().send(
      TransportRequest(method: 'GET', path: 'big'),
    );
    await expectLater(
      response.readBytes(maxBytes: 1024),
      throwsA(failure(TransportFailure.bodyTooLarge)),
    );
  });

  test('an event stream arrives frame by frame through SSE recovery', () async {
    final recovery = SseRecovery(
      transport(),
      'stream',
      parser: parseSseBatches,
    );
    addTearDown(recovery.close);
    final frames = <String>[];
    final done = Completer<void>();
    final subscription = recovery.updates.listen((update) {
      if (update is SseConnected) recovery.releaseGeneration(update.generation);
      if (update is SseBatch) {
        frames.addAll(update.frames.map((frame) => frame.data));
        if (frames.length >= 3 && !done.isCompleted) done.complete();
      }
    });
    addTearDown(subscription.cancel);
    await done.future.timeout(const Duration(seconds: 10));
    expect(frames.take(3), ['tick0', 'tick1', 'tick2']);
  });

  test('cancelling an open stream releases it', () async {
    final closed = replies.firstWhere((message) => message == 'foreverClosed');
    final response = await transport().send(
      TransportRequest(method: 'GET', path: 'forever'),
    );
    // Taking the first chunk cancels the body subscription.
    final first = await response.body.first;
    expect(utf8.decode(first), contains('first'));
    await closed.timeout(const Duration(seconds: 10));
  });

  test('a slow upload that keeps moving is not cut off', () async {
    Stream<List<int>> trickle() async* {
      for (var index = 0; index < 4; index++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        yield utf8.encode('$index');
      }
    }

    final reply = await echo(
      transport(headerTimeout: const Duration(milliseconds: 400)),
      TransportRequest(
        method: 'POST',
        path: 'echo',
        bodyStream: trickle(),
        contentLength: 4,
      ),
    );
    expect(reply['body'], '0123');
  });

  test('cancelling a stalled upload releases its source', () async {
    final released = Completer<void>();
    final source = StreamController<List<int>>(
      onCancel: () => released.complete(),
    );
    final cancellation = RequestCancellation();
    final pending = transport().send(
      TransportRequest(method: 'POST', path: 'echo', bodyStream: source.stream),
      cancellation: cancellation,
    );
    source.add(utf8.encode('a'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    cancellation.cancel();
    await expectLater(pending, throwsA(failure(TransportFailure.cancelled)));
    await released.future.timeout(const Duration(seconds: 2));
  });

  test('an upload over the buffer cap is too large', () async {
    final client = WebEndpointHttpTransport(
      endpoint: server,
      maxBufferedUploadBytes: 4,
    );
    addTearDown(client.close);
    await expectLater(
      client.send(
        TransportRequest(
          method: 'POST',
          path: 'echo',
          bodyStream: Stream.value(utf8.encode('hello')),
        ),
      ),
      throwsA(failure(TransportFailure.bodyTooLarge)),
    );
  });

  test('from an HTTPS page, plain HTTP is classified before sending', () async {
    final page = Uri.parse('https://codewalk.example/');
    final public = WebEndpointHttpTransport(
      endpoint: Uri.parse('http://8.8.8.8:4096/'),
      page: page,
    );
    addTearDown(public.close);
    expect(public.reach, BrowserReach.blocked);
    await expectLater(
      public.send(TransportRequest(method: 'GET', path: 'echo')),
      throwsA(failure(TransportFailure.invalidTarget)),
    );
    final private = WebEndpointHttpTransport(
      endpoint: Uri.parse('http://192.168.1.5:4096/'),
      page: page,
      localNetworkAccess: true,
    );
    addTearDown(private.close);
    expect(private.reach, BrowserReach.local);
  });

  test(
    'Chromium supports the Local Network Access request option',
    () => expect(browserSupportsLocalNetworkAccess(), isTrue),
    testOn: 'chrome',
  );

  test('a source that overflows while it is listened to is released', () async {
    final released = Completer<void>();
    final source = _EagerStream(
      utf8.encode('hello'),
      onCancel: () => released.complete(),
    );
    final client = WebEndpointHttpTransport(
      endpoint: server,
      maxBufferedUploadBytes: 4,
    );
    addTearDown(client.close);
    await expectLater(
      client.send(
        TransportRequest(method: 'POST', path: 'echo', bodyStream: source),
      ),
      throwsA(failure(TransportFailure.bodyTooLarge)),
    );
    await released.future.timeout(const Duration(seconds: 2));
  });

  test('a declared length over the cap fails before reading', () async {
    var listened = false;
    final client = WebEndpointHttpTransport(
      endpoint: server,
      maxBufferedUploadBytes: 4,
    );
    addTearDown(client.close);
    await expectLater(
      client.send(
        TransportRequest(
          method: 'POST',
          path: 'echo',
          bodyStream: StreamController<List<int>>(
            onListen: () => listened = true,
          ).stream,
          contentLength: 5,
        ),
      ),
      throwsA(failure(TransportFailure.bodyTooLarge)),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(listened, isFalse);
  });

  test(
    'a gathered upload waits for its answer past the header timeout',
    () async {
      final client = WebEndpointHttpTransport(
        endpoint: server,
        headerTimeout: const Duration(milliseconds: 300),
        uploadTimeout: const Duration(seconds: 5),
      );
      addTearDown(client.close);
      final response = await client.send(
        TransportRequest(
          method: 'POST',
          path: 'slow-echo',
          bodyStream: Stream.value(utf8.encode('late')),
          contentLength: 4,
        ),
      );
      expect(utf8.decode(await response.readBytes()), 'late');
    },
  );

  test('a typed failure from the upload source is kept', () async {
    await expectLater(
      transport().send(
        TransportRequest(
          method: 'POST',
          path: 'echo',
          bodyStream: Stream.error(
            const TransportException(TransportFailure.cancelled),
          ),
        ),
      ),
      throwsA(failure(TransportFailure.cancelled)),
    );
  });
}

/// A stream that delivers its chunk from inside listen(), before the caller
/// holds the subscription, as a custom source may.
final class _EagerStream extends Stream<List<int>> {
  _EagerStream(this.chunk, {required this.onCancel});
  final List<int> chunk;
  final void Function() onCancel;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    onData?.call(chunk);
    return StreamController<List<int>>(onCancel: onCancel).stream.listen(null);
  }
}
