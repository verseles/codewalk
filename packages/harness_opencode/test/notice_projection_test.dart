import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:harness_opencode/src/history_projection.dart';
import 'package:test/test.dart';

import 'execution_replay_test.dart' show eventLists, refOf;
import 'history_test_data.dart';
import 'inbox_test_data.dart';
import 'package:harness_opencode/src/inbox_projection.dart'
    show openCodeInboxRow;
import 'support/fixture_replay.dart';
import 'text_reasoning_test_data.dart' show observedPosition;

Matcher failsWith(OpenCodeNoticeProjectionFailure failure) => throwsA(
  isA<OpenCodeNoticeProjectionException>()
      .having((e) => e.failure, 'failure', failure)
      .having(
        (e) => e.toString(),
        'toString',
        'OpenCodeNoticeProjectionException(${failure.name})',
      ),
);

// Source-shaped inputs, distinct from the immutable observed captures.
Map<String, Object?> noticeFrame(
  String type, {
  String id = 'evt_notice',
  String session = 'ses_a',
  Map<String, Object?>? data,
  Object? version,
}) => {
  'id': id,
  'created': 1000,
  'type': type,
  'location': {'directory': '/fake-private-location'},
  'metadata': {'secret': 'fake-private-frame-metadata'},
  'data': <String, Object?>{
    'sessionID': session,
    ...data ??
        (type == 'session.synthetic'
            ? {
                'text': 'Continue the task.',
                'description': 'fake-private-description',
                'metadata': {'secret': 'fake-private-metadata'},
              }
            : {
                'delta': {'fake-private-source': 'removed'},
                'text': 'Rules changed.',
              }),
  },
  'durable': <String, Object?>{
    'aggregateID': session,
    'seq': 4,
    'version': version ?? (type == 'session.synthetic' ? 1 : 2),
  },
};

List<SessionEvent> projectNotice(
  Object? frame, {
  SessionState? current,
  int seq = 1,
  String version = '2.0.22',
}) => projectOpenCodeNoticeEvent(
  frame,
  current ?? SessionState(historyRef),
  sourceVersion: version,
  position: observedPosition(seq),
  receivedAt: DateTime.utc(2026, 10, 14),
);

Notice noticeOf(List<SessionEvent> events) =>
    (events.single as ItemUpserted).item as Notice;

void main() {
  test(
    'subagent reply keeps its body, outcome and child across all producers',
    () {
      const body = '    indented code\n\n**details**';
      const description = 'Review "A"\nand B';
      final payload = {
        'text':
            '<subagent sessionID="ses_child" state="error" description="$description">\n$body\n</subagent>',
        'description': description,
        'metadata': {
          'source': 'subagent',
          'agent': 'MiniMax',
          'childID': 'ses_child',
          'state': 'error',
        },
      };
      final inbox = {
        'type': 'synthetic',
        'payload': payload,
        'delivery': 'steer',
      };
      final admitted = applyInbox(
        inboxFrame('enqueued', item: inbox),
        SessionState(historyRef),
        1,
      );
      for (final notice in [
        noticeOf(
          projectNotice(noticeFrame('session.synthetic', data: payload)),
        ),
        projectOpenCodeHistory(
              [message('report', 'synthetic', payload)],
              historyRef,
              sourceVersion: '2.0.22',
            ).single
            as Notice,
        openCodeInboxRow(
              {
                ...inbox,
                'id': 'msg_in',
                'sessionID': historyRef.nativeId,
                'time': {'created': 10},
              },
              historyRef,
              sourceVersion: '2.0.22',
              generation: 'g',
            ).items.single
            as Notice,
        admitted.timeline.single as Notice,
        applyInbox(inboxFrame('delivered'), admitted, 2).timeline.single
            as Notice,
        applyInbox(inboxFrame('cancelled'), admitted, 2).timeline.single
            as Notice,
      ]) {
        expect(notice.text, body);
        expect(notice.report?.agent, 'MiniMax');
        expect(notice.report?.description, description);
        expect(notice.report?.outcome, OutcomeKind.failed);
        expect(notice.relatedSession?.nativeId, 'ses_child');
      }
      final unknown = noticeOf(
        projectNotice(
          noticeFrame('session.synthetic', data: {'text': payload['text']}),
        ),
      );
      expect(unknown.report, isNull);
      expect(unknown.text, payload['text']);
    },
  );
  test('a malformed agent label leaves live and historical reports readable', () {
    const body = 'Review complete.';
    final payload = {
      'text':
          '<subagent sessionID="ses_child" state="completed" description="review">\n$body\n</subagent>',
      'description': 'review',
      'metadata': {
        'source': 'subagent',
        'agent': String.fromCharCode(0xd800),
        'childID': 'ses_child',
        'state': 'completed',
      },
    };
    for (final notice in [
      noticeOf(projectNotice(noticeFrame('session.synthetic', data: payload))),
      projectOpenCodeHistory(
            [message('report', 'synthetic', payload)],
            historyRef,
            sourceVersion: '2.0.22',
          ).single
          as Notice,
    ]) {
      expect(notice.report, isNotNull);
      expect(notice.report!.agent, isNull);
      expect(notice.report!.description, 'review');
      expect(notice.text, body);
      expect(notice.relatedSession?.nativeId, 'ses_child');
    }
  });

  for (final (type, row, kind) in [
    ('session.instructions.updated', 'system', NoticeKind.system),
    ('session.synthetic', 'synthetic', NoticeKind.continuation),
  ]) {
    test('$type matches the history $row row', () {
      final events = projectNotice(noticeFrame(type));
      final live = noticeOf(events);
      final history =
          projectOpenCodeHistory(
                [
                  message('notice', row, {
                    'text': live.text,
                    'description': 'x',
                  }),
                ],
                historyRef,
                sourceVersion: '2.0.22',
              ).single
              as Notice;
      expect(live.id, history.id);
      expect(live.kind.known, kind);
      expect(live.kind, history.kind);
      expect(live.text, history.text);
      expect(live.status, history.status);
      expect(live.generation, isNot(history.generation));
      final source = events.single.meta.source;
      expect(source.nativeType, type);
      expect(source.aggregateSeq, BigInt.from(4));
      expect(source.durability.known, Durability.durable);
      expect(source.extra!.value, {
        'nativeCreated': 1000,
        'nativeDurableVersion': type == 'session.synthetic' ? 1 : 2,
        'nativeMessageId': 'msg_notice',
      });
      // A replay of the same frame upserts the same identity.
      final once = reduce(SessionState(historyRef), events.single).state;
      final twice = reduce(
        once,
        projectNotice(noticeFrame(type), current: once, seq: 2).single,
      ).state;
      expect(twice.timeline.map((i) => i.id), [live.id]);
    });
  }

  test('updates without rendered text add no item', () {
    expect(
      projectNotice(
        noticeFrame(
          'session.instructions.updated',
          data: {
            'delta': {'core/date': 'abc'},
          },
        ),
      ),
      isEmpty,
    );
    expect(
      noticeOf(
        projectNotice(
          noticeFrame(
            'session.instructions.updated',
            data: {'delta': <String, Object?>{}, 'text': ''},
          ),
        ),
      ).text,
      '',
    );
  });

  test('only the short description and the source names are copied', () {
    for (final (type, shown) in [
      ('session.instructions.updated', 'fake-private-source'),
      ('session.synthetic', 'fake-private-description'),
    ]) {
      final event = projectNotice(noticeFrame(type)).single;
      final notice = (event as ItemUpserted).item as Notice;
      expect([?notice.summary!.label, ...notice.summary!.sources], [shown]);
      expect(
        jsonEncode([event.meta.source.extra?.value, notice.text]),
        isNot(contains('fake-private')),
      );
    }
  });

  group('a row says what it is in few words (#753)', () {
    Notice live(String type, Map<String, Object?> data) =>
        noticeOf(projectNotice(noticeFrame(type, data: data)));
    Notice history(String type, Map<String, Object?> row) =>
        projectOpenCodeHistory(
              [message('row', type, row)],
              historyRef,
              sourceVersion: '2.0.22',
            ).single
            as Notice;
    void both(Map<String, Object?> row, NoticeSummary? summary, String text) {
      for (final notice in [
        live('session.synthetic', row),
        history('synthetic', row),
        openCodeInboxRow(
              {
                'type': 'synthetic',
                'payload': row,
                'delivery': 'steer',
                'id': 'msg_in',
                'sessionID': historyRef.nativeId,
                'time': {'created': 10},
              },
              historyRef,
              sourceVersion: '2.0.22',
              generation: 'g',
            ).items.single
            as Notice,
      ]) {
        expect(notice.summary, summary, reason: '$row');
        expect(notice.text, text, reason: '$row');
        expect(notice.kind.known, NoticeKind.continuation);
      }
    }

    test('the instructions that changed, live and from both histories', () {
      const text = 'New rules.';
      final summary = NoticeSummary(
        topic: NoticeTopic.instructions,
        sources: ['core/date', '/w/AGENTS.md'],
      );
      final notices = [
        live('session.instructions.updated', {
          'delta': {'core/date': 'a', '/w/AGENTS.md': 'removed'},
          'text': text,
        }),
        history('system', {
          'text': text,
          'metadata': {
            'notice': 'instructions',
            'instructionSources': ['core/date', '/w/AGENTS.md'],
          },
        }),
        history('system', {
          'text': text,
          'description': 'Instructions updated: core/date, /w/AGENTS.md',
        }),
      ];
      for (final notice in notices) {
        expect(notice.summary, summary);
        expect(notice.text, text);
      }
      // A credential with a comma inside is hidden whole, not cut first.
      final secret = history('system', {
        'text': text,
        'description':
            'Instructions updated: password="hunter2,correcthorse", a.md',
      }).summary;
      expect('${secret?.sources}', isNot(contains('hunter2')));
      expect('${secret?.sources}', isNot(contains('correcthorse')));
      // No names: the text says it.
      for (final notice in [
        live('session.instructions.updated', {
          'delta': <String, Object?>{},
          'text': text,
        }),
        history('system', {
          'text': text,
          'description': 'Instructions updated: ',
        }),
        history('system', {'text': text}),
      ]) {
        expect(notice.summary, isNull);
      }
      expect(
        history('system', {'text': text, 'description': 'A note'}).summary,
        NoticeSummary(label: 'A note'),
      );
    });

    test('going on after a restart', () {
      final resumed = NoticeSummary(topic: NoticeTopic.resumed);
      const text = 'The server restarted while you were working.';
      both(
        {
          'text': text,
          'metadata': {'notice': 'restart'},
        },
        resumed,
        text,
      );
      both(
        {'text': text, 'description': 'Continuing after restart'},
        resumed,
        text,
      );
    });

    test('a job named like a restart stays a job', () {
      both(
        {
          'text': 'done',
          'description': 'Continuing after restart',
          'metadata': {'source': 'image', 'jobID': 'job_1'},
        },
        NoticeSummary(
          topic: NoticeTopic.job,
          label: 'Continuing after restart',
        ),
        'done',
      );
    });

    test('a script, with how it ended and what it gave back', () {
      String envelope(String state, String body) =>
          '<background-result kind="codemode" id="job_1" state="$state">\n'
          '$body\n</background-result>';
      for (final (state, outcome) in [
        ('completed', OutcomeKind.succeeded),
        ('error', OutcomeKind.failed),
        ('cancelled', OutcomeKind.interrupted),
      ]) {
        both(
          {
            'text': envelope(state, 'done'),
            'description': 'Count files',
            'metadata': {
              'source': 'codemode',
              'jobID': 'job_1',
              'state': state,
            },
          },
          NoticeSummary(
            topic: NoticeTopic.script,
            label: 'Count files',
            outcome: outcome,
          ),
          'done',
        );
        // Without metadata, the envelope alone tells it.
        both(
          {'text': envelope(state, 'undefined')},
          NoticeSummary(topic: NoticeTopic.script, outcome: outcome),
          '',
        );
      }
      both(
        {
          'text': 'Script failed',
          'metadata': {'source': 'codemode', 'state': 'error'},
        },
        NoticeSummary(topic: NoticeTopic.script, outcome: OutcomeKind.failed),
        '',
      );
    });

    test('another job, by its description', () {
      const text =
          '<background-result kind="image" id="job_2" state="error" '
          'description="a state=&quot;completed&quot; cat">\n'
          'No credits\n</background-result>';
      final failed = NoticeSummary(
        topic: NoticeTopic.job,
        label: 'Draw a cat',
        outcome: OutcomeKind.failed,
      );
      both(
        {
          'text': text,
          'description': 'Draw a cat',
          'metadata': {
            'source': 'generate_image',
            'jobID': 'job_2',
            'state': 'error',
          },
        },
        failed,
        'No credits',
      );
      both({'text': text, 'description': 'Draw a cat'}, failed, 'No credits');
      // The job without its envelope.
      both(
        {
          'text': 'No credits',
          'description': 'Draw a cat',
          'metadata': {'jobID': 'job_2', 'state': 'error'},
        },
        failed,
        'No credits',
      );
      both({'text': text}, null, 'No credits');
    });

    test('an automation, its cut name whole again', () {
      final name = 'Every morning check the ${'very ' * 8}long list';
      Map<String, Object?> wake(String description) => {
        'text': 'Do it.',
        'description': description,
        'metadata': {
          'source': 'automation',
          'automation': {'name': name},
        },
      };
      final cut = name.substring(0, 47);
      both(
        wake('Automation "$cut…"'),
        NoticeSummary(label: 'Automation "$name"'),
        'Do it.',
      );
      both(
        wake('Automation "$cut…" · mail/new: hi'),
        NoticeSummary(label: 'Automation "$name" · mail/new: hi'),
        'Do it.',
      );
      // Another name, or one that is not cut, stays as the server wrote it.
      for (final description in [
        'Automation "Other${cut.substring(5)}…"',
        'Automation "Short"',
        'Woke up',
      ]) {
        both(wake(description), NoticeSummary(label: description), 'Do it.');
      }
    });

    test('any other row, by its description on one clean, bounded line', () {
      both({'text': 'Model words'}, null, 'Model words');
      both({'text': 'Model words', 'description': ' \n '}, null, 'Model words');
      both(
        {
          'text': '<system-reminder>\nModel words\n</system-reminder>',
          'description': ' Plan\nmode\u202e ',
        },
        NoticeSummary(label: 'Plan mode'),
        'Model words',
      );
      final secret = live('session.synthetic', {
        'text': 't',
        'description': '${'x' * 240} token=abc123456789012345',
      }).summary!.label!;
      expect(secret, isNot(contains('abc1')));
      expect(
        live('session.synthetic', {
          'text': 't',
          'description': '😀' * 400,
        }).summary!.label,
        '${'😀' * 255}…',
      );
    });
  });

  test('other sessions and unrelated types project nothing', () {
    expect(
      projectNotice(noticeFrame('session.synthetic', session: 'ses_b')),
      isEmpty,
    );
    expect(
      projectNotice(
        noticeFrame('session.synthetic', session: 'ses_b'),
        version: 'x',
      ),
      isEmpty,
    );
    for (final type in ['session.renamed', 'session.shell.started']) {
      expect(
        projectNotice({...noticeFrame('session.synthetic'), 'type': type}),
        isEmpty,
      );
    }
  });

  test('a resident item of another kind under the ID is rejected', () {
    final id = noticeOf(projectNotice(noticeFrame('session.synthetic'))).id;
    final state = reduce(
      SessionState(historyRef),
      ItemUpserted(
        meta: EventMeta(
          owner: SessionOwner(historyRef),
          position: observedPosition(0),
          receivedAt: DateTime.utc(2026, 10, 14),
          source: SourceProvenance(
            harness: historyRef.harnessRef,
            version: '2.0.22',
            nativeType: 'seed',
          ),
        ),
        item: TurnOutcome(
          meta: ItemMeta(
            id: id,
            generation: 'seed',
            status: const OpenValue.known(ItemStatus.completed),
            source: SourceProvenance(
              harness: historyRef.harnessRef,
              version: '2.0.22',
              nativeType: 'seed',
            ),
          ),
          kind: const OpenValue.known(OutcomeKind.succeeded),
        ),
      ),
    ).state;
    expect(
      () => projectNotice(noticeFrame('session.synthetic'), current: state),
      failsWith(OpenCodeNoticeProjectionFailure.itemKindMismatch),
    );
  });

  test('malformed frames fail with finite categories', () {
    const m = OpenCodeNoticeProjectionFailure.malformed;
    const v = OpenCodeNoticeProjectionFailure.unsupportedVersion;
    const l = OpenCodeNoticeProjectionFailure.limitExceeded;
    final synthetic = noticeFrame('session.synthetic');
    Map<String, Object?> instructions(Map<String, Object?> data) =>
        noticeFrame('session.instructions.updated', data: data);
    for (final (input, failure) in <(Object?, OpenCodeNoticeProjectionFailure)>[
      (null, m),
      ({'type': 7}, m),
      ({'type': 'session.synthetic'}, m),
      ({...synthetic, 'id': 'msg_x'}, m),
      ({...synthetic, 'created': -1}, m),
      (Map<String, Object?>.of(synthetic)..remove('durable'), m),
      (
        {
          ...synthetic,
          'durable': {'aggregateID': 'ses_b', 'seq': 1, 'version': 1},
        },
        m,
      ),
      (
        {
          ...synthetic,
          'durable': {'aggregateID': 'ses_a', 'seq': 1.5, 'version': 1},
        },
        m,
      ),
      (noticeFrame('session.synthetic', version: 2), v),
      (noticeFrame('session.instructions.updated', version: 1), v),
      (noticeFrame('session.synthetic', data: const {}), m),
      (noticeFrame('session.synthetic', data: {'text': null}), m),
      (
        noticeFrame('session.synthetic', data: {'text': 'x', 'description': 3}),
        m,
      ),
      (noticeFrame('session.synthetic', data: {'text': 'x', 'metadata': 3}), m),
      (instructions({'text': 'x'}), m),
      (instructions({'delta': 'x'}), m),
      (
        instructions({
          'delta': {'a': 3},
        }),
        m,
      ),
      (
        instructions({
          'delta': {'': 'removed'},
        }),
        m,
      ),
      (instructions({'delta': <String, Object?>{}, 'text': null}), m),
      (instructions({'delta': <String, Object?>{}, 'text': 'a\ud800'}), m),
      (
        instructions({
          'delta': <String, Object?>{},
          'text': 't' * (256 * 1024 + 1),
        }),
        l,
      ),
      (
        instructions({
          'delta': {for (var i = 0; i < 4097; i++) 'k$i': 'v'},
        }),
        l,
      ),
    ]) {
      expect(
        () => projectNotice(input),
        failsWith(failure),
        reason: '$input'.length > 120 ? '$input'.substring(0, 120) : '$input',
      );
    }
    expect(() => projectNotice(synthetic, version: '3.0.0'), failsWith(v));
    expect(projectNotice(synthetic, version: '2.0.22+build.1'), hasLength(1));
  });

  test(
    'observed captures: every instruction update is a text-free baseline',
    () {
      final fixtures = OpenCodeFixtures();
      final files =
          fixtures.root
              .listSync(recursive: true)
              .whereType<File>()
              .where(
                (f) =>
                    f.path.endsWith('.json') &&
                    !f.path.contains('/web-configured-origin/'),
              )
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      final counts = <String, int>{};
      for (final file in files) {
        for (final events in eventLists(jsonDecode(file.readAsStringSync()))) {
          for (var i = 0; i < events.length; i++) {
            final type = events[i]['type']! as String;
            if (type != 'session.instructions.updated' &&
                type != 'session.synthetic') {
              continue;
            }
            final session =
                (events[i]['data']! as Map<String, Object?>)['sessionID']!
                    as String;
            expect(
              projectOpenCodeNoticeEvent(
                events[i],
                SessionState(refOf(session)),
                sourceVersion: '2.0.22',
                position: observedPosition(i + 1),
                receivedAt: DateTime.utc(2026, 10, 14),
              ),
              isEmpty,
            );
            counts[type] = (counts[type] ?? 0) + 1;
          }
        }
      }
      // Includes eight baselines from the two V2-071G owned-session captures.
      expect(counts, {'session.instructions.updated': 40});
    },
  );

  test(
    'background shell synthetic notices parse <shell> and <background-result> envelopes with redaction and fallback',
    () {
      // Exact v2.0/v2.2 legacy format (including unmarked fallback with no metadata).
      const legacyText =
          '<shell id="sh_01KPN1" state="completed" command="nohup websockify --web /usr/share/novnc 6080 localhost:5900 >/tmp/novnc.log 2>&1 &\necho &quot;ok&quot;">\n(no output)\n</shell>';
      final unmarked = noticeOf(
        projectNotice(
          noticeFrame('session.synthetic', data: {'text': legacyText}),
        ),
      );
      expect(unmarked.shellReport, isNotNull);
      expect(unmarked.shellReport!.shellId, 'sh_01KPN1');
      expect(unmarked.shellReport!.outcome, OutcomeKind.succeeded);
      expect(
        unmarked.shellReport!.command,
        contains('nohup websockify --web /usr/share/novnc 6080'),
      );
      expect(unmarked.text, isEmpty);

      // v2.3+ <background-result kind="shell"> with metadata, exitCode, truncation, and secrets.
      final v23Payload = {
        'text':
            '<background-result kind="shell" id="sh_02" state="error" exitCode="2" truncated="true" command="curl --token supersecret123456 https://example.com">\nAuthorization: Bearer topsecret999\n[full output saved to /tmp/opencode-secret/sh_02.log]\n</background-result>',
        'metadata': {
          'source': 'shell',
          'shellID': 'sh_02',
          'state': 'error',
          'exitCode': 2,
          'truncated': true,
        },
      };
      for (final notice in [
        noticeOf(
          projectNotice(noticeFrame('session.synthetic', data: v23Payload)),
        ),
        projectOpenCodeHistory(
              [message('sh_hist', 'synthetic', v23Payload)],
              historyRef,
              sourceVersion: '2.3.0',
            ).single
            as Notice,
      ]) {
        expect(notice.shellReport, isNotNull);
        expect(notice.shellReport!.shellId, 'sh_02');
        expect(notice.shellReport!.outcome, OutcomeKind.failed);
        expect(notice.shellReport!.exitCode, 2);
        expect(notice.shellReport!.truncated, isTrue);
        expect(
          notice.shellReport!.command,
          isNot(contains('supersecret123456')),
        );
        expect(notice.text, isNot(contains('topsecret999')));
        expect(notice.text, isNot(contains('/tmp/opencode-secret')));
        expect(notice.text, contains('[redacted]'));
      }

      // User shell prefix + timeout/killed/cancelled variants.
      final userShellPayload = {
        'text':
            'The following shell command was executed by the user:\n<shell id="sh_u1" state="cancelled" killed="true" signal="SIGKILL" command="sleep 99">\n[no output; output file: /tmp/opencode/out.log]\n</shell>',
        'metadata': {'source': 'shell'},
      };
      final userShellNotice = noticeOf(
        projectNotice(noticeFrame('session.synthetic', data: userShellPayload)),
      );
      expect(userShellNotice.shellReport?.shellId, 'sh_u1');
      expect(userShellNotice.shellReport?.outcome, OutcomeKind.interrupted);
      expect(userShellNotice.shellReport?.killed, isTrue);
      expect(userShellNotice.text, isNot(contains('/tmp/opencode/out.log')));

      // v2.3+ <background-result kind="subagent"> and other background/reminder envelopes.
      final bgSubagent = {
        'text':
            '<background-result kind="subagent" sessionID="ses_child" state="completed" description="audit">\nFound 2 bugs.\n</background-result>',
        'description': 'audit',
        'metadata': {
          'source': 'subagent',
          'agent': 'Reviewer',
          'childID': 'ses_child',
          'state': 'completed',
        },
      };
      final sub = noticeOf(
        projectNotice(noticeFrame('session.synthetic', data: bgSubagent)),
      );
      expect(sub.report?.agent, 'Reviewer');
      expect(sub.report?.outcome, OutcomeKind.succeeded);
      expect(sub.text, 'Found 2 bugs.');

      final codemode = noticeOf(
        projectNotice(
          noticeFrame(
            'session.synthetic',
            data: {
              'text':
                  '<background-result kind="codemode" id="cm_1" state="completed">\nDone with token=abc123456789\n</background-result>',
              'metadata': {'source': 'codemode'},
            },
          ),
        ),
      );
      expect(codemode.shellReport, isNull);
      expect(codemode.text, isNot(contains('<background-result')));
      expect(codemode.text, isNot(contains('abc123456789')));

      // The tools that make images and videos changed their names; a later
      // one is read by its envelope alone.
      for (final (source, kind) in [
        ('generate_image', 'image'),
        ('generate_video', 'video'),
        ('experimental_image_generate', 'image'),
        ('video_generate', 'video'),
        ('some_later_tool', 'later'),
      ]) {
        final media = noticeOf(
          projectNotice(
            noticeFrame(
              'session.synthetic',
              data: {
                'text':
                    '<background-result kind="$kind" id="job_1" state="completed">\nSaved out/cat.png\n</background-result>',
                'metadata': {'source': source},
              },
            ),
          ),
        );
        expect(media.text, 'Saved out/cat.png', reason: source);
      }
      // Without a job behind it, or only quoting one, the text stays as is.
      for (final (text, metadata) in [
        (
          '<background-result kind="image" id="x">\nA\n</background-result>',
          null,
        ),
        (
          'See <background-result kind="image" id="x">\nA\n</background-result>',
          {'source': 'generate_image'},
        ),
      ]) {
        final kept = noticeOf(
          projectNotice(
            noticeFrame(
              'session.synthetic',
              data: {'text': text, 'metadata': ?metadata},
            ),
          ),
        );
        expect(kept.text, text);
      }

      for (final tag in ['system-update', 'fork-notice']) {
        final wrapped = noticeOf(
          projectNotice(
            noticeFrame(
              'session.synthetic',
              data: {'text': '<$tag>\nWorkspace note\n</$tag>'},
            ),
          ),
        );
        expect(wrapped.text, 'Workspace note');
      }
    },
  );

  test(
    'session.skill.activated matches history skill row and redacts name',
    () {
      final live = noticeOf(
        projectNotice(
          noticeFrame(
            'session.skill.activated',
            id: 'evt_sk1',
            version: 1,
            data: {'name': 'flutter-review'},
          ),
        ),
      );
      final history =
          projectOpenCodeHistory(
                [
                  message('sk1', 'skill', {'name': 'flutter-review'}),
                ],
                historyRef,
                sourceVersion: '2.3.0',
              ).single
              as Notice;
      expect(live.id, history.id);
      expect(live.kind.known, NoticeKind.skillActivated);
      expect(history.kind.known, NoticeKind.skillActivated);
      expect(live.text, 'flutter-review');
      expect(history.text, 'flutter-review');
      expect(
        () => projectNotice(
          noticeFrame(
            'session.skill.activated',
            version: 1,
            data: {'name': 42},
          ),
        ),
        failsWith(OpenCodeNoticeProjectionFailure.malformed),
      );
    },
  );
}
