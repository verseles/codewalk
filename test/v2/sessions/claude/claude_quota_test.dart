import 'dart:io';

import 'package:codewalk/platform/quotas/claude_quota_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_rig.dart';
import 'claude_target.dart';

void main() {
  test(
    'the SSH account reports only enabled Claude Code plan windows',
    () async {
      final target = await FakeClaudeTarget.start();
      addTearDown(target.stop);
      final source = ClaudeQuotaSource(
        claudeProfile,
        claudeCredential,
        servers: serversOf(target),
      );
      addTearDown(source.close);
      expect(
        (await source.detect()).connected,
        contains(QuotaProvider.anthropic),
      );
      // Replace only the isolated fake's link after the server probe.
      final path = '${target.environment['HOME']}/.local/bin/claude';
      Link(path).deleteSync();
      File(path).writeAsStringSync(r'''#!/bin/sh
test "$*" = "-p /usage --output-format stream-json --verbose --no-session-persistence --strict-mcp-config" || exit 127
echo '{"type":"assistant","usage_report":{"rate_limits":{"limits":[{"kind":"session","percent":37}]}}}'
''');
      expect((await Process.run('chmod', ['700', path])).exitCode, 0);
      const providers = {QuotaProvider.anthropic};
      final disabled = await source
          .read(providers, stillEnabled: (_) async => false)
          .result;
      expect(disabled.reports, isEmpty);
      expect(target.commands.where((s) => s.contains('/usage')), isEmpty);
      final report = (await source.read(providers).result).reports.single;
      expect(report.accountSource, ProviderQuotaAccountSource.claudeCode);
      expect(report.modelProviderIds, contains('anthropic'));
      expect(report.windows.single.usedPercent, 37);
      File(path).writeAsStringSync('#!/bin/sh\nexit 127\n');
      final missing = (await source.read(providers).result).reports.single;
      expect(missing.status, ProviderQuotaStatus.unsupportedLogin);
      expect(missing.windows, isEmpty);
    },
  );
}
