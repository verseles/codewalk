import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/media/external_image_fetcher_io.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:flutter_test/flutter_test.dart';

// #732: an audio link's own fetch.
void main() {
  late HttpServer server;
  final asked = <(String, HttpHeaders)>[];

  setUp(() async {
    asked.clear();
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
        case '/large':
          response.add(Uint8List(600));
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
