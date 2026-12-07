import 'dart:async';

import 'package:codewalk/features/sessions/composer_completion_controller.dart';
import 'package:codewalk/features/sessions/composer_mention_picker.dart';
import 'package:codewalk/features/sessions/session_command_picker.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_composer_catalog.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeComposerCatalog implements SessionComposerCatalog {
  _FakeComposerCatalog({
    this.commands = const [],
    this.skills = const [],
    this.agents = const [],
    this.failCommands = false,
    this.supported = true,
    this.findHandler,
  });

  final List<CatalogEntry> commands;
  final List<CatalogEntry> skills;
  final List<CatalogEntry> agents;
  final bool failCommands;
  final bool supported;
  final Future<List<String>> Function(String query)? findHandler;

  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) {
    if (!supported) return const {};
    return {
      for (final key in ComposerCapabilities.keys)
        key: Capability(
          support: const OpenValue.known(Support.native),
          verified: true,
        ),
    };
  }

  @override
  Future<List<CatalogEntry>> readCommands(String directory) async {
    if (failCommands) throw Exception('catalog failed');
    return commands;
  }

  @override
  Future<List<CatalogEntry>> readSkills(String directory) async => skills;

  @override
  Future<List<CatalogEntry>> readMentionAgents(String directory) async =>
      agents;

  @override
  Future<List<String>> findFiles(
    String directory,
    String query, {
    int limit = 20,
  }) async {
    if (findHandler != null) return findHandler!(query);
    return [
      'lib/main.dart',
      'lib/app.dart',
    ].where((p) => p.contains(query)).take(limit).toList();
  }
}

void main() {
  testWidgets(
    'SessionCommandPicker lists builtins before server commands and omits shadowed names',
    (tester) async {
      final text = TextEditingController();
      final catalog = _FakeComposerCatalog(
        commands: [
          CatalogEntry(
            id: 'help',
            kind: const OpenValue.known(CatalogKind.command),
            label: 'help',
            description: 'Server help (shadowed)',
          ),
          CatalogEntry(
            id: 'review',
            kind: const OpenValue.known(CatalogKind.command),
            label: 'review',
            description: 'Review staged changes',
          ),
        ],
      );
      final completion = ComposerCompletionController(text);
      completion.bind(catalog: catalog, directory: '/work/proj');
      final menu = SessionCommandMenu(
        text,
        serverCommands: () => completion.serverCommands,
      );
      completion.addListener(menu.catalogChanged);
      CatalogEntry? pickedServer;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: SessionCommandPicker(
              menu: menu,
              onRun: (_) {},
              onPickServerCommand: (entry) {
                pickedServer = entry;
                completion.insertServerCommand(entry);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      text.value = const TextEditingValue(
        text: '/help',
        selection: TextSelection.collapsed(offset: 5),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('live-command-help')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('live-server-command-help')),
        findsNothing,
      );

      text.value = const TextEditingValue(
        text: '/rev',
        selection: TextSelection.collapsed(offset: 4),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('live-server-command-review')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('live-server-command-review')),
      );
      await tester.pumpAndSettle();

      expect(pickedServer?.id, 'review');
      expect(text.text, '/review ');
      expect(completion.parseServerCommand('/review arg')?.name, 'review');

      completion.dispose();
      menu.dispose();
      text.dispose();
    },
  );

  testWidgets(
    'ComposerMentionPicker shows files, agents, skills and latest file query wins',
    (tester) async {
      final text = TextEditingController();
      final slowFirst = Completer<List<String>>();
      final catalog = _FakeComposerCatalog(
        agents: [
          CatalogEntry(
            id: 'explore',
            kind: const OpenValue.known(CatalogKind.agent),
            label: 'Explore',
            description: 'Fast search',
          ),
        ],
        skills: [
          CatalogEntry(
            id: 'sk_audit',
            kind: const OpenValue.known(CatalogKind.skill),
            label: 'audit',
            description: 'Security audit',
          ),
        ],
        findHandler: (q) {
          if (q == 'a') return slowFirst.future;
          return Future.value(['lib/latest.dart']);
        },
      );
      final completion = ComposerCompletionController(
        text,
        fileSearchDebounce: Duration.zero,
      );
      completion.bind(catalog: catalog, directory: '/work/proj');

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(body: ComposerMentionPicker(completion: completion)),
        ),
      );

      // Type @a (slow), then @ab (fast) -> fast result must win when slow completes later.
      text.value = const TextEditingValue(
        text: 'Inspect @a',
        selection: TextSelection.collapsed(offset: 10),
      );
      await tester.pump();
      text.value = const TextEditingValue(
        text: 'Inspect @ab',
        selection: TextSelection.collapsed(offset: 11),
      );
      await tester.pumpAndSettle();

      slowFirst.complete(['lib/stale.dart']);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('composer-mention-file:lib/latest.dart')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('composer-mention-file:lib/stale.dart')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey('composer-mention-file:lib/latest.dart')),
      );
      await tester.pumpAndSettle();

      expect(text.text, 'Inspect @lib/latest.dart ');
      expect(completion.mentions, hasLength(1));
      expect(completion.mentions.single.kind.known, MentionKind.file);
      expect(completion.mentions.single.target, 'lib/latest.dart');

      // Now pick an agent mention too.
      final withAgent = '${text.text}@exp';
      text.value = TextEditingValue(
        text: withAgent,
        selection: TextSelection.collapsed(offset: withAgent.length),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('composer-mention-agent:explore')),
      );
      await tester.pumpAndSettle();
      expect(completion.mentions, hasLength(2));
      expect(completion.mentions.last.kind.known, MentionKind.agent);

      // Ambiguous catalog failure preserves typed command.
      final failing = ComposerCompletionController(text);
      failing.bind(
        catalog: _FakeComposerCatalog(failCommands: true),
        directory: '/work/proj',
      );
      await tester.pumpAndSettle();
      expect(failing.isAmbiguousSlashCommand('/deploy now'), isTrue);
      expect(failing.isAmbiguousSlashCommand('/help'), isFalse);

      // Unsupported harness hides mentions and server commands.
      final unsupported = ComposerCompletionController(text);
      unsupported.bind(
        catalog: _FakeComposerCatalog(supported: false),
        directory: '/work/proj',
      );
      expect(unsupported.supportsCommands, isFalse);
      expect(unsupported.supportsMentionFiles, isFalse);

      completion.dispose();
      failing.dispose();
      unsupported.dispose();
      text.dispose();
    },
  );
}
