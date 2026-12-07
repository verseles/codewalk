import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'project_file_reader_test.dart';

void main() {
  const harness = HarnessRef(HostId('h1'), HarnessInstanceId('i1'));
  const session = SessionRef(
    HostId('h1'),
    HarnessInstanceId('i1'),
    'ses_0123456789abcdef',
  );

  test('openCodeComposerCapabilities gates on supported v2 version', () {
    final supported = openCodeComposerCapabilities('2.4.2');
    for (final key in ComposerCapabilities.keys) {
      expect(supported[key]?.isAvailable, isTrue);
    }

    final unsupported = openCodeComposerCapabilities('1.9.0');
    for (final key in ComposerCapabilities.keys) {
      expect(unsupported[key]?.isAvailable, isFalse);
      expect(unsupported[key]?.reason, 'unverifiedVersion');
    }

    final unknown = openCodeComposerCapabilities(null);
    for (final key in ComposerCapabilities.keys) {
      expect(unknown[key]?.isAvailable, isFalse);
    }
  });

  test(
    'encodeOpenCodeMentions encodes POSIX, Windows, Unicode ranges, agents, skills',
    () {
      const text = 'Check 🚀 @lib/a b.dart with @explore and @review';
      final fileStart = text.indexOf('@lib/a b.dart');
      final fileEnd = fileStart + '@lib/a b.dart'.length;
      final agentStart = text.indexOf('@explore');
      final agentEnd = agentStart + '@explore'.length;
      final skillStart = text.indexOf('@review');
      final skillEnd = skillStart + '@review'.length;

      final posix = encodeOpenCodeMentions(
        text: text,
        projectDirectory: '/work/proj',
        mentions: [
          MentionRef(
            id: 'm1',
            kind: const OpenValue.known(MentionKind.file),
            label: 'lib/a b.dart',
            target: 'lib/a b.dart',
            start: fileStart,
            end: fileEnd,
          ),
          MentionRef(
            id: 'm2',
            kind: const OpenValue.known(MentionKind.agent),
            label: 'explore',
            target: 'explore',
            start: agentStart,
            end: agentEnd,
          ),
          MentionRef(
            id: 'm3',
            kind: const OpenValue.known(MentionKind.skill),
            label: 'review',
            target: 'sk_123',
            start: skillStart,
            end: skillEnd,
          ),
        ],
      );
      expect(posix.refusal, isNull);
      expect(posix.encoded!.files, [
        {
          'uri': 'file:///work/proj/lib/a%20b.dart',
          'name': 'lib/a b.dart',
          'mention': {
            'start': fileStart,
            'end': fileEnd,
            'text': '@lib/a b.dart',
          },
        },
      ]);
      expect(posix.encoded!.agents, [
        {
          'name': 'explore',
          'mention': {'start': agentStart, 'end': agentEnd, 'text': '@explore'},
        },
      ]);
      expect(posix.encoded!.skills, [
        {
          'id': 'sk_123',
          'mention': {'start': skillStart, 'end': skillEnd, 'text': '@review'},
        },
      ]);

      final win = encodeOpenCodeMentions(
        text: '@src/app.dart',
        projectDirectory: r'C:\Users\dev\repo',
        mentions: [
          MentionRef(
            id: 'm4',
            kind: const OpenValue.known(MentionKind.file),
            label: 'src/app.dart',
            target: 'src/app.dart',
            start: 0,
            end: 13,
          ),
        ],
      );
      expect(win.refusal, isNull);
      expect(
        win.encoded!.files.single['uri'],
        'file:///C:/Users/dev/repo/src/app.dart',
      );
    },
  );

  test(
    'encodeOpenCodeMentions refuses traversal, absolute paths, bad ranges',
    () {
      final traversal = encodeOpenCodeMentions(
        text: '@../secret',
        projectDirectory: '/work/proj',
        mentions: [
          MentionRef(
            id: 'm1',
            kind: const OpenValue.known(MentionKind.file),
            label: '../secret',
            target: '../secret',
          ),
        ],
      );
      expect(traversal.refusal, 'unsafeMention');

      final absolute = encodeOpenCodeMentions(
        text: '@/etc/passwd',
        projectDirectory: '/work/proj',
        mentions: [
          MentionRef(
            id: 'm2',
            kind: const OpenValue.known(MentionKind.file),
            label: '/etc/passwd',
            target: '/etc/passwd',
          ),
        ],
      );
      expect(absolute.refusal, 'unsafeMention');

      final badRange = encodeOpenCodeMentions(
        text: 'hi',
        projectDirectory: '/work/proj',
        mentions: [
          MentionRef(
            id: 'm3',
            kind: const OpenValue.known(MentionKind.agent),
            label: 'explore',
            target: 'explore',
            start: 0,
            end: 99,
          ),
        ],
      );
      expect(badRange.refusal, 'invalidMentionRange');

      final missingDir = encodeOpenCodeMentions(
        text: '@lib/a.dart',
        mentions: [
          MentionRef(
            id: 'm4',
            kind: const OpenValue.known(MentionKind.file),
            label: 'lib/a.dart',
            target: 'lib/a.dart',
          ),
        ],
      );
      expect(missingDir.refusal, 'missingProjectDirectory');
    },
  );

  test(
    'OpenCodeSessionReader reads commands, skills (no body/path), and subagents',
    () async {
      const jsonHeaders = {
        'content-type': ['application/json'],
      };
      final transport = TestTransport((request) {
        if (request.path.startsWith('api/command')) {
          return bytesResponse(
            utf8.encode(
              jsonEncode({
                'location': {'directory': '/work/proj'},
                'data': [
                  {'name': 'init', 'description': 'Initialize project'},
                  {'name': 'review'},
                ],
              }),
            ),
            headers: jsonHeaders,
          );
        }
        if (request.path.startsWith('api/skill')) {
          return bytesResponse(
            utf8.encode(
              jsonEncode({
                'location': {'directory': '/work/proj'},
                'data': [
                  {
                    'id': 'skill_1',
                    'name': 'security-audit',
                    'description': 'Audit code',
                    'path': '/secret/path/SKILL.md',
                    'content': 'SECRET FULL SKILL BODY',
                  },
                ],
              }),
            ),
            headers: jsonHeaders,
          );
        }
        if (request.path.startsWith('api/agent')) {
          return bytesResponse(
            utf8.encode(
              jsonEncode({
                'location': {'directory': '/work/proj'},
                'data': [
                  {
                    'id': 'build',
                    'name': 'Build',
                    'mode': 'primary',
                    'hidden': false,
                  },
                  {
                    'id': 'explore',
                    'name': 'Explore',
                    'mode': 'subagent',
                    'hidden': false,
                    'description': 'Fast search',
                  },
                  {
                    'id': 'shared',
                    'name': 'Shared',
                    'mode': 'all',
                    'hidden': false,
                  },
                  {
                    'id': 'secret',
                    'name': 'Secret',
                    'mode': 'subagent',
                    'hidden': true,
                  },
                ],
              }),
            ),
            headers: jsonHeaders,
          );
        }
        return bytesResponse(const [], status: 404);
      });
      final reader = OpenCodeSessionReader(transport, harness: harness);

      final commands = await reader.readCommands('/work/proj');
      expect(commands.map((e) => e.id).toList(), ['init', 'review']);
      expect(commands.first.kind.known, CatalogKind.command);
      expect(commands.first.description, 'Initialize project');

      final skills = await reader.readSkills('/work/proj');
      expect(skills, hasLength(1));
      expect(skills.single.id, 'skill_1');
      expect(skills.single.label, 'security-audit');
      expect(skills.single.kind.known, CatalogKind.skill);
      expect(skills.single.metadata, isNull);

      final agents = await reader.readMentionAgents('/work/proj');
      expect(agents.map((e) => e.id).toList(), ['explore', 'shared']);
    },
  );

  test(
    'OpenCodePromptClient.prepare encodes mentions alongside inline attachments',
    () {
      final transport = TestTransport(
        (_) => bytesResponse(const [], status: 200),
      );
      final client = OpenCodePromptClient(
        transport,
        harness: harness,
        connectedVersion: '2.4.2',
      );
      final prep = client.prepare(
        session: session,
        commandId: CommandId('cmd_1'),
        messageId: 'msg_001',
        delivery: Delivery.steer,
        projectDirectory: '/work/proj',
        draft: PromptDraft(
          text: 'Inspect @lib/a.dart with @explore and @audit',
          mentions: [
            MentionRef(
              id: 'm1',
              kind: const OpenValue.known(MentionKind.file),
              label: 'lib/a.dart',
              target: 'lib/a.dart',
              start: 8,
              end: 19,
            ),
            MentionRef(
              id: 'm2',
              kind: const OpenValue.known(MentionKind.agent),
              label: 'explore',
              target: 'explore',
              start: 25,
              end: 33,
            ),
            MentionRef(
              id: 'm3',
              kind: const OpenValue.known(MentionKind.skill),
              label: 'audit',
              target: 'skill_audit',
              start: 38,
              end: 44,
            ),
          ],
        ),
      );
      expect(prep, isA<OpenCodePromptReady>());
      final ready = prep as OpenCodePromptReady;
      final body = jsonDecode(ready.payload) as Map<String, Object?>;
      expect(body['files'], [
        {
          'uri': 'file:///work/proj/lib/a.dart',
          'name': 'lib/a.dart',
          'mention': {'start': 8, 'end': 19, 'text': '@lib/a.dart'},
        },
      ]);
      expect(body['agents'], [
        {
          'name': 'explore',
          'mention': {'start': 25, 'end': 33, 'text': '@explore'},
        },
      ]);
      expect(body['skills'], [
        {
          'id': 'skill_audit',
          'mention': {'start': 38, 'end': 44, 'text': '@audit'},
        },
      ]);
    },
  );

  test(
    'OpenCodeSessionCommandClient POSTs /api/session/:id/command once and maps errors',
    () async {
      var status = 204;
      var throwTimeout = false;
      final transport = TestTransport((_) {
        if (throwTimeout) {
          throw const TransportException(TransportFailure.timeout);
        }
        return bytesResponse(const [], status: status);
      });
      final client = OpenCodeSessionCommandClient(
        transport,
        harness: harness,
        connectedVersion: '2.4.2',
      );

      final accepted = await client.run(
        session: session,
        name: 'review',
        arguments: 'check @lib/a.dart',
        delivery: Delivery.steer,
        projectDirectory: '/work/proj',
        mentions: [
          MentionRef(
            id: 'm1',
            kind: const OpenValue.known(MentionKind.file),
            label: 'lib/a.dart',
            target: 'lib/a.dart',
            start: 6,
            end: 17,
          ),
        ],
      );
      expect(accepted, OpenCodeSessionCommandOutcome.accepted);
      expect(transport.requests, hasLength(1));
      expect(
        transport.requests.single.path,
        'api/session/ses_0123456789abcdef/command',
      );
      expect(jsonDecode(utf8.decode(transport.requests.single.body!)), {
        'name': 'review',
        'text': 'check @lib/a.dart',
        'delivery': 'steer',
        'files': [
          {
            'uri': 'file:///work/proj/lib/a.dart',
            'name': 'lib/a.dart',
            'mention': {'start': 6, 'end': 17, 'text': '@lib/a.dart'},
          },
        ],
      });

      status = 404;
      expect(
        await client.run(session: session, name: 'missing'),
        OpenCodeSessionCommandOutcome.notFound,
      );

      status = 400;
      expect(
        await client.run(session: session, name: 'bad'),
        OpenCodeSessionCommandOutcome.rejected,
      );

      status = 500;
      expect(
        await client.run(session: session, name: 'boom'),
        OpenCodeSessionCommandOutcome.uncertain,
      );

      final countBeforeTimeout = transport.requests.length;
      throwTimeout = true;
      expect(
        await client.run(session: session, name: 'slow'),
        OpenCodeSessionCommandOutcome.uncertain,
      );
      expect(transport.requests.length, countBeforeTimeout + 1);
    },
  );
}
