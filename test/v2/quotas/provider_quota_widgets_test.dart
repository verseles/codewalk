import 'dart:async';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_brand.dart';
import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_widgets.dart';
import 'package:codewalk/features/quotas/quota_bar.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';

const profileId = 'server-aaaa';

final class ScriptedSource implements ProviderQuotaSource {
  ScriptedSource(this.answer);
  ProviderQuotaFetch Function(Set<QuotaProvider>) answer;
  Set<QuotaProvider> connected = const {};

  /// Holds the end of each read; [tell] speaks before it.
  Completer<void>? hold;
  _Task? _last;
  var reads = 0;

  void tell(ProviderQuotaReport report) => _last!.early.add(report);

  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) {
    reads++;
    final hold = this.hold;
    return _last = _Task(
      hold == null
          ? Future.value(answer(enabled))
          : hold.future.then((_) => answer(enabled)),
    );
  }

  @override
  Future<ProviderDetection> detect() async => ProviderDetection(
    availability: ProviderLoginAvailability.available,
    connected: connected,
  );

  @override
  void close() {}
}

final class _Task implements ProviderQuotaTask {
  _Task(this.result);
  final early = StreamController<ProviderQuotaReport>();
  @override
  final Future<ProviderQuotaFetch> result;
  @override
  Stream<ProviderQuotaReport> get reports => early.stream;
  @override
  void cancel() => unawaited(early.close());
}

/// A store that never answers.
final class _SilentBackend implements MetadataBackend {
  @override
  Future<Object?> read(String key) => Completer<Object?>().future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final at = DateTime.utc(2026, 11, 29, 12);

/// What the controller reads as now.
var clock = at;

ProviderQuotaReport report(
  QuotaProvider provider,
  List<ProviderQuotaWindow> windows, {
  ProviderQuotaStatus status = ProviderQuotaStatus.ok,
  String? modelProviderId,
  ProviderQuotaAccountSource accountSource =
      ProviderQuotaAccountSource.connectedLogin,
  DateTime? observedAt,
}) => ProviderQuotaReport(
  provider: provider,
  status: status,
  observedAt: observedAt ?? at,
  windows: windows,
  modelProviderIds: [?modelProviderId],
  accountSource: accountSource,
);

void main() {
  late HostsController hosts;
  late ProviderQuotaController quotas;
  late ScriptedSource source;
  late AppPreferencesController preferences;

  setUp(() async {
    clock = at;
    final repository = MemoryProfiles();
    repository.profiles.add(
      EndpointProfile(
        id: profileId,
        label: 'Home',
        endpoint: Uri.parse('https://home.example/'),
      ),
    );
    repository.secrets[profileId] = 'pw';
    hosts = HostsController(repository: repository, prober: FakeProber());
    await hosts.load();
    preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    await preferences.initialize();
    source = ScriptedSource(
      (enabled) => ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: at,
        reports: [
          if (enabled.contains(QuotaProvider.chatGpt))
            report(QuotaProvider.chatGpt, [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.rolling,
                length: const Duration(hours: 5),
                usedPercent: 42,
              ),
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 71,
              ),
            ], modelProviderId: 'openai'),
          if (enabled.contains(QuotaProvider.deepSeek))
            report(QuotaProvider.deepSeek, [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.balance,
                remaining: 12.5,
                currency: 'USD',
              ),
            ], modelProviderId: 'deepseek'),
          if (enabled.contains(QuotaProvider.openRouter))
            report(
              QuotaProvider.openRouter,
              const [],
              status: ProviderQuotaStatus.loginExpired,
              modelProviderId: 'openrouter',
            ),
        ],
      ),
    );
    quotas = ProviderQuotaController(
      hosts: hosts,
      store: V2MetadataStore(backend: FakeMetadataBackend()),
      factory: (_, _) => source,
      now: () => clock,
      foreground: () => true,
    );
  });

  tearDown(() {
    quotas.dispose();
    preferences.dispose();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool scroll = true,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<HostsController>.value(value: hosts),
          ChangeNotifierProvider<ProviderQuotaController?>.value(value: quotas),
          ChangeNotifierProvider<AppPreferencesController>.value(
            value: preferences,
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: scroll ? SingleChildScrollView(child: child) : child,
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
      return;
    }
    // A read held open keeps its ring turning: it never settles.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  testWidgets('with every service off the section points to the settings', (
    tester,
  ) async {
    await pump(tester, const ProviderQuotaSection(profileId: profileId));
    expect(
      find.text('Provider quotas are off for this server.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('provider-quota-open-settings')),
      findsOneWidget,
    );
    expect(source.reads, 0);
  });

  testWidgets('enabled services show their windows, balances and states', (
    tester,
  ) async {
    for (final provider in [
      QuotaProvider.chatGpt,
      QuotaProvider.deepSeek,
      QuotaProvider.openRouter,
    ]) {
      await quotas.setEnabled(profileId, provider, true);
    }
    await pump(tester, const ProviderQuotaSection(profileId: profileId));
    expect(source.reads, 1);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('5 h'), findsOneWidget);
    expect(find.text('42% used'), findsOneWidget);
    expect(find.text('Weekly'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('\$12.50 left'), findsOneWidget);
    expect(
      find.text('Login expired; use the service in OpenCode to renew it'),
      findsOneWidget,
    );
    expect(find.byType(QuotaBar), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('provider-quota-refresh')));
    await tester.pumpAndSettle();
    expect(source.reads, 1, reason: 'refresh waits a short gap');
  });

  testWidgets('each service leaves its loading text as it answers (#660)', (
    tester,
  ) async {
    await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
    await quotas.setEnabled(profileId, QuotaProvider.openRouter, true);
    source.hold = Completer<void>();
    await pump(
      tester,
      const ProviderQuotaSection(profileId: profileId),
      settle: false,
    );
    const loading = 'Reading quotas…';
    Finder inRow(QuotaProvider provider, String text) => find.descendant(
      of: find.byKey(ValueKey('provider-quota-row-${provider.name}')),
      matching: find.text(text),
    );
    expect(inRow(QuotaProvider.deepSeek, loading), findsOneWidget);
    expect(inRow(QuotaProvider.openRouter, loading), findsOneWidget);
    source.tell(
      report(QuotaProvider.deepSeek, [
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          remaining: 12.5,
          currency: 'USD',
        ),
      ]),
    );
    await tester.pump();
    await tester.pump();
    expect(inRow(QuotaProvider.deepSeek, '\$12.50 left'), findsOneWidget);
    expect(inRow(QuotaProvider.deepSeek, loading), findsNothing);
    expect(inRow(QuotaProvider.openRouter, loading), findsOneWidget);
    // The round goes on: no time, no refresh button yet.
    expect(find.textContaining('Updated'), findsNothing);
    expect(find.byKey(const ValueKey('provider-quota-refresh')), findsNothing);
    source.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text(loading), findsNothing);
    expect(find.textContaining('Updated'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('provider-quota-refresh')),
      findsOneWidget,
    );
  });

  group('a row just read flashes (#661)', () {
    ProviderQuotaReport balance(
      QuotaProvider provider, {
      ProviderQuotaStatus status = ProviderQuotaStatus.ok,
    }) => report(
      provider,
      [
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          remaining: 12.5,
          currency: 'USD',
        ),
      ],
      status: status,
      observedAt: clock,
    );

    setUp(() {
      source.answer = (enabled) => ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: clock,
        reports: [for (final provider in enabled) balance(provider)],
      );
    });

    /// The wash is the only thing the row itself paints behind its content.
    void expectFlash(WidgetTester tester, QuotaProvider provider, Object on) {
      final paint = find
          .descendant(
            of: find.byKey(ValueKey('provider-quota-row-${provider.name}')),
            matching: find.byType(CustomPaint),
          )
          .first;
      expect(tester.renderObject(paint), on);
    }

    PaintPattern wash(double alpha) => paints
      ..rrect(
        color: ThemeData().colorScheme.onSurface.withValues(alpha: alpha),
      );

    final noWash = isNot(paints..rrect());

    /// Lets a refresh start and answer without passing any test time.
    Future<void> refresh(WidgetTester tester) async {
      clock = clock.add(const Duration(seconds: 61));
      await tester.tap(find.byKey(const ValueKey('provider-quota-refresh')));
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
    }

    testWidgets('also with equal numbers, and moves nothing', (tester) async {
      await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
      await pump(tester, const ProviderQuotaSection(profileId: profileId));
      final row = find.byKey(const ValueKey('provider-quota-row-deepSeek'));
      final before = tester.getRect(row);
      expectFlash(tester, QuotaProvider.deepSeek, noWash);
      await refresh(tester);
      expect(source.reads, 2);
      expectFlash(tester, QuotaProvider.deepSeek, wash(0.12));
      await tester.pump(const Duration(milliseconds: 400));
      expectFlash(tester, QuotaProvider.deepSeek, wash(0.06));
      expect(tester.getRect(row), before);
      await tester.pumpAndSettle();
      expectFlash(tester, QuotaProvider.deepSeek, noWash);
    });

    testWidgets('on its first answer, not on the others', (tester) async {
      await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
      await quotas.setEnabled(profileId, QuotaProvider.openRouter, true);
      source.hold = Completer<void>();
      await pump(
        tester,
        const ProviderQuotaSection(profileId: profileId),
        settle: false,
      );
      source.tell(balance(QuotaProvider.deepSeek));
      source.tell(
        balance(QuotaProvider.openRouter, status: ProviderQuotaStatus.network),
      );
      await tester.pump();
      await tester.pump();
      expectFlash(tester, QuotaProvider.deepSeek, wash(0.12));
      expectFlash(tester, QuotaProvider.openRouter, noWash);
      source.hold!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('never on opening with numbers already read', (tester) async {
      await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
      final lease = quotas.watch(profileId);
      await tester.pumpAndSettle();
      expect(quotas.view(profileId)!.reports, isNotEmpty);
      await pump(
        tester,
        const ProviderQuotaSection(profileId: profileId),
        settle: false,
      );
      expect(find.text('\$12.50 left'), findsOneWidget);
      expectFlash(tester, QuotaProvider.deepSeek, noWash);
      lease.close();
    });

    testWidgets('not when a service above it is turned off', (tester) async {
      await quotas.setEnabled(profileId, QuotaProvider.openRouter, true);
      await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
      source.answer = (_) => ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: clock,
        reports: [
          balance(QuotaProvider.openRouter),
          report(
            QuotaProvider.deepSeek,
            const [],
            observedAt: clock.add(const Duration(seconds: 1)),
          ),
        ],
      );
      await pump(tester, const ProviderQuotaSection(profileId: profileId));
      await quotas.setEnabled(profileId, QuotaProvider.openRouter, false);
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('provider-quota-row-openRouter')),
        findsNothing,
      );
      expectFlash(tester, QuotaProvider.deepSeek, noWash);
    });

    testWidgets('without movement when motion is reduced', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
      await pump(tester, const ProviderQuotaSection(profileId: profileId));
      await refresh(tester);
      expectFlash(tester, QuotaProvider.deepSeek, wash(0.12));
      await tester.pump(const Duration(milliseconds: 700));
      expectFlash(tester, QuotaProvider.deepSeek, wash(0.12));
      await tester.pump(const Duration(milliseconds: 200));
      expectFlash(tester, QuotaProvider.deepSeek, noWash);
    });
  });

  testWidgets('a service left without an answer does not read forever', (
    tester,
  ) async {
    source.answer = (_) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: at,
    );
    await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
    await pump(tester, const ProviderQuotaSection(profileId: profileId));
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('Reading quotas…'), findsNothing);
  });

  testWidgets('a server that refuses the app shows why, without rows', (
    tester,
  ) async {
    source.answer = (_) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.unauthorized,
      fetchedAt: at,
    );
    await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
    await pump(tester, const ProviderQuotaSection(profileId: profileId));
    expect(
      find.text('The server refused this app’s credentials.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('provider-quota-row-deepSeek')),
      findsNothing,
    );
  });

  testWidgets('a model group shows the tightest window of its service', (
    tester,
  ) async {
    await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
    await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
    await pump(
      tester,
      const Column(
        children: [
          ProviderQuotaWatch(profileId: profileId),
          ProviderQuotaGroupBar(
            profileId: profileId,
            modelProviderId: 'openai',
          ),
          ProviderQuotaGroupBar(
            profileId: profileId,
            modelProviderId: 'deepseek',
          ),
          ProviderQuotaGroupBar(
            profileId: profileId,
            modelProviderId: 'mistral',
          ),
        ],
      ),
    );
    expect(
      find.byKey(const ValueKey('provider-quota-group-bar')),
      findsOneWidget,
    );
    expect(find.text('71% · Weekly'), findsOneWidget);
    expect(find.text('\$12.50 left'), findsOneWidget);
  });

  /// The panel and the picker's bar of the same service.
  const bothSurfaces = Column(
    children: [
      ProviderQuotaSection(profileId: profileId),
      ProviderQuotaGroupBar(profileId: profileId, modelProviderId: 'openai'),
    ],
  );

  testWidgets('the bar style applies to the panel and the picker (#664)', (
    tester,
  ) async {
    await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
    await pump(tester, bothSurfaces);
    expect(find.byType(QuotaBar), findsNWidgets(3));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    preferences.setQuotaBarBlocks(false);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNWidgets(3));
  });

  testWidgets('what is left shows in the panel and the picker (#665)', (
    tester,
  ) async {
    source.answer = (_) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: at,
      reports: [
        report(QuotaProvider.chatGpt, [
          ProviderQuotaWindow(
            kind: QuotaWindowKind.rolling,
            length: const Duration(hours: 5),
            usedPercent: 42,
          ),
          ProviderQuotaWindow(kind: QuotaWindowKind.weekly, usedPercent: 120),
          ProviderQuotaWindow(
            kind: QuotaWindowKind.balance,
            remaining: 12.5,
            currency: 'USD',
          ),
          ProviderQuotaWindow(kind: QuotaWindowKind.monthly, unlimited: true),
          ProviderQuotaWindow(kind: QuotaWindowKind.monthly, scope: 'chat'),
        ], modelProviderId: 'openai'),
      ],
    );
    await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
    await pump(tester, bothSurfaces);
    expect(find.text('42% used'), findsOneWidget);
    expect(find.text('120% used'), findsOneWidget);
    expect(find.text('120% · Weekly'), findsOneWidget);

    preferences.setQuotaShowRemaining(true);
    await tester.pump();
    expect(find.text('58% left'), findsOneWidget);
    expect(find.text('0% left'), findsOneWidget);
    // The tightest window is still the most used one.
    expect(find.text('0% left · Weekly'), findsOneWidget);
    expect(find.textContaining('used'), findsNothing);
    // What has no percentage stays.
    expect(find.text('\$12.50 left'), findsOneWidget);
    expect(find.text('Unlimited'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
  });

  testWidgets('a narrow picker with enlarged text keeps its bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    source.answer = (_) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: at,
      reports: [
        report(QuotaProvider.gemini, [
          ProviderQuotaWindow(
            kind: QuotaWindowKind.weekly,
            scope: 'Claude and GPT models',
            usedPercent: 71,
          ),
        ], modelProviderId: 'google'),
      ],
    );
    await quotas.setEnabled(profileId, QuotaProvider.gemini, true);
    await pump(
      tester,
      const MediaQuery(
        data: MediaQueryData(
          size: Size(320, 640),
          textScaler: TextScaler.linear(1.6),
        ),
        child: Column(
          children: [
            ProviderQuotaWatch(profileId: profileId),
            ProviderQuotaGroupBar(
              profileId: profileId,
              modelProviderId: 'google',
              padding: EdgeInsets.symmetric(horizontal: 16),
            ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('71% · Weekly · Claude and GPT models'), findsOneWidget);
    // At least three whole blocks.
    expect(
      tester.getSize(find.byType(QuotaBar)).width,
      greaterThanOrEqualTo(28),
    );
  });

  testWidgets(
    'only the model picker names the program that told a reading (#663)',
    (tester) async {
      source.answer = (_) => ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: at,
        reports: [
          report(
            QuotaProvider.chatGpt,
            [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.rolling,
                length: const Duration(hours: 5),
                usedPercent: 42,
              ),
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 71,
              ),
            ],
            modelProviderId: 'openai',
            accountSource: ProviderQuotaAccountSource.codexCli,
          ),
        ],
      );
      await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
      await pump(
        tester,
        const Column(
          children: [
            ProviderQuotaSection(profileId: profileId),
            ProviderQuotaWatch(profileId: profileId),
            ProviderQuotaGroupBar(
              profileId: profileId,
              modelProviderId: 'openai',
            ),
          ],
        ),
      );
      expect(find.text('Codex'), findsOneWidget);
      expect(find.text('71% · Weekly'), findsOneWidget);
      expect(find.text('Codex CLI'), findsOneWidget);

      await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey('provider-quota-switch-$profileId-chatGpt'),
          ),
          matching: find.text('Codex'),
        ),
        findsOneWidget,
      );
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('Codex CLI'), findsNothing);
    },
  );

  testWidgets('unlimited credits alone show in the picker with their source', (
    tester,
  ) async {
    source.answer = (_) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: at,
      reports: [
        report(
          QuotaProvider.chatGpt,
          [
            ProviderQuotaWindow(
              kind: QuotaWindowKind.balance,
              scope: 'credits',
              unlimited: true,
            ),
          ],
          modelProviderId: 'openai',
          accountSource: ProviderQuotaAccountSource.codexCli,
        ),
      ],
    );
    await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
    await pump(
      tester,
      const Column(
        children: [
          ProviderQuotaWatch(profileId: profileId),
          ProviderQuotaGroupBar(
            profileId: profileId,
            modelProviderId: 'openai',
          ),
        ],
      ),
    );
    expect(find.text('Unlimited · Codex CLI'), findsOneWidget);
  });

  testWidgets('another account drops the last numbers of the first', (
    tester,
  ) async {
    await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
    final lease = quotas.watch(profileId);
    await tester.pumpAndSettle();
    expect(quotas.view(profileId)!.lastOk, isNotEmpty);
    source.answer = (_) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: at,
      reports: [
        report(
          QuotaProvider.chatGpt,
          const [],
          status: ProviderQuotaStatus.network,
          accountSource: ProviderQuotaAccountSource.codexCli,
        ),
      ],
    );
    // A service turned on reads them all again.
    await quotas.setEnabled(profileId, QuotaProvider.deepSeek, true);
    await tester.pumpAndSettle();
    final view = quotas.view(profileId)!;
    expect(
      view.reports[QuotaProvider.chatGpt]!.status,
      ProviderQuotaStatus.network,
    );
    expect(view.lastOk, isEmpty);
    lease.close();
  });

  test('a window is named by hours, minutes or neither', () {
    final l10n = V2LocalizationsEn();
    String label(Duration? length) => providerQuotaWindowLabel(
      ProviderQuotaWindow(
        kind: QuotaWindowKind.rolling,
        length: length,
        usedPercent: 1,
      ),
      l10n,
    );
    expect(label(const Duration(hours: 5)), '5 h');
    expect(label(const Duration(minutes: 15)), '15 min');
    expect(label(const Duration(minutes: 90)), '90 min');
    expect(label(const Duration(seconds: 1)), '1 min');
    expect(label(null), 'Current window');
  });

  testWidgets('a group shows nothing while its service is off', (tester) async {
    await pump(
      tester,
      const ProviderQuotaGroupBar(
        profileId: profileId,
        modelProviderId: 'openai',
      ),
    );
    expect(find.byType(QuotaBar), findsNothing);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('Claude turns on without a warning', (tester) async {
    await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
    const anthropic = ValueKey('provider-quota-switch-$profileId-anthropic');
    const openRouter = ValueKey('provider-quota-switch-$profileId-openRouter');
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('OpenCode Go'), findsOneWidget);
    expect(find.text('OpenCode Zen'), findsOneWidget);

    await tester.tap(find.byKey(openRouter));
    await tester.pumpAndSettle();
    expect(quotas.enabled(profileId), {QuotaProvider.openRouter});

    await tester.ensureVisible(find.byKey(anthropic));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(anthropic));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(quotas.enabled(profileId), {
      QuotaProvider.openRouter,
      QuotaProvider.anthropic,
    });
  });

  testWidgets(
    'a name has its logo, in the same color, in both screens (#662)',
    (tester) async {
      await quotas.setEnabled(profileId, QuotaProvider.chatGpt, true);
      void expectBrand(Finder row, Color color) {
        Finder inRow(Finder matching) =>
            find.descendant(of: row, matching: matching);
        final logo = inRow(find.byType(ProviderQuotaLogo));
        final name = inRow(find.text('Codex'));
        expect(tester.widget<ProviderQuotaLogo>(logo).color, color);
        expect(tester.widget<Text>(name).style?.color, color);
        expect(tester.getRect(logo).right, lessThan(tester.getRect(name).left));
      }

      final scheme = ThemeData().colorScheme;
      final brand = providerQuotaColor(scheme, QuotaProvider.chatGpt);
      await pump(tester, const ProviderQuotaSection(profileId: profileId));
      expectBrand(
        find.byKey(const ValueKey('provider-quota-row-chatGpt')),
        brand,
      );

      const row = ValueKey('provider-quota-switch-$profileId-chatGpt');
      await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
      expectBrand(find.byKey(row), brand);

      // Until the choices are read, the switch cannot change and looks so.
      quotas.dispose();
      quotas = ProviderQuotaController(
        hosts: hosts,
        store: V2MetadataStore(backend: _SilentBackend()),
        factory: (_, _) => source,
        now: () => at,
        foreground: () => true,
      );
      await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
      expect(tester.widget<SwitchListTile>(find.byKey(row)).onChanged, isNull);
      expectBrand(find.byKey(row), ThemeData().disabledColor);
    },
  );

  testWidgets('a service the server holds is on until turned off', (
    tester,
  ) async {
    source.connected = {QuotaProvider.deepSeek};
    await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
    const deepSeek = ValueKey('provider-quota-switch-$profileId-deepSeek');
    SwitchListTile tile() =>
        tester.widget<SwitchListTile>(find.byKey(deepSeek));
    expect(tile().value, isTrue);
    await tester.tap(find.byKey(deepSeek));
    await tester.pumpAndSettle();
    expect(tile().value, isFalse);
    expect(quotas.enabled(profileId), isEmpty);
  });

  testWidgets('a plain HTTP server turns a service on without asking', (
    tester,
  ) async {
    final repository = MemoryProfiles();
    repository.profiles.add(
      EndpointProfile(
        id: 'server-http',
        label: 'Lan',
        endpoint: Uri.parse('http://192.168.1.5:4096/'),
      ),
    );
    repository.secrets['server-http'] = 'pw';
    hosts = HostsController(repository: repository, prober: FakeProber());
    await hosts.load();
    quotas.dispose();
    quotas = ProviderQuotaController(
      hosts: hosts,
      store: V2MetadataStore(backend: FakeMetadataBackend()),
      factory: (_, _) => source,
      now: () => at,
      foreground: () => true,
    );
    await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
    await tester.tap(
      find.byKey(const ValueKey('provider-quota-switch-server-http-deepSeek')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(quotas.enabled('server-http'), {QuotaProvider.deepSeek});
  });

  testWidgets('choosing services closes the panel first', (tester) async {
    var left = 0;
    await pump(
      tester,
      ProviderQuotaSection(profileId: profileId, onLeave: () => left++),
    );
    await tester.tap(
      find.byKey(const ValueKey('provider-quota-open-settings')),
    );
    await tester.pump();
    expect(left, 1);
  });

  test('only an unofficial route that moved or changed says so', () {
    final l10n = V2LocalizationsEn();
    expect(
      providerQuotaStatusText(
        ProviderQuotaStatus.endpointChanged,
        l10n,
        provider: QuotaProvider.chatGpt,
      ),
      'The service changed its endpoint (unofficial route)',
    );
    expect(
      providerQuotaStatusText(
        ProviderQuotaStatus.unknownAnswer,
        l10n,
        provider: QuotaProvider.openCodeZen,
      ),
      'Unexpected answer from the service (unofficial route)',
    );
    expect(
      providerQuotaStatusText(
        ProviderQuotaStatus.endpointChanged,
        l10n,
        provider: QuotaProvider.openCodeGo,
      ),
      'The service changed its endpoint',
    );
    expect(
      providerQuotaStatusText(
        ProviderQuotaStatus.loginExpired,
        l10n,
        provider: QuotaProvider.chatGpt,
      ),
      l10n.providerQuotaLoginExpired,
    );
  });
}
