import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_title.dart';
import 'session_live_controller.dart';
import 'session_title_actions.dart';

/// Decides when the title of one open conversation is renewed by itself
/// (#670), and proves that a title seen here was the harness's own.
///
/// No harness says who renamed a session. The proof is what this view saw
/// without a gap: exactly one change, at the moment one was due. Every doubt
/// ends the renewals, since the title may be a person's.
final class SessionTitleRenewal {
  SessionTitleRenewal({
    required this.live,
    required this.titles,
    this.browsing,
  }) {
    live.addListener(_check);
    browsing?.addListener(_browsingChanged);
  }

  final SessionLiveController live;
  final SessionTitleActions titles;

  /// Whether the user is looking for a conversation in the list: a title that
  /// changes and moves its row then would be in the way.
  final ValueListenable<bool>? browsing;

  /// How long after a message the harness may still be writing the first title.
  /// Asking for one meanwhile would leave two changes and no proof; one that
  /// comes later may be a person's.
  static const firstTitle = Duration(seconds: 60);

  /// How far apart the change and the answer to the request that made it can
  /// be: the server answers right after renaming.
  static const proofWindow = Duration(seconds: 2);

  final _cancelled = Completer<void>();
  bool _disposed = false;
  bool _closed = false;
  bool _busy = false;
  bool _composerHeard = false;
  Timer? _timer;

  /// The user message whose reply was already answered for.
  ItemId? _tried;

  /// The first title was recorded, here or before.
  bool _adopted = false;
  int _adoptions = 0;

  // What this view saw since it last became current.
  bool _watching = false;

  /// The connection it is watched on.
  String? _generation;
  int _views = 0;
  String _title = '';
  final _changes = <({String title, DateTime at})>[];
  Completer<void>? _change;

  /// The conversation was seen empty and untitled, and when its first message
  /// came after that, before any title.
  bool _seenEmpty = false;
  DateTime? _firstMessageAt;

  /// The last user message seen while there was no title.
  ItemId? _untitledMessage;
  DateTime? _untitledMessageAt;

  void _browsingChanged() => scheduleMicrotask(_check);

  bool get _current =>
      live.phase == SessionLivePhase.live && !(live.view?.stale ?? true);

  void _check() {
    if (_disposed || _closed) return;
    final state = live.state;
    final info = state?.info;
    final mark = info?.titleMark;
    // Most conversations end here: nothing marked them when they were created.
    // The last renewal under way already reads as spent.
    if (state == null ||
        info == null ||
        mark == null ||
        (!mark.open && !_busy)) {
      _gap();
      return;
    }
    final same = _watching && state.hydrationGeneration == _generation;
    if (!_current) {
      // The conversation is read again on the same connection, as when a
      // sub-agent starts: no change is missed, but nothing is decided on it.
      if (same && live.phase == SessionLivePhase.hydrating) {
        _observe(state, info);
      } else {
        _gap();
      }
      return;
    }
    if (_watching && !same) _gap();
    _observe(state, info);
    if (_busy) return;
    if (mark.automatic != null) _adopted = true;
    if (_firstTitle(info.title)) {
      _adopt(state, info.title);
    } else {
      _renew(state, info, mark);
    }
  }

  void _gap() {
    _watching = _seenEmpty = false;
    _firstMessageAt = null;
    _changes.clear();
    _settle();
  }

  void _settle() {
    _change?.complete();
    _change = null;
  }

  void _observe(SessionState state, SessionInfo info) {
    if (!_watching) {
      _watching = true;
      _generation = state.hydrationGeneration;
      _views++;
      _title = info.title;
      _seenEmpty = info.title.isEmpty && _lastMessage(state) == null;
    } else if (info.title != _title) {
      _title = info.title;
      _changes.add((title: info.title, at: live.clock()));
      _settle();
    }
    if (info.title.isNotEmpty) return;
    final message = _lastMessage(state);
    if (message == null) return;
    if (_seenEmpty) _firstMessageAt ??= live.clock();
    if (message.id != _untitledMessage) {
      _untitledMessage = message.id;
      _untitledMessageAt = live.clock();
    }
  }

  /// The last message a person sent; what a harness sends in their place, such
  /// as a goal's, is no turn of theirs.
  static UserInput? _lastMessage(SessionState state) {
    for (final item in state.timeline.reversed) {
      if (item is UserInput && !item.automatic) return item;
    }
    return null;
  }

  bool _sentHere(UserInput message) {
    final composer = live.composer;
    if (!_composerHeard) {
      _composerHeard = true;
      composer.addListener(_check);
    }
    return composer.startedHere(message.id);
  }

  /// Whether [title] is the first one, seen to come from the harness and not
  /// recorded yet. Any other is left to the server's record: another device
  /// may have seen it arrive.
  bool _firstTitle(String title) {
    final first = _firstMessageAt;
    return !_adopted &&
        _adoptions < 2 &&
        first != null &&
        title.isNotEmpty &&
        _changes.length == 1 &&
        _changes.single.at.difference(first) <= firstTitle;
  }

  void _adopt(SessionState state, String title) {
    final message = _lastMessage(state);
    final source = titles.renewals(live.session);
    if (message == null || source == null || !_sentHere(message)) return;
    // A write that failed is tried again once, when the turn ends.
    if (_adoptions == 1 && !_ended(state)) return;
    _adoptions++;
    unawaited(
      _run(
        () => source.adopt(live.session, title, cancelled: _cancelled.future),
      ),
    );
  }

  static bool _ended(SessionState state) =>
      state.execution?.kind.known == ExecutionKind.idle &&
      state.execution?.lastOutcome?.kind.known ==
          ExecutionOutcomeKind.succeeded &&
      state.pending.isEmpty &&
      state.interactions.isEmpty;

  void _renew(SessionState state, SessionInfo info, SessionTitleMark mark) {
    if (!_ended(state) ||
        (browsing?.value ?? false) ||
        titles.suggesting(live.session)) {
      return;
    }
    final message = _lastMessage(state);
    if (message == null ||
        !message.confirmed ||
        message.id == _tried ||
        !_sentHere(message) ||
        live.composer.sending) {
      return;
    }
    final turn = live.nativeMessageOf(message.id);
    final source = titles.renewals(live.session);
    if (turn == null || turn == mark.lastTurn || source == null) return;
    final since = _untitledMessageAt;
    if (info.title.isEmpty && since != null) {
      final wait = firstTitle - live.clock().difference(since);
      if (wait > Duration.zero) {
        _timer?.cancel();
        _timer = Timer(wait, _check);
        return;
      }
    }
    _tried = message.id;
    _changes.clear();
    final view = _views;
    unawaited(
      _run(
        () => source.renew(
          live.session,
          turn: turn,
          repliesSince: (counted) => _repliesSince(counted, turn),
          proof: (title, answeredAt) => _proof(view, title, answeredAt),
          cancelled: _cancelled.future,
        ),
      ),
    );
  }

  Future<void> _run(Future<SessionTitleOutcome> Function() step) async {
    _busy = true;
    var outcome = SessionTitleOutcome.unavailable;
    try {
      outcome = await step();
    } finally {
      _busy = false;
    }
    if (outcome == SessionTitleOutcome.changed) _adopted = true;
    if (outcome == SessionTitleOutcome.closed) _closed = true;
    _check();
  }

  /// The successful replies after the user message [counted], up to [turn]:
  /// a queue can hold several in one run. Only the last one when the
  /// messages between are not loaded.
  int _repliesSince(String? counted, String turn) {
    if (counted == turn) return 0;
    final state = live.state;
    if (state == null) return 1;
    var from = 0;
    if (counted != null) {
      from =
          1 +
          state.timeline.indexWhere(
            (item) =>
                item is UserInput && live.nativeMessageOf(item.id) == counted,
          );
      if (from == 0) return 1;
    } else if (state.hasMoreHistory) {
      return 1;
    }
    var replies = 0;
    var asked = false;
    var answered = false;
    for (final item in state.timeline.skip(from)) {
      switch (item) {
        case UserInput(automatic: false):
          if (answered) replies++;
          asked = true;
          answered = false;
        case AssistantText() when asked:
          answered = true;
        case TurnOutcome(:final kind):
          if (answered && kind.known == OutcomeKind.succeeded) replies++;
          asked = answered = false;
        default:
          break;
      }
    }
    return math.max(1, answered ? replies + 1 : replies);
  }

  Future<bool> _proof(int view, String title, DateTime answeredAt) async {
    if (_changes.isEmpty && _watching && view == _views) {
      final change = _change = Completer<void>();
      await change.future.timeout(proofWindow, onTimeout: () {});
    }
    return !_disposed &&
        _watching &&
        view == _views &&
        _changes.length == 1 &&
        _changes.single.title == title &&
        !_changes.single.at.isBefore(answeredAt.subtract(proofWindow));
  }

  /// The conversation is no longer kept open: nothing of it is written after
  /// this, since a newer session would bring its closed tab back.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _cancelled.complete();
    _settle();
    live.removeListener(_check);
    browsing?.removeListener(_browsingChanged);
    if (_composerHeard) live.composer.removeListener(_check);
  }
}
