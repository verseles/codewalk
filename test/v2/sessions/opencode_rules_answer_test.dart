import 'package:codewalk/platform/sessions/opencode_slot_requests.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

SessionRef _ref(String id) =>
    SessionRef(const HostId('host'), const HarnessInstanceId('harness'), id);

const _unknown = SessionUnrestrictedState();
const _on = SessionUnrestrictedState(
  phase: SessionUnrestrictedPhase.on,
  inEffect: true,
);
const _off = SessionUnrestrictedState(phase: SessionUnrestrictedPhase.off);
const _unreadable = SessionUnrestrictedState(
  phase: SessionUnrestrictedPhase.unavailable,
  inEffect: true,
);
const _reading = SessionUnrestrictedState(
  phase: SessionUnrestrictedPhase.on,
  inEffect: true,
  busy: true,
);

bool _answers({
  required SessionUnrestrictedState shown,
  SessionUnrestrictedState? own,
  SessionUnrestrictedState? top,
  bool local = false,
}) => openCodeRulesAnswer(
  shown: shown,
  own: own ?? shown,
  top: top,
  localAnswering: local,
);

void main() {
  group('openCodeRulesAnswer (#494, #495)', () {
    test('a top conversation follows its own rules', () {
      expect(_answers(shown: _on), isTrue);
      expect(_answers(shown: _off, local: true), isFalse);
      expect(_answers(shown: _unknown, local: true), isFalse);
      expect(_answers(shown: _reading), isFalse);
      // Only rules that cannot be read leave the local mode.
      expect(_answers(shown: _unreadable, local: true), isTrue);
      expect(_answers(shown: _unreadable), isFalse);
    });

    test('a decided top decides for its sub-conversation, on or off', () {
      for (final child in [_unknown, _off, _on, _reading, _unreadable]) {
        expect(_answers(shown: child, top: _on), isTrue);
        expect(_answers(shown: _on, own: child, top: _on), isTrue);
        expect(_answers(shown: child, top: _off, local: true), isFalse);
        expect(_answers(shown: _off, own: child, top: _off), isFalse);
      }
    });

    test('nothing is answered while the top\'s rules are read again', () {
      for (final child in [_unknown, _off, _on, _unreadable]) {
        expect(_answers(shown: child, top: _reading, local: true), isFalse);
        expect(_answers(shown: _on, own: child, top: _reading), isFalse);
      }
    });

    test('a top that is not known leaves the child\'s own word', () {
      for (final top in [_unknown, _unreadable]) {
        expect(_answers(shown: _on, top: top), isTrue);
        expect(_answers(shown: _off, top: top, local: true), isFalse);
        expect(_answers(shown: _reading, top: top), isFalse);
        expect(_answers(shown: _unknown, top: top, local: true), isFalse);
        // An unread child under a decided screen is never answered.
        expect(
          _answers(shown: _off, own: _unknown, top: top, local: true),
          isFalse,
        );
        expect(_answers(shown: _unreadable, own: _reading, top: top), isFalse);
        expect(
          _answers(shown: _unreadable, own: _unreadable, top: top, local: true),
          isTrue,
        );
      }
    });
  });

  group('openCodeTrustedRules (#495)', () {
    final ref = _ref('ses_top');
    SessionLiveView view(SessionLivePhase phase, {bool stale = false}) =>
        SessionLiveView(session: ref, phase: phase, stale: stale);
    OpenCodeUnrestrictedEntry entry(
      SessionUnrestrictedState state, {
      bool needsRead = false,
    }) => OpenCodeUnrestrictedEntry()
      ..state = state
      ..needsRead = needsRead;

    test('a session with no view is unknown, never its old word', () {
      final state = openCodeTrustedRules(null, entry(_on));
      expect(state.phase, SessionUnrestrictedPhase.unknown);
      expect(state.busy, isFalse);
      expect(state.inEffect, isFalse);
    });

    test('a live, current and read session is trusted as it is', () {
      for (final state in [_on, _off, _unreadable]) {
        expect(
          openCodeTrustedRules(view(SessionLivePhase.live), entry(state)),
          same(state),
        );
      }
    });

    test('a view that is not live and current answers nothing', () {
      final views = [
        for (final phase in SessionLivePhase.values)
          if (phase != SessionLivePhase.live) view(phase),
        view(SessionLivePhase.live, stale: true),
      ];
      for (final current in views) {
        final state = openCodeTrustedRules(current, entry(_on));
        expect(state.busy, isTrue, reason: '${current.phase}');
        // The gate refuses it whatever the child's own rules say.
        expect(_answers(shown: _on, top: state, local: true), isFalse);
      }
    });

    test('rules still waiting to be read answer nothing', () {
      final live = view(SessionLivePhase.live);
      for (final state in [
        openCodeTrustedRules(live, entry(_on, needsRead: true)),
        openCodeTrustedRules(live, entry(_unknown)),
        openCodeTrustedRules(live, null),
      ]) {
        expect(state.busy, isTrue);
        expect(_answers(shown: _on, top: state, local: true), isFalse);
      }
    });
  });

  group('openCodeTreePath (#495, #679)', () {
    final top = _ref('ses_top');
    final middle = _ref('ses_middle');
    final leaf = _ref('ses_leaf');

    test('goes on to the highest known conversation', () {
      final parents = {leaf: middle, middle: top};
      SessionRef? up(SessionRef at) => parents[at];
      expect(openCodeTreePath([leaf], up), [leaf, middle, top]);
      expect(openCodeTreePath([leaf, middle], up), [leaf, middle, top]);
      expect(openCodeTreePath([top], up), [top]);
    });

    test('an ancestor nothing is known about ends the walk', () {
      // The middle names no parent here, so it is taken as the top.
      expect(openCodeTreePath([leaf], (at) => {leaf: middle}[at]), [
        leaf,
        middle,
      ]);
    });

    test('a lineage cycle ends', () {
      final parents = {leaf: middle, middle: leaf};
      expect(openCodeTreePath([leaf], (at) => parents[at]), [leaf, middle]);
    });
  });
}
