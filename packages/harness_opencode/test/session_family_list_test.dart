import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

const _host = HostId('host');
const _harness = HarnessRef(_host, HarnessInstanceId('instance'));

final class _Transport implements EndpointHttpTransport {
  _Transport(this.pages);

  /// The folders of each raw page's rows, and whether a cursor follows it.
  final List<List<String>> pages;
  final asked = <Map<String, String>>[];
  var _row = 0;
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    asked.add(Uri.parse(request.path).queryParameters);
    final folders = pages[asked.length - 1];
    return TransportResponse(
      statusCode: 200,
      headers: const {
        'content-type': ['application/json'],
      },
      body: Stream.value(
        utf8.encode(
          jsonEncode({
            'data': [
              for (final folder in folders)
                {
                  'id': 'ses_${_row++}',
                  'location': {'directory': folder},
                  'time': {'created': 1791087839951, 'updated': 1791087839951},
                },
            ],
            'cursor': {
              // The endpoint gives one after any page that has rows.
              if (folders.isNotEmpty) 'next': 'cursor${asked.length}',
            },
          }),
        ),
      ),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

void main() {
  SessionQuery query({String? cursor, int limit = 50}) => SessionQuery(
    project: const ProjectRef(_host, '/repo'),
    family: SessionFamily(projectId: 'p1', checkouts: const ['/data/tree']),
    cursor: cursor,
    limit: limit,
  );
  OpenCodeSessionReader reader(_Transport transport) {
    final reader = OpenCodeSessionReader(transport, harness: _harness);
    addTearDown(reader.dispose);
    return reader;
  }

  List<String?> folders(Page<SessionSummary> page) => [
    for (final row in page.items) row.info.project?.canonicalDirectory,
  ];

  test('lists the project with its worktrees, without other clones', () async {
    final transport = _Transport([
      ['/repo', '/clone', '/data/tree', '/data/other'],
    ]);
    final page = await reader(transport).listSessions(query());
    expect(folders(page), ['/repo', '/data/tree']);
    // A page shorter than asked for is the last one.
    expect(page.nextCursor, isNull);
    expect(transport.asked.single, {
      'limit': '50',
      'order': 'desc',
      'archived': 'false',
      'project': 'p1',
      'parentID': 'null',
    });
  });

  test(
    'reads on past pages full of other clones, never over the limit',
    () async {
      final transport = _Transport([
        [...List.filled(49, '/clone'), '/repo'],
        [...List.filled(29, '/clone'), ...List.filled(20, '/data/tree')],
      ]);
      final list = reader(transport);
      final page = await list.listSessions(query());
      expect(page.items, hasLength(21));
      expect(transport.asked[1], {'limit': '49', 'cursor': 'cursor1'});
      expect(page.nextCursor, isNotNull);
      transport.pages.add(['/repo']);
      final last = await list.listSessions(query(cursor: page.nextCursor));
      expect(transport.asked.last, {'limit': '50', 'cursor': 'cursor2'});
      expect(folders(last), ['/repo']);
      expect(last.nextCursor, isNull);
    },
  );

  test('stops after four raw pages and can be continued', () async {
    final transport = _Transport([
      for (var i = 0; i < 4; i++) List.filled(50, '/clone'),
    ]);
    final page = await reader(transport).listSessions(query());
    expect(page.items, isEmpty);
    expect(page.nextCursor, isNotNull);
    expect(transport.asked, hasLength(4));
  });

  test('its cursor continues no other list', () async {
    final transport = _Transport([List.filled(50, '/repo')]);
    final list = reader(transport);
    final page = await list.listSessions(query());
    await expectLater(
      list.listSessions(
        SessionQuery(
          project: const ProjectRef(_host, '/repo'),
          cursor: page.nextCursor,
        ),
      ),
      throwsA(isA<OpenCodeSessionReadException>()),
    );
    expect(transport.asked, hasLength(1));
  });

  test('a kept page is filtered the same way', () async {
    final transport = _Transport([
      ['/clone', '/repo'],
    ]);
    final list = reader(transport);
    Object? kept;
    await list.listSessions(query(), onPage: (page) => kept = page);
    expect(folders(list.keptSessions(query(), kept)), ['/repo']);
  });
}
