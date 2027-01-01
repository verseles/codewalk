import 'dart:async';
import 'dart:convert';

import 'package:codewalk/app/app_bar_actions_codec.dart';
import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/workspace_chrome.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

const _key = 'cw2.settings.appBarPins';

void _toFront(
  AppPreferencesController preferences,
  WorkspacePinnedAction action,
) {
  final order = preferences.appBarOrder;
  preferences.moveAppBarAction(action, -order.indexOf(action), shown: order);
}

void main() {
  testWidgets('an unavailable action can still be unpinned', (tester) async {
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppPreferencesController?>.value(
        value: preferences,
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: const [WorkspaceAppBarActions(compact: false)],
            ),
          ),
        ),
      ),
    );
    // Without an active live session, contextUsage stays hidden from the bar.
    expect(
      find.byKey(const ValueKey('workspace-pinned-contextUsage')),
      findsNothing,
    );
    final action = tester.widget<IconButton>(
      find.byKey(const ValueKey('workspace-pinned-newChat')),
    );
    expect(action.onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('workspace-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-pin-newChat')));
    await tester.pump();
    expect(
      preferences.appBarPins,
      isNot(contains(WorkspacePinnedAction.newChat)),
    );
    await preferences.flush();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a pinned Changes nobody can read stays listed to unpin it', (
    tester,
  ) async {
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();
    preferences.setAppBarPinned(WorkspacePinnedAction.changes, true);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppPreferencesController?>.value(
        value: preferences,
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: const [WorkspaceAppBarActions(compact: false)],
            ),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('workspace-pinned-changes')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('workspace-actions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-changes')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-files')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('workspace-pin-changes')));
    await tester.pump();
    expect(
      preferences.appBarPins,
      isNot(contains(WorkspacePinnedAction.changes)),
    );
    await preferences.flush();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('fresh workspace pins contextUsage to the left of New Chat', () {
    final preferences = AppPreferencesController();
    addTearDown(preferences.dispose);
    expect(preferences.appBarPins, [
      WorkspacePinnedAction.contextUsage,
      WorkspacePinnedAction.newChat,
    ]);
  });

  test(
    'legacy saved pins migrate once with contextUsage left of newChat, drop Refresh, allow 4 pins, and persist unpinning',
    () async {
      final backend = FakeMetadataBackend()
        ..values[_key] = '["refresh","newChat"]';
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(preferences.dispose);
      await preferences.initialize();
      await preferences.flush();
      expect(preferences.appBarPins, [
        WorkspacePinnedAction.contextUsage,
        WorkspacePinnedAction.newChat,
      ]);
      expect(preferences.canEditAppBarPins, isTrue);
      // Persisted as v:1 atomic envelope so migration runs only once.
      final stored = jsonDecode(backend.values[_key]! as String) as Map;
      expect(stored['v'], 1);
      expect(stored['pins'], ['contextUsage', 'newChat']);

      preferences.setAppBarPinned(WorkspacePinnedAction.servers, true);
      preferences.setAppBarPinned(WorkspacePinnedAction.settings, true);
      await preferences.flush();

      final next = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.appBarPins, [
        WorkspacePinnedAction.contextUsage,
        WorkspacePinnedAction.newChat,
        WorkspacePinnedAction.servers,
        WorkspacePinnedAction.settings,
      ]);

      // Unpinning contextUsage persists across restarts and is never re-added.
      next.setAppBarPinned(WorkspacePinnedAction.contextUsage, false);
      await next.flush();

      final afterUnpin = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(afterUnpin.dispose);
      await afterUnpin.initialize();
      expect(afterUnpin.appBarPins, [
        WorkspacePinnedAction.newChat,
        WorkspacePinnedAction.servers,
        WorkspacePinnedAction.settings,
      ]);

      // Re-pinning contextUsage places it immediately to the left of newChat.
      afterUnpin.setAppBarPinned(WorkspacePinnedAction.contextUsage, true);
      expect(afterUnpin.appBarPins, [
        WorkspacePinnedAction.contextUsage,
        WorkspacePinnedAction.newChat,
        WorkspacePinnedAction.servers,
        WorkspacePinnedAction.settings,
      ]);
    },
  );

  test(
    'legacy list without newChat inserts contextUsage at index 0 and keeps order',
    () async {
      final backend = FakeMetadataBackend()
        ..values[_key] = '["servers","refresh","settings"]';
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(preferences.dispose);
      await preferences.initialize();
      await preferences.flush();
      expect(preferences.appBarPins, [
        WorkspacePinnedAction.contextUsage,
        WorkspacePinnedAction.servers,
        WorkspacePinnedAction.settings,
      ]);
    },
  );

  test(
    'legacy 3-pin list with newChat in the middle keeps all 4 pins after migration',
    () async {
      final backend = FakeMetadataBackend()
        ..values[_key] = '["servers","newChat","settings"]';
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(preferences.dispose);
      await preferences.initialize();
      await preferences.flush();
      expect(preferences.appBarPins, [
        WorkspacePinnedAction.servers,
        WorkspacePinnedAction.contextUsage,
        WorkspacePinnedAction.newChat,
        WorkspacePinnedAction.settings,
      ]);
    },
  );

  test('unreadable or future pinned state survives unrelated edits', () async {
    const raw = '{"version":99,"actions":["future-action"]}';
    final backend = FakeMetadataBackend()..values[_key] = raw;
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: backend),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();
    expect(preferences.canEditAppBarPins, isFalse);
    preferences.setAppBarPinned(WorkspacePinnedAction.servers, true);
    preferences.setThemeMode(ThemeMode.dark);
    await preferences.flush();
    expect(preferences.appBarPins, AppPreferencesController.defaultAppBarPins);
    expect(backend.values[_key], raw);
    expect(preferences.hasPersistenceError, isTrue);
  });

  test(
    'failed legacy pin migration records persistence error and retries',
    () async {
      final backend = FakeMetadataBackend()
        ..values[_key] = '["newChat"]'
        ..failWrite = _key;
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(preferences.dispose);
      await preferences.initialize();
      await preferences.flush();
      expect(preferences.hasPersistenceError, isTrue);

      backend.failWrite = null;
      await preferences.retryPersistence();
      await preferences.flush();
      expect(preferences.hasPersistenceError, isFalse);
      final stored = jsonDecode(backend.values[_key]! as String) as Map;
      expect(stored['v'], 1);
      expect(stored['pins'], ['contextUsage', 'newChat']);
    },
  );

  testWidgets('new overflow pins persist and never duplicate wide controls', (
    tester,
  ) async {
    final backend = FakeMetadataBackend();
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: backend),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();

    Widget app(AppPreferencesController value, bool compact) =>
        ChangeNotifierProvider<AppPreferencesController?>.value(
          value: value,
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [WorkspaceAppBarActions(compact: compact)],
              ),
            ),
          ),
        );

    await tester.pumpWidget(app(preferences, true));
    await tester.tap(find.byKey(const ValueKey('workspace-actions')));
    await tester.pumpAndSettle();
    for (final action in ['display', 'search', 'undo']) {
      expect(find.byKey(ValueKey('workspace-pin-$action')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('workspace-pin-$action')));
      await tester.pump();
    }
    expect(preferences.appBarPins, [
      WorkspacePinnedAction.contextUsage,
      WorkspacePinnedAction.newChat,
      WorkspacePinnedAction.display,
      WorkspacePinnedAction.search,
      WorkspacePinnedAction.undo,
    ]);
    for (final action in ['display', 'search', 'undo']) {
      expect(find.byKey(ValueKey('workspace-pinned-$action')), findsOneWidget);
    }
    await preferences.flush();
    // Authoritative v2 key holds all 5 pins; v1 mirror holds the first 4.
    var stored =
        jsonDecode(
              backend.values['cw2.settings.$appBarActionsV2Key']! as String,
            )
            as Map;
    expect(stored['pins'], [
      'contextUsage',
      'newChat',
      'display',
      'search',
      'undo',
    ]);
    expect((jsonDecode(backend.values[_key]! as String) as Map)['pins'], [
      'contextUsage',
      'newChat',
      'display',
      'search',
    ]);

    for (final action in [
      WorkspacePinnedAction.files,
      WorkspacePinnedAction.terminal,
      WorkspacePinnedAction.redoNext,
      WorkspacePinnedAction.redoAll,
      WorkspacePinnedAction.compactContext,
    ]) {
      preferences.setAppBarPinned(action, true);
      await preferences.flush();
      stored =
          jsonDecode(
                backend.values['cw2.settings.$appBarActionsV2Key']! as String,
              )
              as Map;
      expect(stored['pins'], contains(action.name));
    }

    await tester.pumpWidget(app(preferences, false));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-pinned-search')), findsNothing);
    expect(find.byKey(const ValueKey('workspace-pinned-undo')), findsNothing);
    expect(find.byKey(const ValueKey('workspace-search')), findsOneWidget);
    expect(find.byKey(const ValueKey('turn-menu-undo')), findsOneWidget);
    // Display stays pinned and visible on wide because there is no 4-pin cap (#764).
    expect(
      find.byKey(const ValueKey('workspace-pinned-display')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('workspace-actions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workspace-pin-search')), findsNothing);
    expect(find.byKey(const ValueKey('workspace-pin-undo')), findsNothing);
  });

  test('repinning contextUsage never evicts existing pins (#764)', () {
    final preferences = AppPreferencesController();
    addTearDown(preferences.dispose);
    preferences
      ..setAppBarPinned(WorkspacePinnedAction.contextUsage, false)
      ..setAppBarPinned(WorkspacePinnedAction.newChat, false)
      ..setAppBarPinned(WorkspacePinnedAction.servers, true)
      ..setAppBarPinned(WorkspacePinnedAction.settings, true)
      ..setAppBarPinned(WorkspacePinnedAction.files, true)
      ..setAppBarPinned(WorkspacePinnedAction.display, true)
      ..setAppBarPinned(WorkspacePinnedAction.contextUsage, true);
    expect(preferences.appBarPins, [
      WorkspacePinnedAction.contextUsage,
      WorkspacePinnedAction.servers,
      WorkspacePinnedAction.settings,
      WorkspacePinnedAction.files,
      WorkspacePinnedAction.display,
    ]);

    preferences
      ..setAppBarPinned(WorkspacePinnedAction.contextUsage, false)
      ..setAppBarPinned(WorkspacePinnedAction.newChat, true)
      ..setAppBarPinned(WorkspacePinnedAction.contextUsage, true);
    expect(
      preferences.appBarPins,
      contains(WorkspacePinnedAction.contextUsage),
    );
    expect(preferences.appBarPins.length, 6);
    expect(
      preferences.appBarPins.indexOf(WorkspacePinnedAction.contextUsage),
      preferences.appBarPins.indexOf(WorkspacePinnedAction.newChat) - 1,
    );
  });

  test(
    'downgrade-safe v2 pins mirror <=4 legacy names, reconcile old-app edits, and preserve unknown IDs (#764)',
    () async {
      final backend = FakeMetadataBackend();
      final prefs = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(prefs.dispose);
      await prefs.initialize();
      prefs
        ..setAppBarPinned(WorkspacePinnedAction.cacheUsage, true)
        ..setAppBarPinned(WorkspacePinnedAction.quotaChatGpt, true)
        ..setAppBarPinned(WorkspacePinnedAction.servers, true)
        ..setAppBarPinned(WorkspacePinnedAction.settings, true)
        ..setAppBarPinned(WorkspacePinnedAction.files, true);
      await prefs.flush();

      // Pure v1 mirror holds at most 4 pre-#762/#764 legacy names.
      final mirror = jsonDecode(backend.values[_key]! as String) as Map;
      expect(mirror['v'], 1);
      expect(mirror['pins'], [
        'contextUsage',
        'newChat',
        'servers',
        'settings',
      ]);
      expect(
        (mirror['pins'] as List).every(legacyAppBarActionNames.contains),
        isTrue,
      );

      // Simulate downgraded v2.124.0 adding 'display' (evicting 'contextUsage'
      // at the 4-pin cap): reconciliation keeps contextUsage + all hidden/new pins!
      backend.values[_key] = jsonEncode({
        'v': 1,
        'pins': ['newChat', 'servers', 'settings', 'display'],
      });
      final afterOldEdit = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(afterOldEdit.dispose);
      await afterOldEdit.initialize();
      await afterOldEdit.flush();
      expect(
        afterOldEdit.appBarPins,
        containsAll([
          WorkspacePinnedAction.contextUsage,
          WorkspacePinnedAction.newChat,
          WorkspacePinnedAction.cacheUsage,
          WorkspacePinnedAction.quotaChatGpt,
          WorkspacePinnedAction.servers,
          WorkspacePinnedAction.settings,
          WorkspacePinnedAction.files,
          WorkspacePinnedAction.display,
        ]),
      );

      // Unknown future action ID in appBarActionsV2 stays editable and preserved.
      const v2Key = 'cw2.settings.$appBarActionsV2Key';
      final rawV2 =
          jsonDecode(backend.values[v2Key]! as String) as Map<String, Object?>;
      rawV2['pins'] = [...(rawV2['pins']! as List), 'futureAction999'];
      backend.values[v2Key] = jsonEncode(rawV2);
      final futurePrefs = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(futurePrefs.dispose);
      await futurePrefs.initialize();
      expect(futurePrefs.canEditAppBarPins, isTrue);
      futurePrefs.setAppBarPinned(WorkspacePinnedAction.changes, true);
      await futurePrefs.flush();
      final savedV2 =
          jsonDecode(backend.values[v2Key]! as String) as Map<String, Object?>;
      expect(savedV2['pins'], contains('futureAction999'));
      expect(
        (jsonDecode(backend.values[_key]! as String) as Map)['pins'],
        isNot(contains('futureAction999')),
      );
    },
  );

  test(
    'interrupted pending mirror write is finalized without fake downgrade edit (#764)',
    () {
      final hydrated = hydrateAppBarActions(
        rawV2: jsonEncode({
          'v': 1,
          'pins': ['contextUsage', 'newChat', 'cacheUsage'],
          'order': null,
          'legacyPins': ['contextUsage'],
          'legacyOrder': null,
          'mirrorPending': true,
          'pendingLegacyPins': ['contextUsage', 'newChat'],
          'pendingLegacyOrder': null,
        }),
        rawV1Pins: jsonEncode({
          'v': 1,
          'pins': ['contextUsage', 'newChat'],
        }),
        rawV1Order: null,
        defaultPins: const ['contextUsage', 'newChat'],
      );
      expect(hydrated.unreadable, isFalse);
      expect(hydrated.needsPersist, isTrue);
      expect(hydrated.state.pins, [
        WorkspacePinnedAction.contextUsage,
        WorkspacePinnedAction.newChat,
        WorkspacePinnedAction.cacheUsage,
      ]);
      expect(hydrated.state.legacyPins, ['contextUsage', 'newChat']);
    },
  );

  testWidgets('overflow hides excess pins in order without unpinning (#764)', (
    tester,
  ) async {
    final preferences = AppPreferencesController();
    addTearDown(preferences.dispose);
    preferences
      ..setAppBarPinned(WorkspacePinnedAction.servers, true)
      ..setAppBarPinned(WorkspacePinnedAction.display, true);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppPreferencesController?>.value(
        value: preferences,
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: const [
                WorkspaceAppBarActions(compact: true, pinBudget: 96),
              ],
            ),
          ),
        ),
      ),
    );
    // Budget 96 dp fits 2 slots (48 dp each): newChat + servers (contextUsage hidden with no live session).
    expect(
      find.byKey(const ValueKey('workspace-pinned-newChat')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('workspace-pinned-servers')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('workspace-pinned-display')),
      findsNothing,
    );
    // Display stays pinned!
    expect(preferences.appBarPins, contains(WorkspacePinnedAction.display));
  });

  Future<List<Size>> bar(
    WidgetTester tester, {
    required List<WorkspacePinnedAction> pins,
    required double width,
    VisualDensity? density,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final preferences = AppPreferencesController();
    addTearDown(preferences.dispose);
    for (final action in pins) {
      preferences.setAppBarPinned(action, true);
    }
    await tester.pumpWidget(
      ChangeNotifierProvider<AppPreferencesController?>.value(
        value: preferences,
        child: MaterialApp(
          theme: ThemeData(visualDensity: density ?? VisualDensity.standard),
          home: Scaffold(
            appBar: AppBar(
              toolbarHeight: 48,
              leadingWidth: 42,
              titleSpacing: 0,
              leading: const SizedBox(),
              title: const SizedBox(key: ValueKey('title'), width: 9999),
              actions: [
                Builder(
                  builder: (context) => WorkspaceAppBarActions(
                    compact: true,
                    pinBudget: WorkspaceAppBarActions.computePinBudget(
                      context,
                      toolbarWidth: width,
                      leadingWidth: 42,
                      titleSpacing: 0,
                      compact: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byKey(const ValueKey('title'))).width,
      greaterThanOrEqualTo(72),
    );
    return [
      for (final button in find.byType(IconButton).evaluate()) button.size!,
    ];
  }

  // New Chat is pinned from the start; none of these needs a conversation.
  const many = [
    WorkspacePinnedAction.servers,
    WorkspacePinnedAction.display,
    WorkspacePinnedAction.search,
    WorkspacePinnedAction.undo,
  ];

  testWidgets('a full bar narrows its buttons, not their height (#777)', (
    tester,
  ) async {
    // Each with the ⋮ button beside the pins.
    expect(
      await bar(tester, pins: many.sublist(0, 2), width: 412),
      List.filled(4, const Size(48, 48)),
    );
    final title = tester.getSize(find.byKey(const ValueKey('title'))).width;
    await tester.pumpWidget(const SizedBox());
    expect(
      await bar(tester, pins: many.sublist(0, 3), width: 412),
      List.filled(5, const Size(40, 48)),
    );
    // One more button, and the title keeps more than it did with full slots.
    expect(
      tester.getSize(find.byKey(const ValueKey('title'))).width,
      greaterThan(title - 48),
    );
    await tester.pumpWidget(const SizedBox());
    // 360 dp had room for four.
    expect(
      await bar(tester, pins: many, width: 360),
      List.filled(6, const Size(40, 48)),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('few pins that do not fit narrow too (#777)', (tester) async {
    // Room for one full slot beside ⋮, or two narrow ones.
    expect(
      await bar(tester, pins: many.sublist(0, 1), width: 42 + 72 + 48 + 80),
      List.filled(3, const Size(40, 48)),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the space counted for a button is the one it takes (#777)', (
    tester,
  ) async {
    for (final density in [
      const VisualDensity(horizontal: -2, vertical: -2),
      VisualDensity.standard,
      const VisualDensity(horizontal: 2, vertical: 2),
    ]) {
      for (final (pins, tight) in [(many.sublist(0, 1), false), (many, true)]) {
        final sizes = await bar(
          tester,
          pins: pins,
          width: 700,
          density: density,
        );
        final context = tester.element(find.byType(WorkspaceAppBarActions));
        expect(sizes.map((size) => size.width).toSet(), {
          tight
              ? WorkspaceAppBarActions.tightSlotWidth
              : WorkspaceAppBarActions.slotWidth(context),
        }, reason: '$density tight: $tight');
        await tester.pumpWidget(const SizedBox());
      }
    }
  }, variant: TargetPlatformVariant.all());

  test(
    '4-to-4 downgrade masks only leading eviction prefix, not trailing unpin (#764)',
    () {
      final replacedLast = reconcileLegacyPins(
        fullPins: const [
          'contextUsage',
          'newChat',
          'servers',
          'settings',
          'cacheUsage',
        ],
        baseline: const ['contextUsage', 'newChat', 'servers', 'settings'],
        edited: const ['contextUsage', 'newChat', 'servers', 'display'],
      );
      expect(replacedLast, contains('contextUsage'));
      expect(replacedLast, contains('cacheUsage'));
      expect(replacedLast, contains('display'));
      expect(replacedLast, isNot(contains('settings')));

      final orderWithFuture = replaceKnownOrderSlots(
        previousRaw: const ['contextUsage', 'futureX', 'newChat'],
        knownOrder: const ['newChat', 'contextUsage'],
      );
      expect(orderWithFuture, ['newChat', 'futureX', 'contextUsage']);

      // 3 -> 4 downgrade adding 2 pins masks the leading eviction (headroom = 1, evicted = 1) and keeps it.
      final evictedFromThree = reconcileLegacyPins(
        fullPins: const ['contextUsage', 'newChat', 'servers', 'cacheUsage'],
        baseline: const ['contextUsage', 'newChat', 'servers'],
        edited: const ['newChat', 'servers', 'files', 'terminal'],
      );
      expect(
        evictedFromThree,
        containsAll([
          'contextUsage',
          'newChat',
          'servers',
          'cacheUsage',
          'files',
          'terminal',
        ]),
      );

      // Prepending contextUsage left of newChat in a downgraded build keeps its relative position.
      final prepended = reconcileLegacyPins(
        fullPins: const ['newChat', 'cacheUsage', 'servers'],
        baseline: const ['newChat', 'servers'],
        edited: const ['contextUsage', 'newChat', 'servers'],
      );
      expect(prepended, ['contextUsage', 'newChat', 'cacheUsage', 'servers']);

      // Order-only edit swaps legacy slots while keeping new-only pin in place.
      final swapped = reconcileLegacyPins(
        fullPins: const ['contextUsage', 'cacheUsage', 'newChat'],
        baseline: const ['contextUsage', 'newChat'],
        edited: const ['newChat', 'contextUsage'],
      );
      expect(swapped, ['newChat', 'cacheUsage', 'contextUsage']);

      // Interrupted V2 unpin (mirror still has 'servers') followed by an unrelated
      // downgrade pin edit must not resurrect 'servers'.
      final noResurrect = reconcileLegacyPins(
        fullPins: const ['contextUsage', 'newChat'],
        baseline: const ['contextUsage', 'newChat', 'servers'],
        edited: const ['contextUsage', 'newChat', 'servers', 'settings'],
      );
      expect(noResurrect, ['contextUsage', 'newChat', 'settings']);
    },
  );

  testWidgets(
    'pinned quota stays listed for unpin when quotas unsupported (#764)',
    (tester) async {
      final preferences = AppPreferencesController();
      addTearDown(preferences.dispose);
      preferences.setAppBarPinned(WorkspacePinnedAction.quotaAnthropic, true);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppPreferencesController?>.value(
          value: preferences,
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: const [WorkspaceAppBarActions(compact: true)],
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('workspace-pinned-quotaAnthropic')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('workspace-actions')));
      await tester.pumpAndSettle();
      final item = tester.widget<MenuItemButton>(
        find.byKey(const ValueKey('workspace-menu-quotaAnthropic')),
      );
      expect(item.onPressed, isNull);
      await tester.tap(
        find.byKey(const ValueKey('workspace-pin-quotaAnthropic')),
      );
      await tester.pump();
      expect(
        preferences.appBarPins,
        isNot(contains(WorkspacePinnedAction.quotaAnthropic)),
      );
    },
  );

  testWidgets(
    'unavailable pinned actions stay listed only to allow unpinning',
    (tester) async {
      final preferences = AppPreferencesController();
      addTearDown(preferences.dispose);
      for (final action in [
        WorkspacePinnedAction.files,
        WorkspacePinnedAction.redoNext,
        WorkspacePinnedAction.redoAll,
        WorkspacePinnedAction.compactContext,
      ]) {
        preferences.setAppBarPinned(action, true);
      }
      await tester.pumpWidget(
        ChangeNotifierProvider<AppPreferencesController?>.value(
          value: preferences,
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: const [WorkspaceAppBarActions(compact: true)],
              ),
            ),
          ),
        ),
      );
      for (final action in ['files', 'redoNext', 'redoAll', 'compactContext']) {
        expect(find.byKey(ValueKey('workspace-pinned-$action')), findsNothing);
      }
      await tester.tap(find.byKey(const ValueKey('workspace-actions')));
      await tester.pumpAndSettle();
      for (final (key, pin) in [
        ('workspace-files', 'files'),
        ('turn-menu-redo-next', 'redoNext'),
        ('turn-menu-redo-all', 'redoAll'),
        ('turn-menu-compact', 'compactContext'),
      ]) {
        final item = tester.widget<MenuItemButton>(find.byKey(ValueKey(key)));
        expect(item.onPressed, isNull);
        expect(find.byKey(ValueKey('workspace-pin-$pin')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('workspace-pin-files')));
      await tester.pump();
      expect(
        preferences.appBarPins,
        isNot(contains(WorkspacePinnedAction.files)),
      );
    },
  );

  test(
    'one order serves the menu and the pins, and survives a restart (#612)',
    () async {
      final backend = FakeMetadataBackend();
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(preferences.dispose);
      await preferences.initialize();
      // Before any reordering: the pins as pinned, then the menu's own order.
      expect(preferences.appBarOrder.take(2), preferences.appBarPins.take(2));
      expect(
        preferences.appBarOrder.toSet(),
        WorkspacePinnedAction.values.toSet(),
      );
      final moved = [
        WorkspacePinnedAction.display,
        ...preferences.appBarOrder.where(
          (action) => action != WorkspacePinnedAction.display,
        ),
      ];
      _toFront(preferences, WorkspacePinnedAction.display);
      await preferences.flush();
      expect(preferences.appBarOrder, moved);
      // Pins stay as they were; only their order on the toolbar follows.
      expect(
        preferences.appBarPins,
        AppPreferencesController.defaultAppBarPins,
      );
      final next = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.appBarOrder, moved);
    },
  );

  group('the menu reorders in place (#637)', () {
    Future<AppPreferencesController> open(
      WidgetTester tester, {
      Size size = const Size(390, 844),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final preferences = AppPreferencesController();
      addTearDown(preferences.dispose);
      // Display, then the menu's own order.
      for (final action in [
        ...AppPreferencesController.defaultAppBarOrder.reversed,
        WorkspacePinnedAction.display,
      ]) {
        _toFront(preferences, action);
      }
      await tester.pumpWidget(
        ChangeNotifierProvider<AppPreferencesController?>.value(
          value: preferences,
          child: MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(
              appBar: AppBar(
                actions: const [WorkspaceAppBarActions(compact: true)],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('workspace-actions')));
      await tester.pumpAndSettle();
      return preferences;
    }

    final display = find.byKey(const ValueKey('workspace-display-menu'));
    final usage = find.byKey(const ValueKey('workspace-menu-contextUsage'));
    Finder grip(WorkspacePinnedAction action) =>
        find.byKey(ValueKey('workspace-drag-${action.name}'));
    int place(AppPreferencesController preferences) =>
        preferences.appBarOrder.indexOf(WorkspacePinnedAction.display);

    testWidgets('dragging a grip moves its row under the finger', (
      tester,
    ) async {
      final preferences = await open(tester);
      expect(
        tester.getTopLeft(display).dy,
        lessThan(tester.getTopLeft(usage).dy),
      );
      final step = tester.getSize(usage).height + 1;
      final gesture = await tester.startGesture(
        tester.getCenter(grip(WorkspacePinnedAction.display)),
      );
      // Held a moment first, as a finger does.
      await tester.pump(const Duration(milliseconds: 700));
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      expect(place(preferences), 0);
      await gesture.moveBy(Offset(0, step - 10));
      await tester.pump();
      expect(place(preferences), 1);
      expect(
        tester.getTopLeft(display).dy,
        greaterThan(tester.getTopLeft(usage).dy),
      );
      // The same gesture goes on across rows, and back (hidden cacheUsage keeps index 1).
      await gesture.moveBy(Offset(0, step));
      await tester.pump();
      expect(place(preferences), 3);
      await gesture.moveBy(Offset(0, -2 * step - 10));
      await tester.pump();
      expect(place(preferences), 0);
      await gesture.moveBy(Offset(0, step));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      // The menu stays open, with nothing run.
      expect(place(preferences), 1);
      expect(display, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tap on a grip runs nothing and closes nothing', (
      tester,
    ) async {
      final preferences = await open(tester);
      await tester.tap(grip(WorkspacePinnedAction.display));
      await tester.pumpAndSettle();
      expect(display, findsOneWidget);
      expect(place(preferences), 0);
    });

    testWidgets('Alt and the arrows move the focused row', (tester) async {
      final preferences = await open(tester);
      // The menu opens on its first action.
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
      }

      await press(LogicalKeyboardKey.arrowDown);
      expect(place(preferences), 1);
      await press(LogicalKeyboardKey.arrowDown);
      // Hidden cacheUsage keeps index 1 in appBarOrder, so moving past newChat lands at 3.
      expect(place(preferences), 3);
      await press(LogicalKeyboardKey.arrowUp);
      expect(place(preferences), 1);
      expect(display, findsOneWidget);
    });

    testWidgets('a screen reader moves a row with its actions', (tester) async {
      final handle = tester.ensureSemantics();
      final preferences = await open(tester);
      final node = tester.getSemantics(grip(WorkspacePinnedAction.display));
      const down = CustomSemanticsAction(label: 'Move down');
      expect(
        node.getSemanticsData().customSemanticsActionIds,
        contains(CustomSemanticsAction.getIdentifier(down)),
      );
      node.owner!.performAction(
        node.id,
        SemanticsAction.customAction,
        CustomSemanticsAction.getIdentifier(down),
      );
      await tester.pump();
      expect(place(preferences), 1);
      handle.dispose();
    });

    testWidgets('a menu taller than the window scrolls as a row is dragged', (
      tester,
    ) async {
      final preferences = await open(tester, size: const Size(700, 260));
      final gesture = await tester.startGesture(
        tester.getCenter(grip(WorkspacePinnedAction.display)),
      );
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await gesture.moveTo(const Offset(600, 258));
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Past what the window shows: last of the rows the menu lists here.
      expect(
        preferences.appBarOrder.indexOf(WorkspacePinnedAction.display),
        greaterThan(
          preferences.appBarOrder.indexOf(WorkspacePinnedAction.search),
        ),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('two tabs over one storage (#767)', () {
    const v2Key = 'cw2.settings.$appBarActionsV2Key';
    const display = WorkspacePinnedAction.display;
    const servers = WorkspacePinnedAction.servers;
    late FakeMetadataBackend backend;
    setUp(() => backend = FakeMetadataBackend());

    Future<AppPreferencesController> tab() async {
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(preferences.dispose);
      await preferences.initialize();
      await preferences.flush();
      return preferences;
    }

    for (final pinFirst in [true, false]) {
      test('a pin and a move are both kept, pin first: $pinFirst', () async {
        final (a, b) = (await tab(), await tab());
        var told = 0;
        void pin() => a.setAppBarPinned(servers, true);
        void move() => _toFront(b, display);
        pinFirst ? pin() : move();
        await a.flush();
        await b.flush();
        final last = pinFirst ? b : a;
        last.addListener(() => told++);
        pinFirst ? move() : pin();
        await last.flush();
        // Once for the edit, once for what the other tab had changed.
        expect(told, 2);
        for (final shown in [last, await tab()]) {
          expect(shown.appBarPins, contains(servers));
          expect(shown.appBarOrder.first, display);
          expect(shown.hasPersistenceError, isFalse);
        }
      });
    }

    test('moves of two actions are both kept', () async {
      final (a, b) = (await tab(), await tab());
      _toFront(a, display);
      await a.flush();
      // Past Settings, which stays where it is.
      final order = b.appBarOrder;
      b.moveAppBarAction(
        servers,
        order.indexOf(WorkspacePinnedAction.settings) - order.indexOf(servers),
        shown: order,
      );
      await b.flush();
      expect(b.appBarOrder.first, display);
      expect(
        b.appBarOrder.indexOf(servers),
        b.appBarOrder.indexOf(WorkspacePinnedAction.settings) - 1,
      );
      expect((await tab()).appBarOrder, b.appBarOrder);
    });

    test('the same action changed in both ends in the last change', () async {
      final a = await tab();
      a.setAppBarPinned(servers, true);
      await a.flush();
      final b = await tab();
      a.setAppBarPinned(servers, false);
      await a.flush();
      b
        ..setAppBarPinned(servers, false)
        ..setAppBarPinned(servers, true);
      await b.flush();
      expect((await tab()).appBarPins, contains(servers));
      a
        ..setAppBarPinned(servers, true)
        ..setAppBarPinned(servers, false);
      await a.flush();
      expect((await tab()).appBarPins, isNot(contains(servers)));
    });

    test('an edit made while another is saved is kept with it', () async {
      final (a, b) = (await tab(), await tab());
      b.setAppBarPinned(display, true);
      await b.flush();
      backend
        ..blockedKey = v2Key
        ..entered = Completer()
        ..release = Completer();
      a.setAppBarPinned(servers, true);
      await backend.entered!.future;
      _toFront(a, WorkspacePinnedAction.files);
      backend.release!.complete();
      await a.flush();
      for (final shown in [a, await tab()]) {
        expect(shown.appBarPins, containsAll([display, servers]));
        expect(shown.appBarOrder.first, WorkspacePinnedAction.files);
      }
    });

    test('a failed read or write keeps the edit for the retry', () async {
      final (a, b) = (await tab(), await tab());
      for (final (action, fail, heal) in [
        // The mirror, after the edit itself was stored; first, as
        // it holds four pins at most.
        (
          WorkspacePinnedAction.files,
          () => backend.failWrite = _key,
          () => backend.failWrite = null,
        ),
        (
          servers,
          () => backend.failReadOf = v2Key,
          () => backend.failReadOf = null,
        ),
        (
          display,
          () => backend.failWrite = v2Key,
          () => backend.failWrite = null,
        ),
      ]) {
        final before = backend.values[v2Key];
        fail();
        a.setAppBarPinned(action, true);
        await a.flush();
        expect(a.hasPersistenceError, isTrue);
        expect(a.appBarPins, contains(action));
        if (action != WorkspacePinnedAction.files) {
          expect(backend.values[v2Key], before);
        }
        heal();
        // Another tab saves before the retry.
        final pinned = b.appBarPins.contains(WorkspacePinnedAction.search);
        b.setAppBarPinned(WorkspacePinnedAction.search, !pinned);
        await b.flush();
        await a.retryPersistence();
        expect(a.hasPersistenceError, isFalse);
        final stored = (await tab()).appBarPins;
        expect(stored, contains(action));
        expect(stored.contains(WorkspacePinnedAction.search), !pinned);
        expect(a.appBarPins, stored);
      }
      final record = jsonDecode(backend.values[v2Key]! as String) as Map;
      expect(record, isNot(contains('mirrorPending')));
      expect(
        (jsonDecode(backend.values[_key]! as String) as Map)['pins'],
        record['legacyPins'],
      );
    });

    test('a tab that read the older keys keeps what the other saved', () async {
      backend.values[_key] = '["newChat"]';
      // This tab cannot save the migration it read.
      backend.failWrite = v2Key;
      final a = await tab();
      expect(a.hasPersistenceError, isTrue);
      backend.failWrite = null;
      final b = await tab();
      b
        ..setAppBarPinned(WorkspacePinnedAction.contextUsage, false)
        ..setAppBarPinned(servers, true);
      await b.flush();
      await a.retryPersistence();
      expect(a.hasPersistenceError, isFalse);
      expect(a.appBarPins, [WorkspacePinnedAction.newChat, servers]);
      expect((await tab()).appBarPins, a.appBarPins);
    });

    test('a record of a newer version is never written over', () async {
      final a = await tab();
      const newer = '{"v":2,"pins":[]}';
      backend.values[v2Key] = newer;
      a.setAppBarPinned(servers, true);
      await a.flush();
      expect(a.hasPersistenceError, isTrue);
      expect(backend.values[v2Key], newer);
    });
  });
}
