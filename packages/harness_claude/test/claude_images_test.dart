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
}
