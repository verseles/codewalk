import 'package:codewalk/features/attention/attention_tracker.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

SessionRef _ref(String id) =>
    SessionRef(const HostId('h'), const HarnessInstanceId('h'), id);

final _root = _ref('root');
final _child = _ref('child');
const _dir = '/work';
final _start = DateTime.utc(2026, 12, 23, 12);

InteractionRequest _request(
  String id, {
  SessionRef? asker,
  String title = 'bash',
  String command = 'ls',
  String? question,
}) => InteractionRequest(
  id: InteractionId(id),
  owner: SessionOwner(asker ?? _root),
  kind: const OpenValue.known(InteractionKind.permission),
  title: title,
  subject: CanonicalValue({'command': command}),
  form: question == null
      ? null
      : FormSpec(
          fields: [
            FormField(
              key: 'q',
              kind: const OpenValue.known(FormFieldKind.string),
              title: question,
            ),
          ],
        ),
);

AttentionAsk _ask(
  String? id, {
  SessionRef? asker,
  SessionRef? session,
  AttentionKind kind = AttentionKind.approval,
  String command = 'ls',
  String? question,
  String? directory = _dir,
  String? scope = _dir,
  bool settled = true,
  bool resolved = true,
}) => AttentionAsk(
  asker: asker ?? _root,
  session: session ?? _root,
  kind: kind,
  request: id == null
      ? null
      : _request(id, asker: asker, command: command, question: question),
  title: 'Title',
  directory: directory,
  scope: scope,
  settled: settled,
  resolved: resolved,
);

AttentionList _list({
  List<AttentionAsk>? asks = const [],
  Set<String> asksRead = const {_dir},
  List<AttentionRow> rows = const [],
  bool settled = true,
}) => AttentionList(
  settled: settled,
  rowsRead: const {_dir},
  rows: rows,
  asksRead: asksRead,
  asks: asks,
);

AttentionRow _row(
  int? idle, {
  SessionRef? session,
  bool? unread = true,
  bool? running = false,
  SessionOutcome? outcome = SessionOutcome.succeeded,
}) => AttentionRow(
  session: session ?? _root,
  directory: _dir,
  title: 'Title',
  idleAt: idle == null ? null : _start.add(Duration(minutes: idle)),
  unread: unread,
  running: running,
  outcome: outcome,
);

AttentionOutcome _outcome(
  String id, [
  AttentionKind? kind = AttentionKind.finished,
]) => (id: id, kind: kind, known: true);

/// The tracker with a clock that tests move.
final class _Rig {
  final tracker = AttentionTracker();
  final view = Object();
  var now = _start;
  final open = {_dir};

  void wait([int seconds = 2]) => now = now.add(Duration(seconds: seconds));

  AttentionView live({
    Object? identity,
    SessionRef? session,
    bool current = true,
    bool root = true,
    List<AttentionAsk> asks = const [],
    Set<SessionRef> children = const {},
    List<AttentionOutcome> outcomes = const [],
    bool working = false,
  }) => AttentionView(
    identity: identity ?? view,
    session: session ?? _root,
    current: current,
    root: root,
    title: 'Title',
    directory: _dir,
    asks: asks,
    children: children,
    outcomes: outcomes,
    working: working,
  );

  AttentionStep pass({
    List<AttentionView> views = const [],
    AttentionList? list,
    bool Function(AttentionItem item)? quiet,
    bool Function(AttentionItem item)? hold,
    bool Function(AttentionItem item)? gone,
    DateTime? resumed,
    Set<Object> aside = const {},
  }) => tracker.advance(
    now,
    views: views,
    list: list,
    open: open,
    quiet: quiet,
    hold: hold,
    gone: gone,
    resumed: resumed,
    aside: aside,
  );

  /// The kinds shown once what a pass tells has lasted long enough.
  List<AttentionKind> settled({
    List<AttentionView> views = const [],
    AttentionList? list,
    bool Function(AttentionItem item)? hold,
  }) {
    final first = pass(views: views, list: list, hold: hold);
    wait();
    final second = pass(views: views, list: list, hold: hold);
    return [
      for (final item in [...first.raise, ...second.raise]) item.kind,
    ];
  }
}

void main() {
  group('requests', () {
    test('what a project already waited for is silent; a new one shows', () {
      final rig = _Rig();
      expect(rig.settled(list: _list(asks: [_ask('a')])), isEmpty);
      final list = _list(
        asks: [
          _ask('a'),
          _ask('b', asker: _ref('other')),
        ],
      );
      expect(rig.pass(list: list).raise, isEmpty);
      expect(rig.pass(list: list).nextDue, rig.now.add(AttentionTracker.delay));
      rig.wait();
      final shown = rig.pass(list: list).raise.single;
      expect(shown.request!.id.value, 'b');
      expect(rig.tracker.isRaised(shown.id), isTrue);
      expect(rig.settled(list: list), isEmpty);
    });

    test('a request answered before it is due never shows', () {
      final rig = _Rig()..pass(list: _list());
      rig.pass(list: _list(asks: [_ask('a')]));
      rig.wait(1);
      rig.pass(list: _list());
      rig.wait(5);
      final step = rig.pass(list: _list());
      expect(step.raise, isEmpty);
      expect(step.withdraw, isEmpty);
    });

    test(
      'an answered one leaves, and one held by a list that failed stays',
      () {
        final rig = _Rig()..pass(list: _list());
        final asked = _list(asks: [_ask('a')]);
        expect(rig.settled(list: asked), hasLength(1));
        // Another project answered; its own list did not.
        expect(
          rig.pass(list: _list(asksRead: const {'/other'})).withdraw,
          isEmpty,
        );
        // Not reported, stale or offline says nothing either.
        expect(rig.pass(list: _list(asks: null)).withdraw, isEmpty);
        expect(rig.pass().withdraw, isEmpty);
        // It is the same request when the list is back.
        expect(rig.settled(list: asked), isEmpty);
        expect(rig.pass(list: _list()).withdraw, hasLength(1));
        expect(rig.tracker.items, isEmpty);
      },
    );

    test('a pending re-read holds a new one, for a while', () {
      final rig = _Rig()..pass(list: _list());
      final list = _list(asks: [_ask('a')], settled: false);
      rig.pass(list: list);
      rig.wait(6);
      expect(rig.pass(list: list).raise, isEmpty);
      rig.wait(1);
      expect(rig.pass(list: list).raise, hasLength(1));
    });

    test('a reply on its way holds it, an unknown conversation too', () {
      final rig = _Rig();
      List<AttentionView> asking({bool settled = true, bool resolved = true}) =>
          [
            rig.live(
              asks: [_ask('a', settled: settled, resolved: resolved)],
            ),
          ];
      rig
        ..pass(views: [rig.live()])
        ..pass(views: asking(settled: false))
        ..wait(3);
      expect(rig.pass(views: asking(settled: false)).raise, isEmpty);
      rig.wait(30);
      expect(rig.pass(views: asking(resolved: false)).raise, isEmpty);
      expect(rig.pass(views: asking()).raise, hasLength(1));
    });

    test('the open view and the list tell one request once', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()], list: _list());
      final list = _list(asks: [_ask('a')]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('a')]),
          ],
          list: list,
        ),
        hasLength(1),
      );
      // Reconnecting, reopened or closed: still the same one.
      expect(rig.settled(views: [rig.live(current: false)]), isEmpty);
      expect(
        rig.settled(
          views: [
            rig.live(identity: Object(), asks: [_ask('a')]),
          ],
          list: list,
        ),
        isEmpty,
      );
      expect(rig.settled(list: list), isEmpty);
      // The view says it was answered before the list is read again.
      final open = Object();
      rig.pass(
        views: [
          rig.live(identity: open, asks: [_ask('a')]),
        ],
      );
      expect(
        rig
            .pass(
              views: [rig.live(identity: open)],
              list: list,
            )
            .withdraw,
        hasLength(1),
      );
    });

    test('a reconnect that renames a request does not repeat it', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('1|a')]),
          ],
        ),
        hasLength(1),
      );
      final id = rig.tracker.items.keys.single;
      rig.pass(views: [rig.live(current: false)]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('2|a')]),
          ],
        ),
        isEmpty,
      );
      // It keeps the notification it had.
      expect(rig.tracker.items.keys.single, id);
      expect(rig.pass(views: [rig.live()]).withdraw, [id]);
    });

    test('without a reconnect the same command asked again is new', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('a')]),
          ],
        ),
        hasLength(1),
      );
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('b')]),
          ],
        ),
        hasLength(1),
      );
      // After one, only another request is.
      rig.pass(views: [rig.live(current: false)]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('c', command: 'rm')]),
          ],
        ),
        hasLength(1),
      );
    });

    test('a list that only says that a session waits names no second one', () {
      final rig = _Rig();
      AttentionList waiting() => _list(asks: [_ask(null, scope: null)]);
      rig.pass(list: _list());
      expect(rig.settled(list: waiting()), hasLength(1));
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('a')]),
          ],
          list: waiting(),
        ),
        isEmpty,
      );
      expect(rig.settled(list: waiting()), isEmpty);
      expect(rig.pass(list: _list()).withdraw, hasLength(1));
    });

    test('a project opened later, or closed, repeats nothing', () {
      final rig = _Rig()..pass(list: _list(asksRead: const {}));
      rig.open.add('/new');
      final list = _list(
        asksRead: const {_dir, '/new'},
        asks: [_ask('a', directory: '/new', scope: '/new')],
      );
      expect(rig.settled(list: list), isEmpty);
      final more = _list(
        asksRead: const {_dir, '/new'},
        asks: [
          _ask('a', directory: '/new', scope: '/new'),
          _ask('b', directory: '/new', scope: '/new'),
        ],
      );
      expect(rig.settled(list: more), hasLength(1));
      rig.open.remove('/new');
      expect(rig.pass(list: _list()).withdraw, hasLength(1));
      rig.open.add('/new');
      expect(rig.settled(list: more), isEmpty);
    });

    test('what is quiet once stays so; one on screen leaves', () {
      final rig = _Rig()..pass(list: _list());
      final list = _list(asks: [_ask('a')]);
      rig.pass(list: list, quiet: (_) => true);
      expect(rig.settled(list: list), isEmpty);
      final two = _list(asks: [_ask('a'), _ask('b')]);
      expect(rig.settled(list: two), hasLength(1));
      expect(rig.pass(list: two, quiet: (_) => true).withdraw, hasLength(1));
      expect(rig.settled(list: two), isEmpty);
    });

    test('a return silences what is new then, not what waited before', () {
      final rig = _Rig()..pass(list: _list());
      final before = _list(asks: [_ask('a')]);
      rig
        ..pass(list: before)
        ..wait(1);
      final resumed = rig.now;
      final both = _list(asks: [_ask('a'), _ask('b')]);
      rig
        ..pass(list: both, resumed: resumed)
        ..wait(1);
      final shown = rig.pass(list: both, resumed: resumed).raise.single;
      expect(shown.request!.id.value, 'a');
      expect(rig.settled(list: both), isEmpty);
    });

    test('a view back from a gap has a moment to list what it asked', () {
      for (final asked in [false, true]) {
        final rig = _Rig();
        rig
          ..pass(views: [rig.live()])
          ..wait(5);
        final view = [
          rig.live(asks: [_ask('1|a')]),
        ];
        expect(rig.settled(views: view), hasLength(1));
        rig
          ..wait(5)
          ..pass(views: [rig.live(current: false)]);
        final back = rig.pass(views: [rig.live()]);
        expect(back.withdraw, isEmpty);
        expect(back.nextDue, rig.now.add(AttentionTracker.delay));
        rig.wait(1);
        if (asked) {
          // The server asks again, on the new connection.
          final again = [
            rig.live(asks: [_ask('2|a')]),
          ];
          expect(rig.settled(views: again), isEmpty);
          expect(rig.pass(views: again).withdraw, isEmpty);
          expect(rig.pass(views: [rig.live()]).withdraw, hasLength(1));
        } else {
          rig.wait(1);
          expect(rig.pass(views: [rig.live()]).withdraw, hasLength(1));
        }
      }
    });

    test('one not shown yet is not claimed before the view lists it', () {
      final rig = _Rig();
      rig
        ..pass(views: [rig.live()])
        ..wait(5)
        ..pass(
          views: [
            rig.live(asks: [_ask('a')]),
          ],
        )
        ..pass(views: [rig.live(current: false)])
        ..wait(3);
      expect(rig.pass(views: [rig.live()]).raise, isEmpty);
      rig.wait();
      final over = rig.pass(views: [rig.live()]);
      expect(over.raise, isEmpty);
      expect(rig.tracker.items, isEmpty);
    });

    test('another question asked during a gap is a new one', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('1', question: 'Which name?')]),
          ],
        ),
        hasLength(1),
      );
      rig.pass(views: [rig.live(current: false)]);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('2', question: 'Which color?')]),
          ],
        ),
        hasLength(1),
      );
    });

    test('a view set aside covers nothing, and its return is no baseline', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()], list: _list());
      final list = _list(asks: [_ask('a')]);
      final shown = <String>[];
      for (var i = 0; i < 2; i++) {
        final step = rig.pass(list: list, aside: {rig.view});
        shown.addAll([for (final item in step.raise) item.request!.id.value]);
        rig.wait();
      }
      expect(shown, ['a']);
      expect(
        rig.settled(
          views: [
            rig.live(asks: [_ask('a'), _ask('b')]),
          ],
          list: list,
        ),
        hasLength(1),
      );
    });
  });

  group('the end of a turn in an open view', () {
    test('shows once, not again on a reconnect, an undo or older pages', () {
      final rig = _Rig();
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [_outcome('1')]),
          ],
        ),
        isEmpty,
      );
      rig.pass(
        views: [
          rig.live(outcomes: [_outcome('1')], working: true),
        ],
      );
      final ended = rig.live(outcomes: [_outcome('1'), _outcome('2')]);
      expect(rig.settled(views: [ended]), [AttentionKind.finished]);
      expect(rig.settled(views: [ended]), isEmpty);
      // Load more puts older turns in front.
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [_outcome('0'), _outcome('1'), _outcome('2')]),
          ],
        ),
        isEmpty,
      );
      // Undo and redo.
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [_outcome('0')]),
          ],
        ),
        isEmpty,
      );
      expect(rig.settled(views: [ended]), isEmpty);
      rig.pass(views: [rig.live(current: false)]);
      expect(rig.settled(views: [ended]), isEmpty);
      // Read again under other ids.
      rig.pass(views: [rig.live(current: false)]);
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [_outcome('new')]),
          ],
        ),
        isEmpty,
      );
    });

    test('after a gap it shows only if the turn was running before', () {
      final rig = _Rig();
      rig
        ..pass(views: [rig.live(working: true)])
        ..pass(views: [rig.live(current: false)]);
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [_outcome('1', AttentionKind.failed)]),
          ],
        ),
        [AttentionKind.failed],
      );
    });

    test('an interrupted one and a sub-agent\'s own never show', () {
      final rig = _Rig();
      rig.pass(views: [rig.live(working: true)]);
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [_outcome('1', null)]),
          ],
        ),
        isEmpty,
      );
      final page = Object();
      AttentionView child({List<AttentionOutcome> outcomes = const []}) =>
          rig.live(
            identity: page,
            session: _child,
            root: false,
            outcomes: outcomes,
          );
      rig.pass(views: [child()]);
      expect(
        rig.settled(
          views: [
            child(outcomes: [_outcome('x', AttentionKind.failed)]),
          ],
        ),
        isEmpty,
      );
    });

    test('a new turn takes it back, and its own end shows', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()]);
      final first = [_outcome('1')];
      expect(rig.settled(views: [rig.live(outcomes: first)]), hasLength(1));
      expect(
        rig.pass(views: [rig.live(outcomes: first, working: true)]).withdraw,
        hasLength(1),
      );
      // The next prompt starts before the end is due.
      rig.pass(
        views: [
          rig.live(outcomes: [...first, _outcome('2')]),
        ],
      );
      rig.wait(1);
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [...first, _outcome('2')], working: true),
          ],
        ),
        isEmpty,
      );
      expect(
        rig.settled(
          views: [
            rig.live(outcomes: [...first, _outcome('2'), _outcome('3')]),
          ],
        ),
        hasLength(1),
      );
    });

    test('a finished one waits while it is held', () {
      final rig = _Rig();
      rig.pass(views: [rig.live()]);
      final ended = [
        rig.live(outcomes: [_outcome('1')]),
      ];
      expect(rig.settled(views: ended, hold: (_) => true), isEmpty);
      rig.wait(600);
      expect(rig.pass(views: ended).raise, hasLength(1));
    });
  });

  group('the end of a turn in a list', () {
    test('shows when the row ended after the last one known', () {
      final rig = _Rig()..pass(list: _list(rows: [_row(1)]));
      expect(rig.settled(list: _list(rows: [_row(1)])), isEmpty);
      final ended = _list(rows: [_row(2, outcome: SessionOutcome.failed)]);
      expect(rig.settled(list: ended), [AttentionKind.failed]);
      expect(rig.settled(list: ended), isEmpty);
      // Stale in between: what ended meanwhile shows once.
      rig.pass();
      expect(rig.settled(list: _list(rows: [_row(3)])), [
        AttentionKind.finished,
      ]);
    });

    test('running, unknown, viewed or interrupted ones do not', () {
      for (final row in [
        _row(2, running: true),
        _row(2, running: null),
        _row(2, unread: null),
        _row(2, unread: false),
        _row(2, outcome: SessionOutcome.interrupted),
      ]) {
        final rig = _Rig()..pass(list: _list(rows: [_row(1)]));
        expect(rig.settled(list: _list(rows: [row])), isEmpty);
      }
    });

    test('a row without an outcome needs a run that was seen', () {
      final rig = _Rig()..pass(list: _list(rows: [_row(1, outcome: null)]));
      // Renamed: its time moved, no turn ended.
      expect(rig.settled(list: _list(rows: [_row(2, outcome: null)])), isEmpty);
      rig.pass(list: _list(rows: [_row(2, outcome: null, running: true)]));
      rig.pass(list: _list(rows: [_row(3, outcome: null)]));
      rig.wait();
      final shown = rig.pass(list: _list(rows: [_row(3, outcome: null)]));
      expect(shown.raise.single.outcomeKnown, isFalse);
    });

    test('a new conversation shows, an older page does not', () {
      final rig = _Rig()..pass(list: _list(rows: [_row(5)]));
      expect(
        rig.settled(
          list: _list(
            rows: [
              _row(5),
              _row(2, session: _ref('old')),
            ],
          ),
        ),
        isEmpty,
      );
      expect(
        rig.settled(
          list: _list(
            rows: [
              _row(5),
              _row(6, session: _ref('new')),
            ],
          ),
        ),
        hasLength(1),
      );
    });

    test('a first end read before the activity shows once', () {
      final other = _ref('other');
      final rig = _Rig()
        ..pass(list: _list(rows: [_row(null, running: true)]))
        // Another conversation ends later in the same read.
        ..pass(
          list: _list(
            rows: [
              _row(1, running: true),
              _row(2, session: other, unread: false),
            ],
          ),
        );
      final ended = _list(
        rows: [
          _row(1),
          _row(2, session: other, unread: false),
        ],
      );
      expect(rig.settled(list: ended), [AttentionKind.finished]);
      expect(rig.settled(list: ended), isEmpty);
    });

    test('viewed on another device takes it back, a stale mark does not', () {
      final rig = _Rig()..pass(list: _list(rows: [_row(1, unread: false)]));
      rig.pass(
        views: [rig.live()],
        list: _list(rows: [_row(1, unread: false)]),
      );
      final ended = [
        rig.live(outcomes: [_outcome('1')]),
      ];
      expect(
        rig.settled(
          views: ended,
          list: _list(rows: [_row(1, unread: false)]),
        ),
        hasLength(1),
      );
      expect(
        rig
            .pass(
              views: ended,
              list: _list(rows: [_row(2)]),
            )
            .withdraw,
        isEmpty,
      );
      expect(
        rig
            .pass(
              views: ended,
              list: _list(rows: [_row(2, unread: false)]),
            )
            .withdraw,
        hasLength(1),
      );
    });

    test('a view that closes or fails hands its conversation over', () {
      final rig = _Rig()..pass(list: _list(rows: [_row(1)]));
      rig.pass(
        views: [rig.live()],
        list: _list(rows: [_row(1)]),
      );
      final ended = [
        rig.live(outcomes: [_outcome('1')]),
      ];
      expect(
        rig.settled(
          views: ended,
          list: _list(rows: [_row(1)]),
        ),
        hasLength(1),
      );
      // The row shows that same end after the view closed.
      expect(rig.settled(list: _list(rows: [_row(2)])), isEmpty);
      expect(rig.settled(list: _list(rows: [_row(3)])), hasLength(1));

      // A view that fails while its turn runs leaves the end to the list.
      final other = _Rig()..pass(list: _list(rows: [_row(1)]));
      other
        ..pass(
          views: [other.live(working: true)],
          list: _list(rows: [_row(1, running: true)]),
        )
        ..pass(views: [other.live(current: false)]);
      expect(other.settled(list: _list(rows: [_row(2)])), hasLength(1));
    });

    test('a process that is still up is no turn', () {
      final rig = _Rig()
        ..pass(list: _list(asks: null, rows: [_row(null, running: true)]));
      expect(rig.settled(list: _list(asks: null, rows: [_row(null)])), isEmpty);
    });

    test('one that no longer exists leaves', () {
      final rig = _Rig()..pass(list: _list(rows: [_row(1)]));
      expect(rig.settled(list: _list(rows: [_row(2)])), hasLength(1));
      // Outside the rows read, it stays until it is known to be gone.
      expect(rig.pass(list: _list()).withdraw, isEmpty);
      expect(
        rig.pass(list: _list(), gone: (item) => item.session == _root).withdraw,
        hasLength(1),
      );
    });
  });

  test('another server starts anew', () {
    final rig = _Rig()..pass(list: _list());
    final list = _list(asks: [_ask('a')]);
    expect(rig.settled(list: list), hasLength(1));
    rig.tracker.reset();
    expect(rig.tracker.items, isEmpty);
    expect(rig.settled(list: list), isEmpty);
  });

  test('ids are stable and a slot is a positive 27-bit number', () {
    final ids = {
      attentionAskId(_root, 'a'),
      attentionAskId(_child, 'a'),
      attentionWaitId(_root, AttentionKind.question),
      attentionTurnId(_root),
    };
    expect(ids, hasLength(4));
    expect({for (final id in ids) attentionSlot(id)}, hasLength(4));
    // FNV-1a of "a" is 0xe40c292c; its top five bits are left out.
    expect(attentionSlot('a'), 0x040c292c);
  });
}
