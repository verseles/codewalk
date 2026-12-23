import 'dart:async';

import 'package:codewalk/platform/sessions/opencode_project_files.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';

import 'opencode_project_files_test.dart'
    show FakeTransport, fails, harness, json;

/// Answers as a git project at `/app` with one changed file.
FutureOr<TransportResponse> git(Uri uri) => switch (uri.path) {
  'api/location' => json({
    'directory': '/app',
    'project': {'id': 'p', 'directory': '/app'},
  }),
  _ => json({
    'location': {'directory': '/app'},
    'data': switch (uri.path) {
      'api/vcs' => {
        'provider': 'git',
        'branch': {'current': 'feature', 'default': 'main'},
      },
      _ => [
        {'file': 'a.txt', 'additions': 1, 'deletions': 0, 'status': 'modified'},
      ],
    },
  }),
};

OpenCodeProjectFilesLane laneOver(
  FakeTransport transport, {
  bool Function()? currentBinding,
}) {
  final lane = OpenCodeProjectFilesLane(
    transport,
    harness: harness,
    currentBinding: currentBinding ?? () => true,
  );
  addTearDown(lane.dispose);
  return lane;
}

void main() {
  test('reads the changes under the session root', () async {
    final changes = laneOver(
      FakeTransport(git),
    ).changesForRoot('/app', usable: () => true)!;
    expect(changes.root, '/app');
    final set = await changes
        .read(ChangeScope.uncommitted, patches: false)
        .result;
    expect(set.files.single.path, 'a.txt');
    expect(set.files.single.kind.known, FileChangeKind.modified);
    expect((set.branch, set.patches, set.gap), ('feature', false, null));
  });

  test('a lease or a binding that ended answers nothing', () async {
    for (final ends in ['lease', 'binding']) {
      var open = true;
      final gate = Completer<TransportResponse>();
      final read =
          laneOver(
                FakeTransport((_) => gate.future),
                currentBinding: () => open || ends != 'binding',
              )
              .changesForRoot('/app', usable: () => open || ends != 'lease')!
              .read(ChangeScope.branch, patches: true);
      open = false;
      gate.complete(json({'error': 'x'}, status: 500));
      await expectLater(read.result, throwsA(fails(ProjectFileFailure.stale)));
    }
  });

  test('a dropped read is cancelled, a failed one is finite', () async {
    final gate = Completer<TransportResponse>();
    final dropped = laneOver(FakeTransport((_) => gate.future))
        .changesForRoot('/app', usable: () => true)!
        .read(ChangeScope.uncommitted, patches: false);
    final ended = expectLater(
      dropped.result,
      throwsA(fails(ProjectFileFailure.cancelled)),
    );
    dropped.cancel();
    await ended;
    await expectLater(
      laneOver(FakeTransport((_) => json({'error': 'x'}, status: 503)))
          .changesForRoot('/app', usable: () => true)!
          .read(ChangeScope.uncommitted, patches: false)
          .result,
      throwsA(fails(ProjectFileFailure.unavailable)),
    );
  });

  test('there is no port without a root or after the lane closed', () {
    final lane = laneOver(FakeTransport(git));
    expect(lane.changesForRoot('', usable: () => true), isNull);
    lane.dispose();
    expect(lane.changesForRoot('/app', usable: () => true), isNull);
  });
}
