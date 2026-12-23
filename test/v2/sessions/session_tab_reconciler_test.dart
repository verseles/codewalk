import 'package:codewalk/features/sessions/session_tab_reconciler.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _host = HostId('a');
const _hour = 3600 * 1000;
const _now = 100 * _hour;

SessionRef _ref(String id, {String host = 'a'}) =>
    SessionRef(HostId(host), HarnessInstanceId(host), id);

SessionSummary _row(
  String id, {
  int? updated,
  String directory = '/work',
  String? parent,
  String host = 'a',
}) => SessionSummary(
  info: SessionInfo(
    ref: _ref(id, host: host),
    title: id,
    ownership: const OwnershipInfo.unknown(reason: 'not observed'),
    project: ProjectRef(HostId(host), directory),
    lineage: SessionLineage(parent: parent == null ? null : _ref(parent)),
  ),
  updatedAt: updated == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(updated),
);

SessionTabCandidate _candidate(
  SessionSummary row, {
  bool pinned = false,
  bool? busy = false,
}) => SessionTabCandidate(row: row, pinned: pinned, busy: busy);

Map<SessionRef, SessionTabCandidate> _known(
  Iterable<SessionTabCandidate> candidates,
) => {for (final c in candidates) c.row.info.ref: c};

SessionTab _tab(String id, {int opened = 0, int? updated, String? host}) =>
    SessionTab(
      ref: _ref(id, host: host ?? 'a'),
      project: ProjectRef(HostId(host ?? 'a'), '/work'),
      title: id,
      lastOpenedAtMs: opened,
      updatedAtMs: updated,
    );

SessionTabReconciliation _run(
  SessionTabsState state,
  Iterable<SessionTabCandidate> candidates, {
  Set<SessionRef> frozen = const {},
}) => reconcileSessionTabs(
  state: state,
  host: _host,
  nowMs: _now,
  candidates: _known(candidates),
  frozen: frozen,
);

List<String> _ids(SessionTabsState? state) => [
  for (final tab in state!.tabs) tab.ref.nativeId,
];

void main() {
  const window = 24 * _hour;

  test('proven children leave even when frozen or absent from the list', () {
    final result = reconcileSessionTabs(
      state: SessionTabsState(
        tabs: [_tab('child'), _tab('root')],
        selected: {_host: _ref('child')},
      ),
      host: _host,
      nowMs: _now,
      candidates: const {},
      children: {_ref('child')},
      frozen: {_ref('child')},
    );
    expect(_ids(result.state), ['root']);
    expect(result.state!.selected[_host], _ref('root'));
  });

  test('an idle tab leaves exactly after 24 hours (#668)', () {
    final tab = _tab('s', opened: _now - window + 5, updated: 1);
    final state = SessionTabsState(tabs: [tab]);
    final row = _row('s', updated: 1);
    final kept = _run(state, [_candidate(row)]);
    expect(kept.state, isNull);
    expect(kept.nextExpiryMs, _now + 5);
    final later = reconcileSessionTabs(
      state: state,
      host: _host,
      nowMs: _now + 5,
      candidates: _known([_candidate(row)]),
    );
    expect(_ids(later.state), isEmpty);
  });

  test('a selected, busy, pinned or unknown-activity tab stays', () {
    final old = [
      for (final id in ['sel', 'busy', 'pin', 'unknown']) _tab(id),
    ];
    final state = SessionTabsState(tabs: old, selected: {_host: _ref('sel')});
    final result = _run(state, [
      _candidate(_row('sel', updated: 1)),
      _candidate(_row('busy', updated: 1), busy: true),
      _candidate(_row('pin', updated: 1), pinned: true),
      _candidate(_row('unknown', updated: 1), busy: null),
    ]);
    // Only the update is recorded; nothing leaves and nothing expires.
    expect(_ids(result.state), ['sel', 'busy', 'pin', 'unknown']);
    expect(result.nextExpiryMs, isNull);
  });

  test('a tab whose session is not loaded proves nothing and stays', () {
    final state = SessionTabsState(tabs: [_tab('s')]);
    final result = _run(state, const []);
    expect(result.state, isNull);
  });

  test('a recent update of a tab is recorded without reordering', () {
    final state = SessionTabsState(
      tabs: [
        _tab('b', opened: _now - 10),
        _tab('a', opened: _now - 20),
      ],
    );
    final result = _run(state, [
      _candidate(_row('a', updated: _now - 1)),
      _candidate(_row('b', updated: _now - 2)),
    ]);
    expect(_ids(result.state), ['b', 'a']);
    expect(result.state!.tabs.last.updatedAtMs, _now - 1);
  });

  test('child sessions are not added to tabs', () {
    final state = SessionTabsState(
      tabs: [_tab('shown', opened: _now - 1)],
      selected: {_host: _ref('shown')},
    );
    final result = _run(state, [
      _candidate(_row('shown', updated: _now)),
      _candidate(_row('child', updated: _now, parent: 'shown')),
      _candidate(_row('pinned_child', updated: _now, parent: 'shown'), pinned: true),
    ]);
    expect(_ids(result.state), ['shown']);
  });

  test('a child tab never stays: not selected, pinned, busy or recent', () {
    final state = SessionTabsState(
      tabs: [
        _tab('root', opened: _now - 1, updated: _now - 1),
        _tab('kid_selected', opened: _now - 1, updated: _now - 1),
        _tab('kid_pinned', opened: _now - 1, updated: _now - 1),
        _tab('kid_busy', opened: _now - 1, updated: _now - 1),
        _tab('kid_recent', opened: _now, updated: _now),
      ],
      selected: {_host: _ref('kid_selected')},
    );
    final result = _run(state, [
      _candidate(_row('root', updated: _now - 1)),
      _candidate(_row('kid_selected', updated: _now - 1, parent: 'root')),
      _candidate(
        _row('kid_pinned', updated: _now - 1, parent: 'root'),
        pinned: true,
      ),
      _candidate(
        _row('kid_busy', updated: _now - 1, parent: 'root'),
        busy: true,
      ),
      _candidate(_row('kid_recent', updated: _now, parent: 'root')),
    ]);
    expect(_ids(result.state), ['root']);
    // The selection the dropped child held moves to the kept tab.
    expect(result.state!.selected[_host], _ref('root'));
  });

  test('a dropped child selection leaves no selected tab behind', () {
    final state = SessionTabsState(
      tabs: [_tab('kid', opened: _now)],
      selected: {_host: _ref('kid')},
    );
    final result = _run(state, [
      _candidate(_row('kid', updated: _now, parent: 'gone')),
    ]);
    expect(result.state!.tabs, isEmpty);
    expect(result.state!.selected.containsKey(_host), isFalse);
  });

  test('a recent, running or waiting session is never added (#668)', () {
    final result = _run(SessionTabsState(), [
      _candidate(_row('recent', updated: _now)),
      _candidate(_row('busy', updated: _now), busy: true),
      _candidate(_row('unknown', updated: _now), busy: null),
    ]);
    expect(result.state, isNull);
    expect(result.nextExpiryMs, isNull);
  });

  test('a pinned session is added after the kept tabs, whatever its age', () {
    final state = SessionTabsState(tabs: [_tab('kept', opened: _now)]);
    final result = _run(state, [
      _candidate(_row('old', updated: 1), pinned: true),
      _candidate(_row('z', updated: _now - 10), pinned: true),
      _candidate(_row('y', updated: _now - 10), pinned: true),
      _candidate(_row('idle', updated: _now)),
    ]);
    expect(_ids(result.state), ['kept', 'y', 'z', 'old']);
    expect(result.state!.tabs.last.lastOpenedAtMs, 0);
    expect(result.nextExpiryMs, isNull);
  });

  test('a full strip adds nothing and drops nothing', () {
    final full = [
      for (var i = 0; i < SessionTabsStore.maxTabs; i++)
        _tab('t$i', opened: _now),
    ];
    final result = _run(SessionTabsState(tabs: full), [
      _candidate(_row('new', updated: _now), pinned: true),
    ]);
    expect(result.state, isNull);
  });

  group('an app start', () {
    // Opened before the last hour, inside it, or never.
    const before = _now - 2 * _hour;
    SessionTabsState? trim(
      List<SessionTab> tabs, {
      Map<HostId, SessionRef> selected = const {},
      Set<String> pinned = const {},
    }) => trimSessionTabsAtStart(
      state: SessionTabsState(tabs: tabs, selected: selected),
      nowMs: _now,
      isPinned: (tab) => pinned.contains(tab.ref.nativeId),
    );

    test('keeps the last tab, one more of the last hour and the pins', () {
      final result = trim(
        [
          _tab('auto', updated: _now),
          _tab('pin', opened: before),
          _tab('sooner', opened: _now - 20),
          _tab('more', opened: _now - 10),
          _tab('last', opened: before),
          _tab('old', opened: before + 1),
        ],
        selected: {_host: _ref('last')},
        pinned: {'pin'},
      );
      expect(_ids(result), ['pin', 'more', 'last']);
      expect(result!.selected, {_host: _ref('last')});
    });

    test('the one more tab was opened strictly within the last hour', () {
      List<String> kept(int opened) => _ids(
        trim(
          [_tab('auto'), _tab('more', opened: opened), _tab('last', opened: 1)],
          selected: {_host: _ref('last')},
        ),
      );
      expect(kept(_now - _hour + 1), ['more', 'last']);
      expect(kept(_now - _hour), ['last']);
    });

    test('counts every project of a server together', () {
      SessionTab at(String id, String directory, int opened) => SessionTab(
        ref: _ref(id),
        project: ProjectRef(_host, directory),
        title: id,
        lastOpenedAtMs: opened,
      );
      final result = trim(
        [
          at('p1', '/p', _now - 30),
          at('p2', '/p', _now - 5),
          at('q1', '/q', _now - 10),
          at('r1', '/r', _now - 20),
        ],
        selected: {_host: _ref('p2')},
      );
      expect(_ids(result), ['p2', 'q1']);
    });

    test('each server keeps its own', () {
      final result = trim(
        [
          _tab('a1', opened: _now - 3),
          _tab('a2', opened: _now - 2),
          _tab('a3', opened: _now - 1),
          _tab('b1', opened: before, host: 'b'),
          _tab('b2', opened: before + 1, host: 'b'),
        ],
        selected: {_host: _ref('a1')},
      );
      expect(_ids(result), ['a1', 'a3', 'b2']);
    });

    test('without a selection the last tab is the one opened last', () {
      final tabs = [
        _tab('auto', updated: _now),
        _tab('first', opened: before),
        _tab('tie', opened: before),
      ];
      expect(_ids(trim(tabs)), ['first']);
      expect(_ids(trim([_tab('auto'), _tab('pin')], pinned: {'pin'})), ['pin']);
      expect(_ids(trim([_tab('auto', updated: _now)])), isEmpty);
    });

    test('a pinned tab takes neither place', () {
      final tabs = [
        _tab('more', opened: _now - 30),
        _tab('pin', opened: _now - 1),
        _tab('last', opened: _now - 2),
        _tab('old', opened: before),
      ];
      expect(
        _ids(trim(tabs, selected: {_host: _ref('last')}, pinned: {'pin'})),
        ['more', 'pin', 'last'],
      );
    });

    test('a strip that already fits changes nothing', () {
      expect(trim(const []), isNull);
      expect(
        trim(
          [_tab('last', opened: 1), _tab('more', opened: _now - 1)],
          selected: {_host: _ref('last')},
        ),
        isNull,
      );
    });
  });

  test('tabs of another server and tabs being changed are left alone', () {
    final state = SessionTabsState(
      tabs: [
        _tab('frozen'),
        _tab('s', host: 'b'),
      ],
    );
    final result = _run(
      state,
      [
        _candidate(_row('frozen', updated: 1)),
        _candidate(_row('s', updated: 1, host: 'b')),
        _candidate(_row('closing', updated: _now), pinned: true),
      ],
      frozen: {_ref('frozen'), _ref('closing')},
    );
    expect(result.state, isNull);
  });
}
