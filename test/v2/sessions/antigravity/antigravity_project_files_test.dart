import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/antigravity/antigravity_mentions.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_project_files.dart';
import 'package:codewalk/shared/sessions/composer_mentions.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'antigravity_rig.dart';

Matcher _readFails(ProjectFileFailure failure) => isA<ProjectFileException>()
    .having((error) => error.failure, 'failure', failure);
Matcher _writeFails(ProjectFileWriteFailure failure) =>
    isA<ProjectFileWriteException>().having(
      (error) => error.failure,
      'failure',
      failure,
    );

void main() {
  late Directory temp;
  late String root;
  late LocalAgyWorkspaceSftp sftp;
  late AntigravityProjectFiles files;
  late bool usable;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('agy-project-files-');
    addTearDown(() => temp.delete(recursive: true));
    root = '${temp.path}/project';
    await Directory('$root/src').create(recursive: true);
    await File('$root/src/readme.md').writeAsString('hello');
    await File('${temp.path}/secret').writeAsString('private');
    final config = Directory('${temp.path}/config')..createSync();
    sftp = LocalAgyWorkspaceSftp();
    usable = true;
    files = AntigravityProjectFiles(
      ProjectRef(const HostId('host'), root),
      () => usable,
      () async => sftp,
      configRoot: config.path,
    );
  });

  test('lists and reads confined names; rejects escapes', () async {
    await Directory('${temp.path}/project-sibling').create();
    await Link('$root/out').create('${temp.path}/project-sibling');
    await Link('$root/untrusted').create('${temp.path}/secret');
    await Link('$root/in').create('src');
    expect(
      (await files.list().result).map((entry) => entry.ref.path),
      unorderedEquals(['src', 'in']),
    );
    final entry = (await files.list(path: 'in/').result).single;
    expect(entry.ref.path, 'in/readme.md');
    expect(
      utf8.decode((await files.read('in/readme.md', maxBytes: 5).result).bytes),
      'hello',
    );
    for (final path in [
      '../secret',
      '${temp.path}/secret',
      'src//readme.md',
      './src',
      'a\u0000b',
      'untrusted',
    ]) {
      await expectLater(
        files.read(path, maxBytes: 100).result,
        throwsA(_readFails(ProjectFileFailure.invalid)),
      );
    }
    await expectLater(
      files.list(path: 'out').result,
      throwsA(_readFails(ProjectFileFailure.invalid)),
    );
    await expectLater(
      files.read('missing', maxBytes: 100).result,
      throwsA(_readFails(ProjectFileFailure.notFound)),
    );
  });

  test(
    'guarded writes reconcile, reject conflicts and confirm replacements',
    () async {
      final path = '$root/src/readme.md';
      await LocalAgyWorkspaceSftp.mode(path, 0x1A0);
      final old = utf8.encode('hello');
      final updated = utf8.encode('new');
      expect(
        (await files.write('src/readme.md', bytes: old).result).reconciled,
        isTrue,
      );
      await expectLater(
        files
            .write(
              'src/readme.md',
              bytes: updated,
              expectedBaseline: Uint8List(0),
            )
            .result,
        throwsA(_writeFails(ProjectFileWriteFailure.conflict)),
      );
      expect(
        (await files
                .write('src/readme.md', bytes: updated, expectedBaseline: old)
                .result)
            .reconciled,
        isFalse,
      );
      expect(await File(path).readAsString(), 'new');
      expect(File(path).statSync().mode & 0xFFF, 0x1A0);
      sftp.afterCreate = (_) =>
          File(path).writeAsString('external').then((_) {});
      await expectLater(
        files.write('src/readme.md', bytes: old, forceOverwrite: true).result,
        throwsA(_writeFails(ProjectFileWriteFailure.conflict)),
      );
      expect(await File(path).readAsString(), 'external');
    },
  );

  test(
    'writes reject links, outside parents, large payloads and stale leases',
    () async {
      await Link('$root/out').create(temp.path);
      await Link('$root/link').create('src/readme.md');
      final bytes = utf8.encode('replace');
      for (final path in ['out/secret', 'link']) {
        await expectLater(
          files.write(path, bytes: bytes).result,
          throwsA(_writeFails(ProjectFileWriteFailure.untrusted)),
        );
      }
      await expectLater(
        files
            .write(
              'src/readme.md',
              bytes: Uint8List(AntigravityProjectFiles.maxWriteBytes + 1),
            )
            .result,
        throwsA(_writeFails(ProjectFileWriteFailure.tooLarge)),
      );
      usable = false;
      expect(files.fileCapabilities, isEmpty);
      await expectLater(
        files.write('src/readme.md', bytes: bytes).result,
        throwsA(_writeFails(ProjectFileWriteFailure.stale)),
      );
    },
  );

  test('mentions skip heavy trees, binary files and links', () async {
    for (final dir in ['.git', 'node_modules', 'build']) {
      await Directory('$root/$dir').create();
      await File('$root/$dir/readme.md').writeAsString('ignored');
    }
    await File('$root/src/readme.zip').create();
    await Link('$root/readme.md').create('${temp.path}/secret');
    final mentions = AntigravityFileMentions(
      (directory) => directory == root ? files : null,
    );
    expect(await mentions.findFiles(root, ''), ['src/']);
    expect(await mentions.findFiles(root, 'readme', limit: 1), [
      'src/readme.md',
    ]);
    final path = (await mentions.findFiles(root, 'readme')).single;
    final inserted = insertComposerMention(
      text: '@read',
      triggerStart: 0,
      triggerEnd: 5,
      existing: [],
      mention: MentionRef(
        id: path,
        kind: const OpenValue.known(MentionKind.file),
        label: path,
        target: path,
      ),
    );
    expect(inserted.text, '@src/readme.md ');
    expect(await mentions.findFiles(temp.path, 'readme'), isEmpty);
    expect(AntigravityFileMentions.capabilities(available: false), isEmpty);
  });

  test('Files lists what mentions skip, and walks no heavy tree', () async {
    for (final dir in ['.git', 'node_modules', 'build']) {
      await Directory('$root/$dir').create();
      await File('$root/$dir/readme.pdf').writeAsString('inside');
    }
    await File('$root/readme.pdf').writeAsString('%PDF-');
    expect(
      (await files.list().result).map((entry) => entry.ref.path),
      unorderedEquals(['src', 'node_modules', 'build', 'readme.pdf']),
    );
    expect((await files.find('readme').result).map((entry) => entry.ref.path), [
      'readme.pdf',
      'src/readme.md',
    ]);
    expect((await files.find('build').result).map((entry) => entry.ref.path), [
      'build',
    ]);
  });

  test('copies a file in pieces, confined as a read is', () async {
    await Link('$root/untrusted').create('${temp.path}/secret');
    expect(
      files.fileCapabilities[FileCapabilities.export]?.isAvailable,
      isTrue,
    );
    final file = await files.download('src/readme.md', maxBytes: 5).result;
    expect(file.size, 5);
    expect(await utf8.decodeStream(file.chunks), 'hello');
    expect(sftp.closes, 1);
    for (final (path, failure) in [
      ('../secret', ProjectFileFailure.invalid),
      ('untrusted', ProjectFileFailure.invalid),
      ('src', ProjectFileFailure.notFound),
      ('gone', ProjectFileFailure.notFound),
    ]) {
      await expectLater(
        files.download(path, maxBytes: 100).result,
        throwsA(_readFails(failure)),
      );
    }
    await expectLater(
      files.download('src/readme.md', maxBytes: 4).result,
      throwsA(
        isA<ProjectFileException>()
            .having((e) => e.failure, 'failure', ProjectFileFailure.tooLarge)
            .having((e) => e.size, 'size', 5),
      ),
    );
    usable = false;
    await expectLater(
      files.download('src/readme.md', maxBytes: 5).result,
      throwsA(_readFails(ProjectFileFailure.stale)),
    );
    expect(files.fileCapabilities, isEmpty);
  });

  test('denies the CodeWalk state root from a home project', () async {
    final home = Directory('${temp.path}/home')..createSync();
    final state = Directory('${home.path}/.local/state/codewalk/antigravity')
      ..createSync(recursive: true);
    File('${state.path}/out.jsonl').writeAsStringSync('private');
    File('${home.path}/notes.txt').writeAsStringSync('ok');
    Link('${home.path}/alias').createSync('${state.path}/out.jsonl');
    Link('${home.path}/state').createSync(state.path);
    final guarded = AntigravityProjectFiles(
      ProjectRef(const HostId('host'), home.path),
      () => true,
      () async => LocalAgyWorkspaceSftp(),
      configRoot: state.path,
    );
    expect(
      (await guarded.list().result).map((entry) => entry.ref.path),
      unorderedEquals(['notes.txt', '.local']),
    );
    expect(await guarded.find('out').result, isEmpty);
    for (final path in ['alias', 'state/out.jsonl']) {
      await expectLater(
        guarded.read(path, maxBytes: 100).result,
        throwsA(_readFails(ProjectFileFailure.invalid)),
      );
    }
    await expectLater(
      guarded.list(path: 'state').result,
      throwsA(_readFails(ProjectFileFailure.invalid)),
    );
    await expectLater(
      guarded
          .write('state/new.txt', bytes: utf8.encode('x'), forceOverwrite: true)
          .result,
      throwsA(_writeFails(ProjectFileWriteFailure.untrusted)),
    );
  });
}
