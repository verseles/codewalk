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
  bool cancelled = false;
  @override
  Future<ProviderQuotaFetch> get result => completer.future;
  @override
  void cancel() {
    cancelled = true;
    if (!completer.isCompleted) {
      completer.completeError(const ProviderQuotaCancelled());
    }
  }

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

final class FakeSource implements ProviderQuotaSource {
  FakeSource(this.profileId);
  final String profileId;
  Future<bool?> Function(QuotaProvider provider)? lastStillEnabled;
  final tasks = <FakeTask>[];
  bool closed = false;
  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) {
    lastStillEnabled = stillEnabled;
    final task = FakeTask(enabled);
    tasks.add(task);
    return task;
  }

  @override
  void close() => closed = true;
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

  ProviderQuotaController controller({Duration? keepFreshEvery}) =>
      ProviderQuotaController(
        hosts: hosts,
        store: store,
        factory: (profile, credential) {
          final source = sources[profile.id] = FakeSource(profile.id);
          created.add((source, credential));
          return source;
        },
        now: () => now,
        keepFreshEvery: keepFreshEvery ?? const Duration(minutes: 20),
        foreground: () => true,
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

  test(
    'consent is stored per server and needs the Claude warning revision',
    () async {
      final quotas = controller();
      await quotas.setEnabled('server-aaaa', QuotaProvider.anthropic, true);
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true);
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, false);
      final saved = jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa.r0']! as String,
      );
      expect(saved['enabled'], ['anthropic']);
      expect(saved['warnings'], {'anthropic': 1});
      expect(
        backend.values.keys,
        isNot(contains('cw2.providerQuotas.server-bbbb.r0')),
      );
      quotas.dispose();

      final reloaded = controller();
      reloaded.enabled('server-aaaa');
      await settle();
      expect(reloaded.enabled('server-aaaa'), {QuotaProvider.anthropic});
      expect(reloaded.enabled('server-bbbb'), isEmpty);
      reloaded.dispose();

      // A stored consent without the current warning revision is no consent.
      backend.values['cw2.providerQuotas.server-aaaa.r0'] = jsonEncode({
        ...saved as Map<String, Object?>,
        'warnings': <String, Object?>{},
      });
      final strict = controller();
      strict.enabled('server-aaaa');
      await settle();
      expect(strict.enabled('server-aaaa'), isEmpty);
      strict.dispose();
    },
  );

  test('consent given for one address does not follow a new address', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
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
    expect(quotas.enabled('server-aaaa'), isEmpty);
    quotas.dispose();
  });

  test('unreadable consent is no consent', () async {
    backend.values['cw2.providerQuotas.server-aaaa.r0'] = '{broken';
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
      backend.values['cw2.providerQuotas.server-aaaa.r0']! as String,
    );
    expect(saved['enabled'], ['deepSeek']);
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true),
      isTrue,
      reason: 'the same value is already saved',
    );
    backend.failWrite = 'cw2.providerQuotas.server-aaaa.r0';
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
      backend.values['cw2.providerQuotas.server-aaaa.r0']! as String,
    );
    expect(saved['enabled'], ['deepSeek']);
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

  test('a moved or removed server retires its old consent for good', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    await quotas.setEnabled('server-bbbb', QuotaProvider.deepSeek, true);
    // A tab opened before the move keeps the old address.
    final stale = controller();
    stale.enabled('server-aaaa');
    await settle();
    final current = hosts.profiles.first;
    await hosts.updateProfile(
      current,
      label: current.label,
      endpoint: Uri.parse('https://moved.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    await settle();
    final old = jsonDecode(
      backend.values['cw2.providerQuotas.server-aaaa.r0']! as String,
    );
    expect(old['retired'], isTrue);
    expect(old['enabled'], isEmpty);
    // The new address starts with no consent, and consent given there stays.
    expect(quotas.enabled('server-aaaa'), isEmpty);
    expect(
      await quotas.setEnabled('server-aaaa', QuotaProvider.openRouter, true),
      isTrue,
    );
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa.r1']! as String,
      )['enabled'],
      ['openRouter'],
    );
    await hosts.remove(hosts.profiles.firstWhere((p) => p.id == 'server-bbbb'));
    await settle();
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-bbbb.r0']! as String,
      )['retired'],
      isTrue,
    );
    quotas.dispose();
    stale.dispose();
  });

  test('a retired address cannot regain consent from a stale tab', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend.values['cw2.providerQuotas.server-aaaa.r0'] = jsonEncode({
      'v': 1,
      'endpoint': 'https://server-aaaa.example/',
      'binding': 0,
      'enabled': <String>[],
      'warnings': <String, Object?>{},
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
  test('a change made for an old address is dropped after a move', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend
      ..blockedKey = 'cw2.providerQuotas.server-aaaa.r0'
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
    expect(await change, isFalse);
    await settle();
    // Nothing of the old address reaches the new one, in memory or stored.
    expect(quotas.enabled('server-aaaa'), isEmpty);
    expect(backend.values['cw2.providerQuotas.server-aaaa.r1'], isNull);
    // Consent another tab gives the new address is still read.
    backend.values['cw2.providerQuotas.server-aaaa.r1'] = jsonEncode({
      'v': 1,
      'endpoint': 'https://moved.example/',
      'binding': 1,
      'enabled': ['openRouter'],
      'warnings': <String, Object?>{},
    });
    quotas.enabled('server-aaaa');
    await settle();
    expect(quotas.enabled('server-aaaa'), {QuotaProvider.openRouter});
    quotas.dispose();
  });

  test('a retirement that fails to save is tried again', () async {
    final quotas = controller();
    await quotas.setEnabled('server-aaaa', QuotaProvider.deepSeek, true);
    backend.failWrite = 'cw2.providerQuotas.server-aaaa.r0';
    final current = hosts.profiles.first;
    await hosts.updateProfile(
      current,
      label: current.label,
      endpoint: Uri.parse('https://moved.example/'),
      expectedRevision: hosts.catalogRevision,
    );
    await settle();
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa.r0']! as String,
      )['retired'],
      isNull,
    );
    backend.failWrite = null;
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(
      jsonDecode(
        backend.values['cw2.providerQuotas.server-aaaa.r0']! as String,
      )['retired'],
      isTrue,
    );
    quotas.dispose();
  });
}
