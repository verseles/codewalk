import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/antigravity/antigravity_workspace_sftp.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace_sftp.dart';
import 'package:codewalk/platform/sessions/sftp_file_download.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher _fails(ProjectFileFailure kind) => throwsA(
  isA<ProjectFileException>().having((e) => e.failure, 'failure', kind),
);

final class _DroppedFile extends Fake implements SftpFile {
  @override
  Stream<Uint8List> read({
    int? length,
    int offset = 0,
    void Function(int bytesRead)? onProgress,
    int chunkSize = 0,
    int maxPendingRequests = 0,
  }) async* {
    yield Uint8List.fromList([1]);
    throw SftpAbortError('SFTP channel closed');
  }

  @override
  Future<void> close() async {}
}

final class _DroppedLink extends Fake implements SftpClient {
  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async => _DroppedFile();
}

void main() {
  test('a link dropped midway is unavailable, on both SFTP adapters', () async {
    await expectLater(
      SftpClaudeWorkspace(_DroppedLink()).openRead('/a', limit: 9),
      emitsInOrder([
        [1],
        emitsError(
          isA<ClaudeWorkspaceSftpException>().having(
            (e) => e.failure,
            'failure',
            ClaudeWorkspaceSftpFailure.unavailable,
          ),
        ),
      ]),
    );
    await expectLater(
      SftpAntigravityWorkspace(_DroppedLink()).openRead('/a', limit: 9),
      emitsInOrder([
        [1],
        emitsError(isA<AntigravityWorkspaceSftpException>()),
      ]),
    );
  });

  late StreamController<List<int>> bytes;
  late Completer<String> opening;
  late int closes;
  late bool usable;
  int? size;

  SftpFileDownload<String> start({
    int maxBytes = 8,
    Duration silence = const Duration(seconds: 5),
    Future<({String path, int? size})> Function(String)? locate,
  }) => SftpFileDownload<String>(
    maxBytes: maxBytes,
    usable: () => usable,
    open: () => opening.future,
    locate: locate ?? (_) async => (path: '/app/x', size: size),
    read: (_, path) => bytes.stream,
    close: (_) async => closes++,
    failure: (error) => error is ProjectFileException
        ? error
        : const ProjectFileException(ProjectFileFailure.unavailable),
    silence: silence,
  );

  setUp(() {
    bytes = StreamController();
    opening = Completer()..complete('channel');
    closes = 0;
    usable = true;
    size = 3;
  });

  test('copies in pieces and closes its channel once', () async {
    final copy = await start().result;
    expect(copy.size, 3);
    bytes
      ..add([1, 2])
      ..add([3]);
    unawaited(bytes.close());
    // Its lease may go: the copy started.
    usable = false;
    expect(await copy.chunks.expand((piece) => piece).toList(), [1, 2, 3]);
    expect(closes, 1);
  });

  test('too large, by its size or its bytes, says so', () async {
    size = 9;
    await expectLater(
      start().result,
      throwsA(isA<ProjectFileException>().having((e) => e.size, 'size', 9)),
    );
    expect(closes, 1);
    size = null;
    final copy = await start().result;
    bytes.add(List.filled(9, 0));
    await expectLater(
      copy.chunks.drain<void>(),
      _fails(ProjectFileFailure.tooLarge),
    );
    expect(closes, 2);
  });

  test('a file cut meanwhile, an error and silence fail it', () async {
    final cut = await start().result;
    bytes.add([1]);
    unawaited(bytes.close());
    await expectLater(
      cut.chunks.drain<void>(),
      _fails(ProjectFileFailure.unavailable),
    );
    bytes = StreamController();
    final broken = await start().result;
    bytes.addError(StateError('gone'));
    await expectLater(
      broken.chunks.drain<void>(),
      _fails(ProjectFileFailure.unavailable),
    );
    bytes = StreamController();
    final silent = await start(
      silence: const Duration(milliseconds: 20),
    ).result;
    await expectLater(
      silent.chunks.drain<void>(),
      _fails(ProjectFileFailure.timeout),
    );
    expect(closes, 3);
  });

  test('a cancel ends it at any moment', () async {
    // While the channel opens: it is closed when it comes.
    opening = Completer();
    final early = start()..cancel();
    await expectLater(early.result, _fails(ProjectFileFailure.cancelled));
    expect(closes, 0);
    opening.complete('channel');
    await pumpEventQueue();
    expect(closes, 1);

    // While the file is looked for.
    final gate = Completer<({String path, int? size})>();
    final looking = start(locate: (_) => gate.future);
    await pumpEventQueue();
    looking.cancel();
    await expectLater(looking.result, _fails(ProjectFileFailure.cancelled));
    expect(closes, 2);
    gate.complete((path: '/app/x', size: 1));
    await pumpEventQueue();
    expect(closes, 2);

    // While its bytes arrive, and by the one who listens.
    final running = start();
    final copy = await running.result;
    final ended = expectLater(
      copy.chunks.drain<void>(),
      _fails(ProjectFileFailure.cancelled),
    );
    running.cancel();
    await ended;
    expect(closes, 3);
    bytes = StreamController();
    final left = await start().result;
    await left.chunks.listen(null).cancel();
    expect(closes, 4);
  });

  test('without its lease nothing starts', () async {
    usable = false;
    await expectLater(start().result, _fails(ProjectFileFailure.stale));
    expect(closes, 0);
  });
}
