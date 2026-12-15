import 'dart:convert';

import 'package:codewalk/platform/sessions/quick_reply_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/quick_reply.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

const _here = (server: 'server-a', directory: '/work/app');

void main() {
  group('insertQuickReply', () {
    const cursor = QuickReply(id: 'a', text: 'run\nthe tests');
    const replace = QuickReply(
      id: 'b',
      text: 'again',
      insert: QuickReplyInsert.replace,
    );

    test('goes in at the caret, over a selection, or at the end', () {
      final middle = insertQuickReply(
        const TextEditingValue(
          text: 'ab',
          selection: TextSelection.collapsed(offset: 1),
          composing: TextRange(start: 0, end: 2),
        ),
        cursor,
      );
      expect(middle.text, 'arun\nthe testsb');
      expect(middle.selection, const TextSelection.collapsed(offset: 14));
      expect(middle.composing, TextRange.empty);

      final over = insertQuickReply(
        const TextEditingValue(
          text: 'keep this',
          selection: TextSelection(baseOffset: 9, extentOffset: 5),
        ),
        cursor,
      );
      expect(over.text, 'keep run\nthe tests');

      final end = insertQuickReply(const TextEditingValue(text: 'ab'), cursor);
      expect(end.text, 'abrun\nthe tests');
      expect(end.selection.extentOffset, end.text.length);
    });

    test('replaces everything', () {
      final value = insertQuickReply(
        const TextEditingValue(text: 'a long draft'),
        replace,
      );
      expect(value.text, 'again');
      expect(value.selection, const TextSelection.collapsed(offset: 5));
    });
  });

  test('the label is the name, else the text on one line', () {
    expect(const QuickReply(id: 'a', text: 'x', name: ' N ').label, 'N');
    expect(
      const QuickReply(id: 'a', text: ' a\n\n b ', name: ' ').label,
      'a b',
    );
  });

  test('a selection is filled only where the server lacks it', () {
    final state = SessionSelectionState(
      agents: [
        CatalogEntry(
          id: 'build',
          kind: const OpenValue.known(CatalogKind.agent),
          label: 'Build',
        ),
      ],
      models: [
        ModelEntry(
          id: 'one',
          providerId: 'p',
          label: 'One',
          variants: const ['high'],
        ),
      ],
    );
    const wanted = QuickReplySelection(
      agentId: 'plan',
      providerId: 'p',
      modelId: 'one',
      variant: 'high',
    );
    expect(wanted.agentMissing(state), isTrue);
    expect(wanted.modelMissing(state), isFalse);
    const other = QuickReplySelection(
      agentId: 'build',
      providerId: 'p',
      modelId: 'two',
    );
    expect(
      wanted.filledFrom(other, state),
      const QuickReplySelection(
        agentId: 'build',
        providerId: 'p',
        modelId: 'one',
        variant: 'high',
      ),
    );
    // A variant the model no longer lists makes the model a choice again.
    const gone = QuickReplySelection(
      providerId: 'p',
      modelId: 'one',
      variant: 'max',
    );
    expect(gone.modelMissing(state), isTrue);
    expect(gone.filledFrom(null, state), gone);
  });

  group('QuickReplyStore', () {
    late FakeMetadataBackend backend;

    setUp(() => backend = FakeMetadataBackend());

    Future<QuickReplyStore> load() async {
      final store = QuickReplyStore(store: V2MetadataStore(backend: backend));
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    const selection = QuickReplySelection(
      agentId: 'plan',
      providerId: 'p',
      modelId: 'one',
    );
    const full = QuickReply(
      id: 'full',
      name: 'Review',
      text: 'Review the diff\n',
      insert: QuickReplyInsert.replace,
      project: _here,
      sendsItself: true,
      selection: selection,
    );

    test('keeps every field, the order and the open list', () async {
      final store = await load();
      expect(store.writable, isTrue);
      expect(store.listShown, isFalse);
      expect(await store.save(full), QuickReplySave.saved);
      await store.save(const QuickReply(id: 'plain', text: 'Go on'));
      await store.setListShown(true);

      final again = await load();
      expect(again.listShown, isTrue);
      final saved = again.visibleIn(_here);
      expect(saved.map((r) => r.id), ['full', 'plain']);
      expect(saved.first.name, 'Review');
      expect(saved.first.text, 'Review the diff\n');
      expect(saved.first.insert, QuickReplyInsert.replace);
      expect(saved.first.sendsItself, isTrue);
      expect(saved.first.selection, selection);
      expect(saved.last.project, isNull);
    });

    test('a project reply is listed only in its project', () async {
      final store = await load();
      await store.save(full);
      await store.save(const QuickReply(id: 'all', text: 'Go on'));
      for (final other in [
        null,
        (server: 'server-b', directory: '/work/app'),
        (server: 'server-a', directory: '/work/other'),
      ]) {
        expect(store.visibleIn(other).map((r) => r.id), ['all']);
      }
    });

    test('an edit keeps its place; another selection forgets the choices '
        'made for the old one', () async {
      final store = await load();
      await store.save(full);
      await store.save(const QuickReply(id: 'plain', text: 'Go on'));
      const choice = QuickReplySelection(agentId: 'build');
      expect(await store.remember(full, 'server-b', choice), isTrue);
      expect(store.byId('full')!.substitutes, {'server-b': choice});

      await store.save(
        const QuickReply(id: 'full', text: 'New text', selection: selection),
      );
      expect(store.visibleIn(null).map((r) => r.id), ['full', 'plain']);
      expect((await load()).byId('full')!.substitutes, {'server-b': choice});

      await store.save(
        const QuickReply(
          id: 'full',
          text: 'New text',
          selection: QuickReplySelection(agentId: 'other'),
        ),
      );
      expect(store.byId('full')!.substitutes, isEmpty);
      // A choice made for what the reply asked before comes too late.
      expect(await store.remember(full, 'server-b', choice), isFalse);
      expect(store.byId('full')!.substitutes, isEmpty);
    });

    test('an undone deletion goes back to its place', () async {
      final store = await load();
      for (final id in ['a', 'b', 'c']) {
        await store.save(QuickReply(id: id, text: id));
      }
      final reply = store.byId('b')!;
      final at = await store.delete('b');
      expect(at, 1);
      expect(store.visibleIn(null).map((r) => r.id), ['a', 'c']);
      await store.save(reply, at: at);
      expect((await load()).visibleIn(null).map((r) => r.id), ['a', 'b', 'c']);
      expect(await store.delete('missing'), isNull);
    });

    test('counts characters as the editor does', () async {
      final store = await load();
      final family = '👩‍👩‍👧‍👦' * QuickReplyStore.maxName;
      expect(
        await store.save(QuickReply(id: 'a', name: family, text: family)),
        QuickReplySave.saved,
      );
      expect((await load()).byId('a')!.name, family);
    });

    test('refuses past the bounds and changes nothing', () async {
      final store = await load();
      expect(
        await store.save(
          QuickReply(id: 'long', text: 'x' * (QuickReplyStore.maxText + 1)),
        ),
        QuickReplySave.failed,
      );
      expect(
        await store.save(const QuickReply(id: 'blank', text: ' \n')),
        QuickReplySave.failed,
      );
      expect(store.visibleIn(null), isEmpty);
      backend.values[QuickReplyStore.key] = jsonEncode({
        'version': 1,
        'replies': [
          for (var i = 0; i < QuickReplyStore.maxReplies; i++)
            {'id': '$i', 'text': 'x', 'insert': 'cursor', 'send': false},
        ],
      });
      expect(
        await store.save(const QuickReply(id: 'more', text: 'x')),
        QuickReplySave.full,
      );
      expect(store.full, isTrue);
    });

    test('keeps what another tab saved meanwhile', () async {
      final one = await load();
      final two = await load();
      await one.save(const QuickReply(id: 'one', text: '1'));
      await two.save(const QuickReply(id: 'two', text: '2'));
      expect((await load()).visibleIn(null).map((r) => r.id), ['one', 'two']);
    });

    test('a failed write leaves the list as it was', () async {
      final store = await load();
      await store.save(const QuickReply(id: 'a', text: 'a'));
      backend.failWrite = QuickReplyStore.key;
      expect(
        await store.save(const QuickReply(id: 'b', text: 'b')),
        QuickReplySave.failed,
      );
      expect(await store.delete('a'), isNull);
      expect(store.visibleIn(null).map((r) => r.id), ['a']);
    });

    test('a record it cannot read is never overwritten', () async {
      Map<String, Object?> row([Map<String, Object?> change = const {}]) => {
        'id': 'a',
        'text': 'a',
        'insert': 'cursor',
        'send': false,
        ...change,
      };
      String record(List<Object?> rows, {int version = 1}) =>
          jsonEncode({'version': version, 'replies': rows});
      for (final raw in <Object>[
        7,
        'not json',
        '[]',
        record([row()], version: 2),
        record([row(), row()]),
        record([
          row({'text': ' '}),
        ]),
        record([
          row({'insert': 'later'}),
        ]),
        record([
          row({
            'project': ['only one'],
          }),
        ]),
        // A variant without its model.
        record([
          row({
            'selection': ['plan', null, null, 'high'],
          }),
        ]),
        record([
          row({
            'substitutes': {
              'server': [null, null, null, null],
            },
          }),
        ]),
      ]) {
        backend.values[QuickReplyStore.key] = raw;
        final store = await load();
        expect(store.unreadable, isTrue, reason: '$raw');
        expect(store.visibleIn(null), isEmpty);
        expect(
          await store.save(const QuickReply(id: 'n', text: 'n')),
          QuickReplySave.failed,
        );
        expect(backend.values[QuickReplyStore.key], raw);
      }
    });
  });
}
