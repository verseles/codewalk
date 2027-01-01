import 'dart:io';
import 'dart:isolate';

import 'package:codewalk_ssh/local.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

/// The shell that comes with the app on Windows (#763). Any file stands for it
/// but in the last group, where Windows runs the real one.
void main() {
  late Directory temp;
  late String source, tools;
  final bytes = List.generate(100000, (i) => i * 7 % 256);
  final digest = '${sha256.convert(bytes)}';
  final version = digest.substring(0, 8);
  String join(String a, String b, [String? c]) =>
      [a, b, ?c].join(Platform.pathSeparator);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('cw tools ');
    source = join(temp.path, 'CodeWalk', 'busybox');
    tools = join(temp.path, 'CodeWalk.tools');
    File(join(source, 'busybox64u.exe'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  });
  tearDown(() async {
    // What a test left running holds its folder for a moment.
    for (var tries = 0; ; tries++) {
      try {
        return temp.deleteSync(recursive: true);
      } on FileSystemException {
        if (tries == 40) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });

  Future<String> shell() =>
      bundledShell(source: source, destination: tools, digest: digest);

  /// As another start of the app, which knows nothing of this one.
  Future<String> otherStart() {
    final (from, to, sum) = (source, tools, digest);
    return Isolate.run(
      () => bundledShell(source: from, destination: to, digest: sum),
    );
  }

  List<String> files(String folder) =>
      Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => file.path)
          .toList()
        ..sort();

  test('the first use makes one whole copy, by an absolute path', () async {
    final path = await shell();
    expect(path, join(tools, version, 'busybox64u.exe'));
    expect(File(path).isAbsolute, isTrue);
    expect(File(path).readAsBytesSync(), bytes);
    expect(files(tools), [path]);
  });

  test('a copy is checked once per start, and made again if bad', () async {
    final path = await shell();
    File(path).writeAsStringSync('changed');
    expect(await shell(), path);
    expect(File(path).readAsStringSync(), 'changed');
    expect(await otherStart(), path);
    expect(File(path).readAsBytesSync(), bytes);
    // A good one needs nothing of the app's folder.
    Directory(source).deleteSync(recursive: true);
    expect(await otherStart(), path);
  });

  test('a copy that went away meanwhile is made again', () async {
    final path = await shell();
    File(path).deleteSync();
    expect(await shell(), path);
    expect(File(path).readAsBytesSync(), bytes);
  });

  test('a wrong or missing program is refused, and asked again', () async {
    final program = File(join(source, 'busybox64u.exe'))
      ..writeAsStringSync('another');
    await expectLater(shell(), throwsStateError);
    expect(files(tools), isEmpty);
    program.deleteSync();
    await expectLater(shell(), throwsA(isA<FileSystemException>()));
    program.writeAsBytesSync(bytes);
    expect(File(await shell()).readAsBytesSync(), bytes);
  });

  test('starts at once end with one good copy', () async {
    final paths = await Future.wait([
      for (var i = 0; i < 6; i++) otherStart(),
      shell(),
      shell(),
    ]);
    expect(paths.toSet(), {join(tools, version, 'busybox64u.exe')});
    expect(files(tools), [paths.first]);
    expect(File(paths.first).readAsBytesSync(), bytes);
  });

  test('other versions and old leftovers go, and nothing else', () async {
    final gone = [
      join(tools, '0123abcd', 'busybox64u.exe'),
      join(tools, version, 'busybox64u.exe.1.part'),
    ];
    final kept = [
      join(tools, 'notes', 'mine.txt'),
      join(tools, version, 'busybox64u.exe.2.part'),
    ];
    for (final path in [...gone, ...kept]) {
      File(path).createSync(recursive: true);
    }
    File(
      gone.last,
    ).setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
    final path = await shell();
    expect(files(tools), unorderedEquals([path, ...kept]));
  });

  group('the real program', testOn: 'windows', () {
    setUp(() {
      File(
        '../../third_party/busybox-w32/busybox64u.exe',
      ).copySync(join(source, 'busybox64u.exe'));
    });

    /// Runs the shell at [path] until [body] ends, from a folder of its own so
    /// that only its image can hold the one it is in.
    Future<void> running(
      String path,
      Future<void> Function(int pid) body,
    ) async {
      final process = await Process.start(path, [
        'sh',
        '-c',
        'echo up; read line',
      ], workingDirectory: Directory.systemTemp.path);
      try {
        expect(String.fromCharCodes(await process.stdout.first).trim(), 'up');
        await body(process.pid);
      } finally {
        process.kill();
        await process.exitCode;
      }
    }

    String app() => join(temp.path, 'CodeWalk');
    Future<void> rename() => Directory(app()).rename('${app()}.old');

    test('the app can be replaced while the copy runs', () async {
      final path = await bundledShell(source: source, destination: tools);
      expect(path, join(tools, '36b26692', 'busybox64u.exe'));
      await running(path, (pid) async {
        await rename();
        Directory('${app()}.old').deleteSync(recursive: true);
        expect(WindowsHost.process(pid).image, isNotNull);
      });
    });

    test('the one in its folder would hold the old app, and so the next '
        'update', () async {
      await running(join(source, 'busybox64u.exe'), (pid) async {
        await rename();
        expect(
          () => Directory('${app()}.old').deleteSync(recursive: true),
          throwsA(isA<FileSystemException>()),
        );
        expect(WindowsHost.process(pid).image, isNotNull);
        Directory(app()).createSync();
        await expectLater(rename(), throwsA(isA<FileSystemException>()));
      });
    });

    test('a version in use stays until it ends', () async {
      final old = join(tools, '0123abcd', 'busybox64u.exe');
      File(old).parent.createSync(recursive: true);
      File(join(source, 'busybox64u.exe')).copySync(old);
      await running(old, (_) async {
        await bundledShell(source: source, destination: tools);
        expect(File(old).existsSync(), isTrue);
      });
    });
  });
}
