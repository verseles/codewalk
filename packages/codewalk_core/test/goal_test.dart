import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

const _ref = SessionRef(HostId('h'), HarnessInstanceId('any'), 'one');

StreamPosition _at(int seq, {String epoch = 'e'}) =>
    StreamPosition(id: 's', epoch: epoch, seq: BigInt.from(seq));

SourceProvenance _source([String? event]) => SourceProvenance(
  harness: _ref.harnessRef,
  version: '1',
  nativeType: 'goal',
  nativeEventId: event,
);

GoalChanged _changed(int seq, GoalObservation? observation, {String? event}) =>
    GoalChanged(
      meta: EventMeta(
        owner: const SessionOwner(_ref),
        position: _at(seq),
        receivedAt: DateTime.utc(2026),
        source: _source(event),
      ),
      observation: observation,
    );

SessionGoal _goal({
  String id = 'g',
  GoalStatus status = GoalStatus.active,
  DateTime? at,
}) => SessionGoal(
  id: id,
  objective: 'Ship it',
  status: OpenValue.known(status),
  updatedAt: at,
);

ItemMeta _meta(String id, {DateTime? created}) => ItemMeta(
  id: ItemId(id),
  generation: 'g',
  status: const OpenValue.known(ItemStatus.completed),
  source: _source(),
  message: created == null
      ? null
      : MessageContext(message: MessageRef(id), created: created),
);

UserInput _user(
  String id,
  DateTime? at, {
  bool confirmed = true,
  bool automatic = false,
}) => UserInput(
  meta: _meta(id),
  text: 'hi',
  delivery: const OpenValue.known(DeliveryState.delivered),
  confirmed: confirmed,
  createdAt: at,
  automatic: automatic,
);

SessionState _state(List<TimelineItem> items) {
  var state = SessionState(_ref, streamPosition: _at(0));
  var seq = 1;
  for (final item in items) {
    state = reduce(
      state,
      ItemUpserted(
        meta: EventMeta(
          owner: const SessionOwner(_ref),
          position: _at(seq++),
          receivedAt: DateTime.utc(2026),
          source: _source(),
        ),
        item: item,
      ),
    ).state;
  }
  return state;
}

void main() {
  group('the goal is canonical session state (#641)', () {
    test('each report replaces it, and none is a harness without goals', () {
      var state = SessionState(_ref, streamPosition: _at(0));
      expect(state.goal, isNull);
      state = reduce(state, _changed(1, const GoalObservation(null))).state;
      expect(state.goal, isNotNull);
      expect(state.goal!.goal, isNull);
      state = reduce(state, _changed(2, GoalObservation(_goal()))).state;
      expect(state.goal!.goal, _goal());
      state = reduce(state, _changed(3, null)).state;
      expect(state.goal, isNull);
    });

    test('a read that started before an event never undoes it', () {
      var state = SessionState(_ref, streamPosition: _at(0));
      final newer = GoalObservation(_goal(id: 'new'));
      state = reduce(state, _changed(5, newer, event: 'evt_5')).state;
      final late = reduce(state, _changed(4, const GoalObservation(null)));
      expect(late.state.goal, newer);
      expect(late.effects, isEmpty);
    });

    test('the same goal again notifies nobody', () {
      var state = SessionState(_ref, streamPosition: _at(0));
      state = reduce(state, _changed(1, GoalObservation(_goal()))).state;
      expect(
        reduce(state, _changed(2, GoalObservation(_goal()))).effects,
        isEmpty,
      );
    });

    test('it survives a lost connection and a new read of the session', () {
      var state = SessionState(_ref, streamPosition: _at(0));
      state = reduce(state, _changed(1, GoalObservation(_goal()))).state;
      state = disconnect(state);
      expect(state.goal!.goal, _goal());
      state = beginHydration(
        state,
        generation: 'next',
        readStart: _at(0, epoch: 'f'),
      );
      expect(state.goal!.goal, _goal());
    });

    test('negative rounds and an empty id are refused', () {
      expect(
        () => SessionGoal(
          id: 'g',
          objective: '',
          status: const OpenValue.known(GoalStatus.active),
          rounds: -1,
        ),
        throwsArgumentError,
      );
      expect(() => _goal(id: ''), throwsArgumentError);
    });
  });

  group('whether the user wrote after the goal', () {
    final met = DateTime.utc(2026, 1, 1, 12);
    final goal = _goal(status: GoalStatus.complete, at: met);
    final before = met.subtract(const Duration(minutes: 1));
    final after = met.add(const Duration(minutes: 1));

    test('only a delivered message of theirs, later than it, counts', () {
      expect(userWroteAfterGoal(_state([_user('a', before)]), goal), isFalse);
      expect(userWroteAfterGoal(_state([_user('a', met)]), goal), isFalse);
      expect(
        userWroteAfterGoal(
          _state([_user('a', before), _user('b', after)]),
          goal,
        ),
        isTrue,
      );
      expect(
        userWroteAfterGoal(
          _state([
            _user('a', before),
            _user('b', after, automatic: true),
            _user('c', after, confirmed: false),
            _user('d', null),
          ]),
          goal,
        ),
        isFalse,
      );
    });

    test('a harness without times proves nothing', () {
      expect(
        userWroteAfterGoal(
          _state([_user('a', after)]),
          _goal(status: GoalStatus.complete),
        ),
        isFalse,
      );
    });

    test('a window wholly later than the goal has the message before it', () {
      final reply = AssistantText(
        meta: _meta('r', created: after),
        text: 'ok',
        complete: true,
      );
      final whole = _state([reply]);
      expect(whole.hasMoreHistory, isFalse);
      expect(userWroteAfterGoal(whole, goal), isFalse);
      final trimmed = SessionState(
        _ref,
        limits: const ReducerLimits(maxItems: 1),
        streamPosition: _at(0),
      );
      var state = trimmed;
      for (final (seq, item) in [_user('old', before), reply].indexed) {
        state = reduce(
          state,
          ItemUpserted(
            meta: EventMeta(
              owner: const SessionOwner(_ref),
              position: _at(seq + 1),
              receivedAt: DateTime.utc(2026),
              source: _source(),
            ),
            item: item,
          ),
        ).state;
      }
      expect(state.hasMoreHistory, isTrue);
      expect(userWroteAfterGoal(state, goal), isTrue);
    });
  });

  test('a user row keeps its time and origin through new metadata', () {
    final at = DateTime.utc(2026, 2);
    final copy = _user('a', at, automatic: true).withMeta(_meta('a'));
    expect((copy as UserInput).createdAt, at);
    expect(copy.automatic, isTrue);
  });
}
