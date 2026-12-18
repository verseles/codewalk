import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_mentions.dart';
import 'package:codewalk/platform/sessions/claude/claude_project_files.dart';
import 'package:codewalk/shared/sessions/composer_mentions.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_workspace_test_support.dart';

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
  late LocalWorkspaceSftp sftp;
  late ClaudeProjectFiles files;
  late bool usable;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('claude-project-files-');
    addTearDown(() => temp.delete(recursive: true));
    root = '${temp.path}/project';
    await Directory('$root/src').create(recursive: true);
    await File('$root/src/readme.md').writeAsString('hello');
    await File('${temp.path}/secret').writeAsString('private');
    sftp = LocalWorkspaceSftp();
    usable = true;
    files = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), root),
      () => usable,
      () async => sftp,
    );
  });

  test(
    'lists and reads confined names; rejects lexical and symlink escapes',
    () async {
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
      expect(entry.ref.project, files.project);
      expect(
        utf8.decode(
          (await files.read('in/readme.md', maxBytes: 5).result).bytes,
        ),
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
      await expectLater(
        files.read('src', maxBytes: 100).result,
        throwsA(_readFails(ProjectFileFailure.notFound)),
      );
    },
  );

  test('checks remote size and caps the stream when the file grows', () async {
    await expectLater(
      files.read('src/readme.md', maxBytes: 4).result,
      throwsA(_readFails(ProjectFileFailure.tooLarge)),
    );
    expect(sftp.reads, 0);
    sftp.beforeRead = (path) async => File(path).writeAsString('hello!');
    await expectLater(
      files.read('src/readme.md', maxBytes: 5).result,
      throwsA(_readFails(ProjectFileFailure.tooLarge)),
    );
    expect(sftp.lastReadLimit, 6);
  });

  test(
    'cancelling an in-flight read closes its channel and settles promptly',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      sftp.beforeRead = (_) async {
        started.complete();
        await release.future;
      };
      final job = files.read('src/readme.md', maxBytes: 100);
      final cancelled = expectLater(
        job.result,
        throwsA(_readFails(ProjectFileFailure.cancelled)),
      );
      await started.future;
      job.cancel();
      await cancelled;
      expect(sftp.closes, 1);
      release.complete();
    },
  );

  test(
    'guarded writes reconcile, reject conflicts and confirm replacements',
    () async {
      final path = '$root/src/readme.md';
      await LocalWorkspaceSftp.mode(path, 0x1A0);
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
      expect((await Directory('$root/src').list().toList()).single.path, path);
    },
  );

  test(
    'writes reject links, outside parents, large payloads and closed leases',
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
              bytes: Uint8List(ClaudeProjectFiles.maxWriteBytes + 1),
            )
            .result,
        throwsA(_writeFails(ProjectFileWriteFailure.tooLarge)),
      );
      await LocalWorkspaceSftp.mode('$root/src/readme.md', 0x100);
      await expectLater(
        files.write('src/readme.md', bytes: bytes).result,
        throwsA(_writeFails(ProjectFileWriteFailure.unauthorized)),
      );
      expect(
        files.fileCapabilities[FileCapabilities.write]?.isAvailable,
        isTrue,
      );
      usable = false;
      expect(files.fileCapabilities, isEmpty);
      await expectLater(
        files.write('src/readme.md', bytes: bytes).result,
        throwsA(_writeFails(ProjectFileWriteFailure.stale)),
      );
      expect(await File('${temp.path}/secret').readAsString(), 'private');
    },
  );

  test('overlapping saves cannot both replace the same baseline', () async {
    final staged = Completer<void>();
    final release = Completer<void>();
    sftp.afterCreate = (_) async {
      staged.complete();
      await release.future;
    };
    final old = utf8.encode('hello');
    final first = files.write(
      'src/readme.md',
      bytes: utf8.encode('first'),
      expectedBaseline: old,
    );
    await staged.future;
    final second = files.write(
      'src/readme.md',
      bytes: utf8.encode('second'),
      expectedBaseline: old,
    );
    final conflict = expectLater(
      second.result,
      throwsA(_writeFails(ProjectFileWriteFailure.conflict)),
    );
    release.complete();
    await first.result;
    await conflict;
    expect(await File('$root/src/readme.md').readAsString(), 'first');
  });

  test(
    'mentions skip heavy trees, binary/large files and links; insert @path',
    () async {
      for (final dir in ['.git', 'node_modules', 'build']) {
        await Directory('$root/$dir').create();
        await File('$root/$dir/readme.md').writeAsString('ignored');
      }
      await File('$root/src/readme.zip').create();
      final big = await File(
        '$root/src/readme-large',
      ).open(mode: FileMode.write);
      await big.truncate(ClaudeProjectFiles.maxWriteBytes + 1);
      await big.close();
      await Link('$root/readme.md').create('${temp.path}/secret');
      final mentions = ClaudeFileMentions(
        (directory) => directory == root ? files : null,
      );
      expect(await mentions.findFiles(root, ''), ['src/']);
      expect(await mentions.findFiles(root, 'readme', limit: 1), [
        'src/readme.md',
      ]);
      expect(sftp.visited, [root, root, '$root/src']);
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
      expect(ClaudeFileMentions.capabilities(available: false), isEmpty);
    },
  );
}
