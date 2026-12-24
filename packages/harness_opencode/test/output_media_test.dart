import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:harness_opencode/src/attachment_projection.dart';
import 'package:harness_opencode/src/event_projection.dart';
import 'package:harness_opencode/src/generated_media.dart';
import 'package:harness_opencode/src/tool_media.dart';
import 'package:test/test.dart';

import 'history_projection_test.dart' show project;
import 'history_test_data.dart';
import 'text_reasoning_test_data.dart' show observedPosition;
import 'tool_test_data.dart';

final _png = Uint8List.fromList([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, //
]);

Map<String, Object?> _file(Object? uri, {String mime = 'image/png'}) => {
  'type': 'file',
  'uri': uri,
  'mime': mime,
};

String _data(List<int> bytes, {String mime = 'image/png'}) =>
    'data:$mime;base64,${base64Encode(bytes)}';

typedef _Sent = Map<String, (Uint8List, String)>;

/// The call as the history gives it, and the pictures it handed over.
(ToolCall, _Sent) _read(List<Object?> content, {String status = 'completed'}) {
  final sent = <String, (Uint8List, String)>{};
  final page =
      extractOpenCodeInlineMedia({
            'data': [
              assistant('a', [
                toolBlock('call_1', status, content: content),
              ], completed: true),
            ],
          }, onMedia: (id, bytes, mime) => sent[id] = (bytes, mime))!
          as Map<String, Object?>;
  final rows = (page['data']! as List).cast<Map<String, Object?>>();
  return (project(rows).single as ToolCall, sent);
}

void main() {
  final id = 'inline:${sha256.convert(_png)}';

  group('the pictures of a tool', () {
    test('leave the row and are named by their own type', () {
      final (call, sent) = _read([
        {'type': 'text', 'text': 'a screenshot'},
        _file(_data(_png, mime: 'image/jpeg'), mime: 'image/jpeg'),
      ]);
      expect(sent.keys, [id]);
      expect(sent[id]!.$2, 'image/png');
      final media = call.media.single;
      expect((media.content.id, media.mimeType), (id, 'image/png'));
      expect(media.kind.known, AttachmentKind.image);
      expect(media.content.sizeBytes, _png.length);
      expect(call.output!.value, [
        {'type': 'text', 'text': 'a screenshot'},
        {'type': 'file', 'mime': 'image/jpeg', 'available': false},
      ]);
    });

    test('one kept by the server is a reference', () {
      final uri = 'media:${'a' * 64}';
      final (call, sent) = _read([_file(uri)]);
      expect(sent, isEmpty);
      expect(call.media.single.content.id, uri);
      expect(
        call.media.single.availability.known,
        AttachmentAvailability.remote,
      );
    });

    test('addresses, other types and broken bytes show nothing', () {
      final (call, sent) = _read([
        _file('https://example.com/a.png'),
        _file('file:///etc/a.png'),
        _file(_data(utf8.encode('<svg/>'), mime: 'image/svg+xml')),
        _file(_data(utf8.encode('text'))),
        _file('data:image/png;base64,%%%'),
        _file('data:image/png,plain'),
        _file(_data(_png), mime: 'application/pdf'),
        {..._file('x'), '_cwToolImage': id},
      ]);
      expect(sent, isEmpty);
      expect(call.media, isEmpty);
      expect((call.output!.value as List), hasLength(8));
    });

    test('are limited in number and in size', () {
      final (many, sent) = _read([
        for (var i = 0; i < 12; i++) _file(_data([..._png, i])),
      ]);
      expect(many.media, hasLength(openCodeToolImageLimit));
      expect(sent, hasLength(openCodeToolImageLimit));
      final large = Uint8List(openCodeToolImageBytes + 1)..setAll(0, _png);
      final (one, none) = _read([_file(_data(large))]);
      expect(one.media, isEmpty);
      expect(none, isEmpty);
    });

    test('come with a live end as in the history', () {
      final sent = <String, (Uint8List, String)>{};
      final running = applyTool(
        toolFrame('called', id: 'evt_call'),
        startedTool(),
        2,
      );
      for (final phase in ['success', 'failed']) {
        final frame = toolFrame(phase, id: 'evt_$phase');
        toolData(frame)['content'] = [_file(_data(_png))];
        final event =
            projectOpenCodeEvent(
                  frame,
                  running,
                  sourceVersion: '2.0.22',
                  position: observedPosition(3),
                  receivedAt: DateTime.utc(2026),
                  onInlineMedia: (id, bytes, mime) => sent[id] = (bytes, mime),
                ).single
                as ItemUpserted;
        expect((event.item as ToolCall).media.single.content.id, id);
      }
      expect(sent.keys, [id]);
      // Any other event is not copied.
      final other = toolFrame('progress');
      expect(identical(extractOpenCodeToolEventMedia(other), other), isTrue);
    });
  });

  group('generated files', () {
    const stem = '/tmp/opencode/images/ses_1/image_a';
    List<String?> names(
      String text, {
      String path = stem,
      String source = 'generate_image',
      String state = 'completed',
    }) => [
      for (final ref in openCodeGeneratedMedia('m', text, {
        'source': source,
        'state': state,
        'path': path,
      }))
        openCodeGeneratedPath(ref),
    ];

    test('are those the notice names, with their real extension', () {
      expect(names('Image request finished. Saved image: $stem.webp (p/m).'), [
        '$stem.webp',
      ]);
      expect(names('Saved 2 images: $stem.png, $stem-1.jpg (p/m).'), [
        '$stem.png',
        '$stem-1.jpg',
      ]);
      final ref = openCodeGeneratedMedia('m', 'x: $stem.png (p/m)', const {
        'source': 'experimental_image_generate',
        'state': 'completed',
        'path': stem,
      }).single;
      expect(ref.name, 'image_a.png');
      expect(ref.content.id, isNot(contains('/')));
    });

    test('one the job stopped at does not count', () {
      expect(
        names(
          'Saved 1 of 2 images: $stem.png (p/m); stopped at $stem-1.png: full.',
        ),
        ['$stem.png'],
      );
    });

    test('a video is its own path and those beside it', () {
      const video = '/home/u/out/clip.mp4';
      expect(
        names(
          'Saved 2 videos: $video, /home/u/out/clip-1.mp4 (p/m).',
          path: video,
          source: 'generate_video',
        ),
        [video, '/home/u/out/clip-1.mp4'],
      );
      final bare = openCodeGeneratedMedia('m', 'Saved: /home/u/v.x/clip (p)', {
        'source': 'generate_video',
        'state': 'completed',
        'path': '/home/u/v.x/clip',
      }).single;
      expect((bare.mimeType, bare.name), ('video/mp4', 'clip'));
    });

    test('nothing else is ever a file', () {
      const saved = 'Saved image: $stem.png (p/m).';
      expect(names(saved, state: 'error'), isEmpty);
      expect(names(saved, source: 'shell'), isEmpty);
      expect(names('Saved image: /etc/passwd.png (p/m).'), isEmpty);
      expect(names('Saved image: $stem.png.bak (p/m).'), isEmpty);
      expect(names('Saved image: /x$stem.png (p/m).'), isEmpty);
      expect(names('Saved: a/../b.png', path: 'a/../b'), isEmpty);
      expect(names('Saved: /a/../b.png (p)', path: '/a/../b'), isEmpty);
      AttachmentRef handle(String id) => AttachmentRef(
        id: 'x',
        mimeType: 'image/png',
        content: OutputRef(id: id),
      );
      expect(openCodeGeneratedPath(handle('inline:abc')), isNull);
      expect(openCodeGeneratedPath(handle('hostfile:!!')), isNull);
      expect(
        openCodeGeneratedPath(
          handle('hostfile:${base64Url.encode(utf8.encode('../a'))}'),
        ),
        isNull,
      );
    });

    test('come with the notice in the history', () {
      final notice =
          project([
                {
                  ...message('n', 'synthetic'),
                  'text':
                      '<background-result kind="image" id="image_1" '
                      'state="completed">\nSaved image: $stem.png (p/m).\n'
                      '</background-result>',
                  'metadata': {
                    'source': 'generate_image',
                    'state': 'completed',
                    'path': stem,
                  },
                },
              ]).single
              as Notice;
      expect(notice.media.single.name, 'image_a.png');
      expect(notice.text, 'Saved image: $stem.png (p/m).');
      expect((notice.withMeta(notice.meta) as Notice).media, notice.media);
    });
  });
}
