import 'package:codewalk/shared/sessions/composer_mentions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'detectComposerTrigger handles slash, @ mentions, IME and shell mode',
    () {
      expect(
        detectComposerTrigger('/rev', caretOffset: 4),
        isA<ComposerSlashTrigger>().having((t) => t.query, 'query', 'rev'),
      );
      expect(
        detectComposerTrigger('check @lib/a', caretOffset: 12),
        isA<ComposerMentionTrigger>()
            .having((t) => t.start, 'start', 6)
            .having((t) => t.end, 'end', 12)
            .having((t) => t.query, 'query', 'lib/a'),
      );
      expect(detectComposerTrigger('foo@bar', caretOffset: 7), isNull);
      expect(
        detectComposerTrigger('@a', caretOffset: 2, composing: true),
        isNull,
      );
      expect(
        detectComposerTrigger('@a', caretOffset: 2, shellMode: true),
        isNull,
      );
      expect(
        detectComposerTrigger('@a', caretOffset: 2, hasSelection: true),
        isNull,
      );
    },
  );

  test(
    'insertComposerMention and realignComposerMentions preserve UTF-16 spans',
    () {
      final m1 = MentionRef(
        id: 'm1',
        kind: const OpenValue.known(MentionKind.file),
        label: 'lib/a.dart',
        target: 'lib/a.dart',
      );
      final inserted = insertComposerMention(
        text: '🚀 @lib',
        triggerStart: 3,
        triggerEnd: 7,
        mention: m1,
        existing: const [],
      );
      expect(inserted.text, '🚀 @lib/a.dart ');
      expect(inserted.caretOffset, inserted.text.length);
      expect(inserted.mentions.single.start, 3);
      expect(inserted.mentions.single.end, 14);

      // Prepending text shifts the mention span forward.
      final shifted = realignComposerMentions(
        inserted.text,
        'Please ${inserted.text}',
        inserted.mentions,
      );
      expect(shifted.single.start, 10);
      expect(shifted.single.end, 21);

      // Editing inside the mention drops it rather than sending a stale span.
      final broken = realignComposerMentions(
        'Please 🚀 @lib/a.dart ',
        'Please 🚀 @lib/b.dart ',
        shifted,
      );
      expect(broken, isEmpty);
    },
  );

  test(
    'parseServerSlashCommand enforces builtin precedence and exact server match',
    () {
      const builtins = {'help', 'new', 'model', 'models'};
      const server = {'review', 'Help', 'init'};

      // Builtin wins case-insensitively even when server has 'Help'.
      expect(
        parseServerSlashCommand(
          '/Help now',
          builtinNames: builtins,
          serverCommandNames: server,
        ),
        isNull,
      );

      // Exact case-sensitive server command match.
      final parsed = parseServerSlashCommand(
        '/review @lib/a.dart carefully',
        builtinNames: builtins,
        serverCommandNames: server,
      );
      expect(parsed, isNotNull);
      expect(parsed!.name, 'review');
      expect(parsed.arguments, '@lib/a.dart carefully');

      final rebased = rebaseMentionsForCommandArguments(
        [
          MentionRef(
            id: 'm1',
            kind: const OpenValue.known(MentionKind.file),
            label: 'lib/a.dart',
            target: 'lib/a.dart',
            start: 8,
            end: 19,
          ),
        ],
        argumentsOffset: parsed.argumentsOffset,
        arguments: parsed.arguments,
      );
      expect(rebased.single.start, 0);
      expect(rebased.single.end, 11);

      // Case mismatch or unknown command stays plain prompt.
      expect(
        parseServerSlashCommand(
          '/Review foo',
          builtinNames: builtins,
          serverCommandNames: server,
        ),
        isNull,
      );
      expect(
        parseServerSlashCommand(
          '/unknown foo',
          builtinNames: builtins,
          serverCommandNames: server,
        ),
        isNull,
      );
    },
  );

  test(
    'encodeMentionRefs and decodeMentionRefs round-trip and tolerate missing key',
    () {
      expect(decodeMentionRefs(null), isEmpty);
      expect(decodeMentionRefs(const []), isEmpty);
      final original = [
        MentionRef(
          id: 'm1',
          kind: const OpenValue.known(MentionKind.file),
          label: 'lib/a.dart',
          target: 'lib/a.dart',
          start: 0,
          end: 11,
        ),
        MentionRef(
          id: 'm2',
          kind: const OpenValue.known(MentionKind.skill),
          label: 'audit',
          target: 'skill_audit',
        ),
      ];
      final decoded = decodeMentionRefs(encodeMentionRefs(original));
      expect(decoded, equals(original));
    },
  );

  test(
    'R1 regressions: trailing space closes slash, shared suffix delete, dedup, multiline',
    () {
      expect(detectComposerTrigger('/review ', caretOffset: 8), isNull);

      final two = [
        MentionRef(
          id: 'm1',
          kind: const OpenValue.known(MentionKind.file),
          label: 'a.dart',
          target: 'a.dart',
          start: 0,
          end: 7,
        ),
        MentionRef(
          id: 'm2',
          kind: const OpenValue.known(MentionKind.file),
          label: 'b.dart',
          target: 'b.dart',
          start: 8,
          end: 15,
        ),
      ];
      final afterDelete = realignComposerMentions(
        '@a.dart @b.dart',
        '@b.dart',
        two,
      );
      expect(afterDelete, hasLength(1));
      expect(afterDelete.single.label, 'b.dart');
      expect(afterDelete.single.start, 0);
      expect(afterDelete.single.end, 7);

      final deduped = insertComposerMention(
        text: '@b.dart ',
        triggerStart: 0,
        triggerEnd: 7,
        mention: MentionRef(
          id: 'm3',
          kind: const OpenValue.known(MentionKind.file),
          label: 'b.dart',
          target: 'b.dart',
        ),
        existing: afterDelete,
      );
      expect(deduped.mentions, hasLength(1));

      // Deleting one of two identical adjacent mentions never yields overlapping spans.
      final identical = [
        MentionRef(
          id: 'd1',
          kind: const OpenValue.known(MentionKind.file),
          label: 'a.dart',
          target: 'a.dart',
          start: 0,
          end: 7,
        ),
        MentionRef(
          id: 'd2',
          kind: const OpenValue.known(MentionKind.file),
          label: 'a.dart',
          target: 'a.dart',
          start: 8,
          end: 15,
        ),
      ];
      final afterDeleteIdentical = realignComposerMentions(
        '@a.dart @a.dart',
        '@a.dart',
        identical,
      );
      expect(afterDeleteIdentical, hasLength(1));
      expect(afterDeleteIdentical.single.start, 0);
      expect(afterDeleteIdentical.single.end, 7);

      final multiline = parseServerSlashCommand(
        '/review\nline two',
        builtinNames: const {'help'},
        serverCommandNames: const {'review'},
      );
      expect(multiline?.name, 'review');
      expect(multiline?.arguments, 'line two');
    },
  );
}
