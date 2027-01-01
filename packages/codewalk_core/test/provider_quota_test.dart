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

  test('only balance-only services disable percent windows (#764)', () {
    expect(
      providerQuotaDescriptors.values
          .where((d) => !d.hasPercentWindows)
          .map((d) => d.provider),
      unorderedEquals([QuotaProvider.deepSeek, QuotaProvider.openCodeZen]),
    );
  });

  test(
    'selectTightestQuotaWindow handles filters, over-100 and ties (#764)',
    () {
      final t1 = DateTime.utc(2026, 12, 29, 12);
      final t2 = DateTime.utc(2026, 12, 30, 12);
      final past = DateTime.utc(2026, 12, 28, 12);
      final w5h = ProviderQuotaWindow(
        kind: QuotaWindowKind.rolling,
        length: const Duration(hours: 5),
        usedPercent: 51,
        resetsAt: t1,
      );
      final w7d = ProviderQuotaWindow(
        kind: QuotaWindowKind.weekly,
        usedPercent: 85,
        resetsAt: t2,
      );
      final wPast = ProviderQuotaWindow(
        kind: QuotaWindowKind.weekly,
        usedPercent: 95,
        resetsAt: past,
      );
      final wShared = ProviderQuotaWindow(
        kind: QuotaWindowKind.weekly,
        scope: 'Claude and GPT models',
        usedPercent: 99,
        ownService: false,
      );
      final wUnlimited = ProviderQuotaWindow(
        kind: QuotaWindowKind.monthly,
        unlimited: true,
        usedPercent: 100,
      );
      final wOver = ProviderQuotaWindow(
        kind: QuotaWindowKind.monthly,
        usedPercent: 120,
      );
      final tieNull = ProviderQuotaWindow(
        kind: QuotaWindowKind.rolling,
        length: const Duration(hours: 5),
        usedPercent: 80,
      );
      final tieEarlier = ProviderQuotaWindow(
        kind: QuotaWindowKind.rolling,
        length: const Duration(hours: 5),
        usedPercent: 80,
        resetsAt: t1,
      );
      final tieLater = ProviderQuotaWindow(
        kind: QuotaWindowKind.weekly,
        usedPercent: 80,
        resetsAt: t2,
      );

      expect(selectTightestQuotaWindow([w5h, w7d]), same(w7d));
      // Past-reset stays eligible so an unconfirmed reset never hides 95%.
      expect(selectTightestQuotaWindow([w5h, wPast]), same(wPast));
      // Shared group excluded when ownServiceOnly is true, kept when false.
      expect(
        selectTightestQuotaWindow([w5h, w7d, wShared], ownServiceOnly: true),
        same(w7d),
      );
      expect(
        selectTightestQuotaWindow([w5h, w7d, wShared], ownServiceOnly: false),
        same(wShared),
      );
      // Unlimited skipped; raw >100 wins over 100.
      expect(selectTightestQuotaWindow([wUnlimited, w5h]), same(w5h));
      expect(selectTightestQuotaWindow([w7d, wOver]), same(wOver));
      // Tie: known reset beats null, later reset wins.
      expect(
        selectTightestQuotaWindow([tieNull, tieEarlier, tieLater]),
        same(tieLater),
      );
    },
  );

  test('selectQuotaRingWindows takes the most used of each kind (#781)', () {
    ProviderQuotaWindow window(
      QuotaWindowKind kind,
      num? used, {
      Duration? length,
      bool unlimited = false,
      bool ownService = true,
    }) => ProviderQuotaWindow(
      kind: kind,
      length: length,
      usedPercent: used,
      unlimited: unlimited,
      ownService: ownService,
    );
    final unknown = window(QuotaWindowKind.rolling, 90);
    final short = window(
      QuotaWindowKind.rolling,
      10,
      length: const Duration(hours: 5),
    );
    final minutes = window(
      QuotaWindowKind.rolling,
      15,
      length: const Duration(minutes: 90),
    );
    final weekly = window(QuotaWindowKind.weekly, 20);
    final weeklyRolling = window(
      QuotaWindowKind.rolling,
      25,
      length: const Duration(days: 7),
    );
    final shared = window(QuotaWindowKind.weekly, 99, ownService: false);
    final monthly = window(QuotaWindowKind.monthly, 30);
    final monthlyRolling = window(
      QuotaWindowKind.rolling,
      5,
      length: const Duration(days: 30),
    );
    final spend = window(QuotaWindowKind.balance, 40);
    expect(
      selectQuotaRingWindows([
        spend,
        monthly,
        shared,
        weekly,
        weeklyRolling,
        minutes,
        short,
        unknown,
      ]),
      {
        QuotaRingSlot.short: same(minutes),
        QuotaRingSlot.weekly: same(weeklyRolling),
        QuotaRingSlot.monthly: same(spend),
      },
    );
    expect(selectQuotaRingWindows([unknown, weekly]), {
      QuotaRingSlot.short: same(unknown),
      QuotaRingSlot.weekly: same(weekly),
    });
    expect(
      selectQuotaRingWindows([shared, monthlyRolling], ownServiceOnly: false),
      {
        QuotaRingSlot.weekly: same(shared),
        QuotaRingSlot.monthly: same(monthlyRolling),
      },
    );
    expect(
      selectQuotaRingWindows([
        window(QuotaWindowKind.balance, null),
        window(QuotaWindowKind.monthly, 10, unlimited: true),
      ]),
      isEmpty,
    );
  });
}
