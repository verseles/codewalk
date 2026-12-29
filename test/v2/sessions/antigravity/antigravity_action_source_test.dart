import 'package:codewalk/platform/sessions/antigravity/antigravity_action_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_directory.dart';
import 'package:codewalk/platform/sessions/host/host_failures.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

import 'antigravity_rig.dart';

SessionSummary _row(SessionRef ref, String title) => SessionSummary(
  info: SessionInfo(
    ref: ref,
    title: title,
    ownership: const OwnershipInfo.unknown(reason: 'test'),
    project: ProjectRef(ref.host, '/project'),
  ),
  updatedAt: DateTime.utc(2026, 12, 21),
  createdAt: DateTime.utc(2026, 12, 21),
);

void main() {
  test('action refusals map endpoint assessments', () {
    for (final status in [
      EndpointStatus.authenticationRequired,
      EndpointStatus.credentialUnusable,
      EndpointStatus.identityUnconfirmed,
      EndpointStatus.identityChanged,
      EndpointStatus.harnessSignedOut,
    ]) {
      expect(
        hostActionRefusal(status),
        SessionActionReason.authenticationRequired,
      );
    }
    for (final status in [
      EndpointStatus.belowMinimum,
      EndpointStatus.harnessMissing,
      EndpointStatus.unsupportedPlatform,
    ]) {
      expect(
        hostActionRefusal(status),
        SessionActionReason.unsupportedPlatform,
      );
    }
    expect(
      hostActionRefusal(EndpointStatus.unrecognized),
      SessionActionReason.versionUnverified,
    );
    expect(hostActionRefusal(null), SessionActionReason.versionUnverified);
    expect(
      hostActionRefusal(EndpointStatus.compatible),
      SessionActionReason.unavailable,
    );
  });

  test('support and creation reasons reflect unhealthy servers', () async {
    final old = AgyHarness(extra: {'FAKE_AGY_VERSION': '1.6.0'});
    addTearDown(old.dispose);
    final oldActions = AntigravityActionSource(
      antigravityProfile,
      antigravityCredential,
      servers: serversFor(old),
    );
    addTearDown(oldActions.close);
    expect(
      (await oldActions.support()).reason,
      SessionActionReason.unsupportedPlatform,
    );

    final unreachable = AntigravityActionSource(
      antigravityProfile,
      antigravityCredential,
      servers: serversFor(
        old,
        connect: (_, _) async =>
            throw const SshException(SshFailure.unreachable),
      ),
    );
    addTearDown(unreachable.close);
    expect(
      (await unreachable.support()).reason,
      SessionActionReason.unavailable,
    );

    final healthy = AgyHarness();
    addTearDown(healthy.dispose);
    final directory = AntigravityLiveDirectory(servers: serversFor(healthy));
    addTearDown(directory.close);
    expect(
      await directory
          .creationFor(antigravityProfile, antigravityCredential)
          .createReason(),
      SessionActionReason.none,
    );
    final oldDirectory = AntigravityLiveDirectory(servers: serversFor(old));
    addTearDown(oldDirectory.close);
    expect(
      await oldDirectory
          .creationFor(antigravityProfile, antigravityCredential)
          .createReason(),
      SessionActionReason.unsupportedPlatform,
    );
  });

  test('fork works while rename and delete are unavailable', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    const id = 's-fork-source';
    harness.writeSession(
      id: id,
      cwd: harness.project,
      title: 'Original',
      messages: [
        {'role': 'user', 'text': 'hello'},
      ],
    );
    final servers = serversFor(harness);
    final actions = AntigravityActionSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(actions.close);
    final support = await actions.support();
    expect(support.reason, SessionActionReason.none);
    final row = _row(antigravityTestRef(id), 'Original');
    // The row's directory is needed for the fork.
    final withDir = SessionSummary(
      info: SessionInfo(
        ref: antigravityTestRef(id),
        title: 'Original',
        ownership: const OwnershipInfo.unknown(reason: 'test'),
        project: ProjectRef(antigravityTestHarness.host, harness.project),
      ),
      updatedAt: DateTime.utc(2026, 12, 21),
    );
    expect(
      (await actions.create(directory: harness.project)).outcome,
      SessionActionOutcome.unavailable,
    );
    expect(actions.actionCapabilities, isEmpty);
    expect(await actions.rename(row, 'New'), SessionActionOutcome.unavailable);
    expect(await actions.delete(row), SessionActionOutcome.unavailable);
    expect(
      (await actions.fork(withDir, before: const ItemId('item'))).outcome,
      SessionActionOutcome.unavailable,
    );
    final forked = await actions.fork(withDir);
    expect(forked.outcome, SessionActionOutcome.accepted);
    expect(forked.session, isNotNull);
    expect(forked.session!.nativeId, isNot(id));
    expect(await actions.markViewed(row), SessionActionOutcome.unavailable);
  });
}
