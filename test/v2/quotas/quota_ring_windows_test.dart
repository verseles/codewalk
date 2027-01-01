import 'dart:math' as math;

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_ring.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk/shared/theme/contrast_color.dart';
import 'package:codewalk/shared/widgets/usage_ring.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';

final class _Task implements ProviderQuotaTask {
  _Task(this._fetch);
  final ProviderQuotaFetch _fetch;
  @override
  Stream<ProviderQuotaReport> get reports => const Stream.empty();
  @override
  Future<ProviderQuotaFetch> get result => Future.value(_fetch);
  @override
  void cancel() {}
}

final class _Source implements ProviderQuotaSource {
  _Source(this._fetch);
  final ProviderQuotaFetch _fetch;
  @override
  Future<ProviderDetection> detect() async => ProviderDetection(
    availability: ProviderLoginAvailability.available,
    connected: [for (final report in _fetch.reports) report.provider],
  );
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _Task(_fetch);

  @override
  void close() {}
}

final _now = DateTime.utc(2027, 1, 1, 12);

ProviderQuotaWindow _window(
  QuotaWindowKind kind,
  num used, {
  Duration? length,
  Duration resetsIn = const Duration(hours: 2),
  String? scope,
  bool ownService = true,
}) => ProviderQuotaWindow(
  kind: kind,
  length: kind == QuotaWindowKind.rolling
      ? length ?? const Duration(hours: 5)
      : null,
  scope: scope,
  usedPercent: used,
  resetsAt: _now.add(resetsIn),
  ownService: ownService,
);

ProviderQuotaWindow _short(num used, {Duration? length, Duration? resetsIn}) =>
    _window(
      QuotaWindowKind.rolling,
      used,
      length: length,
      resetsIn: resetsIn ?? const Duration(hours: 2),
    );
ProviderQuotaWindow _weekly(num used, {String? scope, bool own = true}) =>
    _window(QuotaWindowKind.weekly, used, scope: scope, ownService: own);
ProviderQuotaWindow _monthly(num used) =>
    _window(QuotaWindowKind.monthly, used);
ProviderQuotaWindow _spend(num used) =>
    _window(QuotaWindowKind.balance, used, scope: 'spend');

enum _Hue { blue, yellow, red }

_Hue _hue(Color color) {
  final hue = HSVColor.fromColor(color).hue;
  return switch (hue) {
    > 190 && < 250 => _Hue.blue,
    > 35 && < 65 => _Hue.yellow,
    < 15 || > 345 => _Hue.red,
    _ => throw StateError('$color has the hue $hue'),
  };
}

void main() {
  late AppPreferencesController preferences;
  late ProviderQuotaController controller;

  Future<void> pump(
    WidgetTester tester,
    List<ProviderQuotaWindow> windows, {
    QuotaProvider provider = QuotaProvider.openCodeGo,
    ThemeData? theme,
  }) async {
    final repo = MemoryProfiles()
      ..profiles.add(
        EndpointProfile(
          id: 'profile-1',
          label: 'Profile 1',
          endpoint: Uri.parse('https://p.example/'),
        ),
      )
      ..secrets['profile-1'] = 'pw';
    final hosts = HostsController(repository: repo, prober: FakeProber());
    await hosts.load();
    final store = V2MetadataStore(backend: FakeMetadataBackend());
    preferences = AppPreferencesController(store: store);
    addTearDown(preferences.dispose);
    await preferences.initialize();
    controller = ProviderQuotaController(
      hosts: hosts,
      store: store,
      factory: (_, _) => _Source(
        ProviderQuotaFetch(
          availability: ProviderLoginAvailability.available,
          fetchedAt: _now,
          reports: [
            ProviderQuotaReport(
              provider: provider,
              status: ProviderQuotaStatus.ok,
              observedAt: _now,
              windows: windows,
            ),
          ],
        ),
      ),
      now: () => _now,
      foreground: () => true,
    );
    addTearDown(controller.dispose);
    final lease = controller.watch('profile-1');
    addTearDown(lease.close);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ProviderQuotaController?>.value(
            value: controller,
          ),
          ChangeNotifierProvider<AppPreferencesController?>.value(
            value: preferences,
          ),
        ],
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: ProviderQuotaRingButton(
                profileId: 'profile-1',
                provider: provider,
                compact: false,
                now: () => _now,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  UsageRing ring(WidgetTester tester) =>
      tester.widget<UsageRing>(find.byType(UsageRing));
  Map<_Hue, double> arcs(WidgetTester tester) => {
    for (final arc in ring(tester).arcs)
      _hue(arc.color): (arc.fraction * 100).roundToDouble(),
  };
  String tooltip(WidgetTester tester) =>
      tester.widget<Tooltip>(find.byType(Tooltip).first).message!;

  testWidgets('each window has its color (#781)', (tester) async {
    await pump(tester, [_short(20), _weekly(50), _monthly(80)]);
    expect(arcs(tester), {_Hue.blue: 20, _Hue.yellow: 50, _Hue.red: 80});
    expect(ring(tester).state, UsageRingState.ok);
    expect(ring(tester).badge, isNull);
    final lines = tooltip(tester).split('\n');
    expect(lines, hasLength(4));
    expect(lines[1], allOf(contains('5'), contains('20%')));
    expect(lines[2], contains('50%'));
    expect(lines[3], contains('80%'));
  });

  testWidgets('the only window is blue, whichever it is', (tester) async {
    for (final window in [_short(30), _weekly(30), _monthly(30), _spend(30)]) {
      await pump(tester, [window]);
      expect(arcs(tester), {_Hue.blue: 30}, reason: '${window.kind}');
      expect(tooltip(tester), isNot(contains('\n')));
    }
  });

  testWidgets('two of them keep their own colors', (tester) async {
    await pump(tester, [_weekly(40), _monthly(10)]);
    expect(arcs(tester), {_Hue.yellow: 40, _Hue.red: 10});
  });

  testWidgets('the most used of each kind stands for it', (tester) async {
    await pump(tester, [
      _short(5),
      _weekly(20),
      _weekly(60, scope: 'Opus'),
      _weekly(35, scope: 'Sonnet'),
    ], provider: QuotaProvider.anthropic);
    expect(arcs(tester), {_Hue.blue: 5, _Hue.yellow: 60});

    await pump(tester, [
      _short(10),
      _weekly(20),
      _spend(70),
    ], provider: QuotaProvider.chatGpt);
    expect(arcs(tester), {_Hue.blue: 10, _Hue.yellow: 20, _Hue.red: 70});

    // Another group of the same login is not Gemini's.
    await pump(tester, [
      _short(10),
      _weekly(20),
      _weekly(95, scope: 'Claude and GPT models', own: false),
    ], provider: QuotaProvider.gemini);
    expect(arcs(tester), {_Hue.blue: 10, _Hue.yellow: 20});
  });

  testWidgets('a service that tells only the length of a window', (
    tester,
  ) async {
    await pump(tester, [
      _short(10),
      _short(20, length: const Duration(days: 30)),
    ], provider: QuotaProvider.chatGpt);
    expect(arcs(tester), {_Hue.blue: 10, _Hue.red: 20});
  });

  testWidgets('a badge tells that one is close to its limit', (tester) async {
    await pump(tester, [_short(10), _weekly(84)]);
    expect(ring(tester).badge, isNull);
    await pump(tester, [_short(10), _weekly(85)]);
    expect(ring(tester).badge, Symbols.warning);
    await pump(tester, [
      _short(10, resetsIn: const Duration(minutes: -1)),
      _weekly(85),
    ]);
    expect(ring(tester).badge, Symbols.warning);
    await pump(tester, [
      _short(90, resetsIn: const Duration(minutes: -1)),
      _weekly(20),
    ]);
    expect(ring(tester).badge, Symbols.schedule);
    expect(ring(tester).state, UsageRingState.ok);
    expect(ring(tester).arcs.map((arc) => arc.stale), [true, false]);
    await pump(tester, [
      _short(10, resetsIn: const Duration(minutes: -1)),
      _weekly(101),
    ]);
    expect(ring(tester).badge, Symbols.error_outline);
    final l10n = V2Localizations.of(tester.element(find.byType(UsageRing)));
    expect(
      tooltip(tester).split('\n').last,
      allOf(contains('101'), contains(l10n.providerQuotaResetsAt('').trim())),
    );
    await pump(tester, [_short(10, resetsIn: const Duration(minutes: -1))]);
    expect(ring(tester).state, UsageRingState.stale);
  });

  testWidgets('what is left fills the arcs, when chosen', (tester) async {
    await pump(tester, [_short(20), _weekly(90)]);
    preferences.setQuotaShowRemaining(true);
    await tester.pump();
    expect(arcs(tester), {_Hue.blue: 80, _Hue.yellow: 10});
    expect(ring(tester).badge, Symbols.warning);
  });

  testWidgets('only the most used one, when chosen', (tester) async {
    await pump(tester, [_short(20), _weekly(70)]);
    preferences.setQuotaRingEveryWindow(false);
    await tester.pump();
    final context = tester.element(find.byType(UsageRing));
    expect(ring(tester).arcs, isEmpty);
    expect(ring(tester).fraction, closeTo(0.7, 1e-9));
    expect(ring(tester).color, Theme.of(context).colorScheme.tertiary);
    expect(tooltip(tester), isNot(contains('\n')));
  });

  testWidgets('the panel tells the colors', (tester) async {
    await pump(tester, [
      _short(20),
      _weekly(50),
      _weekly(10, scope: 'Opus'),
      _monthly(80),
    ]);
    await tester.tap(find.byType(ProviderQuotaRingButton));
    await tester.pumpAndSettle();
    List<_Hue> dots() => [
      for (final icon in tester.widgetList<Icon>(find.byIcon(Icons.circle)))
        _hue(icon.color!),
    ];
    expect(dots(), [_Hue.blue, _Hue.yellow, _Hue.red]);
    preferences.setQuotaRingEveryWindow(false);
    await tester.pumpAndSettle();
    expect(dots(), isEmpty);
  });

  testWidgets('the colors show on light, dark and black', (tester) async {
    for (final scheme in [
      ColorScheme.fromSeed(seedColor: Colors.teal),
      ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
      ColorScheme.fromSeed(
        seedColor: Colors.teal,
        brightness: Brightness.dark,
        surface: Colors.black,
      ),
      ColorScheme.fromSeed(seedColor: Colors.teal, surface: Colors.white),
    ]) {
      await pump(tester, [
        _short(20),
        _weekly(50),
        _monthly(80),
      ], theme: ThemeData(colorScheme: scheme));
      await tester.pumpAndSettle();
      expect(arcs(tester).keys, _Hue.values);
      for (final arc in ring(tester).arcs) {
        expect(
          contrastRatio(arc.color, scheme.surface),
          greaterThanOrEqualTo(3),
        );
      }
    }
  });

  testWidgets('each reset that the ring shows is read once', (tester) async {
    await pump(tester, [
      _short(10, resetsIn: const Duration(minutes: -2)),
      _window(
        QuotaWindowKind.weekly,
        90,
        resetsIn: const Duration(minutes: -1),
      ),
      _monthly(50),
    ]);
    var now = _now;
    final driver = ProviderQuotaLeaseDriver(
      onResetPassed: () {},
      now: () => now,
    );
    addTearDown(driver.dispose);
    final asked = <Map<QuotaProvider, Set<String>>>[];
    final spy = _SpyController(controller, asked);
    void sync({bool everyWindow = true}) => driver.sync(
      controller: spy,
      profileId: 'profile-1',
      sessionKey: null,
      pinnedProviders: {QuotaProvider.openCodeGo},
      everyWindow: everyWindow,
    );
    sync();
    expect(asked.single[QuotaProvider.openCodeGo], hasLength(2));
    sync();
    expect(asked, hasLength(1), reason: 'both were asked at once');
    now = now.add(const Duration(hours: 3));
    sync();
    expect(asked, hasLength(2), reason: 'the monthly one reset since');
  });

  group('arcs over one another', () {
    const gap = 0.05;
    List<double> drawn(List<double> values) => spreadRingArcs(
      values,
      gap: gap,
    ).map((v) => (v * 1000).round() / 1000).toList();

    test('apart, each stays as it is', () {
      expect(drawn([0.2, 0.5, 0.8]), [0.2, 0.5, 0.8]);
      expect(drawn([0.8, 0.2]), [0.8, 0.2]);
      expect(drawn([0.3]), [0.3]);
      expect(drawn([0.01, 0.5]), [0.05, 0.5], reason: 'a small one shows too');
      expect(drawn([]), isEmpty);
    });

    test('close or equal, all of them show', () {
      expect(drawn([0.5, 0.5, 0.5]), [0.5, 0.55, 0.6]);
      expect(drawn([0.52, 0.5]), [0.55, 0.5]);
      expect(drawn([1, 1, 1]), [0.9, 0.95, 1]);
      expect(drawn([0.99, 0.2, 0.98]), [1, 0.2, 0.95]);
    });

    test('whatever they are', () {
      final random = math.Random(7);
      for (var i = 0; i < 2000; i++) {
        final values = [for (var j = 0; j < 3; j++) random.nextDouble()];
        final result = spreadRingArcs(values, gap: gap)..sort();
        expect(result.last, lessThanOrEqualTo(1));
        expect(result[0], greaterThanOrEqualTo(0));
        expect(result[1] - result[0], greaterThanOrEqualTo(gap - 1e-9));
        expect(result[2] - result[1], greaterThanOrEqualTo(gap - 1e-9));
      }
    });
  });
}

/// Notes what the lease driver asks to read again, and says that it started.
final class _SpyController implements ProviderQuotaController {
  _SpyController(this._inner, this._asked);
  final ProviderQuotaController _inner;
  final List<Map<QuotaProvider, Set<String>>> _asked;

  @override
  bool supports(String profileId) => _inner.supports(profileId);
  @override
  Set<QuotaProvider> enabled(String profileId) => _inner.enabled(profileId);
  @override
  ProviderQuotaView? view(String profileId) => _inner.view(profileId);
  @override
  ProviderQuotaLease watch(String profileId, {bool keepFresh = false}) =>
      _inner.watch(profileId);
  @override
  void ensureFresh(String profileId) {}
  @override
  ResetRefreshOutcome refreshExpiredResets(
    String profileId,
    Map<QuotaProvider, Set<String>> expiredResets, {
    required void Function(Set<String> dispatchedKeys) onDispatched,
  }) {
    _asked.add(expiredResets);
    onDispatched({for (final keys in expiredResets.values) ...keys});
    return ResetRefreshOutcome.started;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
