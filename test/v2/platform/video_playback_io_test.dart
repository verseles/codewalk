import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/media/video_playback_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('cw-video-test'));
  tearDown(() => temp.deleteSync(recursive: true));

  NativeVideoPlayback port(String platform) =>
      NativeVideoPlayback(platform: platform, base: () async => temp);
  List<File> files() =>
      temp.listSync(recursive: true).whereType<File>().toList();

  test('each platform plays what its decoder opens', () {
    expect(port('android').extensions, contains('webm'));
    expect(port('windows').extensions, contains('mov'));
    expect(port('macos').extensions, {'mp4', 'm4v', 'mov'});
    expect(port('linux').extensions, isEmpty);
  });

  test('a copy is written, told of, and removed', () async {
    final playback = port('android');
    final seen = <int>[];
    final copy = await playback.receive(
      Stream.fromIterable([
        [1, 2],
        [3],
      ]),
      extension: 'mp4',
      onReceived: seen.add,
    );
    expect(seen, [2, 3]);
    expect(files().single.readAsBytesSync(), [1, 2, 3]);
    expect(files().single.path, endsWith('.mp4'));
    await copy.discard();
    await copy.discard();
    expect(files(), isEmpty);
    await playback.dispose();
    expect(temp.listSync(), isEmpty);
  });

  test('one that breaks off leaves nothing, and its error goes on', () async {
    Stream<List<int>> bytes() async* {
      yield [1, 2];
      throw const FormatException('cut');
    }

    await expectLater(
      port('android').receive(bytes(), extension: 'mp4'),
      throwsFormatException,
    );
    expect(files(), isEmpty);
  });

  test('without a place for the copy, its bytes end unheard', () async {
    final left = <String>[];
    Future<void> fails(NativeVideoPlayback playback) async {
      final bytes = StreamController<List<int>>(
        onCancel: () => left.add('left'),
      )..addError(const FormatException('late'));
      await expectLater(
        playback.receive(bytes.stream, extension: 'mp4'),
        throwsA(isA<FileSystemException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(bytes.hasListener, isFalse);
      unawaited(bytes.close());
    }

    await fails(
      NativeVideoPlayback(
        platform: 'android',
        base: () async => throw const FileSystemException('none'),
      ),
    );
    // Nor when the folder is there and the file cannot be made.
    final playback = port('android');
    await (await playback.receive(
      Stream.value([1]),
      extension: 'mp4',
    )).discard();
    final folder = temp.listSync().single as Directory;
    Process.runSync('chmod', ['500', folder.path]);
    await fails(playback);
    Process.runSync('chmod', ['700', folder.path]);
    expect(left, ['left', 'left']);
  });

  test('a start removes leftovers, never the copies of this run', () async {
    Directory left(String name) =>
        Directory('${temp.path}/$name')..createSync();
    final dead = left('codewalk_video_dead');
    final other = left('something_else');
    final playback = port('android');
    await playback.sweep();
    expect(dead.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    await playback.receive(Stream.value([1]), extension: 'mp4');
    await playback.sweep();
    expect(files(), hasLength(1));
    // Another window of a desktop may still play its own.
    final window = left('codewalk_video_window');
    await port('windows').sweep();
    expect(window.existsSync(), isTrue);
  });
}
