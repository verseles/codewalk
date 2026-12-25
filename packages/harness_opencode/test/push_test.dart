import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

const _id = '0b9a7a2e-3f7c-4a55-9d0e-1c2d3e4f5a6b';

/// Made by node:crypto with the calls of OpenCode's `push/crypto.ts`; the
/// shared number of the second starts with a zero byte.
const _made = [
  (
    private: 'dJ/J/JIe+6mKeZRhl/Yjwr8N8PXOHG2oSSoAjhJXVlQ=',
    public:
        'BETxei4198k5dmocKb9GTLQ2UOoYq60Fs8JN2FvMnrun3wQjtqWT23oSOI8HOZJcSreLucDC9OWHBUMvXmh3vLg=',
    server:
        'BK6j4SdFWuHOvfxFoRumDR2MwhgWsJuQj6bh4yub+S/hz8zmckbWixm6JMGfAxXrs7kWEwe4QOeSOh77RTFespI=',
    secret: 'OeCeINfow9lAMSXuz0eUaZeTVHU/BluNU0pljABqb5g=',
    box: 'BwcHBwcHBwcHBwcHFvcHj7ye1AdiOgKBlP93UnXytBw8PM/XAuSXz/mR3KQ8v331XA==',
  ),
  (
    private: 'DOV3bdzqiIEjh3KW4QTiBqKRwxhUmHffoRV0A2byVlA=',
    public:
        'BC1Iua/8c6KETJJF6KeiFomFw0Mc0rKclidNhaeeHDtzWn7509VGMqtAcHC+mUCOX1Sepsgki7PAoU3iOSKLEac=',
    server:
        'BAek6ZF1rGQTcVP7nGEbAZEZay0AD1W9oW7kr0TU7N6isf33kOnN0q+xylpMzOXPmOkMf9Z3H95J9AUIaVSPa14=',
    secret: 'sfIRjY3neY+VMxW44ccT9BU9ww0NiTys0IG/lt2ObHQ=',
    box: 'BwcHBwcHBwcHBwcH0+/i7HINpMxJ6inXdagNz9TNcBuHG9qelxv4M42JNW+7V3hAJA==',
  ),
];

final class _Transport implements EndpointHttpTransport {
  _Transport(this.handle);
  final (int, Object?) Function(TransportRequest) handle;
  final requests = <TransportRequest>[];
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    requests.add(request);
    final (status, body) = handle(request);
    return TransportResponse(
      statusCode: status,
      headers: const {
        'content-type': ['application/json'],
      },
      body: status == 204
          ? const Stream.empty()
          : Stream.value(utf8.encode(jsonEncode(body))),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

SessionRef _ref(String id) =>
    SessionRef(const HostId('h'), const HarnessInstanceId('h'), id);

AttentionPush? _read(Map<String, Object?> message) => openCodePushMessage(
  jsonEncode({'v': 1, 'time': 5, ...message}),
  endpoint: _ref,
);

void main() {
  group('the box', () {
    test('opens what the server seals', () {
      for (final made in _made) {
        final keys = OpenCodePushKeys(
          private: made.private,
          public: made.public,
        );
        final secret = keys.agree(made.server, _id);
        expect(secret, made.secret);
        expect(
          OpenCodePushBox.open(secret, _id, made.box),
          '{"v":1,"body":"olá"}',
        );
        // For another phone, changed, cut or no box at all.
        expect(
          OpenCodePushBox.open(secret, _id.replaceAll('0', '1'), made.box),
          isNull,
        );
        final bytes = base64.decode(made.box)..[20] ^= 1;
        for (final bad in [base64.encode(bytes), 'BwcH', 'not base64', '']) {
          expect(OpenCodePushBox.open(secret, _id, bad), isNull);
        }
      }
    });

    test('two new pairs agree on one secret', () {
      final one = OpenCodePushKeys.generate();
      final two = OpenCodePushKeys.generate(Random(1));
      expect(one.agree(two.public, _id), two.agree(one.public, _id));
      expect(base64.decode(one.public), hasLength(65));
      expect(base64.decode(one.private), hasLength(32));
      final box = OpenCodePushBox.seal(
        two.agree(one.public, _id),
        _id,
        'é' * 1300,
      );
      expect(
        OpenCodePushBox.open(one.agree(two.public, _id), _id, box),
        'é' * 1300,
      );
      expect('$one', isNot(contains(one.private)));
    });

    test('a key off the curve is refused', () {
      final keys = OpenCodePushKeys.generate();
      final off = base64.decode(_made.first.server)..[64] ^= 1;
      for (final bad in [
        base64.encode(off),
        base64.encode([4, ...List.filled(64, 255)]),
        base64.encode([4, ...List.filled(64, 0)]),
        base64.encode([2, ...List.filled(32, 1)]),
        '',
        '%',
      ]) {
        expect(() => keys.agree(bad, _id), throwsFormatException);
      }
    });
  });

  group('a message', () {
    test('of a permission names who asks and what', () {
      final notice =
          _read({
                'type': 'permission',
                'id': 'per_1',
                'sessionID': 'ses_parent',
                'title': 'Fix it',
                'body': 'Needs permission: shell',
                'data': {
                  'requestID': 'per_1',
                  'replySessionID': 'ses_child',
                  'action': 'shell',
                  'resources': ['git add .', 'git push'],
                  'message': 'Ship',
                },
              })!
              as AttentionPushNotice;
      expect(notice.kind, AttentionPushKind.approval);
      expect(notice.session, _ref('ses_parent'));
      expect(notice.asker, _ref('ses_child'));
      expect(notice.request, 'per_1');
      expect(notice.title, 'Fix it');
      expect(notice.detail, 'shell: git add ., git push · Ship');
      expect(notice.time, DateTime.fromMillisecondsSinceEpoch(5, isUtc: true));
    });

    test('of a question and of an end', () {
      Map<String, Object?> about(String type, Map<String, Object?> data) => {
        'type': type,
        'id': 'x',
        'sessionID': 'ses_a',
        'title': 'T',
        'body': 'B',
        'data': data,
      };
      (AttentionPushKind, String?) read(
        String type,
        Map<String, Object?> data,
      ) {
        final notice = _read(about(type, data))! as AttentionPushNotice;
        return (notice.kind, notice.detail);
      }

      expect(
        read('form', {
          'formID': 'frm_1',
          'fields': [
            {'title': 'DB', 'description': 'Which one?'},
          ],
        }),
        (AttentionPushKind.question, 'Which one?'),
      );
      // Cut down to its ids.
      expect(read('form', {'formID': 'frm_1', 'truncated': true}), (
        AttentionPushKind.question,
        'B',
      ));
      expect(read('turn', {'outcome': 'succeeded', 'text': 'Done.'}), (
        AttentionPushKind.finished,
        'Done.',
      ));
      expect(
        read('turn', {
          'outcome': 'failed',
          'error': {'type': 'x', 'message': 'Rate limit'},
        }),
        (AttentionPushKind.failed, 'Rate limit'),
      );
    });

    test('that takes others back', () {
      final clear =
          _read({
                'type': 'clear',
                'ids': ['a', 3, 'b'],
              })!
              as AttentionPushClear;
      expect(clear.ids, ['a', 'b']);
    });

    test('it does not know shows nothing', () {
      final known = {
        'type': 'turn',
        'id': 'x',
        'sessionID': 'ses_a',
        'data': {'outcome': 'succeeded'},
      };
      expect(_read(known), isNotNull);
      for (final other in <Map<String, Object?>>[
        {'v': 2},
        {'type': 'plugin'},
        {'type': 'new'},
        {'time': '5'},
        {'time': -1},
        {'sessionID': null},
        {'sessionID': '../x'},
        {
          'data': {'outcome': 'other'},
        },
        {'data': null},
        {'type': 'permission'},
        {'type': 'clear'},
      ]) {
        expect(_read({...known, ...other}), isNull, reason: '$other');
      }
      expect(openCodePushMessage('{', endpoint: _ref), isNull);
      expect(openCodePushMessage('[]', endpoint: _ref), isNull);
    });
  });

  group('the routes', () {
    Map<String, Object?> info({bool all = false}) => {
      'data': {
        'settings': {'paused': all},
        'devices': [
          {'id': _id, 'paused': false},
          {'id': 'other', 'paused': true},
        ],
        'sessions': <String, Object?>{},
      },
    };

    test('are read, never tried', () async {
      var answer = (200, info() as Object?);
      var version = '2.4.4';
      final transport = _Transport(
        (request) => request.path == 'api/info'
            ? (
                200,
                {
                  'version': version,
                  'pid': 1,
                  'urls': <String>[],
                  'paths': {'tmp': '/tmp'},
                },
              )
            : answer,
      );
      final client = OpenCodePushClient(transport);
      addTearDown(client.dispose);
      expect((await client.read()).support, OpenCodePushSupport.missing);
      expect(transport.requests, hasLength(1));
      version = '2.4.5';
      final read = await client.read();
      expect(read.support, OpenCodePushSupport.offered);
      expect(read.devices, {_id, 'other'});
      expect(read.paused, {'other'});
      answer = (200, info(all: true));
      final paused = await client.read();
      expect(paused.paused, {_id, 'other'});
      expect(paused.allPaused, isTrue);
      for (final (status, support) in [
        (404, OpenCodePushSupport.missing),
        (401, OpenCodePushSupport.unauthorized),
        (500, OpenCodePushSupport.unknown),
      ]) {
        answer = (status, <String, Object?>{});
        expect((await client.read()).support, support);
      }
      expect({for (final r in transport.requests) r.method}, {'GET'});
    });

    test('register and remove once', () async {
      var answer = (
        200,
        {
              'data': {'publicKey': 'K'},
            }
            as Object?,
      );
      final transport = _Transport((_) => answer);
      final client = OpenCodePushClient(transport);
      addTearDown(client.dispose);
      Future<({OpenCodePushOutcome outcome, String? serverKey})> register() =>
          client.register(
            id: _id,
            url: Uri.parse('https://ntfy.example/up?x=1'),
            publicKey: 'P',
            until: DateTime.fromMillisecondsSinceEpoch(9, isUtc: true),
            name: 'Phone',
            attentionOnly: true,
          );
      expect(await register(), (
        outcome: OpenCodePushOutcome.done,
        serverKey: 'K',
      ));
      final sent = transport.requests.single;
      expect(sent.method, 'PUT');
      expect(sent.path, 'api/experimental/push/device/$_id');
      answer = (400, {'message': 'callbackURL must be https'});
      expect((await register()).outcome, OpenCodePushOutcome.refused);
      answer = (200, <String, Object?>{});
      expect((await register()).outcome, OpenCodePushOutcome.unknown);
      answer = (204, null);
      expect(await client.remove(_id), OpenCodePushOutcome.done);
      expect(transport.requests, hasLength(4));
    });
  });
}
