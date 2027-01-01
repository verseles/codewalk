import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/settings/appearance_settings_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppPreferencesController controller(FakeMetadataBackend backend) =>
      AppPreferencesController(store: V2MetadataStore(backend: backend));

  test('display defaults on a phone hide tabs, hint unseen', () async {
    final backend = FakeMetadataBackend();
    final preferences = controller(backend);
    addTearDown(preferences.dispose);
    await preferences.initialize();
    // Tests run as a phone, whose new install starts without tabs.
    expect(preferences.showSessionTabs, isFalse);
    expect(preferences.expandedTools, isFalse);
    expect(preferences.tabsGestureHintDismissed, isFalse);
    // A new install writes only its colors, Classic without the
    // wallpaper's (#553, #705), and its tabs.
    expect(backend.writes, [
      'cw2.schema',
      'cw2.settings.useDynamicColor',
      'cw2.settings.customColorSeed',
      'cw2.settings.showSessionTabs',
    ]);
  });

  test('skipped first-run defaults stay in memory across launches and record '
      'explicit resets (#249)', () async {
    final backend = FakeMetadataBackend();
    final first = controller(backend)..skipFirstRunDefaults = true;
    addTearDown(first.dispose);
    await first.initialize();
    expect(first.useDynamicColor, isFalse);
    expect(first.showSessionTabs, isFalse);
    expect(backend.writes, ['cw2.schema']);

    // Changing one unrelated setting still leaves Classic defaults on launch 2.
    first.setThemeMode(ThemeMode.dark);
    await first.flush();

    final second = controller(backend)..skipFirstRunDefaults = true;
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.themeMode, ThemeMode.dark);
    expect(second.useDynamicColor, isFalse);
    expect(second.showSessionTabs, isFalse);
    expect(second.customColorSeed, isNotNull);

    // An explicit reset records the key so Retry does not undo it.
    second.setLocale(const Locale('de'));
    await second.flush();
    second.setLocale(null);
    await second.flush();
    expect(backend.values[AppPreferencesController.clearedSettingsKey], [
      'cw2.settings.locale',
    ]);
    second.setLocale(const Locale('pt'));
    await second.flush();
    expect(
      backend.values.containsKey(AppPreferencesController.clearedSettingsKey),
      isFalse,
    );

    // A failed cleared-marker write must stay dirty so retryPersistence writes it.
    backend.failWrites.add(AppPreferencesController.clearedSettingsKey);
    second.setLocale(null);
    await second.flush();
    expect(second.hasPersistenceError, isTrue);
    expect(
      backend.values.containsKey(AppPreferencesController.clearedSettingsKey),
      isFalse,
    );
    backend.failWrites.clear();
    await second.retryPersistence();
    expect(second.hasPersistenceError, isFalse);
    expect(backend.values[AppPreferencesController.clearedSettingsKey], [
      'cw2.settings.locale',
    ]);
  });

  test('the display choices survive a reload', () async {
    final backend = FakeMetadataBackend();
    final first = controller(backend);
    addTearDown(first.dispose);
    await first.initialize();
    first.setShowSessionTabs(false);
    first.setExpandedTools(true);
    first.setTabsGestureHintDismissed(true);
    await first.flush();

    final second = controller(backend);
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.showSessionTabs, isFalse);
    expect(second.expandedTools, isTrue);
    expect(second.tabsGestureHintDismissed, isTrue);
  });

  test('the Recent sessions choice is read and kept (#610)', () async {
    final backend = FakeMetadataBackend();
    backend.values['cw2.settings.showRecentSessions'] = false;
    final first = controller(backend);
    addTearDown(first.dispose);
    await first.initialize();
    // A value stored before the section was removed (#534) is honoured.
    expect(first.showRecentSessions, isFalse);
    first.setShowRecentSessions(true);
    await first.flush();
    // On is the default: nothing is stored for it.
    expect(backend.removals, contains('cw2.settings.showRecentSessions'));

    final second = controller(backend);
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.showRecentSessions, isTrue);
    second.setShowRecentSessions(false);
    await second.flush();
    expect(backend.values['cw2.settings.showRecentSessions'], isFalse);
  });

  test('the quota bar choices are kept, the defaults unwritten', () async {
    final backend = FakeMetadataBackend();
    final first = controller(backend);
    addTearDown(first.dispose);
    await first.initialize();
    expect(first.quotaBarBlocks, isTrue);
    expect(first.quotaShowRemaining, isFalse);
    expect(first.quotaRingEveryWindow, isTrue);
    first.setQuotaBarBlocks(false);
    first.setQuotaShowRemaining(true);
    first.setQuotaRingEveryWindow(false);
    await first.flush();
    expect(backend.values['cw2.settings.quotaBarBlocks'], isFalse);
    expect(backend.values['cw2.settings.quotaShowRemaining'], isTrue);
    expect(backend.values['cw2.settings.quotaRingEveryWindow'], isFalse);

    final second = controller(backend);
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.quotaBarBlocks, isFalse);
    expect(second.quotaShowRemaining, isTrue);
    expect(second.quotaRingEveryWindow, isFalse);
    second.setQuotaBarBlocks(true);
    second.setQuotaShowRemaining(false);
    second.setQuotaRingEveryWindow(true);
    await second.flush();
    expect(
      backend.values.keys,
      isNot(contains('cw2.settings.quotaRingEveryWindow')),
    );
    expect(backend.values.keys, isNot(contains('cw2.settings.quotaBarBlocks')));
    expect(
      backend.values.keys,
      isNot(contains('cw2.settings.quotaShowRemaining')),
    );
  });

  testWidgets('Settings > Appearance toggles the tab strip', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final backend = FakeMetadataBackend();
    final graph = createAppDependencies(
      initialLink: Uri(path: '/settings'),
      metadataStore: V2MetadataStore(backend: backend),
    );
    addTearDown(graph.dispose);
    await graph.preferences.initialize();
    graph.preferences.setLocale(const Locale('en'));
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: graph,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('settings_destination_appearance')),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('settings_toggle_session_tabs'));
    await tester.scrollUntilVisible(
      toggle,
      160,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('appearance_settings_list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    // Tests run as a phone, whose new install starts without tabs.
    expect(graph.preferences.showSessionTabs, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(graph.preferences.showSessionTabs, isTrue);
    await graph.preferences.flush();
    expect(backend.values.containsKey('cw2.settings.showSessionTabs'), isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await graph.preferences.flush();
    expect(backend.values['cw2.settings.showSessionTabs'], isFalse);
  });

  testWidgets('Settings > Appearance chooses the quota bars (#664)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final preferences = controller(FakeMetadataBackend());
    addTearDown(preferences.dispose);
    await preferences.initialize();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppPreferencesController>.value(
        value: preferences,
        child: const MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(body: AppearanceSettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings_quota_bar_style')),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Continuous'));
    await tester.pumpAndSettle();
    expect(preferences.quotaBarBlocks, isTrue);
    await tester.tap(find.text('Continuous'));
    await tester.pumpAndSettle();
    expect(preferences.quotaBarBlocks, isFalse);
    await tester.tap(find.text('Blocks'));
    await tester.pumpAndSettle();
    expect(preferences.quotaBarBlocks, isTrue);

    await tester.ensureVisible(find.text('Most used only'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Most used only'));
    await tester.pumpAndSettle();
    expect(preferences.quotaRingEveryWindow, isFalse);
    await tester.tap(find.text('All quotas'));
    await tester.pumpAndSettle();
    expect(preferences.quotaRingEveryWindow, isTrue);

    await tester.ensureVisible(find.text('Remaining'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remaining'));
    await tester.pumpAndSettle();
    expect(preferences.quotaShowRemaining, isTrue);
    await tester.tap(find.text('Used'));
    await tester.pumpAndSettle();
    expect(preferences.quotaShowRemaining, isFalse);
  });

  test(
    'showDeepSeekPricingWindow defaults true, persists only false, ignores malformed (#576)',
    () async {
      final backend = FakeMetadataBackend();
      final first = controller(backend);
      addTearDown(first.dispose);
      await first.initialize();
      expect(first.showDeepSeekPricingWindow, isTrue);
      expect(
        backend.values.containsKey('cw2.settings.showDeepSeekPricingWindow'),
        isFalse,
      );

      first.setShowDeepSeekPricingWindow(false);
      await first.flush();
      expect(backend.values['cw2.settings.showDeepSeekPricingWindow'], isFalse);

      final second = controller(backend);
      addTearDown(second.dispose);
      await second.initialize();
      expect(second.showDeepSeekPricingWindow, isFalse);

      // Re-enabling removes the stored key cleanly.
      second.setShowDeepSeekPricingWindow(true);
      await second.flush();
      expect(
        backend.values.containsKey('cw2.settings.showDeepSeekPricingWindow'),
        isFalse,
      );

      // Malformed stored value keeps the true default.
      backend.values['cw2.settings.showDeepSeekPricingWindow'] = 'not-a-bool';
      final third = controller(backend);
      addTearDown(third.dispose);
      await third.initialize();
      expect(third.showDeepSeekPricingWindow, isTrue);
    },
  );

  test(
    'showLinkFavicons defaults true, persists only false, ignores malformed (#748)',
    () async {
      final backend = FakeMetadataBackend();
      final first = controller(backend);
      addTearDown(first.dispose);
      await first.initialize();
      expect(first.showLinkFavicons, isTrue);
      expect(
        backend.values.containsKey('cw2.settings.showLinkFavicons'),
        isFalse,
      );

      first.setShowLinkFavicons(false);
      await first.flush();
      expect(backend.values['cw2.settings.showLinkFavicons'], isFalse);

      final second = controller(backend);
      addTearDown(second.dispose);
      await second.initialize();
      expect(second.showLinkFavicons, isFalse);

      second.setShowLinkFavicons(true);
      await second.flush();
      expect(
        backend.values.containsKey('cw2.settings.showLinkFavicons'),
        isFalse,
      );

      backend.values['cw2.settings.showLinkFavicons'] = 'not-a-bool';
      final third = controller(backend);
      addTearDown(third.dispose);
      await third.initialize();
      expect(third.showLinkFavicons, isTrue);
    },
  );
}
