import 'dart:io';

import 'package:codewalk/platform/quotas/claude_quota_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

import 'claude_rig.dart';
import 'claude_target.dart';

void main() {
  test(
    'the SSH account reports only enabled Claude Code plan windows',
    () async {
      final target = await FakeClaudeTarget.start();
      addTearDown(target.stop);
      final servers = serversOf(target);
      final source = ClaudeQuotaSource(
        claudeProfile,
        claudeCredential,
        servers: servers,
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
test "$*" = "-p --input-format stream-json --output-format stream-json --verbose --no-session-persistence --strict-mcp-config" || exit 127
# The request alone, and then the end of the input.
test "$(cat)" = '{"type":"control_request","request_id":"codewalk","request":{"subtype":"get_usage","skip_behaviors":true}}' || exit 1
echo '{"type":"control_response","response":{"subtype":"success","request_id":"codewalk","response":{"rate_limits_available":true,"rate_limits":{"limits":[{"kind":"session","percent":37}]}}}}'
''');
      expect((await Process.run('chmod', ['700', path])).exitCode, 0);
      const providers = {QuotaProvider.anthropic};
      final disabled = await source
          .read(providers, stillEnabled: (_) async => false)
          .result;
      expect(disabled.reports, isEmpty);
      expect(
        target.commands.where((s) => s.contains('--strict-mcp-config')),
        isEmpty,
      );
      final report = (await source.read(providers).result).reports.single;
      expect(report.accountSource, ProviderQuotaAccountSource.claudeCode);
      expect(report.modelProviderIds, contains('anthropic'));
      expect(report.windows.single.usedPercent, 37);
      // What a conversation hears of the same account (#726).
      final lease = servers.acquire(claudeProfile, claudeCredential);
      addTearDown(lease.release);
      final heard = source.live.first;
      lease.server.data.limits.add(
        ClaudeFrame.parse(
              '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":'
              '{"five_hour":{"utilization":0.4,"resetsAt":1798239600}}}}',
            )
            as RateLimitEvent,
      );
      final live = await heard;
      expect(live.accountSource, report.accountSource);
      expect(live.windows.single.kind, report.windows.single.kind);
      expect(live.windows.single.length, report.windows.single.length);
      expect(live.windows.single.usedPercent, 40);
      File(path).writeAsStringSync('#!/bin/sh\nexit 127\n');
      final missing = (await source.read(providers).result).reports.single;
      expect(missing.status, ProviderQuotaStatus.unsupportedLogin);
      expect(missing.windows, isEmpty);
    },
  );
}
