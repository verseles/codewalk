import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

// #667: the car and voice mode's own page, with a row in Settings (#704).
void main() {
  late AppDependencies app;

  Future<void> open(
    WidgetTester tester, {
    required String route,
    double width = 390,
  }) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app = createAppDependencies(
      metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    await app.preferences.initialize();
    app.preferences.setLocale(const Locale('en'));
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: app,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    await tester.pumpAndSettle();
    app.router.go(route);
    await tester.pumpAndSettle();
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  }

  void settingsTest(
    String name,
    Future<void> Function(WidgetTester) body, [
    TargetPlatform platform = TargetPlatform.android,
  ]) => testWidgets(name, body, variant: TargetPlatformVariant.only(platform));

  Finder key(String name) => find.byKey(ValueKey(name));

  settingsTest('its row in Settings opens it, and Back returns there', (
    tester,
  ) async {
    await open(tester, route: '/settings');
    final row = key('settings_destination_voiceMode');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(key('voice-mode-settings'), findsOneWidget);
    expect(find.text('Car mode'), findsOneWidget);
    await tester.tap(key('settings_detail_back'));
    await tester.pumpAndSettle();
    expect(key('settings_destinations'), findsOneWidget);
    expect(tester.widget<ListTile>(row).focusNode!.hasFocus, isTrue);
    await tester.tap(key('settings_destination_behavior'));
    await tester.pumpAndSettle();
    expect(find.text('Car mode'), findsNothing);
  });

  settingsTest('a computer calls it Voice mode, and the search finds it', (
    tester,
  ) async {
    await open(tester, route: '/settings');
    await tester.enterText(key('settings_navigation_search'), 'voice mode');
    await tester.pumpAndSettle();
    expect(key('settings_destination_voiceMode'), findsOneWidget);
    expect(key('settings_destination_behavior'), findsNothing);
    expect(find.text('Experience'), findsOneWidget);
    expect(find.text('No settings found'), findsNothing);
    expect(key('settings_destination_appearance'), findsNothing);
    app.router.go('/sessions');
    await tester.pumpAndSettle();
    app.router.go('/settings?section=voiceMode');
    await tester.pumpAndSettle();
    expect(find.text('Voice mode'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(key('voice-mode-always-show')).value,
      isFalse,
    );
  }, TargetPlatform.linux);

  settingsTest('a wide window marks its row alone', (tester) async {
    await open(tester, route: '/settings?section=voiceMode', width: 1200);
    bool selected(String name) =>
        tester.widget<ListTile>(key('settings_destination_$name')).selected;
    expect(selected('voiceMode'), isTrue);
    expect(selected('behavior'), isFalse);
  }, TargetPlatform.linux);

  settingsTest('each choice is kept, and the text grows while it is on', (
    tester,
  ) async {
    await open(tester, route: '/settings?section=voiceMode');
    final voice = app.voiceMode!;
    double scale() => ChatAppearance.maybeOf(
      tester.element(key('voice-mode-settings')),
    )!.conversationTextScale;
    final normal = scale();
    voice.setActive(true);
    await tester.pumpAndSettle();
    expect(scale(), closeTo(normal * 1.3, 0.001));
    app.preferences.setConversationTextScale(1.6);
    voice.update(voice.settings.copyWith(textScale: 1.6));
    await tester.pumpAndSettle();
    expect(scale(), 2);
    expect(find.text('Text size in this mode: 160%'), findsOneWidget);
    await tester.tap(key('voice-mode-sounds'));
    await tester.tap(key('voice-mode-read'));
    await tester.tap(key('voice-mode-large-mic'));
    await tester.tap(key('voice-mode-always-show'));
    await tester.pumpAndSettle();
    expect(voice.settings.sounds, isFalse);
    expect(voice.settings.readAnswers, isFalse);
    expect(voice.settings.largeMic, isFalse);
    expect(voice.settings.alwaysShow, isFalse);
    await tester.tap(key('voice-mode-enabled'));
    await tester.pumpAndSettle();
    expect(voice.active, isFalse);
    expect(voice.shown, isFalse);
    expect(
      tester.widget<SwitchListTile>(key('voice-mode-sounds')).onChanged,
      isNull,
    );
  });

  settingsTest('says where the text goes, and that nothing is read', (
    tester,
  ) async {
    await open(tester, route: '/settings?section=voiceMode');
    expect(find.textContaining('goes to Microsoft'), findsOneWidget);
    final reader = app.readAloud!;
    await reader.update(reader.settings.copyWith(enabled: false));
    await tester.pumpAndSettle();
    expect(find.textContaining('nothing will be read'), findsOneWidget);
    await tester.tap(key('voice-mode-service'));
    await tester.pumpAndSettle();
    expect(key('voice-mode-settings'), findsNothing);
    expect(key('read_aloud_privacy'), findsOneWidget);
  });

  settingsTest('the send words open at their own tab', (tester) async {
    await open(tester, route: '/settings?section=voiceMode');
    expect(find.text('None yet'), findsOneWidget);
    await tester.tap(key('voice-mode-send-words'));
    await tester.pumpAndSettle();
    expect(key('voice-send-words'), findsOneWidget);
  });
}
