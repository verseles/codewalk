import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_mentions.dart';
import 'package:codewalk/platform/sessions/claude/claude_project_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace_sftp.dart';
import 'package:codewalk/shared/sessions/composer_mentions.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_workspace_test_support.dart';

final class _ProbeConnection implements SshConnection {
  _ProbeConnection(this.answer);
  final Map<String, Object?> answer;
  final _done = Completer<void>();
  bool closed = false;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async => SshRunResult(
    stdout: utf8.encode(jsonEncode(answer)),
    stderr: const [],
    exitCode: 0,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _DotEntriesSftp implements ClaudeWorkspaceSftp {
  _DotEntriesSftp(this._inner);
  final ClaudeWorkspaceSftp _inner;

  @override
  bool get keepsModes => _inner.keepsModes;

  Future<ClaudeWorkspaceStat?> _dotStat() => _inner.lstat('/');

  @override
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(
    String directory,
  ) async* {
    final dot = await _dotStat();
    if (dot != null) {
      yield (name: '.', stat: dot);
      yield (name: '..', stat: dot);
    }
    yield* _inner.entries(directory);
  }

  @override
  Future<String?> canonical(String path) => _inner.canonical(path);
  @override
  Future<ClaudeWorkspaceStat?> lstat(String path) => _inner.lstat(path);
  @override
  Future<Uint8List> read(String path, {required int limit}) =>
      _inner.read(path, limit: limit);
  @override
  Stream<List<int>> openRead(String path, {required int limit}) =>
      _inner.openRead(path, limit: limit);
  @override
  Future<void> checkWritable(String path) => _inner.checkWritable(path);
  @override
  Future<void> mkdirPrivate(String path) => _inner.mkdirPrivate(path);
  @override
  Future<void> createFile(String path, Uint8List bytes, {required int mode}) =>
      _inner.createFile(path, bytes, mode: mode);
  @override
  Future<void> rename(String source, String target) =>
      _inner.rename(source, target);
  @override
  Future<void> removeFile(String path) => _inner.removeFile(path);
  @override
  Future<void> removeDirectory(String path) => _inner.removeDirectory(path);
  @override
  Future<void> close() => _inner.close();
}

Future<void> _until(bool Function() test) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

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
    final config = Directory('${temp.path}/config')..createSync();
    sftp = LocalWorkspaceSftp();
    usable = true;
    files = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), root),
      () => usable,
      () async => sftp,
      configRoot: config.path,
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

  test('denies Claude config and claude.json from a home project', () async {
    final home = Directory('${temp.path}/home')..createSync();
    final config = Directory('${home.path}/.claude')..createSync();
    File('${config.path}/.credentials.json').writeAsStringSync('secret');
    File(
      '${home.path}/.claude.json',
    ).writeAsStringSync('{"oauthToken":"secret"}');
    File('${home.path}/notes.txt').writeAsStringSync('ok');
    Link('${home.path}/alias').createSync('${config.path}/.credentials.json');
    Link('${home.path}/cfg').createSync(config.path);
    final guarded = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), home.path),
      () => true,
      () async => LocalWorkspaceSftp(),
      configRoot: config.path,
    );
    expect((await guarded.list().result).map((entry) => entry.ref.path), [
      'notes.txt',
    ]);
    expect(await guarded.find('credential').result, isEmpty);
    expect((await guarded.find('').result).map((entry) => entry.ref.path), [
      'notes.txt',
    ]);
    for (final path in [
      '.claude/.credentials.json',
      '.claude.json',
      'alias',
      'cfg/.credentials.json',
    ]) {
      await expectLater(
        guarded.read(path, maxBytes: 100).result,
        throwsA(_readFails(ProjectFileFailure.invalid)),
      );
    }
    await expectLater(
      guarded.list(path: '.claude').result,
      throwsA(_readFails(ProjectFileFailure.invalid)),
    );
    await expectLater(
      guarded
          .write(
            '.claude/new.txt',
            bytes: utf8.encode('x'),
            forceOverwrite: true,
          )
          .result,
      throwsA(_writeFails(ProjectFileWriteFailure.untrusted)),
    );
    await expectLater(
      guarded
          .write('.claude.json', bytes: utf8.encode('x'), forceOverwrite: true)
          .result,
      throwsA(_writeFails(ProjectFileWriteFailure.untrusted)),
    );
    expect(File('${home.path}/notes.txt').readAsStringSync(), 'ok');
    expect(
      File('${config.path}/.credentials.json').readAsStringSync(),
      'secret',
    );
    expect(
      File('${home.path}/.claude.json').readAsStringSync(),
      '{"oauthToken":"secret"}',
    );
  });

  test('denies Claude config when the project is its ancestor', () async {
    final home = Directory('${temp.path}/ancestor')..createSync();
    final config = Directory('${home.path}/.claude')..createSync();
    File('${config.path}/.credentials.json').writeAsStringSync('secret');
    File('${home.path}/.claude.json').writeAsStringSync('{}');
    final guarded = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), temp.path),
      () => true,
      () async => LocalWorkspaceSftp(),
      configRoot: config.path,
    );
    final listed = await guarded.list().result;
    expect(
      listed.where((entry) => entry.ref.path.contains('.claude')),
      isEmpty,
    );
    expect(
      await guarded.findMentions('credential', limit: 200).result,
      isEmpty,
    );
    final all = await guarded.findMentions('', limit: 200).result;
    expect(all.where((entry) => entry.ref.path.contains('.claude')), isEmpty);
    await expectLater(
      guarded.read('ancestor/.claude/.credentials.json', maxBytes: 100).result,
      throwsA(_readFails(ProjectFileFailure.invalid)),
    );
    await expectLater(
      guarded.list(path: 'ancestor/.claude').result,
      throwsA(_readFails(ProjectFileFailure.invalid)),
    );
  });

  test('config root resolves lazily, canonicalizes and fails closed', () async {
    final home = Directory('${temp.path}/lazy')..createSync();
    final config = Directory('${home.path}/.claude')..createSync();
    File('${config.path}/.credentials.json').writeAsStringSync('secret');
    File('${home.path}/.claude.json').writeAsStringSync('{}');
    File('${home.path}/notes.txt').writeAsStringSync('ok');
    Link('${home.path}/alias').createSync('${config.path}/.credentials.json');
    Directory('${home.path}/work').createSync();

    final dotted = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), home.path),
      () => true,
      () async => LocalWorkspaceSftp(),
      configRoot: '${home.path}/work/../.claude',
    );
    expect(
      (await dotted.list().result).map((entry) => entry.ref.path),
      unorderedEquals(['notes.txt', 'work']),
    );
    for (final path in ['.claude/.credentials.json', '.claude.json', 'alias']) {
      await expectLater(
        dotted.read(path, maxBytes: 100).result,
        throwsA(_readFails(ProjectFileFailure.invalid)),
      );
    }

    final missing = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), home.path),
      () => true,
      () async => LocalWorkspaceSftp(),
      configRoot: '${home.path}/missing/.claude',
    );
    await expectLater(
      missing.list().result,
      throwsA(_readFails(ProjectFileFailure.unavailable)),
    );
    final unset = ClaudeProjectFiles(
      ProjectRef(const HostId('host'), home.path),
      () => true,
      () async => LocalWorkspaceSftp(),
      configRootOf: () => null,
    );
    await expectLater(
      unset.list().result,
      throwsA(_readFails(ProjectFileFailure.unavailable)),
    );
    await expectLater(
      unset.read('notes.txt', maxBytes: 100).result,
      throwsA(_readFails(ProjectFileFailure.unavailable)),
    );
  });

  test('project files fail closed while the probe is null and deny after '
      'reconnect', () async {
    final home = Directory('${temp.path}/reconnect')..createSync();
    final config = Directory('${home.path}/.claude')..createSync();
    File('${config.path}/.credentials.json').writeAsStringSync('secret');
    File('${home.path}/.claude.json').writeAsStringSync('{}');
    File('${home.path}/notes.txt').writeAsStringSync('ok');
    Link('${home.path}/alias').createSync('${config.path}/.credentials.json');
    var attempts = 0;
    final connection = _ProbeConnection({
      'os': 'linux',
      'arch': 'x86_64',
      'shell': '/bin/bash',
      'claude': '/usr/bin/claude',
      'version': '2.1.350 (Claude Code)',
      'auth': {
        'loggedIn': true,
        'authMethod': 'claude.ai',
        'apiProvider': 'firstParty',
      },
      'helpers': {'setsid': true, 'tail': true},
      'killUserProcesses': false,
      'linger': null,
      'stateRoot': '${temp.path}/state/codewalk/claude',
      'configRoot': config.path,
    });
    final server = ClaudeServer(
      EndpointProfile(
        id: 'profile_claude1',
        label: 'Desk',
        endpoint: Uri(scheme: 'ssh', host: 'desk.local', port: 22),
        harnessKind: 'claude',
      ),
      connect: (_, _) async {
        if (attempts++ == 0) {
          throw const SshException(SshFailure.unreachable);
        }
        return connection;
      },
      access: SshAccess.decode(
        const SshAccess.password(user: 'me', password: 'x').encode(),
      ),
      backoff: const [3600],
    );
    addTearDown(server.close);
    await _until(() => server.phase == ClaudeServerPhase.waiting);
    expect(server.probe, isNull);
    final files = claudeProjectFilesFor(
      server,
      ProjectRef(const HostId('host'), home.path),
      () => true,
      openSftp: (_) async => LocalWorkspaceSftp(),
    );
    await expectLater(
      files.list().result,
      throwsA(_readFails(ProjectFileFailure.unavailable)),
    );
    server.wake();
    await _until(() => server.phase == ClaudeServerPhase.live);
    expect((await files.list().result).map((entry) => entry.ref.path), [
      'notes.txt',
    ]);
    for (final path in ['.claude/.credentials.json', '.claude.json', 'alias']) {
      await expectLater(
        files.read(path, maxBytes: 100).result,
        throwsA(_readFails(ProjectFileFailure.invalid)),
      );
    }
  });

  test(
    'reaps stale staging directories safely only on write with real entries',
    () async {
      Future<void> stale(String parent, String hex, {int files = 1}) async {
        final dir = Directory('$parent/.codewalk-cmd_$hex')..createSync();
        if (files >= 1) {
          final edit = File('${dir.path}/edit')..writeAsStringSync('partial');
          await LocalWorkspaceSftp.mode(edit.path, 0x180);
        }
        if (files >= 2) {
          File('${dir.path}/other').writeAsStringSync('keep');
        }
        await LocalWorkspaceSftp.mode(dir.path, 0x1C0);
        final touched = Process.runSync('touch', [
          '-d',
          '10 minutes ago',
          dir.path,
        ]);
        expect(touched.exitCode, 0);
      }

      final editStale = Directory('$root/.codewalk-cmd_${'a' * 32}');
      final emptyStale = Directory('$root/.codewalk-cmd_${'b' * 32}');
      final extraStale = Directory('$root/.codewalk-cmd_${'c' * 32}');
      final fresh = Directory('$root/.codewalk-cmd_${'d' * 32}');
      final outside = Directory('${temp.path}/outside-dir')..createSync();
      final linkStale = Link('$root/.codewalk-cmd_${'e' * 32}')
        ..createSync(outside.path);
      await stale(root, 'a' * 32);
      await stale(root, 'b' * 32, files: 0);
      await stale(root, 'c' * 32, files: 2);
      fresh.createSync();
      await LocalWorkspaceSftp.mode(fresh.path, 0x1C0);

      final listed = await files.list().result;
      expect(
        listed.where((entry) => entry.ref.path.startsWith('.codewalk-')),
        isEmpty,
      );
      expect(editStale.existsSync(), isTrue);
      expect(emptyStale.existsSync(), isTrue);
      expect(extraStale.existsSync(), isTrue);
      expect(fresh.existsSync(), isTrue);
      expect(linkStale.existsSync(), isTrue);
      expect(outside.existsSync(), isTrue);

      final findStale = Directory('$root/src/.codewalk-cmd_${'f' * 32}');
      await stale('$root/src', 'f' * 32);
      final found = await files.find('readme').result;
      expect(found.map((entry) => entry.ref.path), contains('src/readme.md'));
      expect(findStale.existsSync(), isTrue);

      final writeStale = Directory('$root/src/.codewalk-cmd_${'1' * 32}');
      await stale('$root/src', '1' * 32);
      final withDots = ClaudeProjectFiles(
        ProjectRef(const HostId('host'), root),
        () => true,
        () async => _DotEntriesSftp(LocalWorkspaceSftp()),
        configRoot: '${temp.path}/config',
      );
      await withDots
          .write(
            'src/readme.md',
            bytes: utf8.encode('changed'),
            expectedBaseline: utf8.encode('hello'),
          )
          .result;
      expect(findStale.existsSync(), isFalse);
      expect(writeStale.existsSync(), isFalse);
      expect(File('$root/src/readme.md').readAsStringSync(), 'changed');
    },
  );
}
