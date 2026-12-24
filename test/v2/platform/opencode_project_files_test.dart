import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/opencode_project_files.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';

const harness = HarnessRef(HostId('host-a'), HarnessInstanceId('native-a'));

final class FakeTransport implements EndpointHttpTransport {
  FakeTransport(this.handle);
  final FutureOr<TransportResponse> Function(Uri) handle;
  final asked = <Uri>[];
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    final uri = Uri.parse(request.path);
    asked.add(uri);
    return handle(uri);
  }

  @override
  void close() => isClosed = true;
}

TransportResponse json(Object? body, {int status = 200}) => TransportResponse(
  statusCode: status,
  headers: {
    'content-type': ['application/json'],
  },
  body: Stream.value(utf8.encode(jsonEncode(body))),
  cancel: () {},
);

Matcher fails(ProjectFileFailure kind) =>
    isA<ProjectFileException>().having((e) => e.failure, 'failure', kind);

void main() {
  test('a file the server saved is read from the fewest folders', () {
    ({String root, String path, bool inProject})? place(
      String path, {
      String? project = '/home/u/app',
      String? temporary = '/tmp/opencode',
    }) => openCodeOutputPlace(path, project: project, temporary: temporary);
    expect(place('/home/u/app/out/a.png'), (
      root: '/home/u/app',
      path: 'out/a.png',
      inProject: true,
    ));
    expect(place('/tmp/opencode/images/ses_1/a.png'), (
      root: '/tmp/opencode',
      path: 'images/ses_1/a.png',
      inProject: false,
    ));
    expect(place('/srv/media/a.mp4'), (
      root: '/srv/media',
      path: 'a.mp4',
      inProject: false,
    ));
    // Never a whole disk.
    expect(place('/a.png'), isNull);
    expect(place('/a.png', project: '/', temporary: '/'), isNull);
    expect(place(r'C:\a.png', project: r'C:\'), isNull);
    expect(place(r'C:\Users\u\a.png', temporary: null), (
      root: r'C:\Users\u',
      path: 'a.png',
      inProject: false,
    ));
  });

  test(
    'a folder lists only its own children, under the session root',
    () async {
      var rows = <Map<String, Object?>>[
        {'path': 'lib/main.dart', 'type': 'file'},
        {'path': 'lib/src/', 'type': 'directory'},
      ];
      final transport = FakeTransport(
        (uri) => json({
          'location': {'directory': '/app'},
          'data': rows,
        }),
      );
      final lane = OpenCodeProjectFilesLane(
        transport,
        harness: harness,
        currentBinding: () => true,
      );
      final files = lane.forRoot('/app', usable: () => true)!;
      final entries = await files.list(path: 'lib/').result;
      expect(entries.map((e) => e.ref.path), ['lib/main.dart', 'lib/src/']);
      expect(transport.asked.single.queryParameters, {
        'location[directory]': '/app',
        'path': 'lib',
      });
      rows = [
        {'path': 'other/x.dart', 'type': 'file'},
      ];
      await expectLater(
        files.list(path: 'lib').result,
        throwsA(fails(ProjectFileFailure.incompatible)),
      );
      await expectLater(
        files.list(path: '../etc').result,
        throwsA(fails(ProjectFileFailure.invalid)),
      );
      lane.dispose();
    },
  );

  test('a copy outlives its lease, not the binding', () async {
    var binding = true;
    var lease = true;
    var body = StreamController<List<int>>();
    final lane = OpenCodeProjectFilesLane(
      FakeTransport(
        (_) => TransportResponse(
          statusCode: 200,
          headers: const {
            'content-length': ['2'],
          },
          body: body.stream,
          cancel: () {},
        ),
      ),
      harness: harness,
      currentBinding: () => binding,
    );
    final files = lane.forRoot('/app', usable: () => lease)!;
    final exporter = files as ProjectFileExporter;
    // A reconnect replaces the lease while the bytes still arrive.
    final kept = await exporter.download('a.bin', maxBytes: 8).result;
    expect(kept.size, 2);
    lease = false;
    body
      ..add([1])
      ..add([2]);
    unawaited(body.close());
    expect(await kept.chunks.expand((chunk) => chunk).toList(), [1, 2]);
    // No new copy starts without one.
    await expectLater(
      exporter.download('a.bin', maxBytes: 8).result,
      throwsA(fails(ProjectFileFailure.stale)),
    );
    lease = true;
    body = StreamController();
    final moved = await exporter.download('a.bin', maxBytes: 8).result;
    binding = false;
    body.add([1]);
    await expectLater(
      moved.chunks.drain<void>(),
      throwsA(fails(ProjectFileFailure.stale)),
    );
    lane.dispose();
  });

  test('a moved binding answers nothing', () async {
    var current = true;
    final gate = Completer<TransportResponse>();
    final lane = OpenCodeProjectFilesLane(
      FakeTransport((_) => gate.future),
      harness: harness,
      currentBinding: () => current,
    );
    final read = lane
        .forRoot('/app', usable: () => true)!
        .read('a.txt', maxBytes: 16);
    current = false;
    gate.complete(
      TransportResponse(
        statusCode: 200,
        headers: const {},
        body: Stream.value(utf8.encode('x')),
        cancel: () {},
      ),
    );
    await expectLater(read.result, throwsA(fails(ProjectFileFailure.stale)));
    lane.dispose();
  });

  test('server failures arrive as finite failures', () async {
    final lane = OpenCodeProjectFilesLane(
      FakeTransport((_) => json({'error': 'x'}, status: 404)),
      harness: harness,
      currentBinding: () => true,
    );
    await expectLater(
      lane
          .forRoot('/app', usable: () => true)!
          .read('gone.txt', maxBytes: 16)
          .result,
      throwsA(fails(ProjectFileFailure.notFound)),
    );
    expect(lane.forRoot('', usable: () => true), isNull);
    lane.dispose();
  });

  test('children of a folder, either separator', () {
    expect(openCodeChildOf(null, 'a.txt'), isTrue);
    expect(openCodeChildOf(null, 'dir/'), isTrue);
    expect(openCodeChildOf(null, 'a/b'), isFalse);
    expect(openCodeChildOf('lib', 'lib/a.dart'), isTrue);
    expect(openCodeChildOf('lib', r'lib\a.dart'), isFalse);
    expect(openCodeChildOf('lib', r'lib\a.dart', windows: true), isTrue);
    expect(openCodeChildOf(null, r'odd\name'), isTrue);
    expect(openCodeChildOf(null, '.. /', windows: true), isFalse);
    // On POSIX a trailing backslash is part of the folder's name.
    expect(openCodeChildOf(r'dir\', r'dir\/child'), isTrue);
    expect(openCodeChildOf(r'dir\', 'dir/child'), isFalse);
    expect(openCodeChildOf('lib', 'lib/src/a.dart'), isFalse);
    expect(openCodeChildOf('lib', '../lib/a'), isFalse);
    expect(openCodeChildOf('lib', 'other/a'), isFalse);
  });

  test('a lease that closed or a session that moved answers nothing', () async {
    var usable = true;
    final gate = Completer<TransportResponse>();
    final lane = OpenCodeProjectFilesLane(
      FakeTransport((_) => gate.future),
      harness: harness,
      currentBinding: () => true,
    );
    final read = lane
        .forRoot('/app', usable: () => usable)!
        .read('a.txt', maxBytes: 16);
    usable = false;
    gate.complete(json({'error': 'x'}, status: 404));
    // Stale wins over the failure the old project's read met.
    await expectLater(read.result, throwsA(fails(ProjectFileFailure.stale)));
    lane.dispose();
  });

  test('a name search refuses results outside the project', () async {
    final lane = OpenCodeProjectFilesLane(
      FakeTransport(
        (_) => json({
          'location': {'directory': '/app'},
          'data': [
            {'path': '../secret', 'type': 'file'},
          ],
        }),
      ),
      harness: harness,
      currentBinding: () => true,
    );
    await expectLater(
      lane.forRoot('/app', usable: () => true)!.find('secret').result,
      throwsA(fails(ProjectFileFailure.incompatible)),
    );
    lane.dispose();
  });

  test(
    'writerForRoot enforces supportsWrite, binding, conflict, and untrusted path (#290)',
    () async {
      Matcher writeFails(ProjectFileWriteFailure kind) =>
          isA<ProjectFileWriteException>().having(
            (e) => e.failure,
            'failure',
            kind,
          );

      var supported = false;
      var binding = true;
      var returnedPath = '/app/a.txt';
      var remoteBytes = utf8.encode('v1');
      final transport = FakeTransport((uri) {
        if (uri.path.startsWith('api/fs/read/')) {
          return TransportResponse(
            statusCode: 200,
            headers: const {},
            body: Stream.value(remoteBytes),
            cancel: () {},
          );
        }
        return json({
          'location': {'directory': '/app'},
          'data': {'path': returnedPath},
        });
      });
      final lane = OpenCodeProjectFilesLane(
        transport,
        harness: harness,
        currentBinding: () => binding,
      );
      final writer = lane.writerForRoot(
        '/app',
        usable: () => true,
        supportsWrite: () => supported,
      )!;

      await expectLater(
        writer
            .write('a.txt', bytes: Uint8List.fromList(utf8.encode('v2')))
            .result,
        throwsA(writeFails(ProjectFileWriteFailure.unsupported)),
      );

      supported = true;
      final receipt = await writer
          .write(
            'a.txt',
            bytes: Uint8List.fromList(utf8.encode('v2')),
            expectedBaseline: Uint8List.fromList(utf8.encode('v1')),
          )
          .result;
      expect(receipt.reconciled, isFalse);
      expect(utf8.decode(receipt.bytes), 'v2');

      // External modification triggers conflict.
      remoteBytes = utf8.encode('external');
      await expectLater(
        writer
            .write(
              'a.txt',
              bytes: Uint8List.fromList(utf8.encode('v3')),
              expectedBaseline: Uint8List.fromList(utf8.encode('v2')),
            )
            .result,
        throwsA(writeFails(ProjectFileWriteFailure.conflict)),
      );

      // Outside returned path fails as untrusted.
      remoteBytes = utf8.encode('v2');
      returnedPath = '/outside/a.txt';
      await expectLater(
        writer
            .write(
              'a.txt',
              bytes: Uint8List.fromList(utf8.encode('v3')),
              expectedBaseline: Uint8List.fromList(utf8.encode('v2')),
            )
            .result,
        throwsA(writeFails(ProjectFileWriteFailure.untrusted)),
      );

      // Moved binding fails as stale.
      binding = false;
      await expectLater(
        writer
            .write('a.txt', bytes: Uint8List.fromList(utf8.encode('v4')))
            .result,
        throwsA(writeFails(ProjectFileWriteFailure.stale)),
      );

      // Relay without resolved writer fails as stale.
      final relay = ProjectFileWriterRelay('/app', () => null);
      await expectLater(
        relay.write('a.txt', bytes: Uint8List.fromList([1])).result,
        throwsA(writeFails(ProjectFileWriteFailure.stale)),
      );
      lane.dispose();
    },
  );
}
