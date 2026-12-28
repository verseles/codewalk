@TestOn('vm')
library;

import 'dart:async';

import 'package:codewalk/features/sessions/session_composer_controls.dart';
import 'package:codewalk/features/sessions/session_deepseek_window.dart';
import 'package:codewalk/features/sessions/session_deepseek_window_label.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_selection_chip.dart';
import 'package:codewalk/platform/sessions/model_preference_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

ModelCost _price(double value) =>
    ModelCost(input: value, output: value, cacheRead: value, cacheWrite: value);

final _alpha = ModelEntry(
  id: 'alpha',
  providerId: 'prov',
  label: 'Alpha',
  variants: ['low', 'high'],
  cost: [_price(3)],
);
final _beta = ModelEntry(id: 'beta', providerId: 'prov', label: 'Beta');
final _zen = ModelEntry(
  id: 'zen',
  providerId: 'opencode',
  label: 'Zen',
  cost: [_price(0)],
);
final _gamma = ModelEntry(id: 'gamma', providerId: 'other', label: 'Gamma');
const _project = '/work/app';
final _server = profile('a').id;

Selection _selection(ModelEntry model, [String? variant]) => Selection(
  modelId: model.id,
  modelProviderId: model.providerId,
  modelVariant: variant,
  agentId: 'build',
);

void main() {
  late CatalogRig rig;
  late LiveDirectory directory;
  late FakeMetadataBackend backend;
  late ModelPreferenceStore preferences;
  final l10n = lookupV2Localizations(const Locale('en'));

  setUp(() async {
    rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    directory = LiveDirectory();
    backend = FakeMetadataBackend();
  });

  tearDown(() => rig.dispose());

  /// Saved favorites and recents, then the composer of a session in
  /// [_project] showing Alpha#high.
  Future<(SessionLiveController, LiveHandle)> open(
    WidgetTester tester, {
    List<String> favorites = const [],
    List<String> recents = const [],
    Map<String, String> variants = const {},
    Size size = const Size(800, 900),
    Locale locale = const Locale('en'),
    double textScale = 1,
    ThemeData? theme,
    SessionSelectionState? state,
    DateTime Function() clock = DateTime.now,
    bool deepSeekPricing = true,
  }) async {
    final seed = ModelPreferenceStore(store: V2MetadataStore(backend: backend));
    await seed.initialize();
    for (final model in favorites) {
      await seed.setFavorite(_server, model, favorite: true);
    }
    for (final model in recents.reversed) {
      await seed.recordRecent(_server, _project, model);
    }
    // Used in another project of the server.
    for (final MapEntry(key: model, value: variant) in variants.entries) {
      await seed.recordVariant(_server, '/work/other', model, variant);
    }
    seed.dispose();
    preferences = ModelPreferenceStore(
      store: V2MetadataStore(backend: backend),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();
    final summary = CatalogSource(profile('a')).row('one', directory: _project);
    final ref = summary.info.ref;
    final live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
      modelPreferences: preferences,
    );
    addTearDown(live.dispose);
    final opening = live.start();
    final handle = directory.grant(ref)
      ..selectionAvailable = true
      ..selectionState =
          state ??
          SessionSelectionState(
            selection: _selection(_alpha, 'high'),
            models: [_alpha, _beta, _zen, _gamma],
          );
    await opening;
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(ref),
      ),
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: theme,
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: ChatAppearance(
            mathRendering: true,
            conversationTextScale: 1,
            showDeepSeekPricingWindow: deepSeekPricing,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SessionModelChip(live: live, clock: clock),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (live, handle);
  }

  /// Opens the one pick, as the chip, `/model` and `/agent` do (#485).
  Future<void> openPicker(WidgetTester tester) async {
    final chip = find.byKey(const ValueKey('live-model-chip'));
    final widget = tester.widget<SessionModelChip>(
      find.byType(SessionModelChip),
    );
    unawaited(
      showSessionSelection(
        tester.element(chip),
        widget.live,
        clock: widget.clock,
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(String key) => find.byKey(ValueKey('live-selection-$key'));

  /// The model switches sent, without the reads made on open.
  List<String> switches(LiveHandle handle) =>
      handle.selectionCalls.where((call) => call != 'refresh').toList();

  testWidgets('favorites, then recents, then every model by provider', (
    tester,
  ) async {
    await open(
      tester,
      favorites: ['opencode/zen', 'gone/model'],
      recents: ['other/gamma', 'opencode/zen', 'gone/recent'],
    );
    await openPicker(tester);
    // One pick (#485): the models first, the agents in the footer below; no
    // title takes their room (beta.21), though the panel names its route.
    expect(find.text(l10n.liveSelection), findsNothing);
    expect(find.bySemanticsLabel(l10n.liveSelection), findsOneWidget);
    expect(find.text(l10n.liveSelectionAgent), findsOneWidget);
    expect(
      tester.getTopLeft(row('favorite-opencode/zen')).dy,
      lessThan(tester.getTopLeft(find.text(l10n.liveSelectionAgent)).dy),
    );
    expect(row('favorite-opencode/zen'), findsOneWidget);
    // A saved name the location does not offer is not shown.
    expect(row('favorite-gone/model'), findsNothing);
    expect(row('recent-gone/recent'), findsNothing);
    // A favorite is not repeated among the recents.
    expect(row('recent-opencode/zen'), findsNothing);
    expect(row('recent-other/gamma'), findsOneWidget);
    // Nor are favorites and recents repeated in their provider's group
    // (#515).
    expect(row('model-opencode/zen'), findsNothing);
    expect(row('model-other/gamma'), findsNothing);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(
      top(find.text(l10n.liveModelFavorites)),
      lessThan(top(find.text(l10n.liveModelRecent))),
    );
    expect(
      top(row('recent-other/gamma')),
      lessThan(top(row('model-prov/alpha'))),
    );
    // Outside its provider's group a model names its provider.
    expect(
      find.descendant(
        of: row('favorite-opencode/zen'),
        matching: find.text('opencode'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the composer chip shortens the name; its tooltip keeps it', (
    tester,
  ) async {
    final long = ModelEntry(
      id: 'opus',
      providerId: 'prov',
      label: 'Claude Opus 5.5 Free',
      variants: ['high'],
    );
    await open(
      tester,
      state: SessionSelectionState(
        selection: _selection(long, 'high'),
        models: [long, _beta],
      ),
    );
    final chip = find.byKey(const ValueKey('live-model-chip'));
    final pickerTrigger = find.byKey(
      const ValueKey('live-model-picker-trigger'),
    );
    final effortTrigger = find.byKey(
      const ValueKey('live-model-effort-trigger'),
    );
    expect(
      find.descendant(of: pickerTrigger, matching: find.text('Opus 5.5')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: effortTrigger, matching: find.text('high')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.textContaining('Claude')),
      findsNothing,
    );
    // The name said Free: the chip draws the icon instead (#524).
    expect(
      find.descendant(
        of: chip,
        matching: find.byKey(const ValueKey('live-model-chip-free')),
      ),
      findsOneWidget,
    );
    final tooltip = tester.widget<Tooltip>(
      find.ancestor(of: pickerTrigger, matching: find.byType(Tooltip)).first,
    );
    expect(tooltip.message, contains('Claude Opus 5.5 Free'));
    expect(
      find.descendant(
        of: chip,
        matching: find.bySemanticsLabel(RegExp('Claude Opus 5.5 Free')),
      ),
      findsOneWidget,
    );
    // The pick keeps the full name.
    await openPicker(tester);
    expect(
      find.descendant(
        of: row('model-prov/opus'),
        matching: find.text('Claude Opus 5.5 Free'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a default model is shortened before its variant', (
    tester,
  ) async {
    await open(
      tester,
      state: SessionSelectionState(
        selection: const Selection(agentId: 'build'),
        models: [_alpha],
        defaultModel: 'Kimi K3.1 Pro Highspeed#max',
      ),
    );
    final chip = find.byKey(const ValueKey('live-model-chip'));
    expect(
      find.descendant(of: chip, matching: find.text('K3.1 Pro HS#max')),
      findsOneWidget,
    );
  });

  testWidgets('Free marks only a stated zero price with money_off (#584)', (
    tester,
  ) async {
    await open(tester);
    await openPicker(tester);
    Finder free(String key) => find.descendant(
      of: row('model-$key'),
      matching: find.text(l10n.liveModelFree),
    );
    Finder freeIcon(String key) => find.descendant(
      of: row('model-$key'),
      matching: find.byIcon(Symbols.money_off),
    );
    expect(free('opencode/zen'), findsOneWidget);
    expect(freeIcon('opencode/zen'), findsOneWidget);
    expect(free('prov/alpha'), findsNothing);
    expect(freeIcon('prov/alpha'), findsNothing);
    expect(free('prov/beta'), findsNothing);
    expect(freeIcon('prov/beta'), findsNothing);
  });

  testWidgets(
    'composer chip shows one money_off for catalog-free models, defaults, and dual-free (#584)',
    (tester) async {
      // Catalog-free model without "Free" in its name shows money_off and
      // mentions Free in its tooltip/semantics.
      await open(
        tester,
        state: SessionSelectionState(
          selection: _selection(_zen),
          models: [_zen, _alpha],
        ),
      );
      final chip = find.byKey(const ValueKey('live-model-chip'));
      expect(
        find.descendant(
          of: chip,
          matching: find.byKey(const ValueKey('live-model-chip-free')),
        ),
        findsOneWidget,
      );
      final tooltip = tester.widget<Tooltip>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('live-model-picker-trigger')),
              matching: find.byType(Tooltip),
            )
            .first,
      );
      expect(tooltip.message, contains(l10n.liveModelFree));

      // Default model resolved via defaultModelRef also shows money_off.
      await open(
        tester,
        state: SessionSelectionState(
          selection: const Selection(agentId: 'build'),
          models: [_zen, _alpha],
          defaultModel: 'Zen',
          defaultModelRef: (providerId: 'opencode', id: 'zen'),
        ),
      );
      expect(
        find.descendant(
          of: chip,
          matching: find.byKey(const ValueKey('live-model-chip-free')),
        ),
        findsOneWidget,
      );

      // Both name-derived Free and zero catalog cost still render one icon.
      final both = ModelEntry(
        id: 'zen-free',
        providerId: 'opencode',
        label: 'Zen Free',
        cost: [_price(0)],
      );
      await open(
        tester,
        state: SessionSelectionState(
          selection: _selection(both),
          models: [both],
        ),
      );
      expect(
        find.descendant(
          of: chip,
          matching: find.byKey(const ValueKey('live-model-chip-free')),
        ),
        findsOneWidget,
      );

      // Priced model shows no money_off icon.
      await open(
        tester,
        state: SessionSelectionState(
          selection: _selection(_alpha),
          models: [_alpha],
        ),
      );
      expect(
        find.descendant(
          of: chip,
          matching: find.byKey(const ValueKey('live-model-chip-free')),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'narrow scaled RTL picker row keeps free badge and variant menu without overflow (#584)',
    (tester) async {
      final freeWithVariants = ModelEntry(
        id: 'zen-v',
        providerId: 'opencode',
        label: 'Zen Long Model Name',
        variants: const ['low', 'high'],
        cost: [_price(0)],
      );
      await open(
        tester,
        size: const Size(320, 640),
        locale: const Locale('ar'),
        textScale: 2.0,
        state: SessionSelectionState(
          selection: _selection(freeWithVariants, 'high'),
          models: [freeWithVariants],
        ),
      );
      await openPicker(tester);
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: row('model-opencode/zen-v'),
          matching: find.byIcon(Symbols.money_off),
        ),
        findsOneWidget,
      );
      // Compact badge at 2x narrow scale uses icon-only pill with Tooltip/Semantics.
      final arL10n = lookupV2Localizations(const Locale('ar'));
      expect(
        find.descendant(
          of: row('model-opencode/zen-v'),
          matching: find.text(arL10n.liveModelFree),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: row('model-opencode/zen-v'),
          matching: find.byTooltip(arL10n.liveModelFree),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row('model-opencode/zen-v'),
          matching: find.bySemanticsLabel(
            RegExp(RegExp.escape(arL10n.liveModelFree)),
          ),
        ),
        findsOneWidget,
      );

      // Verbose locale (de) at 1.4x on 360dp narrow phone also uses compact
      // icon-only badge alongside variant menu and check icon without overflow.
      await tester.pumpWidget(const SizedBox.shrink());
      await open(
        tester,
        size: const Size(360, 640),
        locale: const Locale('de'),
        textScale: 1.4,
        state: SessionSelectionState(
          selection: _selection(freeWithVariants, 'high'),
          models: [freeWithVariants],
        ),
      );
      await openPicker(tester);
      expect(tester.takeException(), isNull);
      final deL10n = lookupV2Localizations(const Locale('de'));
      expect(
        find.descendant(
          of: row('model-opencode/zen-v'),
          matching: find.byIcon(Symbols.money_off),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row('model-opencode/zen-v'),
          matching: find.text(deL10n.liveModelFree),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'active model check sits inside title right after the name (#751)',
    (tester) async {
      final active = ModelEntry(
        id: 'long-model',
        providerId: 'opencode',
        label:
            'Very Long Model Name That Should Still Leave Room For The Check',
        variants: ['low', 'high'],
      );
      final other = ModelEntry(
        id: 'other-model',
        providerId: 'opencode',
        label: 'Other Model',
        variants: ['low', 'high'],
      );
      await open(
        tester,
        size: const Size(360, 640),
        state: SessionSelectionState(
          selection: _selection(active, 'high'),
          models: [active, other],
        ),
      );
      await openPicker(tester);
      expect(tester.takeException(), isNull);
      final activeTile = tester.widget<ListTile>(
        row('model-opencode/long-model'),
      );
      expect(activeTile.title, isA<Row>());
      expect(
        find.descendant(
          of: row('model-opencode/long-model'),
          matching: find.byIcon(Symbols.check),
        ),
        findsOneWidget,
      );
      final checkRect = tester.getRect(
        find.descendant(
          of: row('model-opencode/long-model'),
          matching: find.byIcon(Symbols.check),
        ),
      );
      final menuRect = tester.getRect(
        find.byKey(
          const ValueKey(
            'live-selection-variant-menu-model-opencode/long-model',
          ),
        ),
      );
      expect(checkRect.right, lessThanOrEqualTo(menuRect.left));
      final otherMenuRect = tester.getRect(
        find.byKey(
          const ValueKey(
            'live-selection-variant-menu-model-opencode/other-model',
          ),
        ),
      );
      expect(menuRect.left, closeTo(otherMenuRect.left, 0.5));
      expect(
        find.descendant(
          of: row('model-opencode/other-model'),
          matching: find.byIcon(Symbols.check),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'short active model check follows the name in LTR/RTL and dims when disabled (#751)',
    (tester) async {
      final active = ModelEntry(
        id: 'short',
        providerId: 'opencode',
        label: 'Mini',
        variants: ['low', 'high'],
      );
      await open(
        tester,
        size: const Size(360, 640),
        state: SessionSelectionState(
          selection: _selection(active, 'high'),
          models: [active],
        ),
      );
      await openPicker(tester);
      final activeRow = row('model-opencode/short');
      final textRect = tester.getRect(
        find.descendant(of: activeRow, matching: find.text('Mini')),
      );
      final check = find.descendant(
        of: activeRow,
        matching: find.byIcon(Symbols.check),
      );
      final checkRect = tester.getRect(check);
      expect(checkRect.left - textRect.right, closeTo(6, 1.5));
      expect(tester.widget<Icon>(check).color, isNull);

      // RTL places the check immediately to the left of the name.
      await tester.pumpWidget(const SizedBox.shrink());
      await open(
        tester,
        size: const Size(360, 640),
        locale: const Locale('ar'),
        state: SessionSelectionState(
          selection: _selection(active, 'high'),
          models: [active],
        ),
      );
      await openPicker(tester);
      final rtlRow = row('model-opencode/short');
      final rtlTextRect = tester.getRect(
        find.descendant(of: rtlRow, matching: find.text('Mini')),
      );
      final rtlCheckRect = tester.getRect(
        find.descendant(of: rtlRow, matching: find.byIcon(Symbols.check)),
      );
      expect(rtlTextRect.left - rtlCheckRect.right, closeTo(6, 1.5));

      // Disabled current row inherits ListTile's muted IconTheme instead of
      // hardcoding primary.
      await tester.pumpWidget(const SizedBox.shrink());
      await open(
        tester,
        size: const Size(360, 640),
        state: SessionSelectionState(
          selection: const Selection(
            modelProviderId: 'opencode',
            modelId: 'unlisted',
            agentId: 'build',
          ),
          models: [active],
        ),
      );
      await openPicker(tester);
      final unlistedCheck = find.byIcon(Symbols.check);
      expect(unlistedCheck, findsOneWidget);
      final checkElement = tester.element(unlistedCheck);
      expect(tester.widget<Icon>(unlistedCheck).color, isNull);
      expect(
        IconTheme.of(checkElement).color,
        isNot(Theme.of(checkElement).colorScheme.primary),
      );
    },
  );

  testWidgets('a star saves a favorite without picking the model', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    await openPicker(tester);
    final star = find.byKey(
      const ValueKey('live-selection-star-model-prov/beta'),
    );
    expect(tester.widget<IconButton>(star).isSelected, isFalse);
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(switches(handle), isEmpty);
    expect(preferences.favorites(_server), ['prov/beta']);
    // A favorite leaves its provider's group: each model shows once (#515).
    expect(star, findsNothing);
    expect(row('model-prov/beta'), findsNothing);
    final starred = find.byKey(
      const ValueKey('live-selection-star-favorite-prov/beta'),
    );
    expect(tester.widget<IconButton>(starred).isSelected, isTrue);
    // The star shows filled: a Material Symbols glyph is outlined unless it
    // is filled (#485).
    expect(
      find.descendant(
        of: starred,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Icon && widget.icon == Symbols.star && widget.fill == 1,
        ),
      ),
      findsOneWidget,
    );
    expect(row('favorite-prov/beta'), findsOneWidget);
    // Unstarring from the favorites returns it to its provider.
    await tester.tap(starred);
    await tester.pumpAndSettle();
    expect(preferences.favorites(_server), isEmpty);
    expect(row('favorite-prov/beta'), findsNothing);
    expect(row('model-prov/beta'), findsOneWidget);
    expect(switches(handle), isEmpty);
  });

  group('on a compact screen (#516)', () {
    const phone = Size(390, 844);

    testWidgets('a long press toggles a favorite and the sheet says so', (
      tester,
    ) async {
      final (_, handle) = await open(tester, size: phone);
      await openPicker(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      // No star takes the row's room.
      expect(
        find.byKey(const ValueKey('live-selection-star-model-prov/beta')),
        findsNothing,
      );
      await tester.longPress(row('model-prov/beta'));
      await tester.pumpAndSettle();
      expect(preferences.favorites(_server), ['prov/beta']);
      expect(switches(handle), isEmpty);
      // The toast shows inside the sheet, which stays open.
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(l10n.liveModelFavoriteAdded),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('live-selection-favorite-favorite-prov/beta'),
        ),
        findsOneWidget,
      );
      final bar = tester.widget<DecoratedBox>(
        find.byKey(
          const ValueKey('live-selection-favorite-favorite-prov/beta'),
        ),
      );
      final border =
          (bar.decoration as BoxDecoration).border! as BorderDirectional;
      expect(border.start.width, 4);
      expect(border.end, BorderSide.none);
      // A plain row carries no bar.
      expect(
        find.byKey(const ValueKey('live-selection-favorite-model-prov/alpha')),
        findsNothing,
      );
      await tester.longPress(row('favorite-prov/beta'));
      await tester.pumpAndSettle();
      expect(preferences.favorites(_server), isEmpty);
      expect(find.text(l10n.liveModelFavoriteRemoved), findsOneWidget);
      expect(row('model-prov/beta'), findsOneWidget);
      // A tap still picks the model.
      await tester.tap(row('model-prov/beta'));
      await tester.pumpAndSettle();
      expect(switches(handle), ['model:prov/beta']);
    });

    testWidgets('a long press still favorites while the switch is locked', (
      tester,
    ) async {
      final (live, handle) = await open(tester, size: phone);
      await openPicker(tester);
      // The stream drops with the pick open: rows can no longer switch.
      handle.emit(
        SessionLiveView(
          session: live.summary.info.ref,
          phase: SessionLivePhase.reconnecting,
          state: liveState(live.summary.info.ref),
        ),
      );
      await tester.pumpAndSettle();
      expect(live.canChangeSelection, isFalse);
      expect(tester.widget<ListTile>(row('model-prov/beta')).enabled, isFalse);
      await tester.longPress(row('model-prov/beta'));
      await tester.pumpAndSettle();
      expect(preferences.favorites(_server), ['prov/beta']);
      expect(switches(handle), isEmpty);
    });

    testWidgets('a favorite that cannot be saved says nothing new', (
      tester,
    ) async {
      backend.values[ModelPreferenceStore.key] = 'not json';
      await open(tester, size: phone);
      await openPicker(tester);
      await tester.longPress(row('model-prov/beta'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.liveModelFavoriteAdded), findsNothing);
      expect(backend.values[ModelPreferenceStore.key], 'not json');
    });

    testWidgets('a screen reader can toggle the favorite', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, size: phone);
      await openPicker(tester);
      tester.semantics.customAction(
        find.semantics.byLabel(RegExp('Beta')),
        CustomSemanticsAction(label: l10n.liveModelFavoriteAdd),
      );
      await tester.pumpAndSettle();
      expect(preferences.favorites(_server), ['prov/beta']);
      semantics.dispose();
    });
  });

  testWidgets('providers by name, and the model a default session runs', (
    tester,
  ) async {
    await open(
      tester,
      favorites: ['opencode/zen'],
      state: SessionSelectionState(
        selection: const Selection(agentId: 'build'),
        models: [_alpha, _beta, _zen, _gamma],
        defaultModel: 'Beta',
        providers: const {'prov': 'Provider One', 'opencode': 'OpenCode Zen'},
      ),
    );
    // Without a model of its own the session names the one the server runs.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('live-model-chip')),
        matching: find.text('Beta'),
      ),
      findsOneWidget,
    );
    await openPicker(tester);
    expect(find.text('Provider One'), findsOneWidget);
    // A provider the location does not name shows its id.
    expect(find.text('other'), findsOneWidget);
    expect(
      find.descendant(
        of: row('favorite-opencode/zen'),
        matching: find.text('OpenCode Zen'),
      ),
      findsOneWidget,
    );
    // A search finds a model by its provider's name too.
    await tester.enterText(
      find.byKey(const ValueKey('live-selection-search')),
      'provider one',
    );
    await tester.pumpAndSettle();
    expect(row('model-prov/alpha'), findsOneWidget);
    expect(row('model-other/gamma'), findsNothing);
  });

  testWidgets('a search narrows by name, id or provider', (tester) async {
    await open(tester, favorites: ['prov/alpha']);
    await openPicker(tester);
    final search = find.byKey(const ValueKey('live-selection-search'));
    await tester.enterText(search, 'OTHER');
    await tester.pumpAndSettle();
    expect(row('model-other/gamma'), findsOneWidget);
    expect(row('model-prov/alpha'), findsNothing);
    // While searching, the matches show once.
    expect(find.text(l10n.liveModelFavorites), findsNothing);
    await tester.enterText(search, 'zen');
    await tester.pumpAndSettle();
    expect(row('model-opencode/zen'), findsOneWidget);
    await tester.enterText(search, 'nothing like it');
    await tester.pumpAndSettle();
    expect(row('no-match'), findsOneWidget);
  });

  testWidgets('a switch the server took becomes the most recent', (
    tester,
  ) async {
    final (_, handle) = await open(tester, recents: ['other/gamma']);
    // Only a switch changes the selection; the reads on open keep it.
    handle.selectionAction = (change) async => change == 'refresh'
        ? handle.selectionState
        : SessionSelectionState(
            selection: _selection(_beta),
            models: [_alpha, _beta, _zen, _gamma],
          );
    await openPicker(tester);
    await tester.tap(row('model-prov/beta'));
    await tester.pumpAndSettle();
    expect(switches(handle), ['model:prov/beta']);
    expect(preferences.recents(_server, _project), [
      'prov/beta',
      // The model switched away from follows it.
      'prov/alpha',
      'other/gamma',
    ]);
    // A refused switch is not recorded.
    handle.selectionAction = (change) async => change == 'refresh'
        ? handle.selectionState
        : SessionSelectionState(
            selection: _selection(_beta),
            models: [_alpha, _beta, _zen, _gamma],
            notice: SessionSelectionNotice.refused,
          );
    await openPicker(tester);
    await tester.tap(row('model-opencode/zen'));
    await tester.pumpAndSettle();
    expect(switches(handle).last, 'model:opencode/zen');
    expect(preferences.recents(_server, _project).first, 'prov/beta');
  });

  testWidgets('a switch that was not sent records nothing', (tester) async {
    final (live, handle) = await open(tester);
    // A stale lease cannot switch: picking the current model sends nothing
    // and must not make it recent.
    handle.emit(
      SessionLiveView(
        session: live.session,
        phase: SessionLivePhase.live,
        stale: true,
        state: liveState(live.session),
      ),
    );
    await tester.pump();
    expect(live.canChangeSelection, isFalse);
    await live.selectModel(_alpha);
    expect(switches(handle), isEmpty);
    expect(preferences.recents(_server, _project), isEmpty);
  });

  testWidgets('an unconfirmed switch becomes recent once it is confirmed', (
    tester,
  ) async {
    final (live, handle) = await open(tester);
    final models = [_alpha, _beta, _zen, _gamma];
    handle.selectionAction = (change) async => SessionSelectionState(
      selection: _selection(_alpha, 'high'),
      models: models,
      phase: SessionSelectionPhase.unconfirmed,
    );
    await live.selectModel(_beta);
    expect(switches(handle), ['model:prov/beta']);
    expect(preferences.recents(_server, _project), isEmpty);
    // A later read settles it as applied.
    handle
      ..selectionState = SessionSelectionState(
        selection: _selection(_beta),
        models: models,
      )
      ..emit(handle.current);
    await tester.pumpAndSettle();
    expect(preferences.recents(_server, _project), ['prov/beta', 'prov/alpha']);
    // One settled as not applied records nothing.
    handle.selectionAction = (change) async => SessionSelectionState(
      selection: _selection(_beta),
      models: models,
      phase: SessionSelectionPhase.unconfirmed,
    );
    await live.selectModel(_gamma);
    handle
      ..selectionState = SessionSelectionState(
        selection: _selection(_beta),
        models: models,
        notice: SessionSelectionNotice.notApplied,
      )
      ..emit(handle.current);
    await tester.pumpAndSettle();
    expect(preferences.recents(_server, _project), ['prov/beta', 'prov/alpha']);
  });

  testWidgets('a pick that is not sent leaves an earlier one waiting', (
    tester,
  ) async {
    final (live, handle) = await open(tester);
    final models = [_alpha, _beta, _zen, _gamma];
    handle.selectionAction = (change) async => SessionSelectionState(
      selection: _selection(_alpha, 'high'),
      models: models,
      phase: SessionSelectionPhase.unconfirmed,
    );
    await live.selectModel(_beta);
    // A stale lease cannot send the next pick.
    handle.emit(
      SessionLiveView(
        session: live.session,
        phase: SessionLivePhase.live,
        stale: true,
        state: liveState(live.session),
      ),
    );
    await tester.pump();
    await live.selectModel(_gamma);
    expect(switches(handle), ['model:prov/beta']);
    handle
      ..selectionState = SessionSelectionState(
        selection: _selection(_beta),
        models: models,
      )
      ..emit(
        SessionLiveView(
          session: live.session,
          phase: SessionLivePhase.live,
          state: liveState(live.session),
        ),
      );
    await tester.pumpAndSettle();
    expect(preferences.recents(_server, _project), ['prov/beta', 'prov/alpha']);
  });

  testWidgets('an earlier pick ending after a newer one replaces nothing', (
    tester,
  ) async {
    final (live, handle) = await open(tester);
    final models = [_alpha, _beta, _zen, _gamma];
    final late = Completer<SessionSelectionState>();
    handle.selectionAction = (change) => change == 'model:prov/beta'
        ? late.future
        : Future.value(
            SessionSelectionState(
              selection: _selection(_alpha, 'high'),
              models: models,
              phase: SessionSelectionPhase.unconfirmed,
            ),
          );
    // Beta's answer is still being verified when Gamma is picked.
    final beta = live.selectModel(_beta);
    await tester.pump();
    await live.selectModel(_gamma);
    late.complete(
      SessionSelectionState(
        selection: _selection(_alpha, 'high'),
        models: models,
        phase: SessionSelectionPhase.unconfirmed,
      ),
    );
    await beta;
    // Gamma, the newer pick, is the one confirmed.
    handle
      ..selectionState = SessionSelectionState(
        selection: _selection(_gamma),
        models: models,
      )
      ..emit(handle.current);
    await tester.pumpAndSettle();
    expect(preferences.recents(_server, _project), [
      'other/gamma',
      'prov/alpha',
    ]);
  });

  testWidgets('a new lease settles nothing the old one sent', (tester) async {
    final (live, handle) = await open(tester);
    final models = [_alpha, _beta, _zen, _gamma];
    handle.selectionAction = (change) async => SessionSelectionState(
      selection: _selection(_alpha, 'high'),
      models: models,
      phase: SessionSelectionPhase.unconfirmed,
    );
    await live.selectModel(_beta);
    handle.emit(
      SessionLiveView(session: live.session, phase: SessionLivePhase.degraded),
    );
    await tester.pump();
    expect(live.canRetry, isTrue);
    final retry = live.retry();
    final next = directory.grant(live.session)
      ..selectionAvailable = true
      ..selectionState = SessionSelectionState(
        selection: _selection(_beta),
        models: models,
      );
    await retry;
    next.emit(
      SessionLiveView(
        session: live.session,
        phase: SessionLivePhase.live,
        state: liveState(live.session),
      ),
    );
    await tester.pumpAndSettle();
    expect(preferences.recents(_server, _project), isEmpty);
  });

  testWidgets('Auto still clears a variant the model no longer lists', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    final plain = ModelEntry(id: 'alpha', providerId: 'prov', label: 'Alpha');
    handle
      ..selectionState = SessionSelectionState(
        selection: _selection(plain, 'high'),
        models: [plain, _beta],
      )
      ..emit(handle.current);
    await tester.pumpAndSettle();
    // The current model's variant menu offers Auto.
    await openPicker(tester);
    await tester.tap(row('variant-menu-model-prov/alpha'));
    await tester.pumpAndSettle();
    await tester.tap(row('auto-prov/alpha'));
    await tester.pumpAndSettle();
    expect(switches(handle), ['model:prov/alpha']);
  });

  testWidgets('Auto reads the same in every language (#517)', (tester) async {
    for (final locale in const [Locale('pt'), Locale('es'), Locale('ja')]) {
      await open(
        tester,
        locale: locale,
        state: SessionSelectionState(
          selection: _selection(_alpha),
          models: [_alpha, _beta],
        ),
      );
      await openPicker(tester);
      final menu = find.byKey(
        const ValueKey('live-selection-variant-menu-model-prov/alpha'),
      );
      expect(
        find.descendant(of: menu, matching: find.text('Auto')),
        findsOneWidget,
        reason: '$locale',
      );
      expect(find.text('Automático'), findsNothing);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('live-selection-auto-prov/alpha')),
          matching: find.text('Auto'),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the current model keeps its variant; only Auto clears it', (
    tester,
  ) async {
    final (_, handle) = await open(tester);
    await openPicker(tester);
    // The model's own menu names its variant (#485).
    expect(
      find.descendant(
        of: row('variant-menu-model-prov/alpha'),
        matching: find.text('high'),
      ),
      findsOneWidget,
    );
    await tester.tap(row('model-prov/alpha'));
    await tester.pumpAndSettle();
    expect(row('model-prov/alpha'), findsNothing);
    expect(switches(handle), isEmpty);
    await openPicker(tester);
    await tester.tap(row('variant-menu-model-prov/alpha'));
    await tester.pumpAndSettle();
    await tester.tap(row('auto-prov/alpha'));
    await tester.pumpAndSettle();
    expect(switches(handle), ['model:prov/alpha']);
  });

  testWidgets('another model takes the variant last used with it (#547)', (
    tester,
  ) async {
    final (_, handle) = await open(
      tester,
      variants: {'prov/alpha': 'low', 'prov/beta': 'max'},
      state: SessionSelectionState(
        selection: _selection(_gamma, null),
        models: [_alpha, _beta, _zen, _gamma],
      ),
    );
    await openPicker(tester);
    await tester.tap(row('model-prov/alpha'));
    await tester.pumpAndSettle();
    expect(switches(handle), ['model:prov/alpha:low']);
    // A variant the model does not list falls back to Auto.
    await openPicker(tester);
    await tester.tap(row('model-prov/beta'));
    await tester.pumpAndSettle();
    expect(switches(handle).last, 'model:prov/beta');
  });

  testWidgets('an unreadable record shows no stars to save and says so', (
    tester,
  ) async {
    backend.values[ModelPreferenceStore.key] = 'not json';
    await open(tester);
    await openPicker(tester);
    expect(row('preferences-unsaved'), findsOneWidget);
    final star = find.byKey(
      const ValueKey('live-selection-star-model-prov/beta'),
    );
    expect(tester.widget<IconButton>(star).onPressed, isNull);
    expect(backend.values[ModelPreferenceStore.key], 'not json');
  });

  group('DeepSeek price signal (#671, #746)', () {
    const phone = Size(390, 844);
    ModelEntry deepSeek(
      String id, {
      String provider = 'deepseek',
      List<String> variants = const [],
    }) => ModelEntry(
      id: id,
      providerId: provider,
      label: 'Model $id',
      variants: variants,
    );
    final chat = deepSeek('deepseek-chat');
    final flash = deepSeek('deepseek-flash');
    final pro = deepSeek('deepseek-pro');
    final other = deepSeek('other-model');
    final routed = deepSeek('deepseek-chat', provider: 'opencode-go');
    final all = [_alpha, chat, flash, pro, other, routed];
    DateTime peak() => DateTime.utc(2026, 12, 7, 2);
    DateTime offPeak() => DateTime.utc(2026, 12, 7, 12);
    SessionSelectionState offering(List<ModelEntry> models) =>
        SessionSelectionState(
          selection: _selection(_alpha, 'high'),
          models: models,
        );
    Finder signal(String key) =>
        find.byKey(ValueKey('live-selection-deepseek-$key'));
    // The chip under the pick has a signal of its own.
    Finder inPick(Finder finder, {Type route = Dialog}) =>
        find.descendant(of: find.byType(route), matching: finder);
    Finder signals({Type route = Dialog}) =>
        inPick(find.byType(DeepSeekWindowLabel), route: route);
    String text(WidgetTester tester, Finder finder) =>
        tester.widget<Text>(finder).data!;

    for (final (clock, label) in [
      (peak, deepSeekPeakLabel),
      (offPeak, deepSeekOffPeakLabel),
    ]) {
      testWidgets('$label is on every DeepSeek row of any provider', (
        tester,
      ) async {
        await open(
          tester,
          favorites: ['deepseek/deepseek-chat'],
          recents: ['deepseek/deepseek-flash'],
          clock: clock,
          state: offering(all),
        );
        await openPicker(tester);
        for (final key in [
          'favorite-deepseek/deepseek-chat',
          'recent-deepseek/deepseek-flash',
          'model-deepseek/deepseek-pro',
          'model-opencode-go/deepseek-chat',
        ]) {
          expect(
            find.descendant(of: row(key), matching: signal(key)),
            findsOneWidget,
            reason: key,
          );
          expect(text(tester, signal(key)), label);
        }
        // Another model of DeepSeek's own provider is listed without it.
        expect(row('model-deepseek/other-model'), findsOneWidget);
        expect(signals(), findsNWidgets(4));
        // Beside the provider's name where the row has one.
        final provider = find.descendant(
          of: row('favorite-deepseek/deepseek-chat'),
          matching: find.text('deepseek'),
        );
        final mark = signal('favorite-deepseek/deepseek-chat');
        expect(
          tester.getTopLeft(mark).dx,
          greaterThan(tester.getTopRight(provider).dx),
        );
        // One timer serves the whole pick.
        expect(inPick(find.byType(DeepSeekWindowBuilder)), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'deepseek-chat');
        await tester.pumpAndSettle();
        expect(signal('model-opencode-go/deepseek-chat'), findsOneWidget);
        expect(signal('model-deepseek/deepseek-chat'), findsOneWidget);
        expect(signals(), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('a boundary updates the open pick and keeps the search', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 7, 0, 59, 30);
      await open(tester, clock: () => now, state: offering(all));
      await openPicker(tester);
      await tester.enterText(find.byType(TextField), 'deepseek');
      await tester.pumpAndSettle();
      List<String> shown() => [
        for (final label in tester.widgetList<DeepSeekWindowLabel>(signals()))
          label.status!.label,
      ];
      expect(shown(), List.filled(4, deepSeekOffPeakLabel));
      final field = tester.state<EditableTextState>(find.byType(EditableText));

      now = DateTime.utc(2026, 12, 7, 1, 0, 1);
      await tester.pump(const Duration(seconds: 31));
      expect(shown(), List.filled(4, deepSeekPeakLabel));
      expect(tester.state(find.byType(EditableText)), same(field));
      expect(field.widget.focusNode.hasFocus, isTrue);
      expect(field.textEditingValue.text, 'deepseek');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a boundary keeps the scroll of the list', (tester) async {
      var now = DateTime.utc(2026, 12, 7, 0, 59, 30);
      await open(
        tester,
        clock: () => now,
        state: offering([
          _alpha,
          for (var i = 0; i < 30; i++) deepSeek('deepseek-$i'),
        ]),
      );
      await openPicker(tester);
      final list = inPick(
        find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      ).last;
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(400);
      await tester.pump();
      now = DateTime.utc(2026, 12, 7, 1, 0, 1);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text(deepSeekPeakLabel), findsWidgets);
      expect(find.text(deepSeekOffPeakLabel), findsNothing);
      expect(tester.state<ScrollableState>(list).position, same(position));
      expect(position.pixels, 400);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('models that arrive late show it without losing the search', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 7, 0, 59, 30);
      final (_, handle) = await open(
        tester,
        clock: () => now,
        state: offering([_alpha]),
      );
      await openPicker(tester);
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      expect(field.widget.focusNode.hasFocus, isTrue);
      expect(signals(), findsNothing);

      // Read after a boundary passed with no signal to update.
      now = DateTime.utc(2026, 12, 7, 1, 30);
      handle.selectionState = offering([_alpha, chat]);
      handle.emit(handle.current);
      await tester.pump();
      await tester.pump();
      expect(
        text(tester, signal('model-deepseek/deepseek-chat')),
        deepSeekPeakLabel,
      );
      expect(tester.state(find.byType(EditableText)), same(field));
      expect(field.widget.focusNode.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the Display toggle hides it', (tester) async {
      await open(
        tester,
        clock: peak,
        deepSeekPricing: false,
        favorites: ['deepseek/deepseek-chat'],
        state: offering(all),
      );
      await openPicker(tester);
      expect(row('favorite-deepseek/deepseek-chat'), findsOneWidget);
      expect(signals(), findsNothing);
      // A group row is back to its one line.
      expect(
        tester.widget<ListTile>(row('model-deepseek/deepseek-pro')).subtitle,
        isNull,
      );
    });

    testWidgets('in the sheet it leaves the long press to the favorite', (
      tester,
    ) async {
      final (_, handle) = await open(
        tester,
        size: phone,
        clock: peak,
        state: offering([_alpha, chat]),
      );
      await openPicker(tester);
      await tester.longPress(signal('model-deepseek/deepseek-chat'));
      await tester.pumpAndSettle();
      expect(preferences.favorites(_server), ['deepseek/deepseek-chat']);
      expect(find.text(l10n.composerDeepSeekPeakTooltip), findsNothing);
      expect(switches(handle), isEmpty);
      // A tap picks the model, as anywhere on the row.
      await tester.tap(signal('favorite-deepseek/deepseek-chat'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(switches(handle), ['model:deepseek/deepseek-chat']);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('in the dialog a long press explains it', (tester) async {
      final (_, handle) = await open(
        tester,
        clock: peak,
        state: offering([_alpha, chat]),
      );
      await openPicker(tester);
      await tester.longPress(signal('model-deepseek/deepseek-chat'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(l10n.composerDeepSeekPeakTooltip), findsOneWidget);
      expect(find.byType(Dialog), findsOneWidget);
      expect(switches(handle), isEmpty);
      expect(preferences.favorites(_server), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('it stays while the session cannot switch', (tester) async {
      final (live, handle) = await open(
        tester,
        clock: peak,
        state: offering([_alpha, chat]),
      );
      await openPicker(tester);
      handle.emit(
        SessionLiveView(
          session: live.summary.info.ref,
          phase: SessionLivePhase.reconnecting,
          state: liveState(live.summary.info.ref),
        ),
      );
      await tester.pumpAndSettle();
      final tile = row('model-deepseek/deepseek-chat');
      expect(tester.widget<ListTile>(tile).enabled, isFalse);
      expect(signal('model-deepseek/deepseek-chat'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a session model not offered here has it as the chip does', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 7, 0, 59, 30);
      for (final (model, shown) in [(routed, true), (other, false)]) {
        await open(
          tester,
          clock: () => now,
          state: SessionSelectionState(
            selection: _selection(model),
            models: [_alpha],
          ),
        );
        await openPicker(tester);
        expect(find.text(l10n.liveSelectionNotOffered), findsOneWidget);
        expect(signals(), shown ? findsOneWidget : findsNothing);
        if (shown) {
          expect(text(tester, signal('current')), deepSeekOffPeakLabel);
          // No listed model needs the timer: the session's own keeps it.
          now = DateTime.utc(2026, 12, 7, 1, 0, 1);
          await tester.pump(const Duration(seconds: 31));
          expect(text(tester, signal('current')), deepSeekPeakLabel);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('a screen reader hears it as part of the row', (tester) async {
      final semantics = tester.ensureSemantics();
      await open(
        tester,
        size: phone,
        clock: peak,
        state: offering([_alpha, chat]),
      );
      await openPicker(tester);
      final label = tester
          .getSemantics(row('model-deepseek/deepseek-chat'))
          .label;
      expect(label, contains('Model deepseek-chat'));
      expect(label, contains(l10n.composerDeepSeekPeakTooltip));
      // The favorite's action stays on that same node (#516).
      tester.semantics.customAction(
        find.semantics.byLabel(
          RegExp(RegExp.escape(l10n.composerDeepSeekPeakTooltip)),
        ),
        CustomSemanticsAction(label: l10n.liveModelFavoriteAdd),
      );
      await tester.pumpAndSettle();
      expect(preferences.favorites(_server), ['deepseek/deepseek-chat']);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final (name, favorites, key) in [
      ('group', <String>[], 'model-deepseek/deepseek-long'),
      (
        'favorite',
        ['deepseek/deepseek-long'],
        'favorite-deepseek/deepseek-long',
      ),
    ]) {
      testWidgets('a narrow $name row keeps its name and controls', (
        tester,
      ) async {
        final long = ModelEntry(
          id: 'deepseek-long',
          providerId: 'deepseek',
          label: 'DeepSeek Long Model Name',
          variants: const ['low', 'high'],
        );
        Future<Rect> title({required bool pricing}) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await open(
            tester,
            size: const Size(320, 640),
            locale: const Locale('ar'),
            textScale: 2,
            favorites: favorites,
            clock: offPeak,
            deepSeekPricing: pricing,
            state: SessionSelectionState(
              selection: _selection(long, 'high'),
              models: [long],
              providers: const {'deepseek': 'DeepSeek Official Provider'},
            ),
          );
          await openPicker(tester);
          expect(tester.takeException(), isNull);
          return tester.getRect(
            find.descendant(of: row(key), matching: find.text(long.label)),
          );
        }

        final plain = await title(pricing: false);
        final signed = await title(pricing: true);
        expect(signed.width, plain.width);
        final tile = tester.getRect(row(key));
        final mark = tester.getRect(signal(key));
        expect(tile.contains(mark.topLeft), isTrue);
        expect(tile.contains(mark.bottomRight), isTrue);
        expect(mark.top, greaterThanOrEqualTo(signed.bottom));
        if (favorites.isNotEmpty) {
          final provider = tester.getRect(
            find.descendant(
              of: row(key),
              matching: find.text('DeepSeek Official Provider'),
            ),
          );
          expect(provider.overlaps(mark), isFalse);
        }
        final menu = tester.getRect(
          find.byKey(ValueKey('live-selection-variant-menu-$key')),
        );
        expect(menu.overlaps(mark), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });

  for (final (name, size, locale, finder) in [
    ('mobile_light', const Size(390, 844), const Locale('en'), BottomSheet),
    ('mobile_ar_rtl', const Size(390, 844), const Locale('ar'), BottomSheet),
    ('desktop_light', const Size(1280, 800), const Locale('en'), Dialog),
  ]) {
    testWidgets('model picker, $name', (tester) async {
      await open(
        tester,
        favorites: ['opencode/zen'],
        recents: ['other/gamma'],
        size: size,
        locale: locale,
        theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      );
      await openPicker(tester);
      await expectLater(
        find.byType(finder),
        matchesGoldenFile('goldens/model_picker_$name.png'),
      );
    });
  }

  group('details of a model (#693)', () {
    final full = ModelEntry(
      id: 'full',
      providerId: 'prov',
      label: 'Full',
      contextLimit: 200000,
      outputLimit: 0,
      inputModalities: const {'text': true, 'image': true, 'audio': false},
      tools: false,
    );
    SessionSelectionState state({bool canChange = true}) =>
        SessionSelectionState(
          selection: _selection(_alpha),
          models: [_alpha, full],
          providers: const {'prov': 'Provider'},
          loading: !canChange,
        );
    final button = find.byKey(
      const ValueKey('live-selection-details-model-prov/full'),
    );
    final dialog = find.byKey(const ValueKey('model-details'));

    testWidgets('show only what is stated, and pick nothing', (tester) async {
      for (final size in const [Size(400, 900), Size(800, 900)]) {
        final (_, handle) = await open(tester, state: state(), size: size);
        await openPicker(tester);
        expect(button, findsOneWidget);
        // The provider and the price are on the row already.
        expect(
          find.byKey(const ValueKey('live-selection-details-model-prov/alpha')),
          findsNothing,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        final texts = [
          for (final text in tester.widgetList<SelectableText>(
            find.descendant(of: dialog, matching: find.byType(SelectableText)),
          ))
            text.data,
        ];
        expect(texts, [
          'Provider: Provider',
          'Context limit: 200,000 tokens',
          'Accepts: Text, Image',
          'Cannot use tools',
        ]);
        await tester.tap(find.byKey(const ValueKey('message-info-close')));
        await tester.pumpAndSettle();
        expect(row('model-prov/full'), findsOneWidget);
        expect(switches(handle), isEmpty);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('leave the long press of the sheet to the favorite', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester, state: state(), size: const Size(400, 900));
      await openPicker(tester);
      final actions = [
        for (final widget in tester.widgetList<Semantics>(
          find.ancestor(of: button, matching: find.byType(Semantics)),
        ))
          ...?widget.properties.customSemanticsActions?.keys.map(
            (action) => action.label,
          ),
      ];
      expect(actions, [l10n.liveModelFavoriteAdd, l10n.modelDetails]);
      await tester.longPress(button);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(preferences.favorites(_server), ['prov/full']);
      semantics.dispose();
    });

    testWidgets('fit a narrow phone with large text', (tester) async {
      for (final locale in const [Locale('en'), Locale('ar')]) {
        await open(
          tester,
          state: state(),
          size: const Size(320, 700),
          textScale: 2,
          locale: locale,
        );
        await openPicker(tester);
        final name = tester.getSize(find.text('Full'));
        expect(name.width, greaterThan(60));
        expect(tester.getSize(button), const Size(48, 48));
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(dialog, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });
}
