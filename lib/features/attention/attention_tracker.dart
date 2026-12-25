import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../shared/attention/attention.dart';

/// One pending request as a source tells it now.
final class AttentionAsk {
  const AttentionAsk({
    required this.asker,
    required this.session,
    required this.kind,
    this.request,
    this.title = '',
    this.directory,
    this.scope,
    this.settled = true,
    this.resolved = true,
  });
  final SessionRef asker;

  /// The conversation the asker belongs to, as far as it is known.
  final SessionRef session;
  final AttentionKind kind;
  final InteractionRequest? request;
  final String title;
  final String? directory;

  /// The location whose list named it, or null when one answer is for all.
  final String? scope;

  /// Whether no reply to it is on its way.
  final bool settled;

  /// Whether [session] is known for sure; until then nothing is shown.
  final bool resolved;

  String get key => switch (request) {
    final request? => attentionAskId(asker, request.id.value),
    null => attentionWaitId(asker, kind),
  };
}

/// One ended turn; a null [kind] is one the user interrupted.
typedef AttentionOutcome = ({String id, AttentionKind? kind, bool known});

/// What the open view of one session tells now.
final class AttentionView {
  const AttentionView({
    required this.identity,
    required this.session,
    required this.current,
    this.root = true,
    this.title = '',
    this.directory,
    this.asks = const [],
    this.children = const {},
    this.outcomes = const [],
    this.working = false,
  });

  /// The view itself: another one of the same session starts anew.
  final Object identity;
  final SessionRef session;

  /// False while it reconnects or is stale: it tells nothing then.
  final bool current;

  /// Whether it shows a conversation, not a sub-agent.
  final bool root;
  final String title;
  final String? directory;
  final List<AttentionAsk> asks;

  /// The sub-agents whose requests it shows too.
  final Set<SessionRef> children;

  /// The ended turns of its timeline, oldest first.
  final List<AttentionOutcome> outcomes;
  final bool working;
}

/// What one listed conversation tells now.
final class AttentionRow {
  const AttentionRow({
    required this.session,
    required this.directory,
    this.title = '',
    this.idleAt,
    this.unread,
    this.outcome,
    this.running,
  });
  final SessionRef session;
  final String directory;
  final String title;

  /// Its last idle transition, null where the list does not report it.
  final DateTime? idleAt;

  /// Whether that one was not seen yet, null when it is not known.
  final bool? unread;
  final SessionOutcome? outcome;

  /// Whether the endpoint runs it now, null when it is not known.
  final bool? running;
}

/// What the lists of the server tell now.
final class AttentionList {
  const AttentionList({
    this.settled = true,
    this.rowsRead = const {},
    this.rows = const [],
    this.asksRead = const {},
    this.asks,
  });

  /// Whether no re-read of the activity is due.
  final bool settled;

  /// The projects whose rows were read.
  final Set<String> rowsRead;
  final List<AttentionRow> rows;

  /// The projects whose pending requests were read, and the requests; null
  /// when they are not reported.
  final Set<String> asksRead;
  final List<AttentionAsk>? asks;
}

/// What one pass changed; [nextDue] is when a later one may show more.
typedef AttentionStep = ({
  List<AttentionItem> raise,
  List<String> withdraw,
  DateTime? nextDue,
});

final class _Held {
  _Held(this.item, this.key, this.since, {this.handled = false});
  AttentionItem item;

  /// The request as it is known now; a reconnect may rename it.
  String key;
  final DateTime since;
  String? scope;
  bool settled = true;
  bool resolved = true;
  bool raised = false;

  /// Never shown again: it was seen, silenced or there before.
  bool handled;

  /// The row was unread since this end, so a later view of it is a new one.
  bool unreadSeen = false;

  /// Since when the view that last listed it tells without a gap.
  DateTime? told;
}

final class _Conversation {
  Object? view;
  bool working = false;
  final outcomes = <String>{};
  DateTime? idleAt;

  /// Its first idle time was read before it could count as an end: the
  /// project's own baseline does not answer for it any more.
  bool awaited = false;

  /// A run was seen since [idleAt].
  bool ran = false;

  /// While a view tells the ends: 1 when the row does not show its last one
  /// yet, -1 when the row was first.
  int viewAhead = 0;
  _Held? end;
}

/// Decides what notifies, from what is observed and not from events: a cause
/// is held while it lasts, so a reconnect, a re-read or a reopened view never
/// repeats it (ADR-076). It reads nothing and has no clock of its own.
final class AttentionTracker {
  /// How long a cause waits before it shows: an automatic reply, another
  /// client or the next turn ends it meanwhile.
  static const delay = Duration(seconds: 2);

  /// How much longer it waits while a re-read or a reply is on its way.
  static const unsettledDelay = Duration(seconds: 5);

  final _asks = <String, _Held>{};
  final _conversations = <SessionRef, _Conversation>{};

  /// The views told of once, with every sub-agent each one showed.
  final _views = <Object, Set<SessionRef>>{};

  /// Those that told nothing for a while, until they do again.
  final _gaps = <Object>{};

  /// When each view began to tell, or did again after a gap.
  final _returned = <Object, DateTime>{};

  /// The latest idle transition of each project whose rows were read.
  final _projects = <String, DateTime?>{};
  final _asksRead = <String>{};

  /// What is held now, by id, shown or not.
  Map<String, AttentionItem> get items => {
    for (final held in _held()) held.item.id: held.item,
  };

  /// Handles what is on screen for good: it is taken away and not shown again.
  void dismissShown() {
    for (final held in _held()) {
      if (held.raised) held.handled = true;
      held.raised = false;
    }
  }

  /// The one of [id] left the screen: it was answered there.
  void dismiss(String id) {
    for (final held in _held().where((held) => held.item.id == id)) {
      held
        ..handled = true
        ..raised = false;
    }
  }

  /// The one of [id] is on screen since before it was read here.
  void adopt(String id) {
    final held = _held().where((held) => held.item.id == id).firstOrNull;
    if (held == null) {
      _adopted.add(id);
    } else {
      held.raised = true;
    }
  }

  final _adopted = <String>{};

  bool isRaised(String id) =>
      _held().any((held) => held.item.id == id && held.raised);

  Iterable<_Held> _held() => [
    ..._asks.values,
    for (final conversation in _conversations.values) ?conversation.end,
  ];

  /// Forgets everything, as another server is watched.
  void reset() {
    _asks.clear();
    _conversations.clear();
    _views.clear();
    _gaps.clear();
    _returned.clear();
    _projects.clear();
    _asksRead.clear();
  }

  /// One pass. [views] holds the open views that were live once and did not
  /// fail, and [aside] those that failed: they cover nothing, but what they
  /// ask on their return is not taken for what was there before. [list] is
  /// null while the lists are not current. [open] are the projects watched.
  ///
  /// [quiet] handles an item for good: it is on screen, muted or turned off.
  /// [hold] keeps one from showing for now, and [gone] says its conversation
  /// no longer exists. What appeared since [resumed], when the user came back,
  /// is only marked in the app; null once that is over or nobody looks.
  AttentionStep advance(
    DateTime now, {
    required List<AttentionView> views,
    required AttentionList? list,
    required Set<String> open,
    Set<Object> aside = const {},
    bool Function(AttentionItem item)? quiet,
    bool Function(AttentionItem item)? hold,
    bool Function(AttentionItem item)? gone,
    DateTime? resumed,
  }) {
    final withdraw = <String>{};
    void drop(_Held held) {
      if (held.raised) withdraw.add(held.item.id);
    }

    _projects.removeWhere((directory, _) => !open.contains(directory));
    _asksRead.removeWhere((directory) => !open.contains(directory));
    _views.removeWhere(
      (identity, _) =>
          !aside.contains(identity) &&
          !views.any((view) => view.identity == identity),
    );
    _gaps
      ..addAll(aside.where(_views.containsKey))
      ..removeWhere((identity) => !_views.containsKey(identity));
    _returned.removeWhere((identity, _) => !_views.containsKey(identity));
    for (final view in views) {
      if (view.current && _gapOf(view)) _returned[view.identity] = now;
    }
    final viewed = {for (final view in views) view.session: view};
    AttentionView? covering(SessionRef asker) {
      if (viewed[asker] case final own?) return own;
      AttentionView? found;
      for (final view in views) {
        if (view.children.contains(asker) ||
            (_views[view.identity]?.contains(asker) ?? false)) {
          if (view.current) return view;
          found = view;
        }
      }
      return found;
    }

    _observeAsks(now, views, list, covering, drop);
    for (final view in views) {
      if (view.root) _observeView(now, view, drop);
      if (view.current) {
        (_views[view.identity] ??= {}).addAll(view.children);
        _gaps.remove(view.identity);
      } else if (_views.containsKey(view.identity)) {
        _gaps.add(view.identity);
      }
    }
    if (list != null) _observeRows(now, list, viewed, drop);

    final raise = <AttentionItem>[];
    DateTime? nextDue;
    void later(DateTime due) {
      if (nextDue == null || due.isBefore(nextDue!)) nextDue = due;
    }

    void settle(_Held held, {required bool ask}) {
      final item = held.item;
      final view = ask ? covering(item.asker) : viewed[item.session];
      final directory = item.directory;
      if (view == null &&
          ((directory != null && !open.contains(directory)) ||
              (gone?.call(item) ?? false))) {
        drop(held);
        if (ask) {
          _asks.remove(held.key);
        } else {
          _conversations[item.session]?.end = null;
        }
        return;
      }
      if (quiet?.call(item) ?? false) {
        held.handled = true;
        drop(held);
        held.raised = false;
      }
      if (ask && view != null && _untold(view, held, now)) {
        // It may be over: the view says so soon.
        return later(_returned[view.identity]!.add(delay));
      }
      if (held.handled || held.raised) return;
      if (resumed != null && !held.since.isBefore(resumed)) {
        held.handled = true;
        return;
      }
      // Nothing new is claimed while its source tells nothing.
      if (view != null ? !view.current : list == null) return;
      if (!held.resolved || (hold?.call(item) ?? false)) return;
      final settled = held.settled && (view != null || list!.settled);
      final due = held.since.add(settled ? delay : delay + unsettledDelay);
      if (now.isBefore(due)) return later(due);
      held.raised = true;
      raise.add(item);
    }

    for (final held in _asks.values.toList()) {
      settle(held, ask: true);
    }
    for (final conversation in _conversations.values.toList()) {
      if (conversation.end case final end?) settle(end, ask: false);
    }
    return (raise: raise, withdraw: withdraw.toList(), nextDue: nextDue);
  }

  void _observeAsks(
    DateTime now,
    List<AttentionView> views,
    AttentionList? list,
    AttentionView? Function(SessionRef asker) covering,
    void Function(_Held held) drop,
  ) {
    final listed = list?.asks;
    // The first answer of a project tells what was there before.
    final firstRead = list != null && listed != null
        ? list.asksRead.difference(_asksRead)
        : const <String>{};
    final seen = [
      for (final view in views)
        if (view.current)
          for (final ask in view.asks)
            (ask: ask, known: !_views.containsKey(view.identity), view: view),
      for (final ask in listed ?? const <AttentionAsk>[])
        if (covering(ask.asker) == null)
          (
            ask: ask,
            known: switch (ask.directory ?? ask.scope) {
              final directory? => firstRead.contains(directory),
              null => firstRead.isNotEmpty,
            },
            view: null,
          ),
    ];
    final keys = {for (final (:ask, known: _, view: _) in seen) ask.key};
    final kept = <_Held>{};
    for (final (:ask, :known, :view) in seen) {
      final same = _asks.values.where(
        (held) => held.item.asker == ask.asker && held.item.kind == ask.kind,
      );
      var held = _asks[ask.key];
      if (held == null && ask.request == null && same.isNotEmpty) {
        // It only says that the session waits, as each of them does.
        kept.addAll(same);
        for (final one in same) {
          _update(one, ask);
        }
        continue;
      }
      held ??= same
          .where(
            (held) =>
                !keys.contains(held.key) &&
                !kept.contains(held) &&
                (held.item.request == null ||
                    (view != null &&
                        _untold(view, held, now) &&
                        _alike(held.item.request!, ask.request!))),
          )
          .firstOrNull;
      if (held == null) {
        held = _Held(
          AttentionItem(
            id: ask.key,
            kind: ask.kind,
            session: ask.session,
            asker: ask.asker,
          ),
          ask.key,
          now,
          handled: known,
        )..raised = _adopted.remove(ask.key);
      } else if (held.key != ask.key) {
        _asks.remove(held.key);
        held.key = ask.key;
      }
      _asks[held.key] = held;
      _update(held, ask);
      if (view != null) held.told = _returned[view.identity];
      kept.add(held);
    }
    for (final held in _asks.values.toList()) {
      if (kept.contains(held)) continue;
      final view = covering(held.item.asker);
      final where = held.scope ?? held.item.directory;
      final answered = view != null
          ? view.current && !_untold(view, held, now)
          : listed != null && (where == null || list!.asksRead.contains(where));
      if (!answered) continue;
      drop(held);
      _asks.remove(held.key);
    }
    if (listed != null) _asksRead.addAll(list!.asksRead);
  }

  /// Whether [view] tells again after it told nothing for a while.
  bool _gapOf(AttentionView view) =>
      _gaps.contains(view.identity) || !_views.containsKey(view.identity);

  /// Whether [view] began to tell too lately to have listed [held]: some
  /// servers ask again, or replay, only after the view is back.
  bool _untold(AttentionView view, _Held held, DateTime now) {
    final since = _returned[view.identity];
    return view.current &&
        since != null &&
        now.isBefore(since.add(delay)) &&
        !identical(held.told, since);
  }

  /// Whether a reconnect may have asked [a] again as [b], under another id.
  static bool _alike(InteractionRequest a, InteractionRequest b) {
    List<String?> fields(InteractionRequest request) => [
      for (final field in request.form?.fields ?? const <FormField>[])
        field.title,
    ];
    return a.title == b.title &&
        a.subject == b.subject &&
        listEquals(fields(a), fields(b));
  }

  void _update(_Held held, AttentionAsk ask) {
    final item = held.item;
    held
      ..scope = ask.scope
      ..settled = ask.settled
      ..resolved = ask.resolved
      ..item = AttentionItem(
        id: item.id,
        kind: item.kind,
        session: ask.session,
        asker: item.asker,
        title: ask.title,
        directory: ask.directory ?? item.directory,
        request: ask.request ?? item.request,
      );
  }

  void _end(
    _Conversation conversation,
    DateTime now,
    void Function(_Held held) drop, {
    required SessionRef session,
    required AttentionKind kind,
    required bool known,
    required String title,
    required String? directory,
  }) {
    if (conversation.end case final last?) drop(last);
    final id = attentionTurnId(session);
    conversation.end = _Held(
      AttentionItem(
        id: id,
        kind: kind,
        session: session,
        asker: session,
        title: title,
        directory: directory,
        outcomeKnown: known,
      ),
      id,
      now,
    );
  }

  void _observeView(
    DateTime now,
    AttentionView view,
    void Function(_Held held) drop,
  ) {
    final conversation = _conversations[view.session] ??= _Conversation();
    if (!view.current) return;
    final first = !identical(conversation.view, view.identity);
    final outcomes = conversation.outcomes;
    final last = view.outcomes.lastOrNull;
    final ended = !first && last != null && !outcomes.contains(last.id);
    for (final outcome in view.outcomes) {
      if (!ended || outcome.id != last.id) outcomes.add(outcome.id);
    }
    if (view.working) {
      // The turn went on, or a new one began: its own end will tell.
      if (conversation.end case final end?) drop(end);
      conversation.end = null;
    } else if (ended) {
      outcomes.add(last.id);
      // What a reconnect brings is new only if the turn was running before.
      if (!_gapOf(view) || conversation.working) {
        if (conversation.viewAhead < 1) conversation.viewAhead++;
        if (last.kind case final kind?) {
          _end(
            conversation,
            now,
            drop,
            session: view.session,
            kind: kind,
            known: last.known,
            title: view.title,
            directory: view.directory,
          );
        }
      }
    }
    if (first) conversation.viewAhead = 0;
    conversation
      ..view = view.identity
      ..working = view.working;
  }

  void _observeRows(
    DateTime now,
    AttentionList list,
    Map<SessionRef, AttentionView> viewed,
    void Function(_Held held) drop,
  ) {
    for (final row in list.rows) {
      final conversation = _conversations[row.session] ??= _Conversation();
      final running = row.running ?? false;
      if (running) conversation.ran = true;
      final idleAt = row.idleAt;
      // A list that reports no idle time says nothing of turns: there, a
      // running session may be only a process that is still up.
      if (idleAt == null) continue;
      final view = viewed[row.session];
      if (running && view == null) {
        conversation.working = true;
        if (list.settled) {
          if (conversation.end case final end?) drop(end);
          conversation.end = null;
        }
      }
      if (conversation.end case final end?) {
        if (row.unread == true) {
          end.unreadSeen = true;
        } else if (row.unread == false && end.unreadSeen) {
          drop(end);
          conversation.end = null;
        }
      }
      void record() => conversation
        ..idleAt = idleAt
        ..ran = running;

      final before =
          conversation.idleAt ??
          (conversation.awaited ? null : _projects[row.directory]);
      final firstRead = !_projects.containsKey(row.directory);
      if (firstRead || (before != null && !idleAt.isAfter(before))) {
        if (conversation.idleAt == null || firstRead) record();
        continue;
      }
      if (view != null) {
        // The view tells the end; one that fails leaves it to the list.
        if (view.current) {
          record();
          if (conversation.viewAhead > -1) conversation.viewAhead--;
        } else {
          conversation.awaited = true;
        }
        continue;
      }
      if (row.running != false || row.unread == null) {
        // The rows are read before the activity: the next pass tells more.
        conversation.awaited = true;
        continue;
      }
      final silent =
          conversation.viewAhead > 0 ||
          row.unread == false ||
          row.outcome == SessionOutcome.interrupted ||
          // Where the row does not say how it ended, another change can move
          // its time too, as a rename: only a run that was seen ended.
          (row.outcome == null && !conversation.ran);
      record();
      conversation
        ..viewAhead = 0
        ..working = false;
      if (silent) continue;
      _end(
        conversation,
        now,
        drop,
        session: row.session,
        kind: row.outcome == SessionOutcome.failed
            ? AttentionKind.failed
            : AttentionKind.finished,
        known: row.outcome != null,
        title: row.title,
        directory: row.directory,
      );
      conversation.end!.unreadSeen = true;
    }
    for (final directory in list.rowsRead) {
      var latest = _projects[directory];
      for (final row in list.rows) {
        final idleAt = row.idleAt;
        if (row.directory != directory || idleAt == null) continue;
        final conversation = _conversations[row.session];
        if (conversation!.idleAt == null && conversation.awaited) continue;
        if (latest == null || idleAt.isAfter(latest)) latest = idleAt;
      }
      _projects[directory] = latest;
    }
  }
}
