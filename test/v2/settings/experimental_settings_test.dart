import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/settings/experimental_settings_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'fileWrites defaults ON (absent when on) and fileAutosave defaults OFF',
    () async {
      final backend = FakeMetadataBackend();
      final prefs = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      await prefs.initialize();
      expect(prefs.fileWrites, isTrue);
      expect(prefs.fileAutosave, isFalse);
      expect(backend.values.containsKey('cw2.settings.fileWrites'), isFalse);
      expect(backend.values.containsKey('cw2.settings.fileAutosave'), isFalse);

      prefs.setFileWrites(false);
      prefs.setFileAutosave(true);
      await prefs.flush();
      expect(backend.values['cw2.settings.fileWrites'], isFalse);
      expect(backend.values['cw2.settings.fileAutosave'], isTrue);

      final reloaded = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      await reloaded.initialize();
      expect(reloaded.fileWrites, isFalse);
      expect(reloaded.fileAutosave, isTrue);

      reloaded.setFileWrites(true);
      reloaded.setFileAutosave(false);
      await reloaded.flush();
      expect(backend.values.containsKey('cw2.settings.fileWrites'), isFalse);
      expect(backend.values.containsKey('cw2.settings.fileAutosave'), isFalse);

      prefs.dispose();
      reloaded.dispose();
    },
  );

  testWidgets(
    'Settings > Experimental toggle defaults ON with symlink/TOCTOU warning and is searchable',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final backend = FakeMetadataBackend();
      final graph = createAppDependencies(
        initialLink: Uri(path: '/settings'),
        metadataStore: V2MetadataStore(backend: backend),
      );
      addTearDown(graph.dispose);
      await graph.preferences.initialize();

      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: graph));
      await tester.pumpAndSettle();

      // Searching "File writes" reveals Experimental without moving top items.
      await tester.enterText(
        find.byKey(const ValueKey('settings_navigation_search')),
        'File writes',
      );
      await tester.pumpAndSettle();
      final dest = find.byKey(
        const ValueKey('settings_destination_experimental'),
      );
      expect(dest, findsOneWidget);
      await tester.tap(dest);
      await tester.pumpAndSettle();

      expect(find.byType(ExperimentalSettingsPage), findsOneWidget);
      final toggleFinder = find.byKey(
        const ValueKey('settings_toggle_file_writes'),
      );
      expect(toggleFinder, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggleFinder).value, isTrue);
      final l = V2LocalizationsEn();
      expect(
        find.text(l.settingsExperimentalFileWritesWarning),
        findsOneWidget,
      );

      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      expect(graph.preferences.fileWrites, isFalse);
      await graph.preferences.flush();
      expect(backend.values['cw2.settings.fileWrites'], isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
