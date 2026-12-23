import 'dart:convert';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/app_keyboard_shortcuts.dart';
import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/hosts/hosts_page.dart';
import 'package:codewalk/features/settings/shortcuts_settings_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/shortcuts/shortcut_action.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';

void main() {
  void settingsTest(
    String name,
    Future<void> Function(WidgetTester) body, {
    TargetPlatform platform = TargetPlatform.linux,
  }) => testWidgets(name, body, variant: TargetPlatformVariant.only(platform));

  Future<AppDependencies> mount(
    WidgetTester tester, {
    double width = 390,
    String route = '/settings',
    Locale locale = const Locale('en'),
    V2MetadataStore? metadataStore,
    EndpointProfileRepository? profiles,
    EndpointProber? prober,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final graph = createAppDependencies(
      initialLink: Uri(path: route),
      metadataStore: metadataStore,
      profileRepository: profiles,
      endpointProber: prober,
    );
    await graph.preferences.initialize();
    graph.preferences.setLocale(locale);
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: graph,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    await tester.pumpAndSettle();
    return graph;
  }

  Future<void> chord(WidgetTester tester, LogicalKeyboardKey trigger) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(trigger);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String section) async {
    final row = find.byKey(ValueKey('settings_destination_$section'));
    await tester.scrollUntilVisible(
      row,
      120,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings_destinations')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  settingsTest('iOS has Voice input for its send words alone (#669)', (
    tester,
  ) async {
    final graph = await mount(tester);
    final l10n = graph.localizations.current;
    await tester.enterText(
      find.byKey(const ValueKey('settings_navigation_search')),
      l10n.voiceSendWordsTitle,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.voiceSendWordsDescription), findsOneWidget);
    expect(find.text(l10n.settingsNavigationNoResults), findsNothing);
    await select(tester, 'voiceInput');
    expect(find.byKey(const ValueKey('voice-send-words')), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);

    graph.router.go('/sessions');
    await tester.pumpAndSettle();
    graph.router.go('/settings?section=voiceInput');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('voice-send-words')), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  for (final (locale, width, scale) in [
    ('en', 390.0, 1.0),
    ('ar', 390.0, 2.0),
    ('ur', 1280.0, 2.0),
  ]) {
    settingsTest(
      'Settings filter target reveals only the server search: $locale/$width/$scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(tester.view.resetViewInsets);
        final graph = await mount(
          tester,
          width: width,
          locale: Locale(locale),
          profiles: MemoryProfiles(),
          prober: FakeProber(),
          metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
        );
        final query = graph.localizations.current.serversSearchActiveHint;
        await tester.enterText(
          find.byKey(const ValueKey('settings_navigation_search')),
          query,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings_destination_servers')),
        );
        await tester.pumpAndSettle();
        expect(
          GoRouterState.of(tester.element(find.byType(HostsPage))).uri.path,
          '/hosts',
        );
        TextField search() => tester.widget<TextField>(
          find.byKey(const ValueKey('hosts-search')),
        );
        expect(search().controller!.text, isEmpty);
        expect(search().focusNode!.hasFocus, isTrue);
        expect(
          find.byKey(const ValueKey('hosts-search-highlight')),
          findsOneWidget,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
        await tester.pumpAndSettle();
        final field = tester.getRect(
          find.byKey(const ValueKey('hosts-search')),
        );
        expect(field.bottom, lessThanOrEqualTo(580));
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 2));
        expect(
          find.byKey(const ValueKey('hosts-search-highlight')),
          findsNothing,
        );
        expect(search().focusNode!.hasFocus, isTrue);
        tester.view.resetViewInsets();
        graph.router.pop();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('settings_navigation_search')),
              )
              .controller!
              .text,
          query,
        );
        graph.router.go('/hosts', extra: 'unknown-target');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('hosts-search-highlight')),
          findsNothing,
        );
        expect(search().focusNode!.hasFocus, isFalse);
        graph.router.go('/hosts?focus=selection-filter');
        await tester.pumpAndSettle();
        expect(
          graph.router.routeInformationProvider.value.uri.toString(),
          '/unsupported',
        );
      },
    );
  }

  for (final width in [390.0, 1280.0]) {
    settingsTest('one bar holds the back button and the title, $width (#551)', (
      tester,
    ) async {
      await mount(tester, width: width);
      Finder title(String text) => find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.key == const ValueKey('settings_title') &&
            widget.data == text,
      );
      expect(title('Settings'), findsOneWidget);
      // The list does not say Settings again.
      expect(find.text('Settings'), findsOneWidget);
      if (width > 840) {
        // A wide window titles its open section once, above it.
        expect(
          find.byKey(const ValueKey('settings_section_title')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('workspace-back')), findsOneWidget);
        return;
      }
      for (final (section, name) in [
        ('appearance', 'Appearance'),
        ('behavior', 'Behavior'),
        ('about', 'About'),
      ]) {
        await select(tester, section);
        // Narrow: the bar names the section and goes back to the list, its
        // only back button; nothing below repeats either.
        expect(title(name), findsOneWidget);
        expect(find.text('Settings'), findsNothing);
        expect(find.byKey(const ValueKey('workspace-back')), findsNothing);
        expect(find.byType(BackButton), findsNothing);
        expect(
          find.byKey(const ValueKey('settings_detail_back')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(ListView).last,
            matching: find.text(name),
          ),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('settings_detail_back')));
        await tester.pumpAndSettle();
        expect(title('Settings'), findsOneWidget);
      }
    });
  }

  for (final (width, platform) in [
    (390.0, TargetPlatform.android),
    (390.0, TargetPlatform.linux),
    (1280.0, TargetPlatform.linux),
  ]) {
    settingsTest(
      'Settings and Servers keep one bar per frame at $width/$platform (#556)',
      (tester) async {
        final graph = await mount(tester, width: width);
        await tester.enterText(
          find.byKey(const ValueKey('settings_navigation_search')),
          'server',
        );
        await tester.pumpAndSettle();

        void expectOneBar() {
          expect(find.byType(AppBar), findsOneWidget);
          expect(find.byKey(const ValueKey('workspace-back')), findsOneWidget);
          expect(
            find.byKey(const ValueKey('settings_detail_back')),
            findsNothing,
          );
        }

        await tester.tap(
          find.byKey(const ValueKey('settings_destination_servers')),
        );
        await tester.pump();
        final hostsRoute = ModalRoute.of(
          tester.element(find.byType(HostsPage)),
        );
        expect(hostsRoute?.transitionDuration, Duration.zero);
        expect(hostsRoute?.animation?.status, AnimationStatus.completed);
        expectOneBar();
        await tester.pump(const Duration(milliseconds: 120));
        expectOneBar();
        await tester.pumpAndSettle();
        expect(find.byType(HostsPage), findsOneWidget);
        expectOneBar();

        graph.router.pop();
        await tester.pump();
        expectOneBar();
        await tester.pump(const Duration(milliseconds: 120));
        expectOneBar();
        await tester.pumpAndSettle();
        expectOneBar();
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('settings_navigation_search')),
              )
              .controller!
              .text,
          'server',
        );
      },
      platform: platform,
    );
  }

  settingsTest(
    'compact search/detail/back preserves the query and actual controls',
    (tester) async {
      await mount(tester);
      await tester.enterText(
        find.byKey(const ValueKey('settings_navigation_search')),
        'appearance',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_destination_servers')),
        findsNothing,
      );
      await select(tester, 'appearance');
      expect(
        find.byKey(const ValueKey('settings_toggle_amoled_dark')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('settings_detail_back')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('settings_navigation_search')),
            )
            .controller!
            .text,
        'appearance',
      );
      expect(
        find.byKey(const ValueKey('settings_destination_appearance')),
        findsOneWidget,
      );
    },
  );

  settingsTest('searching for the quota bars finds Appearance (#664)', (
    tester,
  ) async {
    await mount(tester);
    await tester.enterText(
      find.byKey(const ValueKey('settings_navigation_search')),
      'quota bars',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings_destination_appearance')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_destination_servers')),
      findsNothing,
    );
  });

  settingsTest(
    'wide filtering keeps detail; shrinking preserves selection and back',
    (tester) async {
      await mount(tester, width: 1280);
      expect(
        find.byKey(const ValueKey('settings_toggle_amoled_dark')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('settings_navigation_search')),
        'unmatched',
      );
      await tester.pumpAndSettle();
      expect(find.text('No settings found'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings_toggle_amoled_dark')),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_detail_back')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('settings_detail_back')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('settings_navigation_search')),
            )
            .controller!
            .text,
        'unmatched',
      );
    },
  );

  settingsTest('system Back and scoped Escape return detail to the list', (
    tester,
  ) async {
    await mount(tester);
    await select(tester, 'appearance');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings_navigation_search')),
      findsOneWidget,
    );
    await select(tester, 'appearance');
    await tester.tap(find.byKey(const ValueKey('settings_detail_back')));
    await tester.pumpAndSettle();
    await select(tester, 'shortcuts');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings_navigation_search')),
      findsOneWidget,
    );
  });

  settingsTest(
    'native mobile discovers shortcuts after input; Web exposes them immediately',
    (tester) async {
      final graph = await mount(tester);
      expect(
        find.byKey(const ValueKey('settings_destination_shortcuts')),
        kIsWeb ? findsOneWidget : findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pumpAndSettle();
      expect(graph.preferences.hasPhysicalKeyboard, isTrue);
      expect(
        find.byKey(const ValueKey('settings_destination_shortcuts')),
        findsOneWidget,
      );
    },
    platform: TargetPlatform.android,
  );

  settingsTest(
    'actual bootstrap routes available shortcuts and leaves unavailable actions alone',
    (tester) async {
      final graph = await mount(tester, route: '/hosts');
      await chord(tester, LogicalKeyboardKey.keyN);
      expect(graph.router.state.uri.path, '/hosts');
      await chord(tester, LogicalKeyboardKey.comma);
      expect(graph.router.state.uri.path, '/settings');
    },
  );

  settingsTest('root modal priority blocks background navigation', (
    tester,
  ) async {
    final graph = await mount(tester, route: '/hosts');
    final dialog = showDialog<void>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => const AlertDialog(content: Text('Modal owns focus')),
    );
    await tester.pumpAndSettle();
    await chord(tester, LogicalKeyboardKey.comma);
    expect(graph.router.state.uri.path, '/hosts');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await dialog;
  });

  settingsTest('editable input owns unmodified and composing shortcuts', (
    tester,
  ) async {
    final p = AppPreferencesController();
    final controller = TextEditingController(text: 'draft');
    addTearDown(p.dispose);
    addTearDown(controller.dispose);
    var count = 0;
    p.setShortcutBinding(ShortcutAction.openSettings, 'a');
    Widget harness() => MaterialApp(
      home: AppKeyboardShortcuts(
        preferences: p,
        openSettings: () => count++,
        child: Scaffold(body: TextField(controller: controller)),
      ),
    );
    await tester.pumpWidget(harness());
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    expect(count, 0);
    controller.value = const TextEditingValue(
      text: 'compose',
      composing: TextRange(start: 0, end: 7),
    );
    p.setShortcutBinding(ShortcutAction.openSettings, 'mod+,');
    await tester.pumpWidget(harness());
    await chord(tester, LogicalKeyboardKey.comma);
    await tester.pump();
    expect(controller.text, 'compose');
    expect(count, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  settingsTest(
    'capture consumes the chord, rejects conflict and saves an explicit choice',
    (tester) async {
      final graph = await mount(tester);
      await select(tester, 'shortcuts');
      await tester.enterText(
        find.byKey(const ValueKey('settings_shortcuts_search')),
        'Ctrl+,',
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('shortcut_edit_open_settings')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('shortcut_edit_open_settings')),
      );
      await tester.pumpAndSettle();
      await chord(tester, LogicalKeyboardKey.keyN);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('shortcut_capture_apply')),
            )
            .onPressed,
        isNull,
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('shortcut_capture_apply')));
      await tester.pumpAndSettle();
      expect(
        graph.preferences.shortcutBindingFor(ShortcutAction.openSettings),
        'alt+x',
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('settings_shortcuts_search')),
        findsOneWidget,
      );
    },
  );

  settingsTest('inactive imported conflict can be repaired individually', (
    tester,
  ) async {
    final backend = FakeMetadataBackend()
      ..values.addAll({
        'cw2.schema': 1,
        'cw2.settings.shortcuts': jsonEncode({'close_app': 'mod+,'}),
      });
    final graph = await mount(
      tester,
      metadataStore: V2MetadataStore(backend: backend),
    );
    expect(
      graph.preferences.shortcutConflict(ShortcutAction.openSettings, 'mod+,'),
      ShortcutAction.closeApp,
    );
    await select(tester, 'shortcuts');
    await tester.enterText(
      find.byKey(const ValueKey('settings_shortcuts_search')),
      'close tab/application',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('This action is unavailable in this version.'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('shortcut_unassign_close_app')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('shortcut_unassign_close_app')),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('shortcut_unassign_close_app')));
    await graph.preferences.flush();
    await tester.pumpAndSettle();
    expect(
      graph.preferences.shortcutConflict(ShortcutAction.openSettings, 'mod+,'),
      isNull,
    );
    graph.router.go('/hosts');
    await tester.pumpAndSettle();
    await chord(tester, LogicalKeyboardKey.comma);
    expect(graph.router.state.uri.path, '/settings');
  });

  settingsTest('bare Escape is captured without dismissing its editor', (
    tester,
  ) async {
    final graph = await mount(tester);
    graph.preferences.setShortcutBinding(ShortcutAction.escape, 'ctrl+shift+x');
    await select(tester, 'shortcuts');
    await tester.enterText(
      find.byKey(const ValueKey('settings_shortcuts_search')),
      'Ctrl+Shift+X',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('shortcut_edit_escape')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shortcut_edit_escape')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('shortcut_capture_apply')),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('shortcut_capture_apply')));
    await tester.pumpAndSettle();
    expect(
      graph.preferences.shortcutBindingFor(ShortcutAction.escape),
      'escape',
    );
  });

  settingsTest(
    'resizing during capture preserves detail state and applies the choice',
    (tester) async {
      final graph = await mount(tester, width: 1280);
      await select(tester, 'shortcuts');
      await tester.enterText(
        find.byKey(const ValueKey('settings_shortcuts_search')),
        'Ctrl+,',
      );
      await tester.pumpAndSettle();
      final list = find
          .descendant(
            of: find.byType(ShortcutsSettingsPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('shortcut_edit_open_settings')),
        120,
        scrollable: list,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('shortcut_edit_open_settings')),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shortcut_capture_apply')));
      await tester.pumpAndSettle();
      expect(
        graph.preferences.shortcutBindingFor(ShortcutAction.openSettings),
        'alt+x',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('settings_shortcuts_search')),
            )
            .controller!
            .text,
        'Ctrl+,',
      );
    },
  );

  for (final width in [320.0, 839.0, 840.0, 1280.0]) {
    settingsTest('RTL and enlarged text remain usable at $width', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await mount(tester, width: width, locale: const Locale('ar'));
      expect(
        Directionality.of(tester.element(find.byType(Scaffold).first)),
        TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      await select(tester, 'appearance');
      expect(tester.takeException(), isNull);
    });
  }

  settingsTest('one held chord invokes once; key repeat stays ignored', (
    tester,
  ) async {
    final p = AppPreferencesController();
    addTearDown(p.dispose);
    var count = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AppKeyboardShortcuts(
          preferences: p,
          openSettings: () => count++,
          child: const Scaffold(body: Text('Idle')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(count, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
