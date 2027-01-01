@TestOn('linux || mac-os')
library;

import 'package:codewalk/platform/endpoints/local_host_io.dart';
import 'package:codewalk/platform/endpoints/local_prober_io.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Claude Code on Windows is not offered yet (#763), and its shell stays apart
/// from the connection of the other harnesses.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('nothing opens on Windows before it is offered there', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await expectLater(openLocalHost(), throwsA(isA<SshException>()));
    await expectLater(
      openLocalClaudeHost(shell: () => fail('asked for the shell')),
      throwsA(
        isA<SshException>().having(
          (error) => error.failure,
          'failure',
          SshFailure.unreachable,
        ),
      ),
    );
  });

  test('a shell that is not there is told, and not waited for', () async {
    final found =
        await createLocalProber(
              fresh: true,
              open: ({refresh = false}) async =>
                  throw const SshException(SshFailure.channelRefused),
            )!
            .start(
              EndpointProfile.localEndpoint,
              'local',
              harnessKind: 'claude',
            )
            .result;
    expect(found.status, EndpointStatus.serviceUnavailable);
  });
}
