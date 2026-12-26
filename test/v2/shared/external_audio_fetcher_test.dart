import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/media/external_image_fetcher_io.dart';
import 'package:codewalk/platform/media/pinned_connections.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:flutter_test/flutter_test.dart';

// #732, #736: the fetches of an audio's and a video's link.
void main() {
  late HttpServer server;
  final asked = <(String, HttpHeaders)>[];

  var sent = 0;
  var gone = Completer<void>();

  setUp(() async {
    asked.clear();
    sent = 0;
    gone = Completer<void>();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked.add((request.uri.path, request.headers));
      final response = request.response;
      void go(String location) {
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, location);
        response.headers.set(HttpHeaders.setCookieHeader, 'id=secret');
      }

      switch (request.uri.path) {
        case '/a.mp3':
          response.add([1, 2, 3]);
        case '/one':
          go('/a.mp3');
        case '/loop':
          go('/loop');
        case '/ftp':
          go('ftp://example.test/a.mp3');
        case '/user':
          go('http://me:secret@127.0.0.1:${server.port}/a.mp3');
        case '/inside':
          go('http://127.0.0.1:${server.port}/a.mp3');
        case '/away':
          go('http://files.test:${server.port}/a.mp3');
        case '/large':
          response.add(Uint8List(600));
        case '/endless':
          void left([Object? _]) {
            if (!gone.isCompleted) gone.complete();
          }

          response.contentLength = 1 << 30;
          final socket = await response.detachSocket();
          socket.listen((_) {}, onDone: left, onError: left);
          unawaited(socket.done.then(left, onError: left));
          try {
            while (!gone.isCompleted) {
              socket.add(Uint8List(1 << 20));
              await socket.flush();
              sent += 1 << 20;
              // The client shares this isolate.
              await Future<void>.delayed(Duration.zero);
            }
          } on Object {
            left();
          }
          socket.destroy();
          return;
        case '/large-unsized':
          response.bufferOutput = false;
          response.add(Uint8List(300));
          await response.flush();
          response.add(Uint8List(300));
        case '/stall':
          response.bufferOutput = false;
          response.add([1]);
          await response.flush();
          await Future<void>.delayed(const Duration(seconds: 2));
      }
      try {
        await response.close();
      } on Object {
        // The client left.
      }
    });
  });
  tearDown(() => server.close(force: true));

  final reached = <String>[];
  setUp(reached.clear);

  /// Every address leads to this server.
  Future<Dialing> here(InternetAddress address, int port) {
    reached.add(address.address);
    return dialAddress(InternetAddress.loopbackIPv4, port);
  }

  Future<Object> fetch(
    String path, {
    IoExternalImageFetcher fetcher = const IoExternalImageFetcher(),
    String host = '127.0.0.1',
    int maxBytes = 512,
  }) async {
    try {
      return await fetcher
          .fetchAudio(
            Uri.parse('http://$host:${server.port}$path'),
            maxBytes: maxBytes,
          )
          .result;
    } on MarkdownImageException catch (error) {
      return error.failure;
    }
  }

  test('follows a redirect and carries nothing of the user', () async {
    expect(await fetch('/one'), [1, 2, 3]);
    expect([for (final (path, _) in asked) path], ['/one', '/a.mp3']);
    for (final (_, headers) in asked) {
      expect(headers['cookie'], isNull);
      expect(headers['authorization'], isNull);
      expect(headers['referer'], isNull);
      expect(headers.value('accept'), 'audio/*');
    }
  });

  test('stops after five redirects', () async {
    expect(await fetch('/loop'), MarkdownImageFailure.unavailable);
    expect(asked, hasLength(6));
  });

  test('a redirect leads to no other scheme and no credentials', () async {
    expect(await fetch('/ftp'), MarkdownImageFailure.unavailable);
    expect(await fetch('/user'), MarkdownImageFailure.unavailable);
    expect(asked, hasLength(2));
  });

  test('a public address leads to none of a private network', () async {
    IoExternalImageFetcher sees(String address) => IoExternalImageFetcher(
      lookup: (host) async => [
        InternetAddress(host == 'localhost' ? address : host),
      ],
      connect: here,
    );
    expect(
      await fetch('/inside', host: 'localhost', fetcher: sees('8.8.8.8')),
      MarkdownImageFailure.unavailable,
    );
    expect(asked, hasLength(1));
    // Within the user's own network it may.
    expect(
      await fetch('/inside', host: 'localhost', fetcher: sees('192.168.0.2')),
      [1, 2, 3],
    );
  });

  test('an origin with one private address is no private origin', () async {
    IoExternalImageFetcher sees(Map<String, List<String>> hosts) =>
        IoExternalImageFetcher(
          lookup: (host) async => [
            for (final address in hosts[host]!) InternetAddress(address),
          ],
          connect: here,
        );
    const mixed = ['8.8.8.8', '10.0.0.1'];
    expect(
      await fetch(
        '/inside',
        host: 'localhost',
        fetcher: sees({
          'localhost': mixed,
          '127.0.0.1': ['127.0.0.1'],
        }),
      ),
      MarkdownImageFailure.unavailable,
    );
    // Nor may it lead to itself.
    expect(
      await fetch(
        '/one',
        host: 'localhost',
        fetcher: sees({'localhost': mixed}),
      ),
      MarkdownImageFailure.unavailable,
    );
    // A destination without addresses is refused, not trusted.
    expect(
      await fetch(
        '/inside',
        host: 'localhost',
        fetcher: sees({
          'localhost': ['127.0.0.1'],
          '127.0.0.1': [],
        }),
      ),
      MarkdownImageFailure.unavailable,
    );
    expect(
      [for (final (path, _) in asked) path],
      ['/inside', '/one', '/inside'],
    );
  });

  group('a name that answers otherwise the second time', () {
    // First as a public site, then as this device.
    late Map<String, int> asks;
    setUp(() => asks = {});
    late final fetcher = IoExternalImageFetcher(
      lookup: (host) async {
        if (host == '127.0.0.1') return [InternetAddress(host)];
        final again = (asks[host] = (asks[host] ?? 0) + 1) > 1;
        return [InternetAddress(again ? '127.0.0.1' : '8.8.8.8')];
      },
      connect: here,
    );

    test('is connected to where it was judged', () async {
      expect(await fetch('/away', host: 'site.test', fetcher: fetcher), [
        1,
        2,
        3,
      ]);
      expect(reached, ['8.8.8.8', '8.8.8.8']);
      expect(asks, {'site.test': 1, 'files.test': 1});
      expect(
        [for (final (_, headers) in asked) headers.value('host')],
        ['site.test:${server.port}', 'files.test:${server.port}'],
      );
    });

    test('so is a video', () async {
      final file = await fetcher
          .fetchVideo(
            Uri.parse('http://site.test:${server.port}/away'),
            maxBytes: 512,
          )
          .result;
      expect(await file.chunks.expand((chunk) => chunk).toList(), [1, 2, 3]);
      expect(reached, ['8.8.8.8', '8.8.8.8']);
      expect(asks, {'site.test': 1, 'files.test': 1});
    });

    test('and no private origin by its second answer', () async {
      expect(
        await fetch('/inside', host: 'site.test', fetcher: fetcher),
        MarkdownImageFailure.unavailable,
      );
      expect(asked, hasLength(1));
    });

    test('a picture follows no redirect at all', () async {
      await expectLater(
        fetcher
            .fetch(
              Uri.parse('http://127.0.0.1:${server.port}/one'),
              maxBytes: 512,
            )
            .result,
        throwsA(isA<MarkdownImageException>()),
      );
      expect([for (final (path, _) in asked) path], ['/one']);
    });
  });

  test('TLS names the host, not its address', () async {
    final tls = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(tls.close);
    final hello = Completer<String>();
    tls.listen(
      (socket) => socket.listen((bytes) {
        if (!hello.isCompleted) hello.complete(String.fromCharCodes(bytes));
        socket.destroy();
      }, onError: (Object _) {}),
    );
    final fetcher = IoExternalImageFetcher(
      lookup: (_) async => [InternetAddress('8.8.8.8')],
      connect: here,
    );
    await expectLater(
      fetcher
          .fetchAudio(
            Uri.parse('https://site.test:${tls.port}/a.mp3'),
            maxBytes: 512,
          )
          .result,
      throwsA(isA<MarkdownImageException>()),
    );
    expect(await hello.future, contains('site.test'));
    expect(reached, ['8.8.8.8']);
  });

  test('ended during the lookup, it neither connects nor asks', () async {
    for (final cancels in [true, false]) {
      final found = Completer<List<InternetAddress>>();
      final read =
          IoExternalImageFetcher(
            lookup: (_) => found.future,
            connect: here,
            deadline: Duration(milliseconds: cancels ? 20000 : 100),
          ).fetchAudio(
            Uri.parse('http://site.test:${server.port}/a.mp3'),
            maxBytes: 512,
          );
      final ended = expectLater(
        read.result,
        throwsA(isA<MarkdownImageException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (cancels) read.cancel();
      await ended;
      found.complete([InternetAddress('8.8.8.8')]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(reached, isEmpty);
      expect(asked, isEmpty);
    }
  });

  test('ended while TLS is negotiated, it closes its connection', () async {
    final tls = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(tls.close);
    late Completer<void> hello;
    late Completer<void> left;
    // It listens, and never answers.
    tls.listen(
      (socket) => socket.listen(
        (_) {
          if (!hello.isCompleted) hello.complete();
        },
        onDone: () {
          left.complete();
          socket.destroy();
        },
        onError: (Object _) {},
      ),
    );
    for (final how in ['cancel', 'stall', 'connection']) {
      hello = Completer();
      left = Completer();
      final read =
          IoExternalImageFetcher(
            lookup: (_) async => [InternetAddress('8.8.8.8')],
            connect: here,
            deadline: Duration(milliseconds: how == 'stall' ? 300 : 20000),
            connectionTimeout: Duration(
              milliseconds: how == 'connection' ? 300 : 20000,
            ),
          ).fetchAudio(
            Uri.parse('https://site.test:${tls.port}/a.mp3'),
            maxBytes: 512,
          );
      final ended = expectLater(
        read.result,
        throwsA(isA<MarkdownImageException>()),
      );
      await hello.future;
      if (how == 'cancel') read.cancel();
      await ended;
      await left.future.timeout(const Duration(seconds: 5));
    }
  });

  test('behind a proxy no redirect is followed', () async {
    IoExternalImageFetcher behind(bool Function(Uri uri) proxied) =>
        IoExternalImageFetcher(
          lookup: (host) async => [
            InternetAddress(host == 'site.test' ? '10.0.0.1' : '8.8.8.8'),
          ],
          connect: here,
          findProxy: (uri) =>
              proxied(uri) ? 'PROXY 127.0.0.1:${server.port}' : 'DIRECT',
        );
    // What was asked for goes through it, as always.
    expect(
      await fetch('/a.mp3', host: 'site.test', fetcher: behind((_) => true)),
      [1, 2, 3],
    );
    asked.clear();
    expect(
      await fetch('/away', host: 'site.test', fetcher: behind((_) => true)),
      MarkdownImageFailure.unavailable,
    );
    expect(asked, hasLength(1));
    // Nor from it to a private address of the origin's own network.
    asked.clear();
    expect(
      await fetch(
        '/one',
        host: 'site.test',
        fetcher: behind((uri) => uri.path == '/one'),
      ),
      MarkdownImageFailure.unavailable,
    );
    expect(asked, hasLength(1));
  });

  test('an address that does not answer gives way to the next', () async {
    IoExternalImageFetcher tries(Future<Dialing> Function() bad) =>
        IoExternalImageFetcher(
          lookup: (_) async => [
            InternetAddress('8.8.8.8'),
            InternetAddress('9.9.9.9'),
          ],
          connect: (address, port) =>
              address.address == '8.8.8.8' ? bad() : here(address, port),
        );
    var cancelled = 0;
    for (final bad in <Future<Dialing> Function()>[
      () async => throw const SocketException('refused'),
      () async =>
          (socket: Completer<RawSocket>().future, cancel: () => cancelled++),
    ]) {
      expect(await fetch('/a.mp3', host: 'site.test', fetcher: tries(bad)), [
        1,
        2,
        3,
      ]);
    }
    expect(cancelled, 1);
    expect(
      await fetch(
        '/a.mp3',
        host: 'site.test',
        fetcher: IoExternalImageFetcher(lookup: (_) async => []),
      ),
      MarkdownImageFailure.network,
    );
  });

  test('tells private addresses from public ones', () {
    for (final address in [
      '127.0.0.1',
      '10.1.2.3',
      '172.16.0.1',
      '192.168.1.1',
      '169.254.169.254',
      '100.64.0.1',
      '0.0.0.0',
      '::1',
      '::',
      'fe80::1',
      'fd00::1',
      '::ffff:10.0.0.1',
    ]) {
      expect(isPrivateAddress(InternetAddress(address)), isTrue);
    }
    for (final address in [
      '8.8.8.8',
      '172.32.0.1',
      '100.128.0.1',
      '2606:4700::1',
      '::ffff:8.8.8.8',
    ]) {
      expect(isPrivateAddress(InternetAddress(address)), isFalse);
    }
  });

  group('a video', () {
    Future<Object> video(
      String path, {
      IoExternalImageFetcher fetcher = const IoExternalImageFetcher(),
      String host = '127.0.0.1',
    }) async {
      try {
        final file = await fetcher
            .fetchVideo(
              Uri.parse('http://$host:${server.port}$path'),
              maxBytes: 512,
            )
            .result;
        return [await for (final chunk in file.chunks) ...chunk];
      } on MarkdownImageException catch (error) {
        return error.failure;
      }
    }

    test('arrives in pieces, under the rules of an audio', () async {
      expect(await video('/one'), [1, 2, 3]);
      for (final (_, headers) in asked) {
        expect(headers['cookie'], isNull);
        expect(headers['referer'], isNull);
        expect(headers.value('accept'), 'video/*');
      }
      expect(await video('/loop'), MarkdownImageFailure.unavailable);
      expect(await video('/ftp'), MarkdownImageFailure.unavailable);
      expect(await video('/user'), MarkdownImageFailure.unavailable);
      final outside = IoExternalImageFetcher(
        lookup: (host) async => [
          InternetAddress(host == 'localhost' ? '8.8.8.8' : host),
        ],
        connect: here,
      );
      asked.clear();
      expect(
        await video('/inside', host: 'localhost', fetcher: outside),
        MarkdownImageFailure.unavailable,
      );
      expect(asked, hasLength(1));
    });

    test('too large by its own word tells its size', () async {
      await expectLater(
        const IoExternalImageFetcher()
            .fetchVideo(
              Uri.parse('http://127.0.0.1:${server.port}/endless'),
              maxBytes: 512,
            )
            .result,
        throwsA(
          isA<MarkdownImageException>().having((e) => e.size, 'size', 1 << 30),
        ),
      );
    });

    test('is bounded, also after its first bytes', () async {
      expect(await video('/large'), MarkdownImageFailure.tooLarge);
      expect(await video('/large-unsized'), MarkdownImageFailure.tooLarge);
      expect(
        await video(
          '/stall',
          fetcher: const IoExternalImageFetcher(
            deadline: Duration(milliseconds: 200),
          ),
        ),
        MarkdownImageFailure.timeout,
      );
    });

    ProjectFileRead<ProjectFileDownload> read(String path) =>
        const IoExternalImageFetcher(
          deadline: Duration(milliseconds: 300),
        ).fetchVideo(
          Uri.parse('http://127.0.0.1:${server.port}$path'),
          maxBytes: 1 << 30,
        );

    test('waits at the site until a copy asks for it', () async {
      final fetch = read('/endless');
      final chunks = (await fetch.result).chunks;
      // Longer than the wait for a silent site, which this is not.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final waiting = sent;
      expect(waiting, lessThan(32 << 20));
      var received = 0;
      final slow = Completer<void>();
      final copy = chunks.listen((chunk) {
        received += chunk.length;
        if (!slow.isCompleted && received > 64 << 20) slow.complete();
      });
      await slow.future;
      // Nor while it is paused.
      copy.pause();
      final before = received;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(received, before);
      expect(gone.isCompleted, isFalse);
      copy.resume();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(received, greaterThan(before));
      copy.onError((Object _) {});
      fetch.cancel();
      await gone.future.timeout(const Duration(seconds: 5));
      await copy.cancel();
    });

    test('cancelled while its copy is paused, it ends', () async {
      final fetch = read('/endless');
      final chunks = (await fetch.result).chunks;
      Object? error;
      final ended = Completer<void>();
      final first = Completer<void>();
      final copy = chunks.listen(
        (_) {
          if (!first.isCompleted) first.complete();
        },
        onError: (Object caught) => error = caught,
        onDone: ended.complete,
      );
      await first.future;
      copy.pause();
      fetch.cancel();
      await gone.future.timeout(const Duration(seconds: 5));
      copy.resume();
      await ended.future.timeout(const Duration(seconds: 5));
      expect(error, isA<MarkdownImageException>());
      await copy.cancel();
    });

    test('cancelled, it ends its bytes', () async {
      final read = const IoExternalImageFetcher().fetchVideo(
        Uri.parse('http://127.0.0.1:${server.port}/stall'),
        maxBytes: 512,
      );
      final chunks = (await read.result).chunks;
      final ended = expectLater(
        chunks,
        emitsInOrder([
          [1],
          emitsError(isA<MarkdownImageException>()),
          emitsDone,
        ]),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      read.cancel();
      await ended;
    });
  });

  test('bounds the bytes and the wait', () async {
    expect(await fetch('/large'), MarkdownImageFailure.tooLarge);
    expect(
      await fetch(
        '/stall',
        fetcher: const IoExternalImageFetcher(
          deadline: Duration(milliseconds: 200),
        ),
      ),
      MarkdownImageFailure.timeout,
    );
  });
}
