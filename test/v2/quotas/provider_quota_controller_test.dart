import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/quotas/provider_quota_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';

final class FakeTask implements ProviderQuotaTask {
  FakeTask(this.enabled);
  final Set<QuotaProvider> enabled;
  final completer = Completer<ProviderQuotaFetch>();
  final _early = StreamController<ProviderQuotaReport>();
  bool cancelled = false;
  @override
  Stream<ProviderQuotaReport> get reports => _early.stream;
  @override
  Future<ProviderQuotaFetch> get result => completer.future;
  @override
  void cancel() {
    cancelled = true;
    if (!completer.isCompleted) {
      completer.completeError(const ProviderQuotaCancelled());
    }
  }

  /// Tells one service's report before the round ends.
  void tell(
    QuotaProvider provider,
    DateTime at, {
    ProviderQuotaStatus status = ProviderQuotaStatus.ok,
    ProviderQuotaAccountSource accountSource =
        ProviderQuotaAccountSource.connectedLogin,
  }) => _early.add(
    ProviderQuotaReport(
      provider: provider,
      status: status,
      observedAt: at,
      accountSource: accountSource,
    ),
  );

  void answer(
    DateTime at, [
    ProviderQuotaStatus status = ProviderQuotaStatus.ok,
  ]) => completer.complete(
    ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: at,
      reports: [
        for (final provider in enabled)
          ProviderQuotaReport(
            provider: provider,
            status: status,
            observedAt: at,
            windows: [
              ProviderQuotaWindow(
                kind: QuotaWindowKind.balance,
                remaining: 5,
                currency: 'USD',
              ),
            ],
          ),
      ],
    ),
  );
}

/// What each server says it holds a login for; none by default.
final detections = <String, ProviderDetection>{};
var detectCalls = 0;

final class FakeSource implements ProviderQuotaSource {
  FakeSource(this.profileId, {this.onRead});
  final String profileId;
  final void Function(FakeSource source)? onRead;
  Future<bool?> Function(QuotaProvider provider)? lastStillEnabled;
  final tasks = <FakeTask>[];
  bool closed = false;
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) {
    onRead?.call(this);
    lastStillEnabled = stillEnabled;
    final task = FakeTask(enabled);
    tasks.add(task);
    return task;
  }

  @override
  Future<ProviderDetection> detect() async {
    detectCalls++;
    return detections[profileId] ??
        ProviderDetection(availability: ProviderLoginAvailability.available);
  }

  @override
  void close() => closed = true;
}

final class _LiveSource extends FakeSource implements LiveProviderQuotaSource {
  _LiveSource(super.profileId);
  // ignore: close_sinks
  final heard = StreamController<ProviderQuotaReport>.broadcast(sync: true);
  @override
  Stream<ProviderQuotaReport> get live => heard.stream;
}

final class _GatedSource extends FakeSource {
  _GatedSource(super.profileId, this.detection);
  final Future<ProviderDetection> Function() detection;
  @override
  Future<ProviderDetection> detect() => detection();
}

EndpointProfile profile(String id, {String host = 'a.example', int rev = 0}) =>
    EndpointProfile(
      id: id,
      label: id,
      endpoint: Uri.parse('https://$host/'),
      bindingRevision: rev,
    );

void main() {
  late MemoryProfiles repository;
  late HostsController hosts;
  late FakeMetadataBackend backend;
  late V2MetadataStore store;
  late Map<String, FakeSource> sources;
  late List<(FakeSource, EndpointCredential)> created;
  late DateTime now;

  ProviderQuotaController controller({
    Duration? keepFreshEvery,
    List<Duration>? retryAfterFailure,
    bool Function()? foreground,
  }) => ProviderQuotaController(
    hosts: hosts,
    store: store,
    // Only a source that reads quotas is kept; a detection's is not.
    factory: (profile, credential) => FakeSource(
      profile.id,
      onRead: (source) {
        if (sources[profile.id] == source) return;
        sources[profile.id] = source;
        created.add((source, credential));
      },
    ),
    now: () => now,
    keepFreshEvery: keepFreshEvery ?? const Duration(minutes: 20),
    retryAfterFailure:
        retryAfterFailure ?? const [Duration(minutes: 1), Duration(minutes: 5)],
    foreground: foreground ?? () => true,
  );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() async {
    repository = MemoryProfiles();
    for (final id in ['server-aaaa', 'server-bbbb']) {
      repository.profiles.add(profile(id, host: '$id.example'));
      repository.secrets[id] = 'pw';
    }
    hosts = HostsController(repository: repository, prober: FakeProber());
    await hosts.load();
    backend = FakeMetadataBackend();
    store = V2MetadataStore(backend: backend);
    sources = {};
    created = [];
    detections.clear();
    detectCalls = 0;
    now = DateTime.utc(2026, 11, 29, 12);
  });

  test('every service is off until enabled; nothing is read', () async {
    final quotas = controller();
    final lease = quotas.watch('server-aaaa');
    await settle();
    expect(quotas.enabled('server-aaaa'), isEmpty);
    expect(quotas.consentLoaded('server-aaaa'), isTrue);
    expect(sources, isEmpty);
    lease.close();
    quotas.dispose();
  });

  test(
    'a watched server is read once, reused for the TTL, then again',
    () async {
      final quotas = controller();
      expect(
        await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true),
        isTrue,
      );
      final lease = quotas.watch('server-aaaa');
      await settle();
      final source = sources['server-aaaa']!;
      expect(source.tasks.single.enabled, {QuotaProvider.deepSeek});
      expect(quotas.view('server-aaaa')!.loading, isTrue);
      source.tasks.single.answer(now);
      await settle();
      final view = quotas.view('server-aaaa')!;
      expect(view.loading, isFalse);
      expect(view.reports[QuotaProvider.deepSeek]!.windows.single.remaining, 5);

      final second = quotas.watch('server-aaaa');
      await settle();
      expect(source.tasks, hasLength(1), reason: 'fresh for 60 s');
      now = now.add(const Duration(seconds: 61));
      final third = quotas.watch('server-aaaa');
      await settle();
      expect(source.tasks, hasLength(2));
      for (final l in [lease, second, third]) {
        l.close();
      }
      quotas.dispose();
      expect(source.closed, isTrue);
    },
  );

  test('refresh joins a read in flight and waits a short gap', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    final source = sources['server-aaaa']!;
    quotas.refresh('server-aaaa');
    expect(source.tasks, hasLength(1));
    source.tasks.single.answer(now);
    await settle();
    quotas.refresh('server-aaaa');
    expect(source.tasks, hasLength(1), reason: 'within 5 s of the last read');
    now = now.add(const Duration(seconds: 6));
    quotas.refresh('server-aaaa');
    await settle();
    expect(source.tasks, hasLength(2));
    lease.close();
    quotas.dispose();
  });

  test('a read is kept up to date with what is heard since (#726)', () async {
    late _LiveSource source;
    final quotas = ProviderQuotaController(
      hosts: hosts,
      store: store,
      factory: (profile, _) => source = _LiveSource(profile.id),
      now: () => now,
      foreground: () => true,
    );
    final renews = now.add(const Duration(hours: 2));
    ProviderQuotaWindow session(num used, DateTime at) => ProviderQuotaWindow(
      kind: QuotaWindowKind.rolling,
      length: const Duration(hours: 5),
      usedPercent: used,
      resetsAt: at,
    );
    ProviderQuotaReport report(
      List<ProviderQuotaWindow> windows, {
      required DateTime at,
    }) => ProviderQuotaReport(
      provider: QuotaProvider.anthropic,
      status: ProviderQuotaStatus.ok,
      observedAt: at,
      windows: windows,
      accountSource: ProviderQuotaAccountSource.claudeCode,
    );
    void hear(num used, DateTime renews, {int after = 1}) => source.heard.add(
      report([session(used, renews)], at: now.add(Duration(minutes: after))),
    );
    List<num?> shown() => [
      for (final window
          in quotas
                  .view('server-aaaa')
                  ?.reports[QuotaProvider.anthropic]
                  ?.windows ??
              const <ProviderQuotaWindow>[])
        window.usedPercent,
    ];
    await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    hear(9, renews);
    expect(shown(), isEmpty, reason: 'it never stands in for a read');
    source.tasks.single.completer.complete(
      ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: now,
        reports: [
          report([
            session(10, renews),
            ProviderQuotaWindow(
              kind: QuotaWindowKind.weekly,
              usedPercent: 20,
              resetsAt: now.add(const Duration(days: 5)),
            ),
            ProviderQuotaWindow(
              kind: QuotaWindowKind.weekly,
              scope: 'Opus',
              usedPercent: 40,
            ),
          ], at: now),
        ],
      ),
    );
    await settle();
    expect(shown(), [10, 20, 40]);
    hear(12, renews.add(const Duration(seconds: 1)));
    expect(shown(), [12, 20, 40]);
    hear(5, renews, after: 0);
    expect(shown(), [12, 20, 40], reason: 'older than what is shown');
    hear(80, renews.add(const Duration(hours: 1)), after: 2);
    expect(shown(), [12, 20, 40], reason: 'renews at another time');
    now = renews.add(const Duration(minutes: 1));
    source.heard.add(
      report([
        session(3, renews.add(const Duration(hours: 5))),
        ProviderQuotaWindow(
          kind: QuotaWindowKind.weekly,
          usedPercent: 90,
          resetsAt: now.add(const Duration(days: 1)),
        ),
      ], at: now.add(const Duration(seconds: 1))),
    );
    expect(shown(), [12, 20, 40], reason: 'the week is another account\'s');
    hear(1, renews.add(const Duration(hours: 5)));
    expect(shown(), [1, 20, 40], reason: 'the shown window is over');
    lease.close();
    quotas.dispose();
    expect(source.heard.hasListener, isFalse);
  });

  test('choices are stored per server; Claude needs no warning', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
    await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
    await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, false);
    final saved = jsonDecode(
      backend.values['cw2.providerQuotas.server-aaaa']! as String,
    );
    expect(saved, {
      'v': 2,
      'binding': 0,
      'choices': {'anthropic': true, 'openRouter': false},
    });
    expect(
      backend.values.keys,
      isNot(contains('cw2.providerQuotas.server-bbbb')),
    );
    quotas.dispose();

    final reloaded = controller();
    reloaded.enabled('server-aaaa');
    await settle();
    expect(reloaded.enabled('server-aaaa'), {QuotaProvider.anthropic});
    expect(reloaded.enabled('server-bbbb'), isEmpty);
    reloaded.dispose();
  });

  test('a detected login is on until the user turns it off', () async {
    detections['server-aaaa'] = ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: const [QuotaProvider.deepSeek, QuotaProvider.openCodeGo],
    );
    final quotas = controller();
    final lease = quotas.watch('server-aaaa');
    await settle();
    await settle();
    expect(quotas.detected('server-aaaa'), isTrue);
    expect(quotas.enabled('server-aaaa'), {
      QuotaProvider.deepSeek,
      QuotaProvider.openCodeGo,
    });
    expect(sources['server-aaaa']!.tasks.single.enabled, {
      QuotaProvider.deepSeek,
      QuotaProvider.openCodeGo,
    });
    // Nothing is stored for a service the user never touched.
    expect(
      backend.values.keys,
      isNot(contains('cw2.providerQuotas.server-aaaa')),
    );

    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, false);
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.openCodeGo});
    expect(
      await sources['server-aaaa']!.lastStillEnabled!(QuotaProvider.deepSeek),
      isFalse,
    );
    lease.close();
    quotas.dispose();
  });

  test('a failed detection turns on only what the user turned on', () async {
    detections['server-aaaa'] = ProviderDetection(
      availability: ProviderLoginAvailability.unreachable,
    );
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    await settle();
    expect(quotas.detected('server-aaaa'), isFalse);
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.openRouter});
    lease.close();
    quotas.dispose();
  });

  test('a service whose own check failed stays as it was (#681)', () async {
    const id = 'server-aaaa';
    void told({
      Set<QuotaProvider> connected = const {QuotaProvider.openCodeZen},
      Set<QuotaProvider> undetermined = const {},
    }) => detections[id] = ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: connected,
      undetermined: undetermined,
    );
    final quotas = controller();
    // Nothing known before: only Go stays off.
    told(undetermined: {QuotaProvider.openCodeGo});
    await quotas.refreshConsent(id);
    expect(quotas.enabled(id), {QuotaProvider.openCodeZen});

    told(connected: {QuotaProvider.openCodeGo, QuotaProvider.deepSeek});
    await quotas.refreshConsent(id);
    final lease = quotas.watch(id);
    await settle();
    await settle();
    sources[id]!.tasks.single.answer(now);
    await settle();
    // A failed check keeps Go and its numbers; the others follow the answer.
    told(undetermined: {QuotaProvider.openCodeGo});
    await quotas.refreshConsent(id);
    expect(quotas.enabled(id), {
      QuotaProvider.openCodeGo,
      QuotaProvider.openCodeZen,
    });
    expect(quotas.view(id)!.lastOk.keys, [QuotaProvider.openCodeGo]);
    // Signed out of the account, nothing is left undetermined: Go goes off.
    told();
    await quotas.refreshConsent(id);
    expect(quotas.enabled(id), {QuotaProvider.openCodeZen});
    expect(quotas.view(id)!.lastOk, isEmpty);
    lease.close();
    quotas.dispose();
  });

  test('a detection that left a service undetermined is not reused '
      '(#681)', () async {
    const id = 'server-aaaa';
    for (final (undetermined, asked) in [
      (const <QuotaProvider>{}, 1),
      (const {QuotaProvider.openCodeGo}, 2),
    ]) {
      detections[id] = ProviderDetection(
        availability: ProviderLoginAvailability.available,
        connected: const [QuotaProvider.deepSeek],
        undetermined: undetermined,
      );
      detectCalls = 0;
      final quotas = controller();
      final lease = quotas.watch(id);
      await settle();
      await settle();
      sources[id]!.tasks.last.answer(now);
      await settle();
      expect(detectCalls, 1);
      now = now.add(const Duration(seconds: 10));
      quotas.refresh(id);
      await settle();
      expect(detectCalls, asked);
      lease.close();
      quotas.dispose();
    }
  });

  testWidgets('a detection may take its two reads (#681)', (tester) async {
    const id = 'server-aaaa';
    final quotas = ProviderQuotaController(
      hosts: hosts,
      store: store,
      factory: (profile, credential) => _GatedSource(
        profile.id,
        () => Future.delayed(
          const Duration(seconds: 15, milliseconds: 500),
          () => ProviderDetection(
            availability: ProviderLoginAvailability.available,
            connected: const [QuotaProvider.deepSeek],
          ),
        ),
      ),
      now: () => now,
    );
    unawaited(quotas.refreshConsent(id));
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();
    expect(quotas.enabled(id), {QuotaProvider.deepSeek});
    quotas.dispose();
  });

  test('an address change keeps the choices made for the server', () async {
    detections['server-aaaa'] = ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: const [QuotaProvider.deepSeek, QuotaProvider.openRouter],
    );
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, false);
    await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
    final current = hosts.profiles.first;
    expect(
      await hosts.updateProfile(
        current,
        label: current.label,
        endpoint: Uri.parse('https://elsewhere.example/'),
        expectedRevision: hosts.catalogRevision,
      ),
      isTrue,
    );
    final lease = quotas.watch('server-aaaa');
    await settle();
    await settle();
    // The service turned off stays off; nothing turned on is lost.
    expect(quotas.enabled('server-aaaa'), {
      QuotaProvider.openRouter,
      QuotaProvider.anthropic,
    });
    final saved =
        jsonDecode(backend.values['cw2.providerQuotas.server-aaaa']! as String)
            as Map;
    expect(saved['binding'], 1);
    expect(saved['retired'], isNull);
    lease.close();
    quotas.dispose();
  });

  test(
    'choices of an earlier version carry over for the same address',
    () async {
      backend.values['cw2.providerQuotas.server-aaaa.r0'] = jsonEncode({
        'v': 1,
        'endpoint': 'https://server-aaaa.example/',
        'binding': 0,
        'enabled': ['deepSeek'],
        'warnings': {'anthropic': 1},
      });
      // An older address's record says nothing about the current one.
      backend.values['cw2.providerQuotas.server-bbbb.r0'] = jsonEncode({
        'v': 1,
        'endpoint': 'https://old.example/',
        'binding': 0,
        'enabled': ['deepSeek'],
        'warnings': <String, Object?>{},
      });
      detections['server-aaaa'] = ProviderDetection(
        availability: ProviderLoginAvailability.available,
        connected: const [QuotaProvider.anthropic, QuotaProvider.openRouter],
      );
      final quotas = controller();
      final lease = quotas.watch('server-aaaa');
      quotas.enabled('server-bbbb');
      await settle();
      await settle();
      // Claude was accepted and turned off since: it stays off.
      expect(quotas.enabled('server-aaaa'), {
        QuotaProvider.deepSeek,
        QuotaProvider.openRouter,
      });
      expect(quotas.enabled('server-bbbb'), isEmpty);
      final saved = jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa']! as String,
      );
      expect(saved['choices'], {'deepSeek': true, 'anthropic': false});
      expect(
        backend.values.keys,
        isNot(contains('cw2.providerQuotas.server-bbbb')),
      );
      lease.close();
      quotas.dispose();
    },
  );

  test('an address change without a record still fences older tabs', () async {
    backend.values['cw2.providerQuotas.server-aaaa.r0'] = jsonEncode({
      'v': 1,
      'endpoint': 'https://server-aaaa.example/',
      'binding': 0,
      'enabled': ['deepSeek'],
      'warnings': <String, Object?>{},
    });
    final quotas = controller();
    final current = hosts.profiles.first;
    await hosts.updateProfile(
      current,
      label: current.label,
      endpoint: Uri.parse('https://elsewhere.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    await settle();
    final saved = jsonDecode(
      backend.values['cw2.providerQuotas.server-aaaa']! as String,
    );
    // The earlier version's choice for the old address goes with the server.
    expect(saved, {
      'v': 2,
      'binding': 1,
      'choices': {'deepSeek': true},
    });
    expect(
      backend.values.keys,
      isNot(contains('cw2.providerQuotas.server-bbbb')),
      reason: 'an unchanged server writes nothing',
    );
    quotas.dispose();
  });

  test('a detection asked of the old address is asked again', () async {
    final gate = Completer<void>();
    var asked = 0;
    final quotas = ProviderQuotaController(
      hosts: hosts,
      store: store,
      factory: (profile, credential) => _GatedSource(profile.id, () async {
        asked++;
        if (asked == 1) await gate.future;
        return ProviderDetection(
          availability: ProviderLoginAvailability.available,
          connected: const [QuotaProvider.deepSeek],
        );
      }),
      now: () => now,
      foreground: () => true,
    );
    final lease = quotas.watch('server-aaaa');
    await settle();
    expect(asked, 1);
    final current = hosts.profiles.first;
    await hosts.updateProfile(
      current,
      label: current.label,
      endpoint: Uri.parse('https://elsewhere.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    final again = quotas.watch('server-aaaa');
    await settle();
    await settle();
    expect(asked, 2);
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.deepSeek});
    gate.complete();
    await settle();
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.deepSeek});
    lease.close();
    again.close();
    quotas.dispose();
  });

  test('unreadable consent is no choice', () async {
    backend.values['cw2.providerQuotas.server-aaaa'] = '{broken';
    final quotas = controller();
    quotas.enabled('server-aaaa');
    await settle();
    expect(quotas.consentLoaded('server-aaaa'), isTrue);
    expect(quotas.enabled('server-aaaa'), isEmpty);
    quotas.dispose();
  });

  test(
    'another server drops the quotas held and ignores a late answer',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      await quotas.setEnabled('server-bbbb', QuotaProvider.deepSeek, true);
      final a = quotas.watch('server-aaaa');
      await settle();
      final first = sources['server-aaaa']!.tasks.single;
      final b = quotas.watch('server-bbbb');
      await settle();
      expect(first.cancelled, isTrue);
      expect(sources['server-aaaa']!.closed, isTrue);
      expect(quotas.view('server-aaaa'), isNull);
      sources['server-bbbb']!.tasks.single.answer(now);
      await settle();
      expect(quotas.view('server-bbbb')!.reports, hasLength(1));
      a.close();
      b.close();
      quotas.dispose();
    },
  );

  for (final away in [
    'another server is shown',
    'it is off',
    'another tab has it off',
  ]) {
    test('what a service asked to wait holds while $away (#783)', () async {
      final quotas = controller();
      const asked = QuotaProvider.deepSeek;
      await quotas.setEnabled('server-aaaa', asked, true);
      await quotas.setEnabled('server-bbbb', asked, true);
      final a = quotas.watch('server-aaaa');
      await settle();
      final first = sources['server-aaaa']!.tasks.single;
      first.completer.complete(
        ProviderQuotaFetch(
          availability: ProviderLoginAvailability.available,
          fetchedAt: now,
          reports: [
            ProviderQuotaReport(
              provider: asked,
              status: ProviderQuotaStatus.rateLimited,
              observedAt: now,
              modelProviderIds: const ['deepseek'],
              retryAfter: now.add(const Duration(minutes: 10)),
            ),
          ],
        ),
      );
      await settle();
      int asks() => [
        for (final (source, _) in created)
          if (source.profileId == 'server-aaaa') ...source.tasks,
      ].length;
      Future<void> leaveAndReturn() async {
        if (away == 'it is off') {
          await quotas.setEnabled('server-aaaa', asked, false);
          expect(quotas.view('server-aaaa')!.reports, isEmpty);
          await quotas.setEnabled('server-aaaa', asked, true);
        } else if (away == 'another tab has it off') {
          final tab = controller();
          for (final on in [false, true]) {
            await tab.setEnabled('server-aaaa', asked, on);
            await quotas.refreshConsent('server-aaaa');
            for (var steps = 0; steps < 5; steps++) {
              await settle();
            }
            if (!on) expect(quotas.view('server-aaaa')!.reports, isEmpty);
          }
          tab.dispose();
        } else {
          final b = quotas.watch('server-bbbb');
          await settle();
          expect(quotas.view('server-bbbb')!.reports, isEmpty);
          b.close();
          final back = quotas.watch('server-aaaa');
          await settle();
          back.close();
        }
        await settle();
      }

      // Twice: a wait brought back is kept again.
      for (var times = 0; times < 2; times++) {
        now = now.add(const Duration(minutes: 2));
        await leaveAndReturn();
        expect(asks(), 1);
        final view = quotas.view('server-aaaa')!;
        final kept = view.reports[asked]!;
        expect(kept.status, ProviderQuotaStatus.rateLimited);
        // The model picker finds it by these.
        expect(kept.modelProviderIds, {'deepseek'});
        expect(view.loading, isFalse);
      }
      now = now.add(const Duration(minutes: 7));
      await leaveAndReturn();
      expect(asks(), 2);
      a.close();
      quotas.dispose();
    });
  }

  test('turning a service off removes its numbers at once', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    sources['server-aaaa']!.tasks.single.answer(now);
    await settle();
    expect(quotas.view('server-aaaa')!.reports, hasLength(2));
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, false);
    expect(quotas.view('server-aaaa')!.reports.keys, [
      QuotaProvider.openRouter,
    ]);
    lease.close();
    quotas.dispose();
  });

  test(
    'a service enabled while watched is read, and a failure keeps the last numbers',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      final lease = quotas.watch('server-aaaa');
      await settle();
      final source = sources['server-aaaa']!;
      source.tasks.single.answer(now);
      await settle();
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
      await settle();
      expect(source.tasks.last.enabled, {
        QuotaProvider.deepSeek,
        QuotaProvider.openRouter,
      });
      source.tasks.last.answer(now, ProviderQuotaStatus.network);
      await settle();
      final view = quotas.view('server-aaaa')!;
      expect(
        view.reports[QuotaProvider.deepSeek]!.status,
        ProviderQuotaStatus.network,
      );
      expect(view.lastOk[QuotaProvider.deepSeek]!.windows, isNotEmpty);
      expect(view.lastOk.containsKey(QuotaProvider.openRouter), isFalse);
      lease.close();
      quotas.dispose();
    },
  );

  test('a wide screen keeps its quotas fresh while open', () async {
    final quotas = controller(keepFreshEvery: const Duration(milliseconds: 20));
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa', keepFresh: true);
    await settle();
    final source = sources['server-aaaa']!;
    source.tasks.single.answer(now);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(source.tasks.length, greaterThan(1));
    lease.close();
    final count = source.tasks.length;
    if (!source.tasks.last.completer.isCompleted) source.tasks.last.answer(now);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(source.tasks.length, count, reason: 'no timer after the last lease');
    quotas.dispose();
  });

  group('after a failure that may pass (#779)', () {
    const soon = [Duration(milliseconds: 20), Duration(milliseconds: 20)];
    Future<void> wait() =>
        Future<void>.delayed(const Duration(milliseconds: 60));

    test('a screen that stays open asks again soon, twice at most', () async {
      final quotas = controller(retryAfterFailure: soon);
      addTearDown(quotas.dispose);
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      quotas.watch('server-aaaa', keepFresh: true);
      await settle();
      final tasks = sources['server-aaaa']!.tasks;
      tasks.last.answer(now, ProviderQuotaStatus.providerError);
      await wait();
      expect(tasks, hasLength(2));
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await wait();
      expect(tasks, hasLength(3));
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await wait();
      expect(tasks, hasLength(3), reason: 'then only as often as always');
      // Once it answers, the next failure is asked again too.
      now = now.add(const Duration(minutes: 1));
      quotas.refresh('server-aaaa');
      await settle();
      tasks.last.answer(now);
      await wait();
      expect(tasks, hasLength(4), reason: 'nothing failed');
      now = now.add(const Duration(minutes: 1));
      quotas.refresh('server-aaaa');
      await settle();
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await wait();
      expect(tasks, hasLength(6));
    });

    test('a failure that stays, or a screen that left, is not', () async {
      final quotas = controller(retryAfterFailure: soon);
      addTearDown(quotas.dispose);
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      final lease = quotas.watch('server-aaaa', keepFresh: true);
      await settle();
      final tasks = sources['server-aaaa']!.tasks;
      tasks.last.answer(now, ProviderQuotaStatus.loginExpired);
      await wait();
      expect(tasks, hasLength(1));
      now = now.add(const Duration(minutes: 1));
      quotas.refresh('server-aaaa');
      await settle();
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await settle();
      lease.close();
      await wait();
      expect(tasks, hasLength(2));
    });

    Future<(ProviderQuotaController, ProviderQuotaLease, List<FakeTask>)>
    open() async {
      final quotas = controller(retryAfterFailure: soon);
      addTearDown(quotas.dispose);
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      final lease = quotas.watch('server-aaaa', keepFresh: true);
      await settle();
      return (quotas, lease, sources['server-aaaa']!.tasks);
    }

    test('a server out of reach is asked again too', () async {
      final (_, _, tasks) = await open();
      for (var asked = 1; asked <= 3; asked++) {
        expect(tasks, hasLength(asked));
        tasks.last.completer.complete(
          ProviderQuotaFetch(
            availability: ProviderLoginAvailability.unreachable,
            fetchedAt: now,
          ),
        );
        await wait();
      }
      expect(tasks, hasLength(3));
    });

    test('so is one whose screen is closed and opened again', () async {
      final (quotas, lease, tasks) = await open();
      tasks.last.answer(now, ProviderQuotaStatus.failedInBrowser);
      await settle();
      lease.close();
      await wait();
      expect(tasks, hasLength(1));
      // Within the time a result is reused: nothing is read on opening.
      quotas.watch('server-aaaa', keepFresh: true);
      await settle();
      expect(tasks, hasLength(1));
      await wait();
      expect(tasks, hasLength(2));
    });

    test('a read under way uses none of the two', () async {
      final (quotas, _, tasks) = await open();
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await settle();
      now = now.add(const Duration(minutes: 1));
      quotas.refresh('server-aaaa');
      await wait();
      expect(tasks, hasLength(2), reason: 'joined by the retry');
      for (final asked in [3, 4]) {
        tasks.last.answer(now, ProviderQuotaStatus.network);
        await wait();
        expect(tasks, hasLength(asked));
      }
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await wait();
      expect(tasks, hasLength(4));
    });

    test('a service that asked to wait is left alone until then', () async {
      final (_, _, tasks) = await open();
      tasks.last.completer.complete(
        ProviderQuotaFetch(
          availability: ProviderLoginAvailability.available,
          fetchedAt: now,
          reports: [
            ProviderQuotaReport(
              provider: QuotaProvider.deepSeek,
              status: ProviderQuotaStatus.providerError,
              observedAt: now,
              retryAfter: now.add(const Duration(milliseconds: 150)),
            ),
          ],
        ),
      );
      await wait();
      expect(tasks, hasLength(1));
      now = now.add(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(tasks, hasLength(2));
    });

    ProviderQuotaFetch fetched(
      Map<QuotaProvider, (ProviderQuotaStatus, DateTime?)> states,
    ) => ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: now,
      reports: [
        for (final MapEntry(key: provider, value: (status, until))
            in states.entries)
          ProviderQuotaReport(
            provider: provider,
            status: status,
            observedAt: now,
            retryAfter: until,
          ),
      ],
    );

    test('so is it when its screen comes back during the wait', () async {
      final (quotas, lease, tasks) = await open();
      tasks.last.completer.complete(
        fetched({
          QuotaProvider.deepSeek: (
            ProviderQuotaStatus.providerError,
            now.add(const Duration(seconds: 61)),
          ),
        }),
      );
      await settle();
      lease.close();
      // The result is old, but the service still may not be asked.
      now = now.add(const Duration(milliseconds: 60900));
      quotas.watch('server-aaaa', keepFresh: true);
      await wait();
      expect(tasks, hasLength(1));
      now = now.add(const Duration(seconds: 1));
      await wait();
      expect(tasks, hasLength(2));
    });

    test('a retry that breaks off does not end them', () async {
      final (_, _, tasks) = await open();
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await wait();
      expect(tasks, hasLength(2));
      tasks.last.completer.completeError(StateError('broken'));
      await wait();
      expect(tasks, hasLength(3));
      tasks.last.completer.completeError(StateError('broken'));
      await wait();
      expect(tasks, hasLength(3));
    });

    test('nothing is asked once the service that failed is off', () async {
      final (quotas, _, tasks) = await open();
      tasks.last.answer(now);
      await settle();
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
      await settle();
      tasks.last.completer.complete(
        fetched({
          QuotaProvider.deepSeek: (ProviderQuotaStatus.ok, null),
          QuotaProvider.openRouter: (ProviderQuotaStatus.network, null),
        }),
      );
      await settle();
      final asked = tasks.length;
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, false);
      await wait();
      expect(tasks, hasLength(asked));
    });

    test('so is it when another tab turned that service off', () async {
      final (quotas, _, tasks) = await open();
      tasks.last.answer(now);
      await settle();
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
      await settle();
      final other = controller();
      addTearDown(other.dispose);
      await other.setEnabled('server-aaaa', QuotaProvider.openRouter, false);
      tasks.last.completer.complete(
        fetched({
          QuotaProvider.deepSeek: (ProviderQuotaStatus.ok, null),
          QuotaProvider.openRouter: (ProviderQuotaStatus.network, null),
        }),
      );
      final asked = tasks.length;
      await wait();
      expect(tasks, hasLength(asked));
      expect(quotas.view('server-aaaa')!.reports.keys, [
        QuotaProvider.deepSeek,
      ]);
    });

    test(
      'a server out of reach is asked only for who is not waiting',
      () async {
        final (quotas, _, tasks) = await open();
        tasks.last.answer(now);
        await settle();
        await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
        await settle();
        tasks.last.completer.complete(
          fetched({
            QuotaProvider.deepSeek: (
              ProviderQuotaStatus.providerError,
              now.add(const Duration(hours: 1)),
            ),
            QuotaProvider.openRouter: (ProviderQuotaStatus.network, null),
          }),
        );
        for (var round = 0; round < 2; round++) {
          await wait();
          expect(tasks.last.enabled, {QuotaProvider.openRouter});
          tasks.last.completer.complete(
            ProviderQuotaFetch(
              availability: ProviderLoginAvailability.unreachable,
              fetchedAt: now,
            ),
          );
        }
        final asked = tasks.length;
        await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, false);
        await wait();
        expect(tasks, hasLength(asked));
      },
    );

    test('an app that leaves during the check reads nothing, not even a '
        'service turned on in another tab', () async {
      // Seen once more, by the retry itself.
      int? looks;
      final quotas = controller(
        retryAfterFailure: soon,
        foreground: () {
          final left = looks;
          if (left == null) return true;
          looks = left - 1;
          return left > 0;
        },
      );
      addTearDown(quotas.dispose);
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      quotas.watch('server-aaaa', keepFresh: true);
      await settle();
      final tasks = sources['server-aaaa']!.tasks;
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await settle();
      final other = controller();
      addTearDown(other.dispose);
      await other.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
      looks = 1;
      await wait();
      expect(tasks, hasLength(1));
      looks = null;
      await wait();
      expect(tasks.last.enabled, {
        QuotaProvider.deepSeek,
        QuotaProvider.openRouter,
      });
    });

    test('in the background it waits for the app to come back', () async {
      var foreground = true;
      final quotas = controller(
        retryAfterFailure: soon,
        foreground: () => foreground,
      );
      addTearDown(quotas.dispose);
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      quotas.watch('server-aaaa', keepFresh: true);
      await settle();
      final tasks = sources['server-aaaa']!.tasks;
      foreground = false;
      tasks.last.answer(now, ProviderQuotaStatus.network);
      await wait();
      expect(tasks, hasLength(1));
      foreground = true;
      await wait();
      expect(tasks, hasLength(2));
    });
  });

  test('a server without a readable credential reads nothing', () async {
    repository.secrets.remove('server-aaaa');
    await hosts.load();
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    expect(sources, isEmpty);
    expect(
      quotas.view('server-aaaa')!.availability,
      ProviderLoginAvailability.unauthorized,
    );
    lease.close();
    quotas.dispose();
  });

  test('a repaired server credential gets a new source', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    final (first, firstCredential) = created.single;
    expect(firstCredential.secret, 'pw');
    first.tasks.single.answer(now);
    await settle();
    repository.secrets['server-aaaa'] = 'pw2';
    await hosts.load();
    await settle();
    expect(first.closed, isTrue);
    final (second, secondCredential) = created.last;
    expect(secondCredential.secret, 'pw2');
    expect(second.tasks, hasLength(1));
    lease.close();
    quotas.dispose();
  });

  test(
    'a service waiting for its retry time does not defeat the cache',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
      final lease = quotas.watch('server-aaaa');
      await settle();
      final source = sources['server-aaaa']!;
      source.tasks.single.completer.complete(
        ProviderQuotaFetch(
          availability: ProviderLoginAvailability.available,
          fetchedAt: now,
          reports: [
            ProviderQuotaReport(
              provider: QuotaProvider.deepSeek,
              status: ProviderQuotaStatus.rateLimited,
              observedAt: now,
              retryAfter: now.add(const Duration(minutes: 30)),
            ),
            ProviderQuotaReport(
              provider: QuotaProvider.openRouter,
              status: ProviderQuotaStatus.ok,
              observedAt: now,
            ),
          ],
        ),
      );
      await settle();
      now = now.add(const Duration(seconds: 61));
      final again = quotas.watch('server-aaaa');
      await settle();
      again.close();
      expect(source.tasks, hasLength(2));
      expect(source.tasks.last.enabled, {QuotaProvider.openRouter});
      source.tasks.last.answer(now);
      await settle();
      now = now.add(const Duration(seconds: 10));
      final later = quotas.watch('server-aaaa');
      await settle();
      later.close();
      expect(source.tasks, hasLength(2), reason: 'fresh despite the wait');
      expect(
        quotas.view('server-aaaa')!.reports[QuotaProvider.deepSeek]!.status,
        ProviderQuotaStatus.rateLimited,
      );
      lease.close();
      quotas.dispose();
    },
  );

  group('a service shows as it answers (#660)', () {
    const id = 'server-aaaa';
    const fast = QuotaProvider.deepSeek;
    const slow = QuotaProvider.openRouter;

    Future<(ProviderQuotaController, ProviderQuotaLease, FakeSource)>
    started() async {
      final quotas = controller();
      await quotas.setEnabled(id, fast, true);
      await quotas.setEnabled(id, slow, true);
      final lease = quotas.watch(id);
      await settle();
      return (quotas, lease, sources[id]!);
    }

    test('without ending the read', () async {
      final (quotas, lease, source) = await started();
      final task = source.tasks.single..tell(fast, now);
      await settle();
      final partial = quotas.view(id)!;
      expect(partial.loading, isTrue);
      expect(partial.fetchedAt, isNull);
      expect(partial.availability, ProviderLoginAvailability.available);
      expect(partial.reports.keys, [fast]);
      expect(partial.lastOk.keys, [fast]);
      quotas.watch(id).close();
      quotas.refresh(id);
      await settle();
      expect(source.tasks, hasLength(1));
      task.answer(now);
      await settle();
      final whole = quotas.view(id)!;
      expect(whole.loading, isFalse);
      expect(whole.fetchedAt, now);
      expect(whole.reports.keys, {fast, slow});
      lease.close();
      quotas.dispose();
    });

    test('a failure keeps the last numbers of the same account only', () async {
      final (quotas, lease, source) = await started();
      source.tasks.single.answer(now);
      await settle();
      now = now.add(const Duration(seconds: 61));
      quotas.refresh(id);
      await settle();
      source.tasks.last
        ..tell(fast, now, status: ProviderQuotaStatus.network)
        ..tell(
          slow,
          now,
          status: ProviderQuotaStatus.network,
          accountSource: ProviderQuotaAccountSource.codexCli,
        );
      await settle();
      final view = quotas.view(id)!;
      expect(view.loading, isTrue);
      expect(view.reports[fast]!.status, ProviderQuotaStatus.network);
      expect(view.lastOk.keys, [fast]);
      lease.close();
      quotas.dispose();
    });

    test('turning off an answered one keeps the read', () async {
      final (quotas, lease, source) = await started();
      final task = source.tasks.single..tell(fast, now);
      await settle();
      await quotas.setEnabled(id, fast, false);
      await settle();
      expect(task.cancelled, isFalse);
      expect(quotas.view(id)!.loading, isTrue);
      expect(quotas.view(id)!.reports, isEmpty);
      task.answer(now);
      await settle();
      expect(source.tasks, hasLength(1));
      expect(quotas.view(id)!.reports.keys, [slow]);
      lease.close();
      quotas.dispose();
    });

    test('turning off a pending one asks the others again', () async {
      final (quotas, lease, source) = await started();
      final task = source.tasks.single..tell(fast, now);
      await settle();
      await quotas.setEnabled(id, slow, false);
      await settle();
      expect(task.cancelled, isTrue);
      expect(source.tasks.last.enabled, {fast});
      // The stopped read tells nothing more.
      task.tell(slow, now);
      task.tell(fast, now, status: ProviderQuotaStatus.network);
      await settle();
      expect(quotas.view(id)!.reports.keys, [fast]);
      expect(quotas.view(id)!.reports[fast]!.status, ProviderQuotaStatus.ok);
      lease.close();
      quotas.dispose();
    });

    test('a read of another server is not shown', () async {
      final (quotas, lease, source) = await started();
      await quotas.setEnabled('server-bbbb', fast, true);
      final other = quotas.watch('server-bbbb');
      await settle();
      source.tasks.single.tell(fast, now);
      await settle();
      expect(quotas.view(id), isNull);
      expect(quotas.view('server-bbbb')!.reports, isEmpty);
      lease.close();
      other.close();
      quotas.dispose();
    });

    test('after a server failure, the first answer brings rows back', () async {
      final (quotas, lease, source) = await started();
      source.tasks.single.completer.complete(
        ProviderQuotaFetch(
          availability: ProviderLoginAvailability.unreachable,
          fetchedAt: now,
        ),
      );
      await settle();
      now = now.add(const Duration(seconds: 61));
      quotas.refresh(id);
      await settle();
      expect(
        quotas.view(id)!.availability,
        ProviderLoginAvailability.unreachable,
      );
      source.tasks.last.tell(fast, now);
      await settle();
      expect(
        quotas.view(id)!.availability,
        ProviderLoginAvailability.available,
      );
      expect(quotas.view(id)!.reports.keys, [fast]);
      // The failed read's time is not theirs.
      expect(quotas.view(id)!.fetchedAt, isNull);
      source.tasks.last.answer(now);
      await settle();
      expect(quotas.view(id)!.fetchedAt, now);
      lease.close();
      quotas.dispose();
    });

    test('a round that throws keeps what was already told', () async {
      final (quotas, lease, source) = await started();
      source.tasks.single.tell(fast, now);
      await settle();
      source.tasks.single.completer.completeError(StateError('odd'));
      await settle();
      final view = quotas.view(id)!;
      expect(view.loading, isFalse);
      expect(view.reports.keys, [fast]);
      lease.close();
      quotas.dispose();
    });
  });

  test('quick switches never restore a service turned off', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
    final results = await Future.wait([
      quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, false),
      quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true),
    ]);
    expect(results, [true, true]);
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.deepSeek});
    final saved = jsonDecode(
      backend.values['cw2.providerQuotas.server-aaaa']! as String,
    );
    expect(saved['choices'], {'anthropic': false, 'deepSeek': true});
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true),
      isTrue,
      reason: 'the same value is already saved',
    );
    backend.failWrite = 'cw2.providerQuotas.server-aaaa';
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true),
      isFalse,
    );
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.deepSeek});
    quotas.dispose();
  });

  test(
    'turning a service off stops a read that would send its token',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      final lease = quotas.watch('server-aaaa');
      await settle();
      final source = sources['server-aaaa']!;
      final first = source.tasks.single;
      await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, false);
      expect(first.cancelled, isTrue);
      await settle();
      expect(source.tasks.last.enabled, {QuotaProvider.deepSeek});
      lease.close();
      quotas.dispose();
    },
  );

  test('a server whose harness has no quota source says so', () async {
    final quotas = ProviderQuotaController(
      hosts: hosts,
      store: store,
      factory: (_, _) => null,
      now: () => now,
      foreground: () => true,
    );
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    final view = quotas.view('server-aaaa')!;
    expect(view.loading, isFalse);
    expect(view.availability, ProviderLoginAvailability.notOffered);
    lease.close();
    quotas.dispose();
  });

  test('a service another tab turned off is not asked', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    // Another tab saves a consent without Anthropic.
    final other = controller();
    other.enabled('server-aaaa');
    await settle();
    await other.setEnabled('server-aaaa', QuotaProvider.anthropic, false);
    other.dispose();
    final lease = quotas.watch('server-aaaa');
    await settle();
    expect(sources['server-aaaa']!.tasks.single.enabled, {
      QuotaProvider.deepSeek,
    });
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.deepSeek});
    lease.close();
    quotas.dispose();
  });

  test('a server credential that returns reads again', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    repository.secrets.remove('server-aaaa');
    await hosts.load();
    final lease = quotas.watch('server-aaaa');
    await settle();
    expect(
      quotas.view('server-aaaa')!.availability,
      ProviderLoginAvailability.unauthorized,
    );
    repository.secrets['server-aaaa'] = 'pw';
    await hosts.load();
    await settle();
    expect(sources['server-aaaa']!.tasks, hasLength(1));
    lease.close();
    quotas.dispose();
  });

  test('only servers whose harness hands out logins are supported', () async {
    final quotas = ProviderQuotaController(
      hosts: hosts,
      store: store,
      factory: (_, _) => null,
      supportsProfile: (profile) => profile.id == 'server-aaaa',
    );
    expect(quotas.supports('server-aaaa'), isTrue);
    expect(quotas.supports('server-bbbb'), isFalse);
    expect(quotas.supports('missing'), isFalse);
    quotas.dispose();
  });

  test('a consent that cannot be read is never overwritten', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend.failRead = true;
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true),
      isFalse,
    );
    backend.failRead = false;
    final saved = jsonDecode(
      backend.values['cw2.providerQuotas.server-aaaa']! as String,
    );
    expect(saved['choices'], {'deepSeek': true});
    quotas.dispose();
  });

  test('a token is sent only while the stored consent still has it', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    final check = sources['server-aaaa']!.lastStillEnabled!;
    expect(await check(QuotaProvider.deepSeek), isTrue);
    expect(await check(QuotaProvider.openRouter), isFalse);
    // Another tab turns DeepSeek off while the read waits for the server.
    final other = controller();
    other.enabled('server-aaaa');
    await settle();
    await other.setEnabled('server-aaaa', QuotaProvider.deepSeek, false);
    other.dispose();
    expect(await check(QuotaProvider.deepSeek), isFalse);
    backend.failRead = true;
    expect(await check(QuotaProvider.deepSeek), isNull);
    backend.failRead = false;
    lease.close();
    quotas.dispose();
  });

  test('a read is not started for a screen already closed', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    quotas.watch('server-aaaa').close();
    await settle();
    expect(sources, isEmpty);
    quotas.dispose();
  });

  test(
    'a change for another server keeps this server\'s pending read',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      final lease = quotas.watch('server-aaaa');
      // The read is still rereading consent when server B changes.
      final change = quotas.setEnabled(
        'server-bbbb',
        QuotaProvider.deepSeek,
        true,
      );
      await change;
      await settle();
      expect(sources['server-aaaa']!.tasks, hasLength(1));
      lease.close();
      quotas.dispose();
    },
  );

  test('a server failure is cached like an answer', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    final source = sources['server-aaaa']!;
    source.tasks.single.completer.complete(
      ProviderQuotaFetch(
        availability: ProviderLoginAvailability.unreachable,
        fetchedAt: now,
      ),
    );
    await settle();
    final again = quotas.watch('server-aaaa');
    await settle();
    expect(source.tasks, hasLength(1));
    again.close();
    lease.close();
    quotas.dispose();
  });

  test('a removed server retires its consent for good', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    await quotas.setEnabled('server-bbbb', QuotaProvider.deepSeek, true);
    await hosts.remove(hosts.profiles.firstWhere((p) => p.id == 'server-bbbb'));
    await settle();
    final retired = jsonDecode(
      backend.values['cw2.providerQuotas.server-bbbb']! as String,
    );
    expect(retired['retired'], isTrue);
    expect(retired['choices'], isEmpty);
    // The other server keeps its own.
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.deepSeek});
    quotas.dispose();
  });

  test('a retired server cannot regain consent from a stale tab', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend.values['cw2.providerQuotas.server-aaaa'] = jsonEncode({
      'v': 2,
      'binding': 0,
      'choices': <String, Object?>{},
      'retired': true,
    });
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true),
      isFalse,
    );
    // The stale tab forgets the consent it held at once.
    expect(quotas.enabled('server-aaaa'), isEmpty);
    final lease = quotas.watch('server-aaaa');
    await settle();
    expect(quotas.enabled('server-aaaa'), isEmpty);
    expect(sources, isEmpty);
    lease.close();
    quotas.dispose();
  });

  test('a tab on an older address can neither change nor send', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    final lease = quotas.watch('server-aaaa');
    await settle();
    // Another tab already moved the server to a newer address.
    backend.values['cw2.providerQuotas.server-aaaa'] = jsonEncode({
      'v': 2,
      'binding': 3,
      'choices': {'deepSeek': true},
    });
    expect(
      await sources['server-aaaa']!.lastStillEnabled!(QuotaProvider.deepSeek),
      isFalse,
    );
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true),
      isFalse,
    );
    lease.close();
    quotas.dispose();
  });

  test(
    'a change saved while the address moves stays with the server',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
      backend
        ..blockedKey = 'cw2.providerQuotas.server-aaaa'
        ..entered = Completer<void>()
        ..release = Completer<void>();
      final change = quotas.setEnabled(
        'server-aaaa',
        QuotaProvider.openRouter,
        true,
      );
      await backend.entered!.future;
      final current = hosts.profiles.first;
      await hosts.updateProfile(
        current,
        label: current.label,
        endpoint: Uri.parse('https://moved.example/'),
        expectedRevision: hosts.catalogRevision,
      );
      backend.release!.complete();
      expect(await change, isTrue);
      await settle();
      await settle();
      // Both choices belong to the server, whatever its address.
      quotas.enabled('server-aaaa');
      await settle();
      expect(quotas.enabled('server-aaaa'), {
        QuotaProvider.deepSeek,
        QuotaProvider.openRouter,
      });
      final saved = jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa']! as String,
      );
      expect(saved['choices'], {'deepSeek': true, 'openRouter': true});
      expect(saved['binding'], 1);
      quotas.dispose();
    },
  );

  test('an address advance waits for a change being saved', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend
      ..blockedKey = 'cw2.providerQuotas.server-aaaa'
      ..entered = Completer<void>()
      ..release = Completer<void>();
    final change = quotas.setEnabled(
      'server-aaaa',
      QuotaProvider.openRouter,
      false,
    );
    await backend.entered!.future;
    final current = hosts.profiles.first;
    await hosts.updateProfile(
      current,
      label: current.label,
      endpoint: Uri.parse('https://moved.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    backend.release!.complete();
    await change;
    await settle();
    await settle();
    // The advance read the record after the change, so neither is lost.
    final saved = jsonDecode(
      backend.values['cw2.providerQuotas.server-aaaa']! as String,
    );
    expect(saved['binding'], 1);
    expect(saved['choices'], {'deepSeek': true, 'openRouter': false});
    quotas.dispose();
  });

  test('an address advance that fails to save is tried again', () async {
    final quotas = controller();
    backend.failWrite = 'cw2.providerQuotas.server-aaaa';
    final current = hosts.profiles.first;
    await hosts.updateProfile(
      current,
      label: current.label,
      endpoint: Uri.parse('https://moved.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    await settle();
    expect(backend.values['cw2.providerQuotas.server-aaaa'], isNull);
    backend.failWrite = null;
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa']! as String,
      )['binding'],
      1,
    );
    quotas.dispose();
  });

  test(
    'two address edits before one is saved keep the first choices',
    () async {
      backend.values['cw2.providerQuotas.server-aaaa.r0'] = jsonEncode({
        'v': 1,
        'endpoint': 'https://server-aaaa.example/',
        'binding': 0,
        'enabled': ['deepSeek'],
        'warnings': <String, Object?>{},
      });
      final quotas = controller();
      backend.failWrite = 'cw2.providerQuotas.server-aaaa';
      for (final host in ['one.example', 'two.example']) {
        final current = hosts.profiles.first;
        await hosts.updateProfile(
          current,
          label: current.label,
          endpoint: Uri.parse('https://$host/'),
          expectedRevision: hosts.catalogRevision,
        );
        await settle();
      }
      backend.failWrite = null;
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      final saved = jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa']! as String,
      );
      expect(saved['binding'], 2);
      expect(saved['choices'], {'deepSeek': true});
      quotas.dispose();
    },
  );

  test('a retirement that fails to save is tried again', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend.failWrite = 'cw2.providerQuotas.server-aaaa';
    await hosts.remove(hosts.profiles.first);
    await settle();
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa']! as String,
      )['retired'],
      isNull,
    );
    backend.failWrite = null;
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa']! as String,
      )['retired'],
      isTrue,
    );
    quotas.dispose();
  });
}
