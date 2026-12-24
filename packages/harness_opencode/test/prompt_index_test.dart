import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'session_reader_test.dart' show TestTransport, harness, ref;

/// Answers as OpenCode 2.0.20 and 2.6.7 did when asked the same on real
/// servers (2026-12-24): a cursor names a message and a direction, the type is
/// read from each request, and `previous` gives the closest newer messages.
final class _Server {
  _Server(this.messages);

  /// Oldest first.
  final List<Map<String, Object?>> messages;

  /// Refuses more messages than this at once, as too large.
  int most = 1000;

  /// Ignores a cursor without its type, as a later server might.
  bool typed = false;

  /// Reads newer messages from the end instead of from the cursor.
  bool farthest = false;
  final asked = <String>[];

  static String _cursor(String id, String order, String direction) =>
      '$id/$order/$direction';

  Object? page(Map<String, String> query) {
    asked.add(
      '${query['type'] ?? 'all'} ${query['limit']} '
      '${query['cursor'] ?? query['order']}',
    );
    final limit = int.parse(query['limit']!);
    final type = query['type'];
    var rows = messages;
    var order = query['order'] ?? 'desc';
    var backwards = false;
    if (query['cursor'] case final cursor?) {
      final [id, from, direction] = cursor.split('/');
      order = from;
      backwards = direction == 'previous';
      final at = messages.indexWhere((row) => row['id'] == id);
      final after = (order == 'asc') != backwards;
      rows = at < 0
          ? const []
          : after
          ? messages.sublist(at + 1)
          : messages.sublist(0, at);
    }
    rows = [
      for (final row in rows)
        if (type == null || row['type'] == type) row,
    ];
    if (typed && type == null && query['cursor'] != null) rows = const [];
    // The closest ones to the cursor, given in the order of the list.
    final towards = (order == 'asc') != backwards && !farthest;
    var found = towards
        ? rows.take(limit).toList()
        : rows.reversed.take(limit).toList();
    if (backwards) found = found.reversed.toList();
    if (type == null && found.length > most) {
      throw const _TooLarge();
    }
    return {
      'data': found,
      'cursor': found.isEmpty
          ? {'previous': null, 'next': null}
          : {
              'previous': _cursor(
                found.first['id']! as String,
                order,
                'previous',
              ),
              'next': _cursor(found.last['id']! as String, order, 'next'),
            },
    };
  }
}

final class _TooLarge implements Exception {
  const _TooLarge();
}

Map<String, Object?> _prompt(int i) => {
  'id': 'msg_u$i',
  'type': 'user',
  'time': {'created': 1000 + i},
  'text': 'prompt $i',
};

Map<String, Object?> _answer(int i) => {
  'id': 'msg_a$i',
  'type': 'assistant',
  'time': {'created': 1000 + i, 'completed': 1001 + i},
  'agent': 'build',
  'model': {'id': 'm', 'providerID': 'p'},
  'content': [
    {'type': 'text', 'text': 'answer $i'},
  ],
  'tokens': {
    'input': 1,
    'output': 1,
    'reasoning': 0,
    'cache': {'read': 0, 'write': 0},
  },
  'cost': 0,
};

void main() {
  late _Server server;
  late OpenCodeSessionReader reader;
  late OpenCodePromptIndex index;

  void serve(int turns) {
    server = _Server([
      for (var i = 0; i < turns; i++) ...[_prompt(i), _answer(i)],
    ]);
    reader = OpenCodeSessionReader(
      TestTransport((request, _) {
        final uri = Uri.parse(request.path);
        expect(uri.path, 'api/session/ses_a/message');
        List<int> body;
        try {
          body = utf8.encode(jsonEncode(server.page(uri.queryParameters)));
        } on _TooLarge {
          // Over the reader's own limit.
          body = List.filled(4 * 1024 * 1024 + 1, 32);
        }
        return TransportResponse(
          statusCode: 200,
          headers: const {
            'content-type': ['application/json'],
          },
          body: Stream.value(body),
          cancel: () {},
        );
      }),
      harness: harness,
      maxMediaBodyBytes: 4 * 1024 * 1024,
    );
    index = OpenCodePromptIndex(reader, ref('ses_a'), version: '2.6.7');
  }

  tearDown(() => reader.dispose());

  List<String> texts(Iterable<TimelineItem> items) => [
    for (final item in items)
      switch (item) {
        UserInput(:final text) => text,
        AssistantText(:final text) => text,
        _ => '?',
      },
  ];

  /// The listed prompt that reads [text].
  Future<OpenCodeListedPrompt> find(String text) async {
    String? from;
    do {
      final page = await index.prompts(from: from);
      for (final listed in page.prompts) {
        if (listed.prompt.text == text) return listed;
      }
      from = page.next;
    } while (from != null);
    throw StateError('no $text');
  }

  test('prompts come newest first, page by page, with the ids of the '
      'history', () async {
    serve(120);
    final first = await index.prompts();
    expect(first.prompts, hasLength(50));
    expect(first.prompts.first.prompt.text, 'prompt 119');
    final second = await index.prompts(from: first.next);
    final third = await index.prompts(from: second.next);
    expect(third.prompts, hasLength(20));
    expect(third.prompts.last.prompt.text, 'prompt 0');
    // A page shorter than its limit is the last.
    expect(third.next, isNull);
    expect(server.asked.first, 'user 50 desc');
    expect(server.asked[1], startsWith('user 50 msg_u70/'));
    final history = await reader.readHistory(
      ref('ses_a'),
      sourceVersion: '2.6.7',
      limit: 5,
    );
    expect(third.prompts.last.prompt.id, history.items.first.id);
  });

  test('a prompt far back takes three reads, and its stretch continues at '
      'both ends', () async {
    serve(200);
    final listed = await find('prompt 40');
    server.asked.clear();
    final [older, newer] = await index.around(listed);
    expect(server.asked, hasLength(3));
    expect(older.items, hasLength(20));
    expect(texts(older.items).last, 'answer 39');
    expect(newer.items, hasLength(50));
    expect(texts(newer.items).first, 'prompt 40');
    expect(texts(newer.items).last, 'answer 64');
    final up = await index.more(older.older!, older: true);
    expect(texts(up.items).last, 'answer 29');
    final down = await index.more(newer.newer!, older: false);
    expect(texts(down.items).first, 'prompt 65');
    expect(down.items, hasLength(50));
  });

  test('the last prompt of a page takes two', () async {
    serve(80);
    final page = await index.prompts();
    server.asked.clear();
    final stretch = await index.around(page.prompts.last);
    expect(server.asked, hasLength(2));
    expect(texts(stretch.last.items).first, 'prompt 30');
  });

  test('the first prompt opens the conversation', () async {
    serve(30);
    final stretch = await index.around(await find('prompt 0'));
    expect(texts(stretch.single.items).first, 'prompt 0');
    expect(stretch.single.older, isNull);
    expect(stretch.single.newer, isNotNull);
  });

  test(
    'newer prompts since the list do not hide one; a gone one is told',
    () async {
      serve(60);
      final listed = await find('prompt 55');
      for (var i = 60; i < 70; i++) {
        server.messages.addAll([_prompt(i), _answer(i)]);
      }
      server.asked.clear();
      expect(texts((await index.around(listed)).last.items).first, 'prompt 55');
      expect(server.asked, hasLength(5));
      server.messages.removeWhere((row) => row['id'] == 'msg_u55');
      expect(await index.around(listed), isEmpty);
    },
  );

  test('an answer that does not start at the prompt is refused', () async {
    serve(60);
    final listed = await find('prompt 20');
    final unproven = throwsA(isA<OpenCodePromptIndexUnproven>());
    // Nothing without the type, as if nothing came before the prompt.
    server.typed = true;
    await expectLater(index.around(listed), unproven);
    // The newest messages instead of the closest ones.
    server
      ..typed = false
      ..farthest = true;
    await expectLater(index.around(listed), unproven);
  });

  test('pages too large are read in halves, with nothing lost', () async {
    serve(100);
    final listed = await find('prompt 50');
    server.most = 12;
    final [older, newer] = await index.around(listed);
    expect(older.items, hasLength(10));
    expect(newer.items, hasLength(12));
    expect(texts(newer.items).first, 'prompt 50');
    final down = await index.more(newer.newer!, older: false);
    expect(texts(down.items).first, 'prompt 56');
  });

  test('only a verified 2.x server offers it', () {
    bool offers(String? version) => openCodeHistoryCapabilities(
      version,
    )[HistoryCapabilities.promptIndex]!.isAvailable;
    expect([offers('2.0.20'), offers('2.6.7')], [true, true]);
    expect([offers(null), offers('1.4.0')], [false, false]);
  });
}
