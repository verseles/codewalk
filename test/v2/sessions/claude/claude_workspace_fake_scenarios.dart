import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_action_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_history_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_handle.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/sessions/claude/claude_terminal.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace_sftp.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/composer_mentions.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

import 'claude_rig.dart';
import 'claude_target.dart';
import 'claude_workspace_test_support.dart';

final _png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=',
);

final class _LocalPty implements ClaudePty {
  _LocalPty._(this._process);
  final Process _process;
  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  final _exit = Completer<int?>();
  bool _closed = false;

  static Future<_LocalPty> start(
    String command,
    Map<String, String> environment,
  ) async {
    final process = await Process.start(
      '/bin/sh',
      ['-c', command],
      environment: {...environment, 'TERM': 'xterm-256color'},
      includeParentEnvironment: true,
    );
    final pty = _LocalPty._(process);
    void finish(StreamController<List<int>> controller) {
      if (!controller.isClosed) unawaited(controller.close());
    }

    process.stdout.listen(
      (chunk) {
        if (!pty._out.isClosed) pty._out.add(chunk);
      },
      onDone: () => finish(pty._out),
      onError: (_) => finish(pty._out),
    );
    process.stderr.listen(
      (chunk) {
        if (!pty._err.isClosed) pty._err.add(chunk);
      },
      onDone: () => finish(pty._err),
      onError: (_) => finish(pty._err),
    );
    unawaited(
      process.exitCode.then((code) {
        if (!pty._exit.isCompleted) pty._exit.complete(code);
      }),
    );
    return pty;
  }

  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  Future<int?> get exitCode => _exit.future;
  @override
  void send(List<int> bytes) {
    if (!_closed) _process.stdin.add(bytes);
  }

  @override
  void resize(int cols, int rows) {}
  @override
  void close() {
    if (_closed) return;
    _closed = true;
    try {
      _process.kill(ProcessSignal.sigkill);
    } on Object {
      // Already gone.
    }
    unawaited(_process.stdin.close().then<void>((_) {}, onError: (_) {}));
    if (!_out.isClosed) unawaited(_out.close());
    if (!_err.isClosed) unawaited(_err.close());
  }
}

final class _FailingCreateSftp implements ClaudeWorkspaceSftp {
  _FailingCreateSftp(this._inner);
  final ClaudeWorkspaceSftp _inner;

  @override
  bool get keepsModes => _inner.keepsModes;

  @override
  Future<void> createFile(
    String path,
    Uint8List bytes, {
    required int mode,
  }) async => throw const FileSystemException('disk full');

  @override
  Future<String?> canonical(String path) => _inner.canonical(path);
  @override
  Future<ClaudeWorkspaceStat?> lstat(String path) => _inner.lstat(path);
  @override
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(String directory) =>
      _inner.entries(directory);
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
  Future<void> rename(String source, String target) =>
      _inner.rename(source, target);
  @override
  Future<void> removeFile(String path) => _inner.removeFile(path);
  @override
  Future<void> removeDirectory(String path) => _inner.removeDirectory(path);
  @override
  Future<void> close() => _inner.close();
}

final class _FlakyWriteShell implements ClaudeShell {
  _FlakyWriteShell(this._inner);
  final ClaudeShell _inner;
  int failNextWrites = 0;

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    if (identical(script, claudeWriteScript) && failNextWrites > 0) {
      failNextWrites--;
      throw StateError('channel dropped');
    }
    return _inner.run(script, args, stdin: stdin, timeout: timeout);
  }

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      _inner.start(script, args);
}

final class _WorkspaceRig {
  _WorkspaceRig({
    required this.target,
    required this.servers,
    required this.directory,
    required this.blobs,
    required this.handle,
  });

  final FakeClaudeTarget target;
  final ClaudeServers servers;
  final ClaudeLiveDirectory directory;
  final MemoryAttachmentBlobStore blobs;
  final ClaudeLiveHandle handle;

  Future<void> dispose() async {
    handle.close();
    await directory.close();
  }
}

Future<_WorkspaceRig> _startRig({
  ClaudeShell Function(ClaudeShell)? wrapShell,
  bool failUploads = false,
  bool seedFiles = true,
}) async {
  final target = await FakeClaudeTarget.start();
  addTearDown(target.stop);
  if (seedFiles) {
    final root = target.project;
    File('$root/a.txt').writeAsStringSync('hello\n');
    Directory('$root/src').createSync();
    File('$root/src/note.md').writeAsStringSync('note\n');
    Directory('$root/node_modules').createSync();
    File('$root/node_modules/readme.md').writeAsStringSync('ignored\n');
    final outside = File('${target.project}/../outside-secret.txt')
      ..writeAsStringSync('private\n');
    Link('$root/escape.txt').createSync(outside.path);
    Link('$root/in').createSync('src');
  }
  final baseShell = target.shell;
  final shell = wrapShell?.call(baseShell) ?? baseShell;
  final servers = ClaudeServers(
    linger: Duration.zero,
    backoff: const [3600],
    connect: target.connect,
    runShell: shell,
  );
  final blobs = MemoryAttachmentBlobStore();
  final mode = ClaudeFixedMode(PermissionMode.ask);
  final payloads = ClaudeMemoryStore();
  final stateHome = target.environment['XDG_STATE_HOME']!;
  final directory = directoryOf(
    target: target,
    servers: servers,
    mode: mode,
    payloads: payloads,
    blobs: blobs,
    workspace: ClaudeWorkspaceHooks(
      sftp: (_) async => LocalWorkspaceSftp(),
      uploads: () async => (
        stateHome: stateHome,
        files: failUploads
            ? _FailingCreateSftp(LocalWorkspaceSftp())
            : LocalWorkspaceSftp(),
      ),
      pty: (_, {required command, required cols, required rows}) =>
          _LocalPty.start(command, target.environment),
    ),
  );
  addTearDown(directory.close);
  final creation = directory.creationFor(claudeProfile, claudeCredential);
  final made = await creation.create(
    directory: target.project,
    title: 'Workspace',
  );
  expect(made.outcome, SessionActionOutcome.accepted);
  final handle =
      await directory.open(
            profile: claudeProfile,
            credential: claudeCredential,
            session: made.session!,
          )
          as ClaudeLiveHandle;
  addTearDown(handle.close);
  await until(
    () => handle.current.phase == SessionLivePhase.live,
    'live handle',
  );
  await until(
    () => handle.current.state?.info?.project != null,
    'session project',
  );
  return _WorkspaceRig(
    target: target,
    servers: servers,
    directory: directory,
    blobs: blobs,
    handle: handle,
  );
}

Future<AttachmentRef> _stageFile(
  MemoryAttachmentBlobStore blobs,
  Uint8List bytes,
  String name,
) async {
  final saved = await blobs.putBytes(bytes);
  return AttachmentRef(
    id: name,
    name: name,
    mimeType: 'application/octet-stream',
    content: OutputRef(id: 'local:${saved.sha256}', sizeBytes: saved.byteSize),
  );
}

void defineFakeClaudeWorkspaceScenarios() {
  group('fake Claude workspace wiring', () {
    test(
      'project files browse, read and write confined to the project',
      () async {
        final rig = await _startRig();
        addTearDown(rig.dispose);
        final handle = rig.handle;
        final root = rig.target.project;
        expect(handle.projectFiles('/elsewhere'), isNull);
        final files = handle.projectFiles(root)!;
        expect(handle, isNot(isA<SessionProjectChangesSource>()));
        expect(
          handle.fileCapabilities[FileCapabilities.write]?.isAvailable,
          isTrue,
        );
        // The Files browser lists all the project holds; it only does not
        // walk a large tree in a search (#690).
        File('$root/shot.png').writeAsBytesSync(_png);
        final all = (await files.list().result).map((entry) => entry.ref.path);
        expect(all, containsAll(['a.txt', 'src', 'shot.png', 'node_modules']));
        expect(
          (await files.find('shot').result).map((entry) => entry.ref.path),
          ['shot.png'],
        );
        expect(
          (await files.find('node').result).map((entry) => entry.ref.path),
          ['node_modules'],
        );
        expect(await files.find('readme').result, isEmpty);

        expect(handle.mentionFiles('/elsewhere'), isNull);
        final mentions = handle.mentionFiles(root)!;
        final listed = await mentions.list().result;
        expect(
          listed.map((entry) => entry.ref.path),
          containsAll(['a.txt', 'src/']),
        );
        expect(
          listed.map((entry) => entry.ref.path),
          isNot(anyOf(contains('node_modules/'), contains('shot.png'))),
        );
        expect(
          listed.where((entry) => entry.ref.path.endsWith('/')),
          isNotEmpty,
        );
        expect(
          (await mentions.list(path: 'src').result)
              .map((entry) => entry.ref.path)
              .single,
          'src/note.md',
        );
        expect(
          (await mentions.find('note').result).map((entry) => entry.ref.path),
          ['src/note.md'],
        );
        expect(
          (await mentions.find('readme').result),
          isEmpty,
          reason: 'the live completion search skips large trees',
        );
        final srcMatches = (await mentions.find('src').result)
            .map((entry) => entry.ref.path)
            .toList();
        expect(srcMatches.first, 'src/');
        expect(srcMatches, contains('src/note.md'));
        final allSuggestions = await mentions.find('').result;
        expect(
          allSuggestions.map((entry) => entry.ref.path),
          containsAll(['a.txt', 'src/']),
        );
        expect(
          allSuggestions.map((entry) => entry.ref.path),
          isNot(contains('node_modules/')),
        );
        expect(
          (await files.list(path: 'in').result)
              .map((entry) => entry.ref.path)
              .single,
          'in/note.md',
        );
        final hello = utf8.decode(
          (await files.read('a.txt', maxBytes: 100).result).bytes,
        );
        expect(hello, 'hello\n');
        expect(
          utf8.decode(
            (await files.read('in/note.md', maxBytes: 100).result).bytes,
          ),
          'note\n',
        );

        Future<void> readFails(String path, ProjectFileFailure failure) =>
            expectLater(
              files.read(path, maxBytes: 100).result,
              throwsA(
                isA<ProjectFileException>().having(
                  (error) => error.failure,
                  'failure',
                  failure,
                ),
              ),
            );
        await readFails('../outside-secret.txt', ProjectFileFailure.invalid);
        await readFails(_outsidePath(rig), ProjectFileFailure.invalid);
        await readFails('escape.txt', ProjectFileFailure.invalid);
        await readFails('missing.txt', ProjectFileFailure.notFound);
        await readFails('src', ProjectFileFailure.notFound);
        await expectLater(
          files.read('a.txt', maxBytes: 2).result,
          throwsA(
            isA<ProjectFileException>().having(
              (error) => error.failure,
              'failure',
              ProjectFileFailure.tooLarge,
            ),
          ),
        );

        // A copy goes on when a reconnect replaces the lease that started it.
        final copy = await projectFileExporterOf(
          handle,
          files,
        )!.download('a.txt', maxBytes: 100).result;
        expect(copy.size, 6);
        expect(await utf8.decodeStream(copy.chunks), 'hello\n');

        final writer = handle.projectFileWriter(root)!;
        Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));
        final wrote = await writer
            .write(
              'a.txt',
              bytes: bytes('changed\n'),
              expectedBaseline: bytes('hello\n'),
            )
            .result;
        expect(wrote.reconciled, isFalse);
        expect(File('$root/a.txt').readAsStringSync(), 'changed\n');
        await expectLater(
          writer
              .write(
                'a.txt',
                bytes: bytes('stale\n'),
                expectedBaseline: bytes('hello\n'),
              )
              .result,
          throwsA(
            isA<ProjectFileWriteException>().having(
              (error) => error.failure,
              'failure',
              ProjectFileWriteFailure.conflict,
            ),
          ),
        );
        await expectLater(
          writer
              .write('escape.txt', bytes: bytes('evil\n'), forceOverwrite: true)
              .result,
          throwsA(
            isA<ProjectFileWriteException>().having(
              (error) => error.failure,
              'failure',
              ProjectFileWriteFailure.untrusted,
            ),
          ),
        );
        expect(File(_outsidePath(rig)).readAsStringSync(), 'private\n');

        handle.close();
        expect(handle.projectFiles(root), isNull);
        expect(handle.mentionFiles(root), isNull);
        expect(handle.projectFileWriter(root), isNull);
        expect(handle.fileCapabilities, isEmpty);
      },
    );

    test(
      'mention suggestions come from the project and insert @path',
      () async {
        final rig = await _startRig();
        addTearDown(rig.dispose);
        final handle = rig.handle;
        final root = rig.target.project;
        final catalog = handle.composerCatalog!;
        expect(
          catalog
              .composerCapabilities()[ComposerCapabilities.mentionFiles]
              ?.isAvailable,
          isTrue,
        );
        final rootEntries = await catalog.findFiles(root, '');
        expect(rootEntries, containsAll(['a.txt', 'src/']));
        expect(rootEntries, isNot(contains('node_modules/')));
        final found = await catalog.findFiles(root, 'note');
        expect(found, ['src/note.md']);
        final inserted = insertComposerMention(
          text: '@not',
          triggerStart: 0,
          triggerEnd: 4,
          existing: [],
          mention: MentionRef(
            id: found.single,
            kind: const OpenValue.known(MentionKind.file),
            label: found.single,
            target: found.single,
          ),
        );
        expect(inserted.text, '@src/note.md ');
        expect(await catalog.findFiles('/elsewhere', 'note'), isEmpty);
        expect(await catalog.findFiles(root, 'readme'), isEmpty);

        final source = ClaudeCatalogSource(
          claudeProfile,
          claudeCredential,
          servers: rig.servers,
          workspace: (_) async => LocalWorkspaceSftp(),
        );
        addTearDown(source.close);
        final fromSource = source.composerCatalog!;
        expect(
          fromSource
              .composerCapabilities()[ComposerCapabilities.mentionFiles]
              ?.isAvailable,
          isTrue,
        );
        expect(await fromSource.findFiles(root, 'note'), ['src/note.md']);

        handle.close();
        expect(handle.composerCatalog, isNull);
      },
    );

    test(
      'image and file attachments send, upload once and show in history',
      () async {
        final rig = await _startRig();
        addTearDown(rig.dispose);
        final handle = rig.handle;
        final image = await _stageFile(rig.blobs, _png, 'dot.png');
        final note = await _stageFile(
          rig.blobs,
          utf8.encode('hello'),
          'note.txt',
        );
        final submitted = await handle.outbox!.submit(
          session: handle.session,
          commandId: mintCommandId(),
          draft: PromptDraft(text: 'SCRIPT:text', attachments: [image, note]),
          delivery: Delivery.immediate,
        );
        expect(submitted.entry, isNotNull, reason: submitted.refusal);
        expect(submitted.entry!.shownText, 'SCRIPT:text');
        await until(
          () => handle.current.state!.timeline.whereType<AssistantText>().any(
            (item) => item.complete && item.text.contains('391'),
          ),
          'answer',
        );

        final stateRoot = rig.target.environment['XDG_STATE_HOME']!;
        final uploads = Directory(
          '${await Directory(stateRoot).resolveSymbolicLinks()}/codewalk/'
          'claude/${handle.session.nativeId}/uploads',
        );
        final uploaded = uploads.listSync().whereType<File>().toList();
        expect(uploaded, hasLength(1));
        expect(uploaded.single.path, endsWith('-note.txt'));
        expect(uploaded.single.readAsStringSync(), 'hello');
        expect(uploaded.single.statSync().mode & 0xFFF, 0x180);

        final said = handle.current.state!.timeline
            .whereType<UserInput>()
            .single;
        expect(said.text, startsWith('SCRIPT:text'));
        // The words alone: the file is an attachment too (#710).
        expect(said.text, isNot(contains('Attached file')));
        expect(
          [for (final ref in said.attachments) ref.kind.known],
          [AttachmentKind.image, AttachmentKind.file],
        );
        expect(said.attachments.last.name, 'note.txt');
        final read = await handle.attachments!.read(said.attachments.first);
        expect(read!.bytes, _png);

        // The line written to the transcript carries the image block.
        final transcript = Directory('${rig.target.configRoot}/projects')
            .listSync(recursive: true)
            .whereType<File>()
            .firstWhere(
              (file) => file.path.endsWith('/${handle.session.nativeId}.jsonl'),
            );
        final rows = transcript
            .readAsLinesSync()
            .map((line) => jsonDecode(line) as Map<String, Object?>)
            .where((row) => row['type'] == 'user')
            .toList();
        expect(rows, hasLength(1));
        final content =
            ((rows.single['message'] as Map)['content'] as List<Object?>);
        expect(
          content.any((block) {
            final map = block as Map;
            return map['type'] == 'image' &&
                (map['source'] as Map)['media_type'] == 'image/png' &&
                (map['source'] as Map)['data'] == base64.encode(_png);
          }),
          isTrue,
        );

        // History reads the image the transcript carries.
        final history = ClaudeHistorySource(
          claudeProfile,
          claudeCredential,
          handle.session,
          servers: rig.servers,
        );
        addTearDown(history.close);
        final page = await history.read().result;
        final fromHistory = page.page.items.whereType<UserInput>().firstWhere(
          (item) => item.attachments.isNotEmpty,
        );
        expect(
          [for (final ref in fromHistory.attachments) ref.kind.known],
          [AttachmentKind.image, AttachmentKind.file],
        );
        final historyMedia = await history.attachments!.read(
          fromHistory.attachments.first,
        );
        expect(historyMedia!.bytes, _png);
      },
    );

    test(
      'a failed upload fails the send and keeps the prompt unsent',
      () async {
        final rig = await _startRig(failUploads: true);
        addTearDown(rig.dispose);
        final handle = rig.handle;
        final note = await _stageFile(
          rig.blobs,
          utf8.encode('hello'),
          'note.txt',
        );
        final before = handle.current.state!.timeline.length;
        final submitted = await handle.outbox!.submit(
          session: handle.session,
          commandId: mintCommandId(),
          draft: PromptDraft(text: 'SCRIPT:text', attachments: [note]),
          delivery: Delivery.immediate,
        );
        expect(submitted.entry, isNull);
        expect(submitted.refusal, 'uploadFailed');
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(handle.current.state!.timeline.length, before);
        expect(await handle.outbox!.entries(handle.session), isEmpty);
        final stateRoot = rig.target.environment['XDG_STATE_HOME']!;
        final root = Directory(
          '${await Directory(stateRoot).resolveSymbolicLinks()}/codewalk/'
          'claude/${handle.session.nativeId}/uploads',
        );
        if (root.existsSync()) {
          expect(root.listSync(), isEmpty);
        }
      },
    );

    test('an uncertain send resends the same line and uploads once', () async {
      final rig = await _startRig(wrapShell: _FlakyWriteShell.new);
      addTearDown(rig.dispose);
      final handle = rig.handle;
      final flaky = rig.servers.runShell! as _FlakyWriteShell;
      final image = await _stageFile(rig.blobs, _png, 'dot.png');
      final note = await _stageFile(
        rig.blobs,
        utf8.encode('hello'),
        'note.txt',
      );
      flaky.failNextWrites = 4;
      final submitted = await handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text', attachments: [image, note]),
        delivery: Delivery.immediate,
      );
      expect(submitted.entry, isNotNull, reason: submitted.refusal);
      expect(submitted.entry!.state, SubmissionKind.uncertain);
      await until(
        () => handle.current.state!.timeline.whereType<AssistantText>().any(
          (item) => item.complete && item.text.contains('391'),
        ),
        'answer after resend',
      );
      await until(
        () => handle.current.state!.timeline.whereType<UserInput>().length == 1,
        'single user row',
      );
      final said = handle.current.state!.timeline.whereType<UserInput>().single;
      expect(said.attachments, hasLength(2));
      expect(
        (await handle.attachments!.read(said.attachments.first))!.bytes,
        _png,
      );
      final stateRoot = rig.target.environment['XDG_STATE_HOME']!;
      final uploads = Directory(
        '${await Directory(stateRoot).resolveSymbolicLinks()}/codewalk/'
        'claude/${handle.session.nativeId}/uploads',
      );
      expect(uploads.listSync().whereType<File>(), hasLength(1));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      OutboxEntry? entry;
      while (DateTime.now().isBefore(deadline)) {
        entry = (await handle.outbox!.entries(handle.session)).single;
        if (entry.state == SubmissionKind.delivered) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(entry?.state, SubmissionKind.delivered);
    });

    test('actions rename and delete through the live slot watch', () async {
      final rig = await _startRig();
      addTearDown(rig.dispose);
      final handle = rig.handle;
      final ref = handle.session;
      final actions = ClaudeActionSource(
        claudeProfile,
        claudeCredential,
        servers: rig.servers,
      );
      addTearDown(actions.close);
      final submitted = await handle.outbox!.submit(
        session: handle.session,
        commandId: mintCommandId(),
        draft: PromptDraft(text: 'SCRIPT:text'),
        delivery: Delivery.immediate,
      );
      expect(submitted.entry, isNotNull, reason: submitted.refusal);
      await until(
        () => handle.current.state!.timeline.whereType<AssistantText>().any(
          (item) => item.complete && item.text.contains('391'),
        ),
        'turn answer',
      );
      for (final pid in rig.target.runPids) {
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } on Object {
          // Already gone.
        }
      }
      await until(() => rig.target.runPids.isEmpty, 'run dead');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final row = SessionSummary(
        info: handle.current.state!.info!,
        updatedAt: DateTime.now(),
        createdAt: DateTime.now(),
      );
      expect(
        await actions.rename(row, 'Live renamed'),
        SessionActionOutcome.accepted,
      );
      await until(
        () => handle.current.state!.info!.title == 'Live renamed',
        'live renamed title',
      );
      expect(await actions.delete(row), SessionActionOutcome.accepted);
      final transcripts = Directory('${rig.target.configRoot}/projects')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('/${ref.nativeId}.jsonl'));
      expect(transcripts, isEmpty);
      final outbox = handle.outbox;
      if (outbox != null) {
        final submitted = await outbox.submit(
          session: handle.session,
          commandId: mintCommandId(),
          draft: PromptDraft(text: 'SCRIPT:text'),
          delivery: Delivery.immediate,
        );
        expect(submitted.entry, isNull);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(rig.target.runPids, isEmpty);
    });

    test(
      'fork releases its initial watch on the shared live sessions',
      () async {
        final rig = await _startRig();
        addTearDown(rig.dispose);
        final handle = rig.handle;
        final submitted = await handle.outbox!.submit(
          session: handle.session,
          commandId: mintCommandId(),
          draft: PromptDraft(text: 'SCRIPT:text'),
          delivery: Delivery.immediate,
        );
        expect(submitted.entry, isNotNull, reason: submitted.refusal);
        await until(
          () => handle.current.state!.timeline.whereType<AssistantText>().any(
            (item) => item.complete && item.text.contains('391'),
          ),
          'fork source turn',
        );
        for (final pid in rig.target.runPids) {
          try {
            Process.killPid(pid, ProcessSignal.sigkill);
          } on Object {
            // Already gone.
          }
        }
        await until(() => rig.target.runPids.isEmpty, 'fork source run dead');
        final lease = rig.servers.acquire(claudeProfile, claudeCredential);
        addTearDown(lease.release);
        final sessions = lease.server.data.liveSessions!;
        final actions = ClaudeActionSource(
          claudeProfile,
          claudeCredential,
          servers: rig.servers,
        );
        addTearDown(actions.close);
        final row = SessionSummary(
          info: handle.current.state!.info!,
          updatedAt: DateTime.now(),
          createdAt: DateTime.now(),
        );
        final forked = await actions.fork(row);
        expect(forked.outcome, SessionActionOutcome.accepted);
        final copy = forked.session!;
        expect(sessions.store.peek(copy), isNull);
        final copyHandle =
            await rig.directory.open(
                  profile: claudeProfile,
                  credential: claudeCredential,
                  session: copy,
                )
                as ClaudeLiveHandle;
        addTearDown(copyHandle.close);
        await until(
          () => copyHandle.current.phase == SessionLivePhase.live,
          'copy handle live',
        );
        expect(sessions.store.peek(copy), isNotNull);
        copyHandle.close();
        expect(sessions.store.peek(copy), isNull);
        expect(handle.current.phase, SessionLivePhase.live);
      },
    );

    test(
      'terminal opens in the project, closes, and user shell stays hidden',
      () async {
        final rig = await _startRig();
        addTearDown(rig.dispose);
        final handle = rig.handle;
        final root = rig.target.project;
        expect(handle.terminalCapabilities.keys, [TerminalCapabilities.pty]);
        expect(handle is SessionShellRunSource, isFalse);
        expect(handle.terminalFor('/elsewhere'), isNull);
        final port = handle.terminalFor(root)!;
        expect(port.directory, root);
        expect(port.persistent, isFalse);
        expect(port.canOpen, isTrue);
        final terminal = await port.open(cols: 90, rows: 20);
        await until(
          () => terminal.phase == SessionTerminalPhase.live,
          'terminal live',
        );
        final said = StringBuffer();
        final listening = terminal.output.listen(said.write);
        addTearDown(listening.cancel);
        await terminal.sendText('echo \${HOME:+ok}; echo \$((6*7))\n');
        await until(
          () => said.toString().contains('42'),
          'terminal output: $said',
        );
        expect(port.current, same(terminal));
        await port.closeTerminal();
        await until(
          () => terminal.phase == SessionTerminalPhase.exited,
          'terminal closed',
        );
        expect(port.current, isNull);
        final again = await port.open();
        await until(
          () => again.phase == SessionTerminalPhase.live,
          'second terminal live',
        );
        expect(again.id, isNot(terminal.id));
        await port.closeTerminal();

        handle.close();
        expect(handle.terminalFor(root), isNull);
        expect(handle.terminalCapabilities, isEmpty);
        expect(handle.attachments, isNull);
        expect(handle.supportsStageUpload, isFalse);
        expect(handle.supportsMediaRead, isFalse);
      },
    );
  });
}

String _outsidePath(_WorkspaceRig rig) =>
    File('${rig.target.project}/../outside-secret.txt').path;
