import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

final class TestTransport implements EndpointHttpTransport {
  TestTransport(this.handle);
  final FutureOr<TransportResponse> Function(TransportRequest) handle;
  final requests = <TransportRequest>[];
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/proxy/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    requests.add(request);
    return handle(request);
  }

  @override
  void close() => isClosed = true;
}

TransportResponse bytesResponse(
  List<int> bytes, {
  int status = 200,
  Map<String, List<String>> headers = const {},
  void Function()? onCancel,
}) => TransportResponse(
  statusCode: status,
  headers: headers,
  body: Stream.fromIterable([
    for (var i = 0; i < bytes.length; i += 4)
      Uint8List.fromList(
        bytes.sublist(i, i + 4 > bytes.length ? bytes.length : i + 4),
      ),
  ]),
  cancel: onCancel ?? () {},
);

Matcher failure(OpenCodeSessionReadFailure kind) =>
    isA<OpenCodeSessionReadException>().having(
      (e) => e.failure,
      'failure',
      kind,
    );

void main() {
  test(
    'reads a nested path, encoding each segment once, in the root',
    () async {
      final transport = TestTransport(
        (_) => bytesResponse(
          utf8.encode('hello'),
          headers: {
            'content-type': ['Text/Plain; charset=utf-8'],
          },
        ),
      );
      final reader = OpenCodeProjectFileReader(transport);
      final file = await reader.read(
        directory: '/home/me/app',
        path: 'lib/a b/ü#?.dart',
        maxBytes: 64,
      );
      expect(utf8.decode(file.bytes), 'hello');
      expect(file.mediaType, 'text/plain');
      final uri = Uri.parse(transport.requests.single.path);
      expect(uri.pathSegments, ['api', 'fs', 'read', 'lib', 'a b', 'ü#?.dart']);
      expect(uri.queryParameters, {'location[directory]': '/home/me/app'});
    },
  );

  test('an empty file and a file without a type read as they are', () async {
    final reader = OpenCodeProjectFileReader(
      TestTransport((_) => bytesResponse(const [])),
    );
    final file = await reader.read(directory: '/r', path: 'empty', maxBytes: 8);
    expect(file.bytes, isEmpty);
    expect(file.mediaType, isNull);
  });

  test('refuses paths outside or around the root before any request', () async {
    final transport = TestTransport((_) => bytesResponse(const []));
    final reader = OpenCodeProjectFileReader(transport);
    Future<void> refused(String root, String path) => expectLater(
      reader.read(directory: root, path: path, maxBytes: 8),
      throwsA(failure(OpenCodeSessionReadFailure.invalidRequest)),
      reason: '$root $path',
    );
    for (final path in [
      '',
      '/etc/passwd',
      '../x',
      'a/../../x',
      'a//b',
      './a',
      'a\u0000b',
    ]) {
      await refused('/r', path);
    }
    // On a Windows root a backslash separates and names lose trailing dots
    // and spaces, as Windows reads them.
    for (final path in [
      r'\server\share',
      r'a\..\b',
      '.. /x',
      r'a\... \b',
      'C:/x',
      r'a\C:\Windows',
      r'a\\b',
      'file.txt:stream',
    ]) {
      await refused(r'C:\work', path);
    }
    // A lone surrogate would be sent as another name.
    await refused('/r', 'a\uD800b');
    await refused('/r\uDC00', 'a');
    expect(transport.requests, isEmpty);
    // On a POSIX root a backslash is part of the name.
    final posix = OpenCodeProjectFileReader(
      TestTransport((_) => bytesResponse(const [])),
    );
    await posix.read(directory: '/r', path: r'odd\name', maxBytes: 8);
  });

  test(
    'a body over the cap fails, declared or not, and is cancelled',
    () async {
      var cancelled = 0;
      final declared = OpenCodeProjectFileReader(
        TestTransport(
          (_) => bytesResponse(
            List.filled(4, 1),
            headers: {
              'content-length': ['100'],
            },
            onCancel: () => cancelled++,
          ),
        ),
      );
      await expectLater(
        declared.read(directory: '/r', path: 'big', maxBytes: 10),
        throwsA(failure(OpenCodeSessionReadFailure.bodyTooLarge)),
      );
      expect(cancelled, greaterThan(0));
      final streamed = OpenCodeProjectFileReader(
        TestTransport((_) => bytesResponse(List.filled(40, 1))),
      );
      await expectLater(
        streamed.read(directory: '/r', path: 'big', maxBytes: 10),
        throwsA(failure(OpenCodeSessionReadFailure.bodyTooLarge)),
      );
    },
  );

  test('statuses map to finite failures', () async {
    for (final (status, kind) in [
      (404, OpenCodeSessionReadFailure.notFound),
      (401, OpenCodeSessionReadFailure.authenticationRequired),
      (429, OpenCodeSessionReadFailure.rateLimited),
      (503, OpenCodeSessionReadFailure.unavailable),
    ]) {
      final reader = OpenCodeProjectFileReader(
        TestTransport((_) => bytesResponse(const [], status: status)),
      );
      await expectLater(
        reader.read(directory: '/r', path: 'x', maxBytes: 8),
        throwsA(failure(kind)),
      );
    }
  });

  test(
    'cancelling, disposing or a stalled server stop a read at once',
    () async {
      final cancellation = RequestCancellation();
      final reader = OpenCodeProjectFileReader(
        TestTransport((_) => Completer<TransportResponse>().future),
      );
      final read = reader.read(
        directory: '/r',
        path: 'x',
        maxBytes: 8,
        cancellation: cancellation,
      );
      cancellation.cancel();
      await expectLater(
        read,
        throwsA(failure(OpenCodeSessionReadFailure.cancelled)),
      );
      final pending = reader.read(directory: '/r', path: 'x', maxBytes: 8);
      reader.dispose();
      await expectLater(
        pending,
        throwsA(failure(OpenCodeSessionReadFailure.closed)),
      );
      final slow = OpenCodeProjectFileReader(
        TestTransport((_) => Completer<TransportResponse>().future),
        deadline: const Duration(milliseconds: 20),
      );
      await expectLater(
        slow.read(directory: '/r', path: 'x', maxBytes: 8),
        throwsA(failure(OpenCodeSessionReadFailure.timeout)),
      );
    },
  );

  test(
    'a slow body may take longer than the deadline, not fall silent',
    () async {
      const deadline = Duration(milliseconds: 200);
      Future<OpenCodeProjectFile> readOver(Stream<List<int>> body) =>
          OpenCodeProjectFileReader(
            TestTransport(
              (_) => TransportResponse(
                statusCode: 200,
                headers: const {},
                body: body,
                cancel: () {},
              ),
            ),
            deadline: deadline,
          ).read(directory: '/r', path: 'x', maxBytes: 100);
      // Eight pieces, 50 ms apart: twice the deadline in all.
      final file = await readOver(
        Stream.periodic(const Duration(milliseconds: 50), (i) => [i]).take(8),
      );
      expect(file.bytes, List.generate(8, (i) => i));
      final silent = StreamController<List<int>>()..add([1]);
      await expectLater(
        readOver(silent.stream),
        throwsA(failure(OpenCodeSessionReadFailure.timeout)),
      );
      unawaited(silent.close());
    },
  );

  group('open', () {
    late StreamController<List<int>> body;
    late int released;
    OpenCodeProjectFileReader reader({
      String? length,
      Duration deadline = const Duration(seconds: 5),
      TestTransport? transport,
    }) => OpenCodeProjectFileReader(
      transport ??
          TestTransport(
            (_) => TransportResponse(
              statusCode: 200,
              headers: {
                if (length != null) 'content-length': [length],
              },
              body: body.stream,
              cancel: () => released++,
            ),
          ),
      deadline: deadline,
    );
    Future<({Stream<List<int>> bytes, int? length})> open(
      OpenCodeProjectFileReader reader, {
      int maxBytes = 8,
      RequestCancellation? cancellation,
    }) => reader.open(
      directory: '/r',
      path: 'x',
      maxBytes: maxBytes,
      cancellation: cancellation,
    );
    setUp(() {
      body = StreamController();
      released = 0;
    });

    test('streams the bytes as sent, with the size declared', () async {
      final transport = TestTransport(
        (_) => TransportResponse(
          statusCode: 200,
          headers: const {
            'content-length': ['3'],
          },
          body: Stream.fromIterable([
            [1, 2],
            [3],
          ]),
          cancel: () => released++,
        ),
      );
      final file = await open(reader(transport: transport));
      expect(file.length, 3);
      expect(await file.bytes.toList(), [
        [1, 2],
        [3],
      ]);
      expect(transport.requests.single.headers['Accept-Encoding'], 'identity');
      expect(released, greaterThan(0));
    });

    test('a size over the cap is told before any byte', () async {
      await expectLater(
        open(reader(length: '9')),
        throwsA(
          isA<OpenCodeSessionReadException>()
              .having(
                (e) => e.failure,
                'failure',
                OpenCodeSessionReadFailure.bodyTooLarge,
              )
              .having((e) => e.size, 'size', 9),
        ),
      );
      expect(released, greaterThan(0));
    });

    test('bytes past the cap, or short of the size, fail', () async {
      final long = await open(reader());
      body
        ..add(List.filled(8, 0))
        ..add([0]);
      await expectLater(
        long.bytes.drain<void>(),
        throwsA(failure(OpenCodeSessionReadFailure.bodyTooLarge)),
      );
      expect(released, greaterThan(0));

      body = StreamController();
      final short = await open(reader(length: '4'));
      body.add([1, 2]);
      unawaited(body.close());
      await expectLater(
        short.bytes.drain<void>(),
        throwsA(failure(OpenCodeSessionReadFailure.connection)),
      );

      // Unpacked on the way, a body may be longer than what was declared.
      body = StreamController();
      final unpacked = await open(reader(length: '1'));
      body.add([1, 2]);
      unawaited(body.close());
      expect(await unpacked.bytes.toList(), hasLength(1));
    });

    test('a cancel, a disposal and silence end it', () async {
      final cancellation = RequestCancellation();
      final cancelled = await open(reader(), cancellation: cancellation);
      final cancelledEnd = expectLater(
        cancelled.bytes.drain<void>(),
        throwsA(failure(OpenCodeSessionReadFailure.cancelled)),
      );
      cancellation.cancel();
      await cancelledEnd;
      expect(released, greaterThan(0));

      body = StreamController();
      final owner = reader();
      final disposed = await open(owner);
      final disposedEnd = expectLater(
        disposed.bytes.drain<void>(),
        throwsA(failure(OpenCodeSessionReadFailure.closed)),
      );
      owner.dispose();
      await disposedEnd;

      body = StreamController();
      final silent = await open(
        reader(deadline: const Duration(milliseconds: 20)),
      );
      await expectLater(
        silent.bytes.drain<void>(),
        throwsA(failure(OpenCodeSessionReadFailure.timeout)),
      );
    });

    test('a listener that leaves lets the answer go', () async {
      final file = await open(reader());
      final listener = file.bytes.listen(null);
      body.add([1]);
      await Future<void>.delayed(Duration.zero);
      await listener.cancel();
      expect(released, greaterThan(0));
      expect(body.hasListener, isFalse);
    });
  });
}
