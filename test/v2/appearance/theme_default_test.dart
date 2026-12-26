import 'dart:async';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/shortcuts/shortcut_action.dart';
import 'package:codewalk/shared/theme/codewalk_palettes.dart';
import 'package:codewalk/shared/theme/opencode_theme_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

// #553, #705: a new install starts on CodeWalk Classic, without the wallpaper's
// colors; an existing one keeps what it had.
// It also starts with session tabs on a desktop and without them on a phone.

void main() {
  Future<AppPreferencesController> load(FakeMetadataBackend backend) async {
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: backend),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();
    await pumpEventQueue();
    return preferences;
  }

  void expectClassic(AppPreferencesController preferences) {
    expect(preferences.themePreset, isNull);
    expect(
      codeWalkPaletteFor(preferences.customColorSeed),
      CodeWalkPalette.classic,
    );
    expect(preferences.useDynamicColor, isFalse);
  }

  test('a new install starts on Classic, and keeps it', () async {
    final backend = FakeMetadataBackend();
    expectClassic(await load(backend));
    expect(backend.values['cw2.settings.customColorSeed'], 0xFF3A6EA5);
    expect(backend.values['cw2.settings.useDynamicColor'], isFalse);
    expect(backend.values.containsKey('cw2.settings.themePreset'), isFalse);
    // The next run is no longer new, and the saved choice holds.
    backend.writes.clear();
    expectClassic(await load(backend));
    expect(backend.writes, isEmpty);
  });

  test('a first run cut short never ends on wallpaper colors', () async {
    for (final cut in [
      'cw2.settings.useDynamicColor',
      'cw2.settings.customColorSeed',
    ]) {
      final backend = FakeMetadataBackend()
        ..blockedKey = cut
        ..entered = Completer()
        ..release = Completer();
      final first = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(first.dispose);
      final loading = first.initialize();
      await backend.entered!.future;
      await pumpEventQueue();
      final left = {...backend.values};
      if (cut == 'cw2.settings.useDynamicColor') {
        // Nothing but the marker is written until this one is.
        expect(left.keys, [V2MetadataStore.schemaKey]);
      } else {
        expect(left['cw2.settings.useDynamicColor'], isFalse);
        expectClassic(await load(FakeMetadataBackend()..values.addAll(left)));
      }
      backend.release!.complete();
      await loading;
      expectClassic(first);
    }
  });

  test('what a new install chooses later stays', () async {
    final backend = FakeMetadataBackend();
    (await load(backend))
      ..setUseDynamicColor(true)
      ..setThemePreset(OpenCodeThemePreset.nord);
    await pumpEventQueue();
    final next = await load(backend);
    expect(next.useDynamicColor, isTrue);
    expect(next.themePreset, OpenCodeThemePreset.nord);
  });

  test('wallpaper colors chosen during the first load win', () async {
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    addTearDown(preferences.dispose);
    final loading = preferences.initialize();
    preferences
      ..setUseDynamicColor(false)
      ..setUseDynamicColor(true);
    await loading;
    expect(preferences.useDynamicColor, isTrue);
  });

  test('a shortcut saved during the first load does not hold it', () async {
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    addTearDown(preferences.dispose);
    final loading = preferences.initialize();
    // Its save waits for the load, which must not wait for it.
    preferences.setShortcutBinding(ShortcutAction.openSettings, 'a');
    await loading.timeout(const Duration(seconds: 2));
    expectClassic(preferences);
  });

  // Never saved by an existing install, the wallpaper's colors stay on.
  for (final (name, saved, preset, palette, dynamic) in [
    ('nothing saved', <String, Object>{}, null, CodeWalkPalette.classic, true),
    (
      'GitHub',
      <String, Object>{'themePreset': 'github'},
      OpenCodeThemePreset.github,
      CodeWalkPalette.classic,
      true,
    ),
    (
      'another preset',
      <String, Object>{'themePreset': 'dracula', 'useDynamicColor': true},
      OpenCodeThemePreset.dracula,
      CodeWalkPalette.classic,
      true,
    ),
    (
      'an older color',
      <String, Object>{'customColorSeed': 0xFF6750A4, 'useDynamicColor': false},
      null,
      CodeWalkPalette.aurora,
      false,
    ),
    (
      'Classic without the wallpaper',
      <String, Object>{'useDynamicColor': false},
      null,
      CodeWalkPalette.classic,
      false,
    ),
  ]) {
    // A storage that only lost its marker is no new install either.
    for (final marked in [true, if (saved.isNotEmpty) false]) {
      test('an existing install keeps $name, marked $marked', () async {
        final backend = FakeMetadataBackend()
          ..values.addAll({
            if (marked) V2MetadataStore.schemaKey: 1,
            for (final entry in saved.entries)
              'cw2.settings.${entry.key}': entry.value,
          });
        for (var run = 0; run < 2; run++) {
          final preferences = await load(backend);
          expect(preferences.themePreset, preset);
          expect(codeWalkPaletteFor(preferences.customColorSeed), palette);
          expect(preferences.useDynamicColor, dynamic);
          expect(preferences.showSessionTabs, isTrue);
        }
        expect(
          backend.writes.where((key) => key.startsWith('cw2.settings.')),
          isEmpty,
        );
      });
    }
  }

  group('session tabs on a new install', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      test('${platform.name} starts without them, and keeps it', () async {
        debugDefaultTargetPlatformOverride = platform;
        final backend = FakeMetadataBackend();
        expect((await load(backend)).showSessionTabs, isFalse);
        expect(backend.values['cw2.settings.showSessionTabs'], isFalse);
        expect((await load(backend)).showSessionTabs, isFalse);
      });
    }

    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      test('${platform.name} starts with them', () async {
        debugDefaultTargetPlatformOverride = platform;
        final backend = FakeMetadataBackend();
        expect((await load(backend)).showSessionTabs, isTrue);
        expect(
          backend.values.containsKey('cw2.settings.showSessionTabs'),
          isFalse,
        );
      });
    }

    test('a phone that turns them on keeps them on', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final backend = FakeMetadataBackend();
      (await load(backend)).setShowSessionTabs(true);
      await pumpEventQueue();
      expect((await load(backend)).showSessionTabs, isTrue);
    });

    test('a choice made during the first load wins', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final preferences = AppPreferencesController(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      );
      addTearDown(preferences.dispose);
      final loading = preferences.initialize();
      preferences
        ..setShowSessionTabs(false)
        ..setShowSessionTabs(true);
      await loading;
      expect(preferences.showSessionTabs, isTrue);
    });

    test('an existing phone install keeps its tabs', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final backend = FakeMetadataBackend()
        ..values[V2MetadataStore.schemaKey] = 1;
      expect((await load(backend)).showSessionTabs, isTrue);
    });
  });
}
