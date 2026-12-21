import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/antigravity/antigravity_attachments.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'antigravity_rig.dart';

const _session = 's-attach-1';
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

Matcher _refusal(String reason) => isA<AntigravityPromptRefused>().having(
  (error) => error.reason,
  'reason',
  reason,
);

void main() {
  late MemoryAttachmentBlobStore blobs;
  late LocalAgyWorkspaceSftp sftp;
  late AntigravityAttachments attachments;
  late String stateHome;
  late bool usable;
  late int opens;

  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('agy-attachments-');
    addTearDown(() => temp.delete(recursive: true));
    stateHome = '${temp.path}/xdg/state';
    blobs = MemoryAttachmentBlobStore();
    sftp = LocalAgyWorkspaceSftp();
    usable = true;
    opens = 0;
    attachments = AntigravityAttachments(
      blobs: blobs,
      usable: () => usable,
      openUploads: () async {
        opens++;
        return (stateHome: stateHome, files: sftp);
      },
    );
  });

  test('sniffed PNG becomes an ACP image block', () async {
    final file = await _stage(blobs, _png, 'wrong.txt');
    final prompt = await attachments.encode(
      PromptDraft(text: 'See @src/main.dart', attachments: [file]),
      sessionId: _session,
    );
    expect(prompt.text, 'See @src/main.dart');
    expect(prompt.images, hasLength(1));
    expect(prompt.images.single.mimeType, 'image/png');
    expect(prompt.images.single.bytes, _png);
    expect(opens, 0);
  });

  test('uploads private files under XDG state with unique names', () async {
    final a = await _stage(blobs, utf8.encode('first'), '../note.txt');
    final b = await _stage(blobs, utf8.encode('second'), 'else/note.txt');
    final prepared = await attachments.encode(
      PromptDraft(text: 'Inspect', attachments: [a, b]),
      sessionId: _session,
    );
    final base = '$stateHome/codewalk/antigravity/$_session/uploads';
    final home = await Directory(stateHome).resolveSymbolicLinks();
    final canonicalBase = '$home/codewalk/antigravity/$_session/uploads';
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
      '$stateHome/codewalk/antigravity',
      '$stateHome/codewalk/antigravity/$_session',
      base,
    ]) {
      expect(Directory(path).statSync().mode & 0xFFF, 0x1C0);
    }
    expect(await Future.wait(paths.map((path) => File(path).readAsString())), [
      'first',
      'second',
    ]);
    expect(prepared.images, isEmpty);
    expect(sftp.closes, 1);
  });

  test(
    'uses the size refusal before uploading when an image is too large',
    () async {
      final bytes = Uint8List(
        AntigravityAttachments.maxImageBase64Bytes * 3 ~/ 4 + 1,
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

  test('checks limits, symlinks and invalid session components', () async {
    final file = await _stage(blobs, utf8.encode('contents'), 'note.txt');
    await expectLater(
      attachments.encode(
        PromptDraft(text: '', attachments: List.filled(9, file)),
        sessionId: _session,
      ),
      throwsA(_refusal('attachmentTooLarge')),
    );
    await Directory('$stateHome/codewalk').create(recursive: true);
    await LocalAgyWorkspaceSftp.mode('$stateHome/codewalk', 0x1C0);
    final outside = await Directory('$stateHome/elsewhere').create();
    await Link('$stateHome/codewalk/antigravity').create(outside.path);
    await expectLater(
      attachments.encode(
        PromptDraft(text: '', attachments: [file]),
        sessionId: _session,
      ),
      throwsA(_refusal('uploadFailed')),
    );
    await expectLater(
      attachments.encode(
        PromptDraft(text: '', attachments: [file]),
        sessionId: '../$_session',
      ),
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
        '$stateHome/codewalk/antigravity/$_session/uploads',
      ).list().toList(),
      isEmpty,
    );
  });

  test('reads staged media back and reports capabilities', () async {
    final file = await _stage(blobs, _png, 'pixel.png');
    expect(attachments.supportsStageUpload, isTrue);
    expect(attachments.supportsMediaRead, isTrue);
    expect((await attachments.read(file))?.bytes, _png);
    usable = false;
    expect(attachments.attachments, isNull);
    expect(await attachments.read(file), isNull);
  });
}
