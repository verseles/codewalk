import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:harness_opencode/src/session_projection.dart';
import 'package:test/test.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('instance'));
const _session = SessionRef(
  HostId('host'),
  HarnessInstanceId('instance'),
  'ses_a',
);

const _mark = SessionTitleMark(
  renews: true,
  automatic: 'Sourdough',
  previous: 'Greeting',
  turns: 3,
  lastTurn: 'msg_3',
  renewedAt: 3,
);

Map<String, Object?> _title(Map<String, Object?> fields) => {
  'codewalk': {'title': fields},
};

final class _Transport implements EndpointHttpTransport {
  _Transport(this.status, this.body);
  final int status;
  final Object? body;
  final paths = <String>[];
  @override
  final Uri endpoint = Uri.parse('http://127.0.0.1/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    paths.add('${request.method} ${request.path}');
    return TransportResponse(
      statusCode: status,
      headers: const {
        'content-type': ['application/json'],
      },
      body: Stream.value(utf8.encode(jsonEncode(body))),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

void main() {
  group('the mark', () {
    test('comes back from the metadata it was written to', () {
      final merged = openCodeMergeTitleMark(null, 'ses_a', _mark)!;
      expect(merged, {
        'codewalk': {
          'title': {
            'v': 1,
            'session': 'ses_a',
            'renews': true,
            'auto': 'Sourdough',
            'previous': 'Greeting',
            'turns': 3,
            'turn': 'msg_3',
            'at': 3,
          },
        },
      });
      expect(openCodeTitleMark(merged, 'ses_a', root: true), _mark);
    });

    test('leaves every other key of the map as it was', () {
      final merged = openCodeMergeTitleMark(
        {
          'plugin': {'x': 1},
          'codewalk': {
            'other': true,
            'title': {'v': 1, 'session': 'ses_parent', 'auto': 'Old'},
          },
        },
        'ses_a',
        const SessionTitleMark(),
      )!;
      expect(merged['plugin'], {'x': 1});
      expect((merged['codewalk']! as Map)['other'], isTrue);
      expect((merged['codewalk']! as Map)['title'], {
        'v': 1,
        'session': 'ses_a',
        'renews': false,
        'turns': 0,
        'at': 0,
      });
    });

    test('is refused where writing would lose something', () {
      for (final metadata in <Object?>[
        'text',
        {'codewalk': 'text'},
        {
          'codewalk': {'title': 'text'},
        },
        _title({'v': 2, 'session': 'ses_a'}),
        {'big': 'x' * (256 * 1024)},
      ]) {
        expect(openCodeMergeTitleMark(metadata, 'ses_a', _mark), isNull);
      }
    });

    test('of another session, version or shape is none', () {
      // A fork and a child start with a copy of the metadata.
      final inherited = openCodeMergeTitleMark(null, 'ses_parent', _mark);
      expect(openCodeTitleMark(inherited, 'ses_a', root: true), isNull);
      for (final metadata in <Object?>[
        null,
        'text',
        {'codewalk': 'text'},
        _title({'v': 2, 'session': 'ses_a', 'renews': true}),
        _title({'session': 'ses_a', 'renews': true}),
      ]) {
        expect(openCodeTitleMark(metadata, 'ses_a', root: true), isNull);
      }
    });

    test('of a new session counts only on a root that is no fork', () {
      expect(
        openCodeTitleMark(openCodeTitleStamp, 'ses_a', root: true),
        const SessionTitleMark(renews: true),
      );
      expect(openCodeTitleMark(openCodeTitleStamp, 'ses_a', root: false), null);
      SessionTitleMark? projected(Map<String, Object?> fields) =>
          projectOpenCodeSession({
            'id': 'ses_a',
            'metadata': openCodeTitleStamp,
            'time': {'created': 1, 'updated': 1},
            ...fields,
          }, _harness).info.titleMark;
      expect(projected(const {}), const SessionTitleMark(renews: true));
      expect(projected(const {'parentID': 'ses_p'}), isNull);
      expect(
        projected(const {
          'fork': {
            'sessionID': 'ses_p',
            'boundary': {'type': 'through', 'messageID': 'msg_1'},
          },
        }),
        isNull,
      );
    });

    test('with unusable values keeps the usable ones', () {
      expect(
        openCodeTitleMark(
          _title({
            'v': 1,
            'session': 'ses_a',
            'renews': 'yes',
            'auto': 3,
            'previous': '\u{1F399}\uFE0F Old',
            'turns': -2,
            'turn': ' ',
            'at': 'x',
          }),
          'ses_a',
          root: true,
        ),
        const SessionTitleMark(previous: 'Old'),
      );
      expect(
        openCodeMergeTitleMark(
          null,
          'ses_a',
          SessionTitleMark(renews: true, automatic: 'x' * 1025),
        ).toString(),
        isNot(contains('auto')),
      );
    });
  });

  test("the server's own placeholder is no title", () {
    const placeholder = 'New session - 2026-12-23T08:10:11.123Z';
    expect(openCodeUntitled(placeholder), isTrue);
    expect(openCodeUntitled('  '), isTrue);
    expect(openCodeUntitled('New session - plans'), isFalse);
    expect(openCodeTitle(placeholder), isEmpty);
    expect(openCodeTitle('Login'), 'Login');
  });

  group('the title is read', () {
    Map<String, Object?> record([String id = 'ses_a']) => {
      'data': {
        'id': id,
        'title': '\u{1F399}\uFE0F Login',
        'metadata': {'plugin': 1, ...openCodeTitleStamp},
        'time': {'created': 1, 'updated': 1, 'archived': 2},
      },
    };

    test('as it is stored, with the whole metadata', () async {
      final transport = _Transport(200, record());
      final read = await OpenCodeSessionTitleClient(
        transport,
        harness: _harness,
      ).read(_session);
      expect(transport.paths, ['GET api/session/ses_a']);
      expect(read!.title, '\u{1F399}\uFE0F Login');
      expect(read.info.title, 'Login');
      expect(read.mark, const SessionTitleMark(renews: true));
      expect((read.root, read.archived, read.untitled), (true, true, false));
      expect(read.merge(_mark)!['plugin'], 1);
    });

    test('as nothing when it cannot be trusted', () async {
      Future<OpenCodeTitleRecord?> read(
        int status,
        Object? body, [
        SessionRef session = _session,
      ]) => OpenCodeSessionTitleClient(
        _Transport(status, body),
        harness: _harness,
      ).read(session);
      expect(await read(404, const {}), isNull);
      expect(await read(200, record('ses_b')), isNull);
      expect(await read(200, const ['x']), isNull);
      expect(
        await read(
          200,
          record(),
          const SessionRef(HostId('b'), HarnessInstanceId('b'), 'ses_a'),
        ),
        isNull,
      );
      expect(
        await read(
          200,
          record(),
          SessionRef(_session.host, _session.harness, 'not-a-session'),
        ),
        isNull,
      );
    });
  });
}
