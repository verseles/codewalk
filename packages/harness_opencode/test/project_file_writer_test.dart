import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'project_file_reader_test.dart';

TypeMatcher<OpenCodeProjectFileWriteException> writeFailure(
  OpenCodeProjectFileWriteFailure kind,
) => isA<OpenCodeProjectFileWriteException>().having(
  (e) => e.failure,
  'failure',
  kind,
);

TransportResponse jsonResponse(Map<String, Object?> body, {int status = 200}) =>
    bytesResponse(
      utf8.encode(jsonEncode(body)),
      status: status,
      headers: const {
        'content-type': ['application/json'],
      },
    );

void main() {
  group('openCodeFileCapabilities', () {
    test('advertises verified experimental files.write for supported v2', () {
      final caps = openCodeFileCapabilities('2.0.22');
      final cap = caps[FileCapabilities.write]!;
      expect(cap.support.known, Support.experimental);
      expect(cap.verified, isTrue);
      expect(cap.isAvailable, isTrue);
      expect(cap.reason, isNull);
      expect(cap.semantics, contains('no server physical'));
    });

    test('stays unavailable for unsupported, null, or malformed versions', () {
      for (final version in [null, '', '1.9.0', '2.0.19', '2.0.22-rc.1']) {
        final cap = openCodeFileCapabilities(version)[FileCapabilities.write]!;
        expect(cap.verified, isFalse);
        expect(cap.isAvailable, isFalse);
        expect(cap.reason, 'unverifiedVersion');
        expect(
          openCodeFileCapabilities(
            version,
          )[FileCapabilities.export]!.isAvailable,
          isFalse,
        );
      }
    });

    test('copies files natively on a supported version', () {
      final cap = openCodeFileCapabilities('2.0.22')[FileCapabilities.export]!;
      expect(cap.support.known, Support.native);
      expect(cap.isAvailable, isTrue);
    });
  });

  group('OpenCodeProjectFileWriter', () {
    test(
      'pre-checks via confined GET then POSTs raw bytes and verifies lexical echo',
      () async {
        final transport = TestTransport((request) {
          if (request.method == 'GET') {
            expect(
              request.path,
              'api/fs/read/src/app.dart?location%5Bdirectory%5D=%2Frepo',
            );
            return bytesResponse(utf8.encode('old\n'));
          }
          expect(request.method, 'POST');
          expect(
            request.path,
            'api/experimental/fs/write?location%5Bdirectory%5D=%2Frepo&path=src%2Fapp.dart',
          );
          expect(request.headers['Content-Type'], 'application/octet-stream');
          expect(utf8.decode(request.body!), 'new\n');
          return jsonResponse({
            'location': {'directory': '/repo'},
            'data': {'path': '/repo/src/app.dart'},
          });
        });
        final writer = OpenCodeProjectFileWriter(transport);
        addTearDown(writer.dispose);

        final result = await writer.write(
          directory: '/repo',
          path: 'src/app.dart',
          bytes: Uint8List.fromList(utf8.encode('new\n')),
          expectedBaseline: Uint8List.fromList(utf8.encode('old\n')),
          current: () => true,
        );

        expect(result.reconciled, isFalse);
        expect(utf8.decode(result.writtenBytes), 'new\n');
        expect(transport.requests.map((r) => r.method).toList(), [
          'GET',
          'POST',
        ]);
      },
    );

    test(
      'accepts empty existing file (HTTP 200 zero bytes) and overwrites it',
      () async {
        final transport = TestTransport((request) {
          if (request.method == 'GET') return bytesResponse(const []);
          return jsonResponse({
            'location': {'directory': '/repo'},
            'data': {'path': '/repo/empty.txt'},
          });
        });
        final writer = OpenCodeProjectFileWriter(transport);
        addTearDown(writer.dispose);

        final result = await writer.write(
          directory: '/repo',
          path: 'empty.txt',
          bytes: Uint8List.fromList(utf8.encode('hello')),
          expectedBaseline: Uint8List(0),
          current: () => true,
        );

        expect(result.reconciled, isFalse);
        expect(transport.requests.map((r) => r.method).toList(), [
          'GET',
          'POST',
        ]);
      },
    );

    test(
      'reconciles without POST when pre-check bytes already equal target payload',
      () async {
        final transport = TestTransport((request) {
          if (request.method == 'GET') {
            return bytesResponse(utf8.encode('same'));
          }
          fail('must not POST when server already holds target bytes');
        });
        final writer = OpenCodeProjectFileWriter(transport);
        addTearDown(writer.dispose);

        final result = await writer.write(
          directory: '/repo',
          path: 'a.txt',
          bytes: Uint8List.fromList(utf8.encode('same')),
          expectedBaseline: Uint8List.fromList(utf8.encode('older')),
          current: () => true,
        );

        expect(result.reconciled, isTrue);
        expect(transport.requests.map((r) => r.method).toList(), ['GET']);
      },
    );

    test(
      'fails with conflict without POST when remote bytes differ from baseline unless forced',
      () async {
        var posts = 0;
        final transport = TestTransport((request) {
          if (request.method == 'GET') {
            return bytesResponse(utf8.encode('agent edit'));
          }
          posts++;
          return jsonResponse({
            'location': {'directory': '/repo'},
            'data': {'path': '/repo/a.txt'},
          });
        });
        final writer = OpenCodeProjectFileWriter(transport);
        addTearDown(writer.dispose);

        await expectLater(
          writer.write(
            directory: '/repo',
            path: 'a.txt',
            bytes: Uint8List.fromList(utf8.encode('user edit')),
            expectedBaseline: Uint8List.fromList(utf8.encode('original')),
            current: () => true,
          ),
          throwsA(writeFailure(OpenCodeProjectFileWriteFailure.conflict)),
        );
        expect(posts, 0);

        final forced = await writer.write(
          directory: '/repo',
          path: 'a.txt',
          bytes: Uint8List.fromList(utf8.encode('user edit')),
          expectedBaseline: Uint8List.fromList(utf8.encode('original')),
          forceOverwrite: true,
          current: () => true,
        );
        expect(forced.reconciled, isFalse);
        expect(posts, 1);
      },
    );

    test(
      'rejects invalid paths, traversal, absolute paths, and >64 KiB locally before sending',
      () async {
        final transport = TestTransport((_) => fail('must not send'));
        final writer = OpenCodeProjectFileWriter(transport);
        addTearDown(writer.dispose);

        for (final badPath in [
          '',
          '/etc/passwd',
          '../outside.txt',
          'a/../b.txt',
          './a.txt',
          'bad\x00name.txt',
        ]) {
          await expectLater(
            writer.write(
              directory: '/repo',
              path: badPath,
              bytes: Uint8List.fromList([1]),
              current: () => true,
            ),
            throwsA(
              writeFailure(OpenCodeProjectFileWriteFailure.invalidRequest),
            ),
          );
        }

        for (final winBad in [
          r'C:\outside.txt',
          r'\\srv\share\a',
          r'dir\.. \a',
          'a:stream',
        ]) {
          await expectLater(
            writer.write(
              directory: r'C:\repo',
              path: winBad,
              bytes: Uint8List.fromList([1]),
              current: () => true,
            ),
            throwsA(
              writeFailure(OpenCodeProjectFileWriteFailure.invalidRequest),
            ),
          );
        }

        await expectLater(
          writer.write(
            directory: '/repo',
            path: 'big.txt',
            bytes: Uint8List(openCodeMaxEditableFileBytes + 1),
            current: () => true,
          ),
          throwsA(writeFailure(OpenCodeProjectFileWriteFailure.tooLarge)),
        );
        expect(transport.requests, isEmpty);
      },
    );

    test(
      'aborts before POST when confined GET pre-check fails (notFound, symlink 500, tooLarge)',
      () async {
        for (final (status, body, expected) in [
          (404, <int>[], OpenCodeProjectFileWriteFailure.notFound),
          (500, <int>[], OpenCodeProjectFileWriteFailure.unavailable),
          (
            200,
            List<int>.filled(openCodeMaxEditableFileBytes + 1, 65),
            OpenCodeProjectFileWriteFailure.tooLarge,
          ),
        ]) {
          final transport = TestTransport((request) {
            if (request.method == 'GET') {
              return bytesResponse(body, status: status);
            }
            fail('must not POST after pre-check failure');
          });
          final writer = OpenCodeProjectFileWriter(transport);
          await expectLater(
            writer.write(
              directory: '/repo',
              path: 'link.txt',
              bytes: Uint8List.fromList(utf8.encode('x')),
              current: () => true,
            ),
            throwsA(writeFailure(expected)),
          );
          expect(transport.requests, hasLength(1));
          writer.dispose();
        }
      },
    );

    test(
      'rejects returned outside or mismatched data.path and mismatched echoed location as untrusted',
      () async {
        for (final payload in [
          {
            'location': {'directory': '/repo'},
            'data': {'path': '/outside/secret.txt'},
          },
          {
            'location': {'directory': '/repo'},
            'data': {'path': '/repo/other.txt'},
          },
          {
            'location': {'directory': '/other'},
            'data': {'path': '/repo/a.txt'},
          },
          {
            'location': {'directory': '/repo'},
            'data': {'path': 'a.txt'},
          },
        ]) {
          final transport = TestTransport((request) {
            if (request.method == 'GET') {
              return bytesResponse(utf8.encode('old'));
            }
            return jsonResponse(payload);
          });
          final writer = OpenCodeProjectFileWriter(transport);
          await expectLater(
            writer.write(
              directory: '/repo',
              path: 'a.txt',
              bytes: Uint8List.fromList(utf8.encode('new')),
              current: () => true,
            ),
            throwsA(writeFailure(OpenCodeProjectFileWriteFailure.untrusted)),
          );
          writer.dispose();
        }
      },
    );

    test(
      'fails stale when binding changes before GET, before POST, or after POST response',
      () async {
        var alive = false;
        final transport1 = TestTransport((_) => fail('no request when stale'));
        final writer1 = OpenCodeProjectFileWriter(transport1);
        await expectLater(
          writer1.write(
            directory: '/repo',
            path: 'a.txt',
            bytes: Uint8List.fromList([1]),
            current: () => alive,
          ),
          throwsA(writeFailure(OpenCodeProjectFileWriteFailure.stale)),
        );
        expect(transport1.requests, isEmpty);
        writer1.dispose();

        alive = true;
        final transport2 = TestTransport((request) {
          if (request.method == 'GET') {
            alive = false;
            return bytesResponse(utf8.encode('old'));
          }
          fail('must not POST after becoming stale during GET');
        });
        final writer2 = OpenCodeProjectFileWriter(transport2);
        await expectLater(
          writer2.write(
            directory: '/repo',
            path: 'a.txt',
            bytes: Uint8List.fromList(utf8.encode('new')),
            current: () => alive,
          ),
          throwsA(writeFailure(OpenCodeProjectFileWriteFailure.stale)),
        );
        expect(transport2.requests, hasLength(1));
        writer2.dispose();

        alive = true;
        final transport3 = TestTransport((request) {
          if (request.method == 'GET') return bytesResponse(utf8.encode('old'));
          alive = false;
          return jsonResponse({
            'location': {'directory': '/repo'},
            'data': {'path': '/repo/a.txt'},
          });
        });
        final writer3 = OpenCodeProjectFileWriter(transport3);
        await expectLater(
          writer3.write(
            directory: '/repo',
            path: 'a.txt',
            bytes: Uint8List.fromList(utf8.encode('new')),
            current: () => alive,
          ),
          throwsA(writeFailure(OpenCodeProjectFileWriteFailure.stale)),
        );
        writer3.dispose();
      },
    );

    test(
      'supports Windows roots case-insensitively and normalizes backslash paths',
      () async {
        final transport = TestTransport((request) {
          if (request.method == 'GET') return bytesResponse(utf8.encode('old'));
          return jsonResponse({
            'location': {'directory': r'c:\Repo\'},
            'data': {'path': r'C:\REPO\Sub\File.txt'},
          });
        });
        final writer = OpenCodeProjectFileWriter(transport);
        addTearDown(writer.dispose);

        final result = await writer.write(
          directory: r'C:\Repo',
          path: r'sub\file.txt',
          bytes: Uint8List.fromList(utf8.encode('new')),
          current: () => true,
        );
        expect(result.reconciled, isFalse);
      },
    );

    test('maps HTTP status errors cleanly without leaking paths', () async {
      for (final (status, expected) in [
        (400, OpenCodeProjectFileWriteFailure.invalidRequest),
        (401, OpenCodeProjectFileWriteFailure.unauthorized),
        (403, OpenCodeProjectFileWriteFailure.unauthorized),
        (404, OpenCodeProjectFileWriteFailure.unsupported),
        (405, OpenCodeProjectFileWriteFailure.unsupported),
        (413, OpenCodeProjectFileWriteFailure.tooLarge),
        (429, OpenCodeProjectFileWriteFailure.rateLimited),
        (503, OpenCodeProjectFileWriteFailure.unavailable),
      ]) {
        final transport = TestTransport((request) {
          if (request.method == 'GET') return bytesResponse(utf8.encode('old'));
          return bytesResponse(const [], status: status);
        });
        final writer = OpenCodeProjectFileWriter(transport);
        await expectLater(
          writer.write(
            directory: '/repo',
            path: 'secret/path.txt',
            bytes: Uint8List.fromList(utf8.encode('new')),
            current: () => true,
          ),
          throwsA(
            writeFailure(expected).having(
              (e) => e.toString(),
              'toString',
              isNot(contains('secret')),
            ),
          ),
        );
        writer.dispose();
      }
    });
  });
}
