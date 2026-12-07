import 'dart:async';

import 'package:codewalk/features/sessions/composer_completion_controller.dart';
import 'package:codewalk/features/sessions/composer_mention_picker.dart';
import 'package:codewalk/features/sessions/session_command_picker.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_composer_catalog.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  testWidgets(
    'slash and @ pickers stay open and selectable during mobile IME composing',
    (tester) async {
      final text = TextEditingController();
      final catalog = _FakeComposerCatalog(
        commands: [
          CatalogEntry(
            id: 'review',
            label: 'review',
            kind: const OpenValue.known(CatalogKind.command),
            description: 'Review staged diff',
          ),
        ],
        agents: [
          CatalogEntry(
            id: 'explore',
            label: 'explore',
            kind: const OpenValue.known(CatalogKind.agent),
            description: 'Explore codebase',
          ),
        ],
      );
      final completion = ComposerCompletionController(
        text,
        fileSearchDebounce: Duration.zero,
      );
      completion.bind(catalog: catalog, directory: '/work/proj');
      final menu = SessionCommandMenu(
        text,
        serverCommands: () => completion.serverCommands,
      );
      completion.addListener(menu.catalogChanged);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SessionCommandPicker(
                  menu: menu,
                  onRun: (_) {},
                  onPickServerCommand: completion.insertServerCommand,
                ),
                ComposerMentionPicker(completion: completion),
              ],
            ),
          ),
        ),
      );

      // Mobile keyboard sets an active composing range as soon as a letter is
      // typed after `/`.
      text.value = const TextEditingValue(
        text: '/rev',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 1, end: 4),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-command-picker')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('live-server-command-review')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('live-server-command-review')),
      );
      await tester.pumpAndSettle();
      expect(text.text, '/review ');
      expect(text.value.composing.isCollapsed, isTrue);

      // Mobile keyboard sets an active composing range as soon as a letter is
      // typed after `@`.
      text.value = const TextEditingValue(
        text: 'check @exp',
        selection: TextSelection.collapsed(offset: 10),
        composing: TextRange(start: 7, end: 10),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('composer-mention-picker')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('composer-mention-agent:explore')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('composer-mention-agent:explore')),
      );
      await tester.pumpAndSettle();
      expect(text.text, 'check @explore ');
      expect(text.value.composing.isCollapsed, isTrue);
      expect(completion.mentions, hasLength(1));
      expect(completion.mentions.single.kind.known, MentionKind.agent);

      // Caret inside a composing mention replaces the full composing word
      // without leaving a stray suffix behind.
      text.value = const TextEditingValue(
        text: 'check @expore next',
        selection: TextSelection.collapsed(offset: 10),
        composing: TextRange(start: 7, end: 13),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('composer-mention-agent:explore')),
      );
      await tester.pumpAndSettle();
      expect(text.text, 'check @explore next');
      expect(text.value.composing.isCollapsed, isTrue);

      // Hardware picker keys stay ignored while IME composition is active so
      // desktop CJK IMEs keep Enter/Tab/Arrow/Escape, and resume once
      // composition collapses.
      final l10n = lookupV2Localizations(const Locale('en'));
      var pickedSlash = false;
      KeyEvent down(LogicalKeyboardKey key) => KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.enter,
        logicalKey: key,
        timeStamp: Duration.zero,
      );
      text.value = const TextEditingValue(
        text: '/rev',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 1, end: 4),
      );
      await tester.pumpAndSettle();
      for (final key in const [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.escape,
      ]) {
        expect(
          menu.handleKey(
            down(key),
            l10n,
            (_) {},
            onServerCommand: (_) => pickedSlash = true,
            shown: true,
          ),
          KeyEventResult.ignored,
        );
      }
      expect(pickedSlash, isFalse);
      text.value = const TextEditingValue(
        text: '/rev',
        selection: TextSelection.collapsed(offset: 4),
      );
      expect(
        menu.handleKey(
          down(LogicalKeyboardKey.enter),
          l10n,
          (_) {},
          onServerCommand: (_) => pickedSlash = true,
          shown: true,
        ),
        KeyEventResult.handled,
      );
      expect(pickedSlash, isTrue);

      text.value = const TextEditingValue(
        text: '@exp',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 1, end: 4),
      );
      await tester.pumpAndSettle();
      for (final key in const [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.escape,
      ]) {
        expect(
          completion.handleMentionKey(down(key), shown: true),
          KeyEventResult.ignored,
        );
      }
      text.value = const TextEditingValue(
        text: '@exp',
        selection: TextSelection.collapsed(offset: 4),
      );
      expect(
        completion.handleMentionKey(
          down(LogicalKeyboardKey.enter),
          shown: true,
        ),
        KeyEventResult.handled,
      );
      expect(text.text, '@explore ');

      completion.removeListener(menu.catalogChanged);
      menu.dispose();
      completion.dispose();
      text.dispose();
    },
  );
}
