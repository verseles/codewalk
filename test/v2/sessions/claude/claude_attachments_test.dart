import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_attachments.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

import 'claude_sources_support.dart';
import 'claude_workspace_test_support.dart';

const _session = '9507619d-ac28-449c-b0a6-06969ad074aa';
final _png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=',
);

Future<AttachmentRef> _stage(
  AttachmentBlobRepository store,
  Uint8List bytes,
  String name,
) async {
  final saved = await store.putBytes(bytes);
  return StagedAttachment(
    id: name,
    name: name,
    kind: AttachmentKind.file,
    mimeType: 'application/octet-stream',
    byteSize: saved.byteSize,
    sha256: saved.sha256,
  ).toAttachmentRef();
}

Matcher _refusal(String reason) => isA<ClaudePromptRefused>().having(
  (error) => error.reason,
  'reason',
  reason,
);

void main() {
  late MemoryAttachmentBlobStore blobs;
  late LocalWorkspaceSftp sftp;
  late ClaudeAttachments attachments;
  late String stateHome;
  late bool usable;
  late int opens;

  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('claude-attachments-');
    addTearDown(() => temp.delete(recursive: true));
    stateHome = '${temp.path}/xdg/state';
    blobs = MemoryAttachmentBlobStore();
    sftp = LocalWorkspaceSftp();
    usable = true;
    opens = 0;
    attachments = ClaudeAttachments(
      blobs: blobs,
      usable: () => usable,
      openUploads: () async {
        opens++;
        return (stateHome: stateHome, files: sftp);
      },
    );
  });

  test(
    'sniffed PNG becomes a userLine image block; transcript media stays opaque',
    () async {
      final file = await _stage(blobs, _png, 'wrong.txt');
      final prompt = await attachments.encode(
        PromptDraft(text: 'See @src/main.dart', attachments: [file]),
        sessionId: _session,
      );
      final line = userLine(
        'message-id',
        prompt.text,
        sessionId: _session,
        images: prompt.images,
      );
      expect(jsonDecode(line), {
        'type': 'user',
        'session_id': _session,
        'uuid': 'message-id',
        'parent_tool_use_id': null,
        'message': {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'See @src/main.dart'},
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/png',
                'data': base64.encode(_png),
              },
            },
          ],
        },
      });
      expect(opens, 0);
      final ref = attachments.rememberTranscriptImage(
        'line:0',
        prompt.images.single,
      )!;
      expect(ref.kind.known, AttachmentKind.image);
      expect(ref.content.id, 'claude-image:line:0');
      expect((await attachments.read(ref))?.bytes, _png);
    },
  );

  test('the pictures of tools never push out those the person sent', () async {
    final mine = attachments.rememberTranscriptImage(
      'message:image:0',
      ClaudeImage(mediaType: 'image/png', base64Data: base64.encode(_png)),
    )!;
    final large = base64.encode(Uint8List(3 * 1024 * 1024));
    final tools = [
      for (var i = 0; i < 12; i++)
        attachments.rememberTranscriptImage(
          claudeToolImageAttachmentId('toolu_$i', 0),
          ClaudeImage(mediaType: 'image/png', base64Data: large),
        )!,
    ];
    expect((await attachments.read(mine))?.bytes, _png);
    expect(await attachments.read(tools.first), isNull);
    expect(await attachments.read(tools.last), isNotNull);
  });

  test(
    'uploads private files under XDG state, with absolute path notes and unique names',
    () async {
      final a = await _stage(blobs, utf8.encode('first'), '../note.txt');
      final b = await _stage(blobs, utf8.encode('second'), 'else/note.txt');
      final prepared = await attachments.encode(
        PromptDraft(text: 'Inspect', attachments: [a, b]),
        sessionId: _session,
      );
      final base = '$stateHome/codewalk/claude/$_session/uploads';
      final home = await Directory(stateHome).resolveSymbolicLinks();
      final canonicalBase = '$home/codewalk/claude/$_session/uploads';
      final lines = prepared.text.split('\n');
      expect(lines.first, 'Inspect');
      final paths = [
        for (final line in lines.skip(1))
          RegExp(r'^\[Attached file: (.*)\]$').firstMatch(line)!.group(1)!,
      ];
      expect(paths.toSet(), hasLength(2));
      for (final path in paths) {
        expect(path, startsWith('$canonicalBase/'));
        expect(path, endsWith('-note.txt'));
        expect(File(path).statSync().mode & 0xFFF, 0x180);
      }
      for (final path in [
        stateHome,
        '$stateHome/codewalk',
        '$stateHome/codewalk/claude',
        '$stateHome/codewalk/claude/$_session',
        base,
      ]) {
        expect(Directory(path).statSync().mode & 0xFFF, 0x1C0);
      }
      expect(
        await Future.wait(paths.map((path) => File(path).readAsString())),
        ['first', 'second'],
      );
      expect(prepared.images, isEmpty);
      expect(sftp.closes, 1);
    },
  );

  test(
    'uses the size refusal before uploading when an inline image is too large',
    () async {
      final bytes = Uint8List(
        ClaudeAttachments.maxImageBase64Bytes * 3 ~/ 4 + 1,
      )..setAll(0, _png);
      final file = await _stage(blobs, bytes, 'image.png');
      final draft = PromptDraft(text: '', attachments: [file]);
      await expectLater(
        attachments.encode(draft, sessionId: _session),
        throwsA(_refusal('attachmentTooLarge')),
      );
      expect(opens, 0);
      final prepared = await attachments.encode(
        draft,
        sessionId: _session,
        acceptsImages: false,
      );
      expect(prepared.images, isEmpty);
      expect(prepared.text, contains('-image.png]'));
    },
  );

  test(
    'checks the total/count limits before contacting the upload target',
    () async {
      final bytes = Uint8List(ClaudeAttachments.maxBytes ~/ 2 + 1);
      final file = await _stage(blobs, bytes, 'big.txt');
      for (final items in [
        [file, file],
        List.filled(9, file),
      ]) {
        await expectLater(
          attachments.encode(
            PromptDraft(text: '', attachments: items),
            sessionId: _session,
          ),
          throwsA(_refusal('attachmentTooLarge')),
        );
      }
      expect(opens, 0);
    },
  );

  test('refuses upload symlinks and invalid session components', () async {
    await Directory('$stateHome/codewalk').create(recursive: true);
    await LocalWorkspaceSftp.mode('$stateHome/codewalk', 0x1C0);
    final outside = await Directory('$stateHome/elsewhere').create();
    await Link('$stateHome/codewalk/claude').create(outside.path);
    final file = await _stage(blobs, utf8.encode('secret'), 'secret.txt');
    final draft = PromptDraft(text: '', attachments: [file]);
    await expectLater(
      attachments.encode(draft, sessionId: '../$_session'),
      throwsA(_refusal('uploadFailed')),
    );
    expect(opens, 0);
    await expectLater(
      attachments.encode(draft, sessionId: _session),
      throwsA(_refusal('uploadFailed')),
    );
    expect(await outside.list().toList(), isEmpty);
  });

  test('removes uploaded payloads when a later upload fails', () async {
    final file = await _stage(blobs, utf8.encode('contents'), 'note.txt');
    var attempts = 0;
    sftp.afterCreate = (_) async {
      if (++attempts == 2) throw const FileSystemException('interrupted');
    };
    await expectLater(
      attachments.encode(
        PromptDraft(text: '', attachments: [file, file]),
        sessionId: _session,
      ),
      throwsA(_refusal('uploadFailed')),
    );
    expect(
      await Directory(
        '$stateHome/codewalk/claude/$_session/uploads',
      ).list().toList(),
      isEmpty,
    );
  });

  test('sanitizes location labels like the copy title', () async {
    final point = GeoPoint(
      latitude: 1.5,
      longitude: -2.5,
      accuracyMeters: 12,
      label: 'a"b\u2028c\u0085d',
    );
    final location = AttachmentRef(
      id: 'loc',
      mimeType: 'application/geo+json',
      kind: const OpenValue.known(AttachmentKind.location),
      location: point,
      name: point.label,
      availability: const OpenValue.known(AttachmentAvailability.ready),
      content: OutputRef(id: 'geo:loc', mimeType: 'application/geo+json'),
    );
    final prepared = await attachments.encode(
      PromptDraft(text: '', attachments: [location]),
      sessionId: _session,
    );
    expect(prepared.text, contains('12.0'));
    expect(prepared.text, contains('"a\'b c d"'));
    expect(prepared.text, isNot(contains('\u2028')));
    expect(prepared.text, isNot(contains('\u0085')));
    expect(prepared.text, isNot(contains('\n')));
    expect(prepared.text.split('\n'), hasLength(1));
  });

  test('probes the state root through sh -c with no arguments', () async {
    final connection = _ProbeConnection();
    addTearDown(connection.close);
    final server = ClaudeServer.adopted(
      claudeTestProfile,
      connection: connection,
      assessment: const EndpointAssessment(
        EndpointStatus.compatible,
        version: '2.1.350',
      ),
      connect: (_, _) async => connection,
      access: SshAccess.decode(claudeTestCredential.secret),
    );
    addTearDown(server.close);
    final file = await _stage(blobs, utf8.encode('note'), 'note.txt');
    final upload = ClaudeAttachments.forServer(
      server,
      blobs: blobs,
      usable: () => true,
    );
    await expectLater(
      upload.encode(
        PromptDraft(text: 'Read', attachments: [file]),
        sessionId: _session,
      ),
      throwsA(_refusal('uploadFailed')),
    );
    expect(connection.commands, [
      claudeShellCommand(ClaudeAttachments.stateHomeScript, const []),
    ]);
    expect(connection.commands.single, startsWith("sh -c '"));
    expect(connection.commands.single, endsWith(' sh'));
  });

  test(
    'reports accepted kinds and hides media/uploads with a closed lease',
    () {
      expect(attachments.acceptsImages, isTrue);
      expect(attachments.acceptsLocation, isTrue);
      expect(attachments.acceptsAudio, isTrue);
      expect(attachments.supportsStageUpload, isTrue);
      expect(attachments.supportsMediaRead, isTrue);
      final inlineOnly = ClaudeAttachments(blobs: blobs, usable: () => true);
      expect(inlineOnly.acceptsImages, isTrue);
      expect(inlineOnly.acceptsFiles, isFalse);
      usable = false;
      expect(attachments.acceptsImages, isFalse);
      expect(attachments.acceptsLocation, isFalse);
      expect(attachments.attachments, isNull);
      expect(attachments.supportsStageUpload, isFalse);
      expect(attachments.supportsMediaRead, isFalse);
    },
  );
}

final class _ProbeConnection implements SshConnection {
  final List<String> commands = [];
  final _done = Completer<void>();

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<SshRunResult> run(
    String command, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    commands.add(command);
    return SshRunResult(
      stdout: utf8.encode('/tmp/state'),
      stderr: const [],
      exitCode: 0,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
