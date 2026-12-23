import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  const sentinel = 'sk-SENTINEL-do-not-print';

  test('secrets and logins never show the token in text', () {
    final secret = ProviderSecret(sentinel);
    final login = ProviderLogin(
      provider: QuotaProvider.openRouter,
      secret: secret,
      accountId: 'acc',
    );
    expect(secret.reveal(), sentinel);
    expect('$secret', isNot(contains(sentinel)));
    expect('$login', isNot(contains(sentinel)));
    expect('$login', isNot(contains('acc')));
    expect(() => ProviderSecret(''), throwsArgumentError);
  });

  test('the ChatGPT and Claude plans carry the names of their tools', () {
    String name(QuotaProvider provider) =>
        providerQuotaDescriptors[provider]!.brandName;
    expect(name(QuotaProvider.chatGpt), 'Codex');
    expect(name(QuotaProvider.anthropic), 'Claude Code');
    // Saved choices and widget keys go by these.
    expect(QuotaProvider.chatGpt.name, 'chatGpt');
    expect(QuotaProvider.anthropic.name, 'anthropic');
  });

  test('a report that is not ok carries no number', () {
    final report = ProviderQuotaReport(
      provider: QuotaProvider.deepSeek,
      status: ProviderQuotaStatus.network,
      observedAt: DateTime.utc(2026),
      windows: [
        ProviderQuotaWindow(kind: QuotaWindowKind.balance, remaining: 3),
      ],
    );
    expect(report.windows, isEmpty);
    final ok = ProviderQuotaReport(
      provider: QuotaProvider.deepSeek,
      status: ProviderQuotaStatus.ok,
      observedAt: DateTime.utc(2026),
      windows: [
        ProviderQuotaWindow(kind: QuotaWindowKind.balance, remaining: 0),
      ],
      modelProviderIds: const ['deepseek'],
    );
    expect(ok.windows.single.remaining, 0);
    expect(() => ok.windows.add(ok.windows.single), throwsUnsupportedError);
    expect(ok.modelProviderIds, {'deepseek'});
    expect(ok.accountSource, ProviderQuotaAccountSource.connectedLogin);
    final cli = ProviderQuotaReport(
      provider: QuotaProvider.chatGpt,
      status: ProviderQuotaStatus.ok,
      observedAt: DateTime.utc(2026),
      accountSource: ProviderQuotaAccountSource.codexCli,
    );
    expect(cli.accountSource, ProviderQuotaAccountSource.codexCli);
  });

  test('windows refuse impossible values but keep usage above 100%', () {
    expect(
      ProviderQuotaWindow(
        kind: QuotaWindowKind.weekly,
        usedPercent: 130,
      ).usedPercent,
      130,
    );
    for (final build in <void Function()>[
      () => ProviderQuotaWindow(kind: QuotaWindowKind.weekly, usedPercent: -1),
      () => ProviderQuotaWindow(
        kind: QuotaWindowKind.balance,
        remaining: double.nan,
      ),
      () => ProviderQuotaWindow(
        kind: QuotaWindowKind.rolling,
        length: Duration.zero,
      ),
      () => ProviderQuotaWindow(kind: QuotaWindowKind.monthly, scope: ''),
      () => ProviderQuotaWindow(kind: QuotaWindowKind.balance, currency: ''),
    ]) {
      expect(build, throwsArgumentError);
    }
  });

  test('every service has a descriptor', () {
    expect(providerQuotaDescriptors.keys.toSet(), QuotaProvider.values.toSet());
    for (final MapEntry(:key, :value) in providerQuotaDescriptors.entries) {
      expect(value.provider, key);
      expect(value.brandName, isNotEmpty);
    }
    expect(
      providerQuotaDescriptors.values
          .where((d) => !d.browserReadable)
          .map((d) => d.provider),
      unorderedEquals([
        QuotaProvider.chatGpt,
        QuotaProvider.anthropic,
        QuotaProvider.openCodeZen,
        QuotaProvider.gemini,
      ]),
    );
    expect(providerQuotaDescriptors[QuotaProvider.openCodeGo]!.official, true);
    expect(
      providerQuotaDescriptors[QuotaProvider.openCodeZen]!.official,
      false,
    );
  });

  test('a detection holds its services only', () {
    final detection = ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: const [QuotaProvider.deepSeek, QuotaProvider.deepSeek],
    );
    expect(detection.connected, {QuotaProvider.deepSeek});
    expect(
      () => detection.connected.add(QuotaProvider.chatGpt),
      throwsA(anything),
    );
  });
}
