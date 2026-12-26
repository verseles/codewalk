import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/workspace_chrome.dart';
import 'package:codewalk/features/sessions/composer_input.dart';
import 'package:codewalk/features/sessions/session_composer_controls.dart';
import 'package:codewalk/features/sessions/session_deepseek_window.dart';
import 'package:codewalk/features/sessions/session_deepseek_window_label.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/settings/appearance_settings_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/theme/app_surface_tokens.dart';
import 'package:codewalk/shared/theme/app_theme.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:codewalk/shared/theme/contrast_color.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final _deepSeek = ModelEntry(
  id: 'deepseek-v4.1-flash',
  providerId: 'deepseek',
  label: 'DeepSeek V4.1 Flash',
  variants: const ['low', 'high'],
);

/// The same model through a provider that sets its own prices (#671).
final _routed = ModelEntry(
  id: 'deepseek-v4.1-flash',
  providerId: 'opencode-go',
  label: 'DeepSeek V4.1 Flash',
  variants: const ['low', 'high'],
);

final _other = ModelEntry(
  id: 'claude-opus',
  providerId: 'anthropic',
  label: 'Claude Opus',
  variants: const ['high'],
);

final _build = CatalogEntry(
  id: 'build',
  kind: const OpenValue.known(CatalogKind.agent),
  label: 'Build',
);

Widget _app({
  required Widget child,
  ThemeData? theme,
  bool showDeepSeekPricingWindow = true,
  bool ticking = true,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  AppPreferencesController? preferences,
}) {
  Widget app = MaterialApp(
    theme:
        theme ??
        AppTheme.lightFrom(
          ColorScheme.fromSeed(seedColor: const Color(0xFF3A6EA5)),
        ),
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    locale: locale,
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: TickerMode(
        enabled: ticking,
        child: ChatAppearance(
          mathRendering: true,
          conversationTextScale: 1,
          showDeepSeekPricingWindow: showDeepSeekPricingWindow,
          child: inner ?? const SizedBox.shrink(),
        ),
      ),
    ),
    home: child,
  );
  if (preferences != null) {
    app = ChangeNotifierProvider<AppPreferencesController>.value(
      value: preferences,
      child: app,
    );
  }
  return app;
}

Future<SessionLiveController> _controller(
  CatalogRig rig,
  SessionSelectionState state, {
  String id = 'one',
  String? parent,
}) async {
  final dir = LiveDirectory();
  final summary = CatalogSource(profile('a')).row(id, parent: parent);
  final ref = summary.info.ref;
  final controller = SessionLiveController(
    hosts: rig.hosts,
    profile: profile('a'),
    summary: summary,
    directory: dir,
  );
  final opening = controller.start();
  final handle = dir.grant(ref)
    ..selectionAvailable = true
    ..selectionState = state;
  await opening;
  handle.emit(
    SessionLiveView(
      session: ref,
      phase: SessionLivePhase.live,
      state: liveState(ref),
    ),
  );
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'DeepSeekWindowLabel flips across UTC boundary, pauses when hidden/backgrounded, and recomputes on resume (#576)',
    (tester) async {
      // 30 seconds before Monday 01:00 UTC peak start.
      var now = DateTime.utc(2026, 12, 7, 0, 59, 30);
      final active = ValueNotifier(true);
      final ticking = ValueNotifier(true);
      addTearDown(active.dispose);
      addTearDown(ticking.dispose);

      await tester.pumpWidget(
        _app(
          child: ValueListenableBuilder<bool>(
            valueListenable: ticking,
            builder: (context, isTicking, _) => TickerMode(
              enabled: isTicking,
              child: ValueListenableBuilder<bool>(
                valueListenable: active,
                builder: (context, isActive, _) => Scaffold(
                  body: DeepSeekWindowLabel(active: isActive, clock: () => now),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text(deepSeekOffPeakLabel), findsOneWidget);
      expect(find.text(deepSeekPeakLabel), findsNothing);

      // Advance fake clock past the boundary and pump the timer.
      now = DateTime.utc(2026, 12, 7, 1, 0, 1);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text(deepSeekPeakLabel), findsOneWidget);

      // Pause lifecycle: timer cancels, clock jumps to off-peak without timer firing.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = DateTime.utc(2026, 12, 7, 4, 0, 5);
      await tester.pump(const Duration(hours: 4));
      expect(find.text(deepSeekPeakLabel), findsOneWidget);

      // Resume recomputes immediately from clock.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text(deepSeekOffPeakLabel), findsOneWidget);

      // Deactivating (collapsed composer) cancels pending timers cleanly:
      // crossing 06:00 UTC peak start does not fire while active == false.
      active.value = false;
      await tester.pump();
      now = DateTime.utc(2026, 12, 7, 6, 0, 5);
      await tester.pump(const Duration(hours: 3));
      expect(find.text(deepSeekOffPeakLabel), findsOneWidget);

      // Re-activating recomputes immediately; disabling TickerMode cancels timer.
      ticking.value = false;
      active.value = true;
      await tester.pump();
      expect(find.text(deepSeekPeakLabel), findsOneWidget);
      now = DateTime.utc(2026, 12, 7, 10, 0, 5);
      await tester.pump(const Duration(hours: 5));
      expect(find.text(deepSeekPeakLabel), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'DeepSeekWindowLabel colors meet >=4.5:1 contrast on composerSurface in light and dark themes (#576)',
    (tester) async {
      final light = AppTheme.lightFrom(
        ColorScheme.fromSeed(seedColor: const Color(0xFF3A6EA5)),
      );
      final dark = AppTheme.darkFrom(
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF3A6EA5),
          brightness: Brightness.dark,
        ),
      );
      for (final (name, theme) in [('light', light), ('dark', dark)]) {
        for (final (label, instant) in [
          ('off-peak', DateTime.utc(2026, 12, 7, 12, 0)),
          ('peak', DateTime.utc(2026, 12, 7, 2, 0)),
        ]) {
          await tester.pumpWidget(
            _app(
              theme: theme,
              child: Scaffold(
                body: DeepSeekWindowLabel(active: true, clock: () => instant),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final text = tester.widget<Text>(
            find.byKey(const ValueKey('composer-deepseek-pricing')),
          );
          final color = text.style!.color!;
          final ratio = contrastRatio(
            color,
            theme.surfaceTokens.composerSurface,
          );
          expect(
            ratio,
            greaterThanOrEqualTo(4.5),
            reason: '$name $label contrast=$ratio',
          );
          // A picker row is colored for its own surface: the sheet's or the
          // dialog's (#671).
          for (final surface in [
            theme.colorScheme.surfaceContainerLow,
            theme.colorScheme.surfaceContainerHigh,
          ]) {
            await tester.pumpWidget(
              _app(
                theme: theme,
                child: Scaffold(
                  backgroundColor: surface,
                  body: DeepSeekWindowLabel.row(
                    status: deepSeekWindowAt(instant),
                    textKey: const ValueKey('row-pricing'),
                    surface: surface,
                    longPressTooltip: true,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final row = tester.widget<Text>(
              find.byKey(const ValueKey('row-pricing')),
            );
            expect(
              contrastRatio(row.style!.color!, surface),
              greaterThanOrEqualTo(4.5),
              reason: '$name $label row on $surface',
            );
          }
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'SessionModelChip shows DeepSeek indicator only for stable DeepSeek models when Display toggle is ON (#576)',
    (tester) async {
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      DateTime peakClock() => DateTime.utc(2026, 12, 7, 2, 0);
      final dsLive = await _controller(
        rig,
        SessionSelectionState(
          selection: const Selection(
            modelId: 'deepseek-v4.1-flash',
            modelProviderId: 'deepseek',
            modelVariant: 'high',
            agentId: 'build',
          ),
          models: [_deepSeek, _other],
          agents: [_build],
        ),
      );
      addTearDown(dsLive.dispose);

      // Shown by default when DeepSeek is active.
      await tester.pumpWidget(
        _app(
          child: Scaffold(
            body: Center(
              child: SessionModelChip(live: dsLive, clock: peakClock),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('composer-deepseek-pricing')),
        findsOneWidget,
      );
      expect(find.text(deepSeekPeakLabel), findsOneWidget);

      // Hidden when Display preference is OFF.
      await tester.pumpWidget(
        _app(
          showDeepSeekPricingWindow: false,
          child: Scaffold(
            body: Center(
              child: SessionModelChip(live: dsLive, clock: peakClock),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('composer-deepseek-pricing')),
        findsNothing,
      );

      // Hidden for non-DeepSeek models.
      final otherLive = await _controller(
        rig,
        SessionSelectionState(
          selection: const Selection(
            modelId: 'claude-opus',
            modelProviderId: 'anthropic',
            agentId: 'build',
          ),
          models: [_deepSeek, _other],
          agents: [_build],
        ),
      );
      addTearDown(otherLive.dispose);
      await tester.pumpWidget(
        _app(
          child: Scaffold(
            body: Center(
              child: SessionModelChip(live: otherLive, clock: peakClock),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('composer-deepseek-pricing')),
        findsNothing,
      );

      // Hidden for the same model through another provider (#671).
      final routedLive = await _controller(
        rig,
        SessionSelectionState(
          selection: const Selection(
            modelId: 'deepseek-v4.1-flash',
            modelProviderId: 'opencode-go',
            agentId: 'build',
          ),
          models: [_deepSeek, _routed],
          agents: [_build],
        ),
      );
      addTearDown(routedLive.dispose);
      await tester.pumpWidget(
        _app(
          child: Scaffold(
            body: Center(
              child: SessionModelChip(live: routedLive, clock: peakClock),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('live-model-chip')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('composer-deepseek-pricing')),
        findsNothing,
      );

      // Hidden during pending or unconfirmed switch.
      for (final phase in [
        SessionSelectionPhase.pending,
        SessionSelectionPhase.unconfirmed,
      ]) {
        final switching = await _controller(
          rig,
          SessionSelectionState(
            selection: const Selection(
              modelId: 'deepseek-v4.1-flash',
              modelProviderId: 'deepseek',
              agentId: 'build',
            ),
            models: [_deepSeek],
            agents: [_build],
            phase: phase,
          ),
        );
        addTearDown(switching.dispose);
        await tester.pumpWidget(
          _app(
            child: Scaffold(
              body: Center(
                child: SessionModelChip(live: switching, clock: peakClock),
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('composer-deepseek-pricing')),
          findsNothing,
          reason: '$phase',
        );
      }

      // Shown on a stable locked sub-conversation.
      final childLive = await _controller(
        rig,
        SessionSelectionState(
          selection: const Selection(
            modelId: 'deepseek-v4.1-flash',
            modelProviderId: 'deepseek',
            agentId: 'build',
          ),
          models: [_deepSeek],
          agents: [_build],
        ),
        id: 'child',
        parent: 'one',
      );
      addTearDown(childLive.dispose);
      await tester.pumpWidget(
        _app(
          child: Scaffold(
            body: Center(
              child: SessionModelChip(live: childLive, clock: peakClock),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('composer-deepseek-pricing')),
        findsOneWidget,
      );

      // Ultra-narrow slot falls back to model tooltip/semantics instead of
      // clipping 2x, and updates across UTC boundaries without host rebuild.
      var narrowNow = DateTime.utc(2026, 12, 7, 0, 59, 30);
      final narrowSemantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(
          child: Scaffold(
            body: SizedBox(
              width: 110,
              child: SessionModelChip(live: dsLive, clock: () => narrowNow),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('composer-deepseek-pricing')),
        findsNothing,
      );
      Tooltip pickerTooltip() => tester.widget<Tooltip>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('live-model-picker-trigger')),
              matching: find.byType(Tooltip),
            )
            .first,
      );
      expect(pickerTooltip().message, contains('DeepSeek off-peak'));
      expect(
        tester
            .getSemantics(
              find.byKey(const ValueKey('live-model-picker-trigger')),
            )
            .label,
        contains('DeepSeek off-peak'),
      );

      // Cross Monday 01:00 UTC peak transition without rebuilding the host.
      narrowNow = DateTime.utc(2026, 12, 7, 1, 0, 1);
      await tester.pump(const Duration(seconds: 31));
      expect(pickerTooltip().message, contains('DeepSeek peak 2x'));
      expect(
        tester
            .getSemantics(
              find.byKey(const ValueKey('live-model-picker-trigger')),
            )
            .label,
        contains('DeepSeek peak 2x'),
      );
      narrowSemantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'ComposerFrame chipBuilder passes open flag and Display menu toggles DeepSeek indicator (#576)',
    (tester) async {
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      final prefs = AppPreferencesController(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      );
      addTearDown(prefs.dispose);
      await prefs.initialize();
      expect(prefs.showDeepSeekPricingWindow, isTrue);

      final dsLive = await _controller(
        rig,
        SessionSelectionState(
          selection: const Selection(
            modelId: 'deepseek-v4.1-flash',
            modelProviderId: 'deepseek',
            modelVariant: 'high',
            agentId: 'build',
          ),
          models: [_deepSeek],
          agents: [_build],
        ),
      );
      addTearDown(dsLive.dispose);

      await tester.pumpWidget(
        _app(
          preferences: prefs,
          child: ListenableBuilder(
            listenable: prefs,
            builder: (context, _) => ChatAppearance(
              mathRendering: true,
              conversationTextScale: 1,
              showDeepSeekPricingWindow: prefs.showDeepSeekPricingWindow,
              child: Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      key: const ValueKey('open-display'),
                      onPressed: () => showWorkspaceDisplayMenu(context),
                      child: const Text('Display'),
                    ),
                    ComposerFrame(
                      attachTooltip: 'Attach',
                      voiceTooltip: 'Voice',
                      action: const SizedBox.shrink(),
                      chipBuilder: (_, open) => SessionModelChip(
                        live: dsLive,
                        active: open,
                        clock: () => DateTime.utc(2026, 12, 7, 12, 0),
                      ),
                      field: (_, _) =>
                          const TextField(key: ValueKey('test-field')),
                    ),
                    const Expanded(child: AppearanceSettingsPage()),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Not duplicated in Settings > Appearance.
      expect(
        find.byKey(const ValueKey('display-toggle-deepseek-pricing')),
        findsNothing,
      );
      expect(find.text('DeepSeek peak hours'), findsNothing);

      // Focus composer so row opens and indicator is visible.
      await tester.tap(find.byKey(const ValueKey('test-field')));
      await tester.pumpAndSettle();
      expect(find.text(deepSeekOffPeakLabel), findsOneWidget);

      // Open Display menu and turn it off.
      await tester.tap(find.byKey(const ValueKey('open-display')));
      await tester.pumpAndSettle();
      final toggle = find.byKey(
        const ValueKey('display-toggle-deepseek-pricing'),
      );
      expect(toggle, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(prefs.showDeepSeekPricingWindow, isFalse);
      expect(find.text(deepSeekOffPeakLabel), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
