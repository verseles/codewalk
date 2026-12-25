import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

const _session = SessionRef(
  HostId('host'),
  HarnessInstanceId('harness'),
  'session',
);
const _image = ClaudeImage(mediaType: 'image/png', base64Data: 'iVBORw==');

AttachmentRef _remember(String id, ClaudeImage image) => AttachmentRef(
  id: id,
  mimeType: image.mediaType,
  kind: const OpenValue.known(AttachmentKind.image),
  availability: const OpenValue.known(AttachmentAvailability.ready),
  content: OutputRef(id: 'claude-image:$id', mimeType: image.mediaType),
);

void main() {
  test('transcript prompts carry image blocks as opaque references', () {
    final line = userLine(
      'u1',
      'Look at this',
      sessionId: _session.nativeId,
      images: [_image],
    );
    final parsed = parseClaudeTranscriptLines(utf8.encode(line));
    final records = claudeTranscriptHistoryRecords(
      buildClaudeTranscriptChain(parsed.entries),
      harness: _session.harnessRef,
      version: '2.1.350',
      rememberImage: _remember,
    );
    final user = records.single.item as UserInput;
    expect(user.text, 'Look at this');
    expect(user.attachments.single.content.id, 'claude-image:u1:image:1');
    expect(user.attachments.single.mimeType, 'image/png');
  });

  test('files sent with a prompt are not its words (#710)', () {
    const file =
        '[Attached file: /home/me/.local/state/codewalk/claude/s/uploads/'
        'cmd_0123456789abcdef0123456789abcdef-notes.zip]';
    UserInput read(String text) {
      final line = userLine(
        'u1',
        text,
        sessionId: _session.nativeId,
        images: [_image],
      );
      final parsed = parseClaudeTranscriptLines(utf8.encode(line));
      return claudeTranscriptHistoryRecords(
            buildClaudeTranscriptChain(parsed.entries),
            harness: _session.harnessRef,
            version: '2.1.350',
            rememberImage: _remember,
          ).single.item
          as UserInput;
    }

    final user = read('who is next?\n$file');
    expect(user.text, 'who is next?');
    expect(
      [for (final ref in user.attachments) ref.kind.known],
      [AttachmentKind.image, AttachmentKind.file],
    );
    expect(user.attachments.last.name, 'notes.zip');
    expect(read(file).text, isEmpty);
  });

  test('an image-only transcript prompt is kept', () {
    final line = userLine(
      'u2',
      '',
      sessionId: _session.nativeId,
      images: [_image],
    );
    final parsed = parseClaudeTranscriptLines(utf8.encode(line));
    final records = claudeTranscriptHistoryRecords(
      buildClaudeTranscriptChain(parsed.entries),
      harness: _session.harnessRef,
      version: '2.1.350',
      rememberImage: _remember,
    );
    final user = records.single.item as UserInput;
    expect(user.text, '');
    expect(user.attachments, hasLength(1));
  });

  test('fork boundaries keep image-only prompts without storing images', () {
    const sessionId = '11111111-1111-4111-8111-111111111111';
    const u0 = '22222222-2222-4222-8222-222222222222';
    const a0 = '33333333-3333-4333-8333-333333333333';
    const u1 = '44444444-4444-4444-8444-444444444444';
    const a1 = '55555555-5555-4555-8555-555555555555';
    const u2 = '66666666-6666-4666-8666-666666666666';
    final imageData =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=';
    Map<String, Object?> user(String uuid, String? parent, Object content) => {
      'type': 'user',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': sessionId,
      'cwd': '/project',
      'timestamp': '2026-01-01T00:00:00.000Z',
      'message': {'role': 'user', 'content': content},
    };
    Map<String, Object?> assistant(String uuid, String parent, String text) => {
      'type': 'assistant',
      'uuid': uuid,
      'parentUuid': parent,
      'sessionId': sessionId,
      'cwd': '/project',
      'timestamp': '2026-01-01T00:00:01.000Z',
      'message': {
        'id': 'msg_$uuid',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-sonnet-5-5',
        'content': [
          {'type': 'text', 'text': text},
        ],
        'usage': <String, Object?>{},
      },
    };
    final source = utf8.encode(
      '${[
        user(u0, null, 'FIRST'),
        assistant(a0, u0, 'ANSWER'),
        user(u1, a0, [
          {
            'type': 'image',
            'source': {'type': 'base64', 'media_type': 'image/png', 'data': imageData},
          },
        ]),
        assistant(a1, u1, 'SEEN'),
        user(u2, a1, 'AFTER'),
      ].map(jsonEncode).join('\n')}\n',
    );
    final parsed = parseClaudeTranscriptLines(source);
    final chain = buildClaudeTranscriptChain(parsed.entries);
    final records = claudeTranscriptHistoryRecords(
      chain,
      harness: _session.harnessRef,
      version: '2.1.350',
      rememberImage: claudeImagePlaceholder,
    );
    final inputs = records
        .map((record) => record.item)
        .whereType<UserInput>()
        .toList();
    expect(inputs.map((item) => item.id.value), [u0, u1, u2]);
    expect(inputs[1].text, '');
    expect(inputs[1].attachments.single.content.id, 'claude-image:$u1:image:0');
    expect(
      claudeForkEntryUuid(
        source,
        itemId: inputs[1].id,
        harness: _session.harnessRef,
        version: '2.1.350',
      ),
      u1,
    );
    final after = claudeForkTranscript(
      source,
      sourceSessionId: sessionId,
      title: 'After',
      upToUuid: u1,
      now: DateTime.utc(2026, 1, 2),
    );
    expect(utf8.decode(after.bytes), contains(imageData));
    final beforeIndex = records.indexWhere(
      (record) => record.item.id == inputs[1].id,
    );
    final beforeItem = records[beforeIndex - 1].item;
    expect(
      claudeForkEntryUuid(
        source,
        itemId: beforeItem.id,
        harness: _session.harnessRef,
        version: '2.1.350',
      ),
      a0,
    );
    final before = claudeForkTranscript(
      source,
      sourceSessionId: sessionId,
      title: 'Before',
      upToUuid: a0,
      now: DateTime.utc(2026, 1, 2),
    );
    expect(utf8.decode(before.bytes), isNot(contains(imageData)));
  });

  test('remembered inputs precompute attachments once across replays', () {
    var calls = 0;
    AttachmentRef? remember(String id, ClaudeImage image) {
      calls++;
      return _remember(id, image);
    }

    final events = ClaudeEvents(
      session: _session,
      version: '2.1.350',
      rememberImage: remember,
    );
    final line = userLine(
      'u9',
      '',
      sessionId: _session.nativeId,
      images: [_image],
    );
    final frame = ClaudeFrame.parse(line) as UserMessage;
    events.rememberInput(frame);
    expect(calls, 1);
    events.rememberInput(ClaudeFrame.parse(line) as UserMessage);
    expect(calls, 1);
    final replay = ClaudeFrame.parse(
      jsonEncode({
        'type': 'user',
        'uuid': 'u9',
        'isReplay': true,
        'message': {
          'role': 'user',
          'content': [
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/png',
                'data': _image.base64Data,
              },
            },
          ],
        },
      }),
    );
    var seq = BigInt.zero;
    final projected = events
        .project(
          replay,
          next: () =>
              StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
          receivedAt: DateTime.utc(2026),
        )
        .whereType<ItemUpserted>()
        .map((event) => event.item)
        .whereType<UserInput>()
        .single;
    expect(calls, 1);
    expect(projected.text, '');
    expect(projected.attachments.single.content.id, 'claude-image:u9:image:0');
    final again = events.project(
      replay,
      next: () =>
          StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
      receivedAt: DateTime.utc(2026),
    );
    expect(again, isEmpty);
    expect(calls, 1);
  });

  test('live receipts carry the image of the remembered user line', () {
    final events = ClaudeEvents(session: _session, rememberImage: _remember);
    final line = userLine(
      'u3',
      'Look',
      sessionId: _session.nativeId,
      images: [_image],
    );
    events.rememberInput(ClaudeFrame.parse(line) as UserMessage);
    var seq = BigInt.zero;
    final items = events
        .project(
          ClaudeFrame.parse(
            jsonEncode({
              'type': 'command_lifecycle',
              'command_uuid': 'u3',
              'state': 'queued',
            }),
          ),
          next: () =>
              StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
          receivedAt: DateTime.utc(2026),
        )
        .whereType<ItemUpserted>()
        .map((event) => event.item)
        .whereType<UserInput>()
        .toList();
    expect(items.single.text, 'Look');
    expect(
      items.single.attachments.single.content.id,
      'claude-image:u3:image:1',
    );
  });

  group('pictures a tool returned', () {
    // Shaped as the API's tool_result blocks; no real one is recorded.
    Map<String, Object?> picture() => {
      'type': 'image',
      'source': {
        'type': 'base64',
        'media_type': 'image/png',
        'data': _image.base64Data,
      },
    };
    List<Map<String, Object?>> lines(List<Object?> content) => [
      {
        'type': 'assistant',
        'uuid': 'a1',
        'parentUuid': null,
        'message': {
          'id': 'msg_1',
          'role': 'assistant',
          'model': 'claude-sonnet-5-5',
          'content': [
            {
              'type': 'tool_use',
              'id': 'toolu_1',
              'name': 'Read',
              'input': {'file_path': '/p/a.png'},
            },
          ],
          'usage': <String, Object?>{},
        },
      },
      {
        'type': 'user',
        'uuid': 'u1',
        'parentUuid': 'a1',
        'message': {
          'role': 'user',
          'content': [
            {
              'type': 'tool_result',
              'tool_use_id': 'toolu_1',
              'content': content,
            },
          ],
        },
        // The CLI repeats the bytes here.
        'toolUseResult': {
          'type': 'image',
          'file': {'base64': _image.base64Data},
        },
      },
    ];
    ToolCall past(List<Object?> content) =>
        claudeTranscriptHistoryRecords(
              buildClaudeTranscriptChain(
                parseClaudeTranscriptLines(
                  utf8.encode(
                    lines(
                      content,
                    ).map((line) => '${jsonEncode(line)}\n').join(),
                  ),
                ).entries,
              ),
              harness: _session.harnessRef,
              version: '2.1.350',
              rememberImage: _remember,
            ).single.item
            as ToolCall;
    ToolCall live(List<Object?> content) {
      final events = ClaudeEvents(
        session: _session,
        version: '2.1.350',
        rememberImage: _remember,
      );
      var seq = BigInt.zero;
      return [
            for (final line in lines(content))
              ...events.project(
                ClaudeFrame.parse(
                  jsonEncode({
                    ...line,
                    'tool_use_result': line['toolUseResult'],
                  }),
                ),
                next: () => StreamPosition(
                  id: 'id',
                  epoch: 'epoch',
                  seq: seq += BigInt.one,
                ),
                receivedAt: DateTime.utc(2026),
              ),
          ].whereType<ItemUpserted>().last.item
          as ToolCall;
    }

    test('leave its output, live and from history', () {
      for (final read in [live, past]) {
        final only = read([picture()]);
        expect(only.status.known, ItemStatus.completed);
        expect(only.output?.value, isNull);
        final ref = only.media.single;
        expect(ref.id, claudeToolImageAttachmentId('toolu_1', 0));
        expect(isClaudeToolImage(ref.id), isTrue);
        final both = read([
          {'type': 'text', 'text': 'A page'},
          picture(),
        ]);
        expect(both.output!.value, 'A page');
        expect(both.media, hasLength(1));
        // What is neither text nor picture is still told, without the bytes.
        final other = read([
          picture(),
          {'type': 'resource', 'uri': 'x:1'},
        ]);
        expect('${other.output!.value}', contains('x:1'));
        expect('${other.output!.value}', isNot(contains(_image.base64Data)));
        expect(
          read([for (var i = 0; i < 12; i++) picture()]).media,
          hasLength(claudeToolImageLimit),
        );
        expect(claudeToolWithChild(only, _session).media.single.id, ref.id);
      }
    });
  });
}
