import 'package:codewalk/features/sessions/session_tab_projection.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

SessionTab _tab(String id, String? directory, {String host = 'a'}) =>
    SessionTab(
      ref: SessionRef(HostId(host), const HarnessInstanceId('h'), id),
      project: directory == null ? null : ProjectRef(HostId(host), directory),
      title: id,
      lastOpenedAtMs: 0,
    );

void main() {
  test(
    'pins lead, regular groups are stable, and saved order stays intact',
    () {
      final tabs = [
        _tab('p1', '/p'),
        _tab('q1', '/q'),
        _tab('p2', '/p'),
        _tab('pin', '/q'),
        _tab('other', '/p', host: 'b'),
      ];
      final projection = SessionTabProjection(
        tabs: tabs,
        host: const HostId('a'),
        isPinned: (tab) => tab.ref.nativeId == 'pin',
      );
      expect(projection.ordered.map((t) => t.ref.nativeId), [
        'pin',
        'p1',
        'p2',
        'q1',
      ]);
      expect(tabs.map((t) => t.ref.nativeId), [
        'p1',
        'q1',
        'p2',
        'pin',
        'other',
      ]);
      expect(projection.neighbour(tabs[2].ref), tabs[1].ref);
      expect(projection.neighbour(tabs[1].ref), tabs[2].ref);
      expect(projection.neighbour(tabs[3].ref), tabs[0].ref);
      expect(projection.neighbour(tabs[4].ref), isNull);
    },
  );

  test('bulk close uses displayed order and preserves anchors and pins', () {
    final tabs = [
      _tab('p1', '/p'),
      _tab('pin2', '/p'),
      _tab('q1', '/q'),
      _tab('p2', '/p'),
      _tab('pin', '/q'),
      _tab('none', null),
      _tab('other', '/p', host: 'b'),
    ];
    final projection = SessionTabProjection(
      tabs: tabs,
      host: const HostId('a'),
      isPinned: (tab) => const {'pin', 'pin2'}.contains(tab.ref.nativeId),
    );
    final anchor = tabs.first;
    List<String> ids(Iterable<SessionTab> tabs) =>
        tabs.map((tab) => tab.ref.nativeId).toList();

    expect(ids(projection.closeTargets(anchor, SessionTabCloseScope.toRight)), [
      'p2',
      'q1',
      'none',
    ]);
    expect(
      ids(
        projection.closeTargets(anchor, SessionTabCloseScope.othersInProject),
      ),
      ['p2'],
    );
    expect(ids(projection.closeTargets(anchor, SessionTabCloseScope.others)), [
      'p2',
      'q1',
      'none',
    ]);
    final pinnedAnchor = tabs[4];
    expect(
      ids(projection.closeTargets(pinnedAnchor, SessionTabCloseScope.toRight)),
      ['p1', 'p2', 'q1', 'none'],
    );
    expect(
      projection.closeTargets(tabs[5], SessionTabCloseScope.othersInProject),
      isEmpty,
    );
  });
}
