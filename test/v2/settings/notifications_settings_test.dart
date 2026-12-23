import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/attention/attention.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../attention/attention_fakes.dart';
import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';

void main() {
  Future<AppDependencies> mount(
    WidgetTester tester, {
    FakeNoticePort? port,
    V2MetadataStore? store,
    double width = 390,
    Locale locale = const Locale('en'),
    double scale = 1,
    String route = '/settings?section=notifications',
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final graph = createAppDependencies(
      initialLink: Uri.parse(route),
      metadataStore: store ?? V2MetadataStore(backend: FakeMetadataBackend()),
      profileRepository: MemoryProfiles(),
      endpointProber: FakeProber(),
      attentionNotices: port,
    );
    await graph.preferences.initialize();
    graph.preferences.setLocale(locale);
    await graph.attention?.start();
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: graph,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    await tester.pumpAndSettle();
    return graph;
  }

  const permission = ValueKey('settings_attention_permission');
  const action = ValueKey('settings_attention_action');

  testWidgets('without notifications the section is not there', (tester) async {
    await mount(tester);
    expect(
      find.byKey(const ValueKey('settings_destinations')),
      findsOneWidget,
      reason: 'a link to it opens the list',
    );
    expect(
      find.byKey(const ValueKey('settings_destination_notifications')),
      findsNothing,
    );
  });

  testWidgets('the search finds it by its kinds', (tester) async {
    await mount(tester, port: FakeNoticePort(), route: '/settings');
    await tester.enterText(
      find.byKey(const ValueKey('settings_navigation_search')),
      'approval requests',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('settings_destination_notifications')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('notifications_settings_list')),
      findsOneWidget,
    );
    expect(find.byKey(permission), findsNothing);
    expect(find.textContaining('also minimized'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings_attention_sounds')),
      findsNothing,
    );
  });

  testWidgets('each kind keeps its own choice', (tester) async {
    final store = V2MetadataStore(backend: FakeMetadataBackend());
    final graph = await mount(tester, port: FakeNoticePort(), store: store);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('settings_attention_question')),
        matching: find.text('Off'),
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('settings_attention_finished')),
        matching: find.text('Silent'),
      ),
    );
    final hide = find.byKey(const ValueKey('settings_attention_hide_content'));
    await tester.ensureVisible(hide);
    await tester.tap(hide);
    await tester.pumpAndSettle();
    await graph.preferences.flush();
    final again = createAppDependencies(metadataStore: store).preferences;
    await again.initialize();
    expect(
      {
        for (final kind in AttentionKind.values)
          kind: again.attentionMode(kind),
      },
      {
        AttentionKind.approval: AttentionMode.sound,
        AttentionKind.question: AttentionMode.off,
        AttentionKind.failed: AttentionMode.sound,
        AttentionKind.finished: AttentionMode.silent,
      },
    );
    expect(again.attentionHideContent, isTrue);
  });

  testWidgets('Android asks, then sends a refusal to its settings', (
    tester,
  ) async {
    final port = FakeNoticePort(
      surface: AttentionSurface.android,
      state: AttentionPermission.askable,
    )..answer = AttentionPermission.denied;
    await mount(tester, port: port);
    expect(find.textContaining('needs your permission'), findsOneWidget);
    await tester.tap(find.byKey(action));
    await tester.pumpAndSettle();
    expect(port.asked, 1);
    expect(find.textContaining('system settings block'), findsOneWidget);
    await tester.tap(find.byKey(action));
    await tester.pumpAndSettle();
    expect(port.settingsOpened, 1);
    // Allowed there meanwhile: the way back reads it again.
    port.state = AttentionPermission.granted;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byKey(permission), findsNothing);
    final sounds = find.byKey(const ValueKey('settings_attention_sounds'));
    await tester.ensureVisible(sounds);
    await tester.tap(sounds);
    await tester.pumpAndSettle();
    expect(port.settingsOpened, 2);
    // It promises no time after the app is left.
    final limits = tester.widget<Text>(
      find.byKey(const ValueKey('settings_attention_limits')),
    );
    expect(limits.data, contains('only while CodeWalk is open'));
    expect(limits.data, isNot(matches(RegExp(r'\d'))));
  });

  testWidgets('a browser says how to allow, a phone\'s that it cannot', (
    tester,
  ) async {
    await mount(
      tester,
      port: FakeNoticePort(
        surface: AttentionSurface.browser,
        state: AttentionPermission.denied,
      ),
    );
    expect(find.textContaining('This browser blocks'), findsOneWidget);
    expect(find.byKey(action), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    await mount(
      tester,
      port: FakeNoticePort(
        surface: AttentionSurface.phoneBrowser,
        state: AttentionPermission.unavailable,
      ),
    );
    expect(find.textContaining('browser on a phone'), findsOneWidget);
    expect(find.byType(SegmentedButton<AttentionMode>), findsNothing);
  });

  for (final (language, width, scale) in [
    ('ar', 390.0, 2.0),
    ('de', 390.0, 2.0),
    ('ur', 1280.0, 2.0),
    ('en', 1280.0, 1.0),
  ]) {
    testWidgets('it fits: $language, $width, $scale', (tester) async {
      await mount(
        tester,
        port: FakeNoticePort(
          surface: AttentionSurface.android,
          state: AttentionPermission.askable,
        ),
        locale: Locale(language),
        width: width,
        scale: scale,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(permission), findsOneWidget);
    });
  }

  testWidgets('a tapped notification opens its conversation', (tester) async {
    final port = FakeNoticePort();
    final graph = await mount(tester, port: port, route: '/settings');
    port.tap(
      const AttentionNotice(
        id: 'id',
        kind: AttentionKind.finished,
        title: '',
        body: '',
        route: '/s/server/ses_1',
      ),
    );
    await tester.pumpAndSettle();
    expect(graph.router.state.uri.path, '/s/server/ses_1');
  });
}
