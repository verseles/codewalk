@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/manage/claude_manage_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart' show McpServerStatus;
import 'package:flutter_test/flutter_test.dart';

import '../sessions/claude/claude_sources_support.dart';
import '../sessions/claude/claude_target.dart';

void main() {
  late FakeClaudeTarget target;
  late ClaudeServers servers;
  late ClaudeManageSource source;
  late File kept;
  setUp(() async {
    target = await FakeClaudeTarget.start();
    addTearDown(target.stop);
    kept = File('${target.configRoot}/mcp.json')
      ..writeAsStringSync(
        jsonEncode([
          {'name': 'docs', 'status': 'connected'},
        ]),
      );
    target.environment['FAKE_CLAUDE_MCP'] = kept.path;
    servers = ClaudeServers(
      connect: target.connect,
      linger: Duration.zero,
      runShell: target.shell,
    );
    source = ClaudeManageSource(
      claudeTestProfile,
      claudeTestCredential,
      servers: servers,
    );
    addTearDown(source.close);
  });

  test('reads and turns off a project MCP server (#725)', () async {
    final port = source.mcpServers!;
    expect((source.approvals, source.automations), (null, null));
    final row = (await port.read(target.project)).single;
    expect(row.status.known, McpServerStatus.connected);
    final sent = port.setConnected(
      row,
      directory: target.project,
      connected: false,
    );
    expect((await sent).outcome, ManageOutcome.done);
    expect(
      (await port.read(target.project)).single.status.known,
      McpServerStatus.disabled,
    );
    await expectLater(
      port.read('/no/such/folder'),
      throwsA(
        isA<ManageException>().having(
          (e) => e.failure,
          'why',
          ManageFailure.folderMissing,
        ),
      ),
    );
    source.close();
    expect(
      (await port.setConnected(
        row,
        directory: target.project,
        connected: true,
      )).outcome,
      ManageOutcome.notSent,
    );
    expect(kept.readAsStringSync(), contains('disabled'));
  });
}
