import 'package:codewalk/platform/sessions/opencode_slot_requests.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _ref = SessionRef(HostId('host'), HarnessInstanceId('opencode'), 'ses_a');
final _now = DateTime.utc(2026, 12, 17);

SessionState _state({required bool live}) {
  final store = SessionStore(maxSessions: 1)..open(_ref);
  if (!live) return store.read(_ref)!;
  const generation = '1';
  final start = StreamPosition(id: 's', epoch: '1', seq: BigInt.zero);
  store.startHydration(_ref, generation: generation, readStart: start);
  final source = SourceProvenance(
    harness: _ref.harnessRef,
    version: 'test',
    nativeType: 'test',
  );
  return store
      .applySnapshot(
        _ref,
        SessionSnapshot(
          ref: _ref,
          hydrationGeneration: generation,
          timeline: SnapshotCollection(
            values: const <TimelineItem>[],
            boundary: SnapshotBoundary(
              owner: const SessionOwner(_ref),
              hydrationGeneration: generation,
              readStart: start,
              readStartedAt: _now,
              readCompletedAt: _now,
              source: source,
              authority: const OpenValue.known(SnapshotAuthority.authoritative),
            ),
          ),
        ),
      )
      .state;
}

SessionLiveView _view(
  SessionLivePhase phase, {
  SessionState? state,
  DateTime? synced,
}) => SessionLiveView(
  session: _ref,
  phase: phase,
  state: state,
  lastSyncedAt: synced,
);

SessionLiveView _connected(SessionLiveView previous, {bool stream = true}) =>
    openCodeConnectionView(
      previous,
      SessionLivePhase.live,
      stream: stream,
      version: '2.5.1',
      now: _now,
    );

void main() {
  test('a live stream makes no session live before it caught up (#567)', () {
    final next = _connected(
      _view(
        SessionLivePhase.reconnecting,
        state: _state(live: false),
        synced: DateTime.utc(2026),
      ),
    );
    expect(next.phase, SessionLivePhase.hydrating);
    expect(next.stale, isTrue);
    expect(next.lastSyncedAt, DateTime.utc(2026));
    // Nor one that was never read.
    expect(
      _connected(_view(SessionLivePhase.connecting)).phase,
      SessionLivePhase.hydrating,
    );
  });

  test('a session that caught up turns live with the stream', () {
    final next = _connected(
      _view(SessionLivePhase.connecting, state: _state(live: true)),
    );
    expect(next.phase, SessionLivePhase.live);
    expect(next.stale, isFalse);
    expect(next.lastSyncedAt, _now);
  });

  test('a session set aside stays aside until its own read', () {
    final aside = _view(SessionLivePhase.degraded, state: _state(live: false));
    expect(_connected(aside).phase, SessionLivePhase.degraded);
    final reading = openCodeConnectionView(
      aside,
      SessionLivePhase.hydrating,
      stream: false,
      version: '2.5.1',
      now: _now,
    );
    expect(reading.phase, SessionLivePhase.hydrating);
    expect(reading.failure, isNull);
    expect(
      openCodeSessionView(
        aside,
        _state(live: true),
        stream: SessionLivePhase.live,
        version: '2.5.1',
        now: _now,
      ).phase,
      SessionLivePhase.live,
    );
  });

  test('an update on a stream that is not live proves nothing', () {
    final next = openCodeSessionView(
      _view(SessionLivePhase.reconnecting),
      _state(live: true),
      stream: SessionLivePhase.reconnecting,
      version: '2.5.1',
      now: _now,
    );
    expect(next.phase, SessionLivePhase.reconnecting);
  });
}
