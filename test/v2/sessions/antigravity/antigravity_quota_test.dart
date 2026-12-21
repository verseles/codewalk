import 'dart:io';

import 'package:codewalk/platform/quotas/antigravity_quota_source.dart';
import 'package:codewalk/platform/quotas/provider_quota_readers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'antigravity_rig.dart';

const _usage =
    '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.0,"reset_time":"2026-12-28T00:00:00Z"},{"window":"5h","remaining_fraction":0.8,"disabled":true,"reset_time":"2026-12-21T12:00:00Z"}]},{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":1.0,"reset_time":"2026-12-28T00:00:00Z"}]}]}}}';

void main() {
  test('the SSH account reports both Antigravity usage groups', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final source = AntigravityQuotaSource(
      antigravityProfile,
      antigravityCredential,
      servers: serversFor(harness),
    );
    addTearDown(source.close);
    expect((await source.detect()).connected, contains(QuotaProvider.gemini));
    const providers = {QuotaProvider.gemini};
    final disabled = await source
        .read(providers, stillEnabled: (_) async => false)
        .result;
    expect(disabled.reports, isEmpty);

    harness.setUsage(_usage, exit: 0);
    final report = (await source.read(providers).result).reports.single;
    expect(report.provider, QuotaProvider.gemini);
    expect(report.status, ProviderQuotaStatus.ok);
    expect(report.accountSource, ProviderQuotaAccountSource.antigravityCli);
    expect(report.modelProviderIds, contains('antigravity'));
    expect(report.windows.map((w) => w.scope), [
      'Gemini Models',
      'Claude and GPT models',
    ]);
    expect(report.windows.first.usedPercent, 100);

    harness.setUsage(
      'Error: Please sign in to view account usage. Launch the CLI without '
      'arguments to sign in.\n',
      exit: 1,
    );
    final signedOut = (await source.read(providers).result).reports.single;
    expect(signedOut.status, ProviderQuotaStatus.notConnected);
    expect(signedOut.windows, isEmpty);
  });

  test('an API-key login reports the shared marker as unsupported', () async {
    final harness = AgyHarness(extra: {'GEMINI_API_KEY': 'not-a-real-key'});
    addTearDown(harness.dispose);
    final source = AntigravityQuotaSource(
      antigravityProfile,
      antigravityCredential,
      servers: serversFor(harness),
    );
    addTearDown(source.close);
    final report = (await source.read({
      QuotaProvider.gemini,
    }).result).reports.single;
    expect(report.status, ProviderQuotaStatus.unsupportedLogin);
    expect(AntigravityQuotaSource.script, contains(antigravityApiKeyMarker));
    expect(AntigravityQuotaSource.script, contains('GEMINI_API_KEY'));
  });

  test('the usage command ran under the probed agy path', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    harness.setUsage(_usage, exit: 0);
    final script = AntigravityQuotaSource.script;
    final result = await Process.run(
      'sh',
      ['-c', script, 'sh', harness.agy],
      environment: {
        'HOME': harness.home,
        'PATH': '/usr/bin:/bin',
        'GEMINI_API_KEY': '',
        'FAKE_AGY_STATE': harness.fakeState,
      },
    );
    expect(result.exitCode, 0);
    expect(result.stdout, contains('Gemini Models'));
  });
}
