import 'dart:async';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_brand.dart';
import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_ring.dart';
import 'package:codewalk/platform/quotas/provider_quota_readers.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk/shared/widgets/usage_ring.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';

final class _InstantTask implements ProviderQuotaTask {
  _InstantTask(this._fetch);
  final ProviderQuotaFetch _fetch;
  @override
  Stream<ProviderQuotaReport> get reports => const Stream.empty();
  @override
  Future<ProviderQuotaFetch> get result => Future.value(_fetch);
  @override
  void cancel() {}
}

final class _InstantSource implements ProviderQuotaSource {
  _InstantSource(this._fetch, this._connected);
  final ProviderQuotaFetch _fetch;
  final List<QuotaProvider> _connected;
  @override
  Future<ProviderDetection> detect() async => ProviderDetection(
    availability: ProviderLoginAvailability.available,
    connected: _connected,
  );
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _InstantTask(_fetch);
  @override
  void close() {}
}

void main() {
  test('readAntigravityUsage marks only Gemini Models ownService (#764)', () {
    const output =
        '{"command":{"data":{"groups":['
        '{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.25,"reset_time":"2026-12-30T12:00:00Z"}]},'
        '{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0.05,"reset_time":"2026-12-30T12:00:00Z"}]},'
        '{"name":"Mystery Group","buckets":[{"id":"misc-weekly","window":"weekly","remaining_fraction":0.0,"reset_time":"2026-12-30T12:00:00Z"}]}'
        ']}}}';
    final parsed = readAntigravityUsage(output, 0);
    expect(parsed.status, ProviderQuotaStatus.ok);
    expect(parsed.windows, hasLength(3));
    expect(parsed.windows[0].ownService, isTrue);
    expect(parsed.windows[1].ownService, isFalse);
    expect(parsed.windows[2].ownService, isFalse);
    final winner = selectTightestQuotaWindow(
      parsed.windows,
      ownServiceOnly: true,
    );
    expect(winner?.scope, 'Gemini Models');
    expect(winner?.usedPercent, closeTo(75, 1e-6));
  });

  testWidgets(
    'ProviderQuotaRingButton handles states and non-scaling logo (#764)',
    (tester) async {
      final now = DateTime.utc(2026, 12, 29, 12);
      final repo = MemoryProfiles()
        ..profiles.add(
          EndpointProfile(
            id: 'profile-1',
            label: 'Profile 1',
            endpoint: Uri.parse('https://p1.example/'),
          ),
        )
        ..secrets['profile-1'] = 'pw';
      final hosts = HostsController(repository: repo, prober: FakeProber());
      await hosts.load();
      final store = V2MetadataStore(backend: FakeMetadataBackend());
      final fetch = ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: now,
        reports: [
          ProviderQuotaReport(
            provider: QuotaProvider.anthropic,
            status: ProviderQuotaStatus.ok,
            observedAt: now,
            windows: [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 120,
                resetsAt: now.add(const Duration(days: 2)),
              ),
            ],
          ),
          ProviderQuotaReport(
            provider: QuotaProvider.chatGpt,
            status: ProviderQuotaStatus.ok,
            observedAt: now,
            windows: [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 92,
                resetsAt: now.subtract(const Duration(minutes: 5)),
              ),
            ],
          ),
          ProviderQuotaReport(
            provider: QuotaProvider.openRouter,
            status: ProviderQuotaStatus.network,
            observedAt: now,
          ),
        ],
      );
      final controller = ProviderQuotaController(
        hosts: hosts,
        store: store,
        factory: (_, _) => _InstantSource(fetch, const [
          QuotaProvider.anthropic,
          QuotaProvider.chatGpt,
          QuotaProvider.openRouter,
        ]),
        now: () => now,
        foreground: () => true,
      );
      addTearDown(controller.dispose);
      final lease = controller.watch('profile-1');
      addTearDown(lease.close);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      // The ring of only the most used window (#781).
      final preferences = AppPreferencesController(store: store);
      addTearDown(preferences.dispose);
      await preferences.initialize();
      preferences.setQuotaRingEveryWindow(false);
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
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(800, 600),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Row(
                  children: [
                    ProviderQuotaRingButton(
                      key: const ValueKey('ring-anthropic'),
                      profileId: 'profile-1',
                      provider: QuotaProvider.anthropic,
                      compact: false,
                      now: () => now,
                    ),
                    ProviderQuotaRingButton(
                      key: const ValueKey('ring-chatgpt'),
                      profileId: 'profile-1',
                      provider: QuotaProvider.chatGpt,
                      compact: false,
                      now: () => now,
                    ),
                    ProviderQuotaRingButton(
                      key: const ValueKey('ring-openrouter'),
                      profileId: 'profile-1',
                      provider: QuotaProvider.openRouter,
                      compact: false,
                      now: () => now,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // >100%: full arc, error badge, fixed non-scaling logo.
      final anthropicRing = tester.widget<UsageRing>(
        find.descendant(
          of: find.byKey(const ValueKey('ring-anthropic')),
          matching: find.byType(UsageRing),
        ),
      );
      expect(anthropicRing.state, UsageRingState.ok);
      expect(anthropicRing.fraction, closeTo(1.2, 1e-6));
      expect(anthropicRing.badge, Symbols.error_outline);
      final logo = tester.widget<ProviderQuotaLogo>(
        find.descendant(
          of: find.byKey(const ValueKey('ring-anthropic')),
          matching: find.byType(ProviderQuotaLogo),
        ),
      );
      expect(logo.scaleWithText, isFalse);

      // Past reset: stays stale max with schedule badge.
      final gptRing = tester.widget<UsageRing>(
        find.descendant(
          of: find.byKey(const ValueKey('ring-chatgpt')),
          matching: find.byType(UsageRing),
        ),
      );
      expect(gptRing.state, UsageRingState.stale);
      expect(gptRing.badge, Symbols.schedule);

      // Error: neutral nonnumeric ring (no arc), error badge only.
      final orRing = tester.widget<UsageRing>(
        find.descendant(
          of: find.byKey(const ValueKey('ring-openrouter')),
          matching: find.byType(UsageRing),
        ),
      );
      final scheme = Theme.of(
        tester.element(find.byKey(const ValueKey('ring-openrouter'))),
      ).colorScheme;
      expect(orRing.state, UsageRingState.error);
      expect(orRing.fraction, isNull);
      expect(orRing.color, scheme.onSurface.withValues(alpha: 0.38));
      expect(orRing.badge, Symbols.error_outline);
      expect(orRing.badgeColor, scheme.error);
    },
  );

  test(
    'refreshExpiredResets defers idle, coalesces batch, and acks only on dispatch (#764)',
    () async {
      var now = DateTime.utc(2026, 12, 29, 12);
      var inForeground = false;
      final readCalls = <Set<QuotaProvider>>[];
      final repo = MemoryProfiles()
        ..profiles.add(
          EndpointProfile(
            id: 'profile-2',
            label: 'Profile 2',
            endpoint: Uri.parse('https://p2.example/'),
          ),
        )
        ..secrets['profile-2'] = 'pw';
      final hosts = HostsController(repository: repo, prober: FakeProber());
      await hosts.load();
      final store = V2MetadataStore(backend: FakeMetadataBackend());
      final fetch = ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: now,
        reports: [
          ProviderQuotaReport(
            provider: QuotaProvider.anthropic,
            status: ProviderQuotaStatus.ok,
            observedAt: now,
            windows: [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 80,
                resetsAt: now.subtract(const Duration(minutes: 1)),
              ),
            ],
          ),
          ProviderQuotaReport(
            provider: QuotaProvider.chatGpt,
            status: ProviderQuotaStatus.ok,
            observedAt: now,
            windows: [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 90,
                resetsAt: now.subtract(const Duration(minutes: 2)),
              ),
            ],
          ),
        ],
      );
      final controller = ProviderQuotaController(
        hosts: hosts,
        store: store,
        factory: (_, _) => _RecordingSource(fetch, const [
          QuotaProvider.anthropic,
          QuotaProvider.chatGpt,
        ], readCalls),
        now: () => now,
        foreground: () => inForeground,
      );
      addTearDown(controller.dispose);
      final lease = controller.watch('profile-2');
      addTearDown(lease.close);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(readCalls, hasLength(1));

      final acked = <String>{};
      // Backgrounded: returns deferredIdle without burning reset keys.
      expect(
        controller.refreshExpiredResets('profile-2', const {
          QuotaProvider.anthropic: {'anthropic:r1'},
          QuotaProvider.chatGpt: {'chatGpt:r2'},
        }, onDispatched: acked.addAll),
        ResetRefreshOutcome.deferredIdle,
      );
      expect(acked, isEmpty);

      // Immediate call in foreground hits minRefreshGap cleanly.
      inForeground = true;
      expect(
        controller.refreshExpiredResets('profile-2', const {
          QuotaProvider.anthropic: {'anthropic:r1'},
          QuotaProvider.chatGpt: {'chatGpt:r2'},
        }, onDispatched: acked.addAll),
        ResetRefreshOutcome.deferredCooldown,
      );
      expect(acked, isEmpty);

      // Advance past minRefreshGap (5 s) but still inside 60 s TTL: bypasses TTL
      // and acknowledges BOTH expired providers in ONE coalesced source.read.
      now = now.add(const Duration(seconds: 10));
      expect(
        controller.refreshExpiredResets('profile-2', const {
          QuotaProvider.anthropic: {'anthropic:r1'},
          QuotaProvider.chatGpt: {'chatGpt:r2'},
        }, onDispatched: acked.addAll),
        ResetRefreshOutcome.started,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(readCalls, hasLength(2));
      expect(acked, {'anthropic:r1', 'chatGpt:r2'});
    },
  );

  test(
    'ensureDetected records cooldown only when detect() actually runs (#764)',
    () async {
      var now = DateTime.utc(2026, 12, 29, 12);
      var detectCalls = 0;
      var complete = true;
      final repo = MemoryProfiles()
        ..profiles.add(
          EndpointProfile(
            id: 'profile-det',
            label: 'Profile Det',
            endpoint: Uri.parse('https://det.example/'),
          ),
        );
      final hosts = HostsController(repository: repo, prober: FakeProber());
      await hosts.load();
      final store = V2MetadataStore(backend: FakeMetadataBackend());
      final emptyFetch = ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: now,
        reports: const [],
      );
      final controller = ProviderQuotaController(
        hosts: hosts,
        store: store,
        factory: (_, _) => _CountingDetectSource(
          emptyFetch,
          onDetect: () {
            detectCalls++;
            return ProviderDetection(
              availability: ProviderLoginAvailability.available,
              connected: const [QuotaProvider.anthropic],
              undetermined: complete ? const {} : const {QuotaProvider.chatGpt},
            );
          },
        ),
        now: () => now,
      );
      addTearDown(controller.dispose);

      // Missing credential: no request made, so cooldown must NOT start.
      controller.ensureDetected('profile-det');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(detectCalls, 0);

      repo.secrets['profile-det'] = 'pw';
      await hosts.load();
      controller.ensureDetected('profile-det');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(detectCalls, 1);

      // Opening overflow near cache expiry hits cache without pushing cooldown past TTL.
      now = now.add(const Duration(seconds: 50));
      controller.ensureDetected('profile-det');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(detectCalls, 1);

      // Right after TTL expires, a real incomplete detect runs and starts cooldown.
      complete = false;
      now = now.add(const Duration(seconds: 15));
      controller.ensureDetected('profile-det');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(detectCalls, 2);

      // Incomplete result stays throttled inside TTL.
      now = now.add(const Duration(seconds: 20));
      controller.ensureDetected('profile-det');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(detectCalls, 2);
    },
  );

  test(
    'refreshExpiredResets does not cancel another bound server in flight (#764)',
    () async {
      final now = DateTime.utc(2026, 12, 29, 12);
      final completer = Completer<ProviderQuotaFetch>();
      var cancelled = false;
      final repo = MemoryProfiles()
        ..profiles.addAll([
          EndpointProfile(
            id: 'profile-a',
            label: 'Server A',
            endpoint: Uri.parse('https://a.example/'),
          ),
          EndpointProfile(
            id: 'profile-b',
            label: 'Server B',
            endpoint: Uri.parse('https://b.example/'),
          ),
        ])
        ..secrets['profile-a'] = 'pw-a'
        ..secrets['profile-b'] = 'pw-b';
      final hosts = HostsController(repository: repo, prober: FakeProber());
      await hosts.load();
      final store = V2MetadataStore(backend: FakeMetadataBackend());
      final controller = ProviderQuotaController(
        hosts: hosts,
        store: store,
        factory: (profile, _) => profile.id == 'profile-a'
            ? _SlowReadSource(
                completer.future,
                onCancel: () => cancelled = true,
              )
            : _InstantSource(
                ProviderQuotaFetch(
                  availability: ProviderLoginAvailability.available,
                  fetchedAt: now,
                  reports: const [],
                ),
                const [QuotaProvider.anthropic],
              ),
        now: () => now,
        foreground: () => true,
      );
      addTearDown(controller.dispose);
      // Pre-load profile-b's consent so refreshExpiredResets reaches the
      // in-flight guard instead of returning deferredIdle for missing consent.
      final leaseB = controller.watch('profile-b');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      leaseB.close();

      final leaseA = controller.watch('profile-a');
      addTearDown(leaseA.close);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final acked = <String>{};
      expect(
        controller.refreshExpiredResets('profile-b', const {
          QuotaProvider.anthropic: {'anthropic:r1'},
        }, onDispatched: acked.addAll),
        ResetRefreshOutcome.deferredCooldown,
      );
      expect(cancelled, isFalse);
      expect(acked, isEmpty);
      completer.complete(
        ProviderQuotaFetch(
          availability: ProviderLoginAvailability.available,
          fetchedAt: now,
          reports: const [],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    },
  );

  test(
    'ProviderQuotaLeaseDriver stays idle in background and refreshes on resync (#764)',
    () async {
      var now = DateTime.utc(2026, 12, 29, 12);
      var inForeground = false;
      final readCalls = <Set<QuotaProvider>>[];
      final repo = MemoryProfiles()
        ..profiles.add(
          EndpointProfile(
            id: 'profile-drv',
            label: 'Driver',
            endpoint: Uri.parse('https://drv.example/'),
          ),
        )
        ..secrets['profile-drv'] = 'pw';
      final hosts = HostsController(repository: repo, prober: FakeProber());
      await hosts.load();
      final store = V2MetadataStore(backend: FakeMetadataBackend());
      final fetch = ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: now,
        reports: [
          ProviderQuotaReport(
            provider: QuotaProvider.anthropic,
            status: ProviderQuotaStatus.ok,
            observedAt: now,
            windows: [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.weekly,
                usedPercent: 40,
                resetsAt: now.subtract(const Duration(minutes: 1)),
              ),
            ],
          ),
        ],
      );
      final controller = ProviderQuotaController(
        hosts: hosts,
        store: store,
        factory: (_, _) =>
            _RecordingSource(fetch, const [QuotaProvider.anthropic], readCalls),
        now: () => now,
        foreground: () => inForeground,
      );
      addTearDown(controller.dispose);
      final driver = ProviderQuotaLeaseDriver(
        onResetPassed: () {},
        now: () => now,
      );
      addTearDown(driver.dispose);

      // Initial watch & load.
      driver.sync(
        controller: controller,
        profileId: 'profile-drv',
        sessionKey: 's1',
        pinnedProviders: const {QuotaProvider.anthropic},
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(readCalls, hasLength(1));

      // Backgrounded past minRefreshGap: resync stays idle with zero extra reads.
      now = now.add(const Duration(seconds: 10));
      driver.sync(
        controller: controller,
        profileId: 'profile-drv',
        sessionKey: 's1',
        pinnedProviders: const {QuotaProvider.anthropic},
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(readCalls, hasLength(1));

      // Foreground resume triggers one coalesced refresh immediately.
      inForeground = true;
      driver.resync();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(readCalls, hasLength(2));
    },
  );
}

final class _CountingDetectSource implements ProviderQuotaSource {
  _CountingDetectSource(this._fetch, {required this.onDetect});
  final ProviderQuotaFetch _fetch;
  final ProviderDetection Function() onDetect;
  @override
  Future<ProviderDetection> detect() async => onDetect();
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _InstantTask(_fetch);
  @override
  void close() {}
}

final class _SlowReadSource implements ProviderQuotaSource {
  _SlowReadSource(this._future, {required this.onCancel});
  final Future<ProviderQuotaFetch> _future;
  final VoidCallback onCancel;
  @override
  Future<ProviderDetection> detect() async => ProviderDetection(
    availability: ProviderLoginAvailability.available,
    connected: const [QuotaProvider.anthropic],
  );
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _SlowTask(_future, onCancel);
  @override
  void close() {}
}

final class _SlowTask implements ProviderQuotaTask {
  _SlowTask(this._future, this._onCancel);
  final Future<ProviderQuotaFetch> _future;
  final VoidCallback _onCancel;
  @override
  Stream<ProviderQuotaReport> get reports => const Stream.empty();
  @override
  Future<ProviderQuotaFetch> get result => _future;
  @override
  void cancel() => _onCancel();
}

final class _RecordingSource implements ProviderQuotaSource {
  _RecordingSource(this._fetch, this._connected, this._reads);
  final ProviderQuotaFetch _fetch;
  final List<QuotaProvider> _connected;
  final List<Set<QuotaProvider>> _reads;
  @override
  Future<ProviderDetection> detect() async => ProviderDetection(
    availability: ProviderLoginAvailability.available,
    connected: _connected,
  );
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) {
    _reads.add(enabled);
    return _InstantTask(_fetch);
  }

  @override
  void close() {}
}
