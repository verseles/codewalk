import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_widgets.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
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
  var reads = 0;
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) {
    reads++;
    return _Task(Future.value(answer(enabled)));
  }

  @override
  void close() {}
}

final class _Task implements ProviderQuotaTask {
  _Task(this.result);
  @override
  final Future<ProviderQuotaFetch> result;
  @override
  void cancel() {}
}

final at = DateTime.utc(2026, 11, 29, 12);

ProviderQuotaReport report(
  QuotaProvider provider,
  List<ProviderQuotaWindow> windows, {
  ProviderQuotaStatus status = ProviderQuotaStatus.ok,
  String? modelProviderId,
}) => ProviderQuotaReport(
  provider: provider,
  status: status,
  observedAt: at,
  windows: windows,
  modelProviderIds: [?modelProviderId],
);

void main() {
  late HostsController hosts;
  late ProviderQuotaController quotas;
  late ScriptedSource source;

  setUp(() async {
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
      now: () => at,
      foreground: () => true,
    );
  });

  tearDown(() => quotas.dispose());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool scroll = true,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<HostsController>.value(value: hosts),
          ChangeNotifierProvider<ProviderQuotaController?>.value(value: quotas),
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
    await tester.pumpAndSettle();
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
    expect(
      find.text('ChatGPT · Unofficial endpoint; it may stop working'),
      findsOneWidget,
    );
    expect(find.text('5 h'), findsOneWidget);
    expect(find.text('42% used'), findsOneWidget);
    expect(find.text('Weekly'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('\$12.50 left'), findsOneWidget);
    expect(
      find.text('Login expired; use the service in OpenCode to renew it'),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('provider-quota-refresh')));
    await tester.pumpAndSettle();
    expect(source.reads, 1, reason: 'refresh waits a short gap');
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

  testWidgets('a group shows nothing while its service is off', (tester) async {
    await pump(
      tester,
      const ProviderQuotaGroupBar(
        profileId: profileId,
        modelProviderId: 'openai',
      ),
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('Claude needs the warning; cancelling keeps it off', (
    tester,
  ) async {
    await pump(tester, const ProviderQuotaSettingsPage(), scroll: false);
    const anthropic = ValueKey('provider-quota-switch-$profileId-anthropic');
    const openRouter = ValueKey('provider-quota-switch-$profileId-openRouter');
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Official API'), findsNWidgets(2));

    await tester.tap(find.byKey(openRouter));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('provider-quota-warning')), findsNothing);
    expect(quotas.enabled(profileId), {QuotaProvider.openRouter});

    await tester.tap(find.byKey(anthropic));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('provider-quota-warning')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(quotas.enabled(profileId), {QuotaProvider.openRouter});

    await tester.tap(find.byKey(anthropic));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('provider-quota-warning-confirm')),
    );
    await tester.pumpAndSettle();
    expect(quotas.enabled(profileId), {
      QuotaProvider.openRouter,
      QuotaProvider.anthropic,
    });
  });

  testWidgets('a plain HTTP server asks before any service turns on', (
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
    const deepSeek = ValueKey('provider-quota-switch-server-http-deepSeek');
    await tester.tap(find.byKey(deepSeek));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('provider-quota-http-warning')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(quotas.enabled('server-http'), isEmpty);
    await tester.tap(find.byKey(deepSeek));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('provider-quota-warning-confirm')),
    );
    await tester.pumpAndSettle();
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

  testWidgets('a hostname starting with 127 is not this device', (
    tester,
  ) async {
    final repository = MemoryProfiles();
    repository.profiles.add(
      EndpointProfile(
        id: 'server-name',
        label: 'Named',
        endpoint: Uri.parse('http://127.example.org:4096/'),
      ),
    );
    repository.profiles.add(
      EndpointProfile(
        id: 'server-loop',
        label: 'Loop',
        endpoint: Uri.parse('http://127.0.0.1:4096/'),
      ),
    );
    repository.secrets['server-name'] = 'pw';
    repository.secrets['server-loop'] = 'pw';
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
      find.byKey(const ValueKey('provider-quota-switch-server-loop-deepSeek')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('provider-quota-http-warning')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('provider-quota-switch-server-name-deepSeek')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('provider-quota-http-warning')),
      findsOneWidget,
    );
  });
}
