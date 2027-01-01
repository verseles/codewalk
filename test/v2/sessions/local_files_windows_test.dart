@TestOn('windows')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/local_files.dart';
// Not Flutter's: `dart` alone runs this file on Windows.
import 'package:test/test.dart';

Matcher _fails(LocalFileFailure failure) => throwsA(
  isA<LocalFileException>().having((e) => e.failure, 'failure', failure),
);

/// Windows itself answers here (#763).
void main() {
  late Directory root;
  // `/` between the names, as the files of Claude Code are asked for.
  String at(String name) => '${root.path.replaceAll(r'\', '/')}/$name';
  final bytes = Uint8List.fromList([1, 2, 3]);

  setUp(() {
    root = Directory(
      Directory.systemTemp
          .createTempSync('cw João ')
          .resolveSymbolicLinksSync(),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('names and real paths', () async {
    File(at('a b.txt')).writeAsBytesSync(bytes);
    Directory(at('Dir')).createSync();
    expect(
      {
        await for (final entry in LocalFiles.entries(at('.')))
          entry.name: entry.stat.kind,
      },
      {'a b.txt': LocalFileKind.file, 'Dir': LocalFileKind.directory},
    );
    final real = await LocalFiles.canonical(at('dir'));
    expect(real, matches(RegExp(r'^[A-Z]:\\')));
    // As the disk has it, in whatever case it is asked for.
    expect(real, endsWith(r'\Dir'));
    expect(await LocalFiles.canonical(at('dir').toLowerCase()), real);
    // Windows drops the dots, so they never hide which file it is.
    expect(await LocalFiles.canonical(at('A B.txt.')), endsWith(r'\a b.txt'));
    expect(await LocalFiles.canonical(at('none')), isNull);
    expect(await LocalFiles.canonical(at('none/deeper')), isNull);
    expect(await LocalFiles.isDirectory(at('Dir')), isTrue);
  });

  test('creates only new files and folders, without a shell', () async {
    expect(LocalFiles.keepsModes, isFalse);
    await LocalFiles.mkdirPrivate(at('new'));
    await expectLater(
      LocalFiles.mkdirPrivate(at('new')),
      _fails(LocalFileFailure.unavailable),
    );
    await LocalFiles.createFile(at('new/f'), bytes, mode: 0x180);
    expect(await LocalFiles.read(at('new/f'), limit: 9), bytes);
    expect((await LocalFiles.lstat(at('new/f')))?.size, 3);
    await expectLater(
      LocalFiles.createFile(at('new/f'), Uint8List(1), mode: 0x180),
      _fails(LocalFileFailure.unavailable),
    );
    expect(File(at('new/f')).readAsBytesSync(), bytes);
  });

  test('tells missing from denied', () async {
    for (final path in ['none', 'none/deeper']) {
      await expectLater(
        LocalFiles.read(at(path), limit: 9),
        _fails(LocalFileFailure.missing),
      );
    }
    await expectLater(
      LocalFiles.entries(at('none')).drain<void>(),
      _fails(LocalFileFailure.missing),
    );
    File(at('file')).writeAsBytesSync(bytes);
    await expectLater(
      LocalFiles.entries(at('file')).drain<void>(),
      _fails(LocalFileFailure.missing),
    );
    Process.runSync('attrib', ['+R', at('file').replaceAll('/', r'\')]);
    await expectLater(
      LocalFiles.checkWritable(at('file')),
      _fails(LocalFileFailure.denied),
    );
    Process.runSync('attrib', ['-R', at('file').replaceAll('/', r'\')]);
  });

  test('replaces a file that another program holds for a moment', () async {
    File(at('new')).writeAsBytesSync(bytes);
    File(at('old')).writeAsBytesSync([9]);
    final held = File(at('old')).openSync();
    final moving = LocalFiles.rename(at('new'), at('old'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(File(at('new')).existsSync(), isTrue);
    held.closeSync();
    await moving;
    expect(File(at('old')).readAsBytesSync(), bytes);

    File(at('new')).writeAsBytesSync(bytes);
    final kept = File(at('old')).openSync();
    await expectLater(
      LocalFiles.rename(at('new'), at('old')),
      throwsA(isA<LocalFileException>()),
    );
    kept.closeSync();
    await LocalFiles.removeFile(at('old'));
  });
}
