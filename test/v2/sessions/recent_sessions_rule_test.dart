import 'package:codewalk/features/sessions/recent_sessions_section.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _host = HostId('h');
const _harness = HarnessInstanceId('i');
final _noon = DateTime.utc(2026, 12, 11, 12);

SessionSummary _row(
  String id, {
  required double hoursAgo,
  String directory = '/p',
  String? parent,
  bool archived = false,
}) => SessionSummary(
  info: SessionInfo(
    ref: SessionRef(_host, _harness, id),
    title: id,
    ownership: const OwnershipInfo.unknown(reason: 'test'),
    project: ProjectRef(_host, directory),
    lineage: parent == null
        ? const SessionLineage()
        : SessionLineage(parent: SessionRef(_host, _harness, parent)),
  ),
  updatedAt: _noon.subtract(Duration(minutes: (hoursAgo * 60).round())),
  archivedAt: archived ? _noon : null,
);

List<String> _ids(Iterable<SessionSummary> rows) => [
  for (final row in rows) row.info.ref.nativeId,
];

void main() {
  test(
    'lists the last hour and the last views, never children or archived',
    () {
      final rows = [
        _row('fresh', hoursAgo: 0.5),
        _row('old', hoursAgo: 2),
        _row('viewed', hoursAgo: 5, directory: '/q'),
        _row('child', hoursAgo: 0.1, parent: 'fresh'),
        _row('archived', hoursAgo: 0.1, archived: true),
        _row('edge', hoursAgo: 1),
      ];
      expect(
        _ids(
          recentSessionsOf(
            rows,
            now: _noon,
            lastViews: {const SessionRef(_host, _harness, 'viewed')},
          ),
        ),
        ['fresh', 'viewed'],
      );
    },
  );

  test('keeps the session on screen in its order and puts attention first', () {
    final rows = [
      _row('a', hoursAgo: 0.1),
      _row('b', hoursAgo: 0.2),
      _row('c', hoursAgo: 0.3),
    ];
    expect(
      _ids(
        recentSessionsOf(
          rows,
          now: _noon,
          current: const SessionRef(_host, _harness, 'a'),
          needsAttention: (row) => row.info.ref.nativeId == 'c',
        ),
      ),
      ['c', 'a', 'b'],
    );
  });

  test('lists the session on screen whatever its age (#666)', () {
    SessionRef ref(String id) => SessionRef(_host, _harness, id);
    final rows = [
      _row('fresh', hoursAgo: 0.5),
      _row('open', hoursAgo: 9),
      _row('archived', hoursAgo: 9, archived: true),
      _row('child', hoursAgo: 9, parent: 'open'),
    ];
    List<String> listed(String current) =>
        _ids(recentSessionsOf(rows, now: _noon, current: ref(current)));
    expect(listed('open'), ['fresh', 'open']);
    // The rule of #610 still leaves these out.
    expect(listed('archived'), ['fresh']);
    expect(listed('child'), ['fresh']);
    expect(listed('unknown'), ['fresh']);
  });

  test('the session on screen is never the one cut (#666)', () {
    final rows = [
      for (var i = 0; i < 8; i++) _row('s$i', hoursAgo: 0.1 * (i + 1)),
    ];
    List<String> listed(String current) => _ids(
      recentSessionsOf(
        rows,
        now: _noon,
        current: SessionRef(_host, _harness, current),
      ),
    );
    expect(listed('s7'), ['s0', 's1', 's2', 's3', 's7']);
    expect(listed('s4'), ['s0', 's1', 's2', 's3', 's4']);
  });

  test('lists at most five, the most recent first', () {
    final rows = [
      for (var i = 0; i < 8; i++) _row('s$i', hoursAgo: 0.1 * (i + 1)),
    ];
    expect(_ids(recentSessionsOf(rows, now: _noon)), [
      's0',
      's1',
      's2',
      's3',
      's4',
    ]);
  });
}
