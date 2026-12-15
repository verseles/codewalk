import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../shared/sessions/quick_reply.dart';
import '../../shared/sessions/session_selection.dart';
import 'session_selection_host.dart';

/// How a tap on a quick reply ended. All but [cancelled] and [busy] left the
/// reply's text in the field, unless it was sent.
enum QuickReplyOutcome {
  inserted,
  sent,

  /// The user gave up choosing, or the conversation went away.
  cancelled,
  busy,

  /// A sub-conversation, or a harness that cannot switch: the reply would
  /// have sent itself on another agent or model.
  selectionLocked,

  /// The server's agents or models could not be read.
  selectionUnavailable,

  /// The switch was refused, replaced or not confirmed in time.
  switchFailed,

  /// Nothing can be sent right now.
  notSent,
}

/// Runs one quick reply at a time for one composer (#620): puts the text in
/// the field, switches the agent and model it asks for, waits until the
/// server confirms them, and only then sends it when it sends itself.
///
/// The session keeps the new agent and model. Whatever goes wrong, the text
/// stays in the field and nothing is sent.
final class QuickReplyRunner extends ChangeNotifier {
  QuickReplyRunner({
    required this.host,
    required this.server,
    required this.text,
    required this.insert,
    required this.insertOnly,
    required this.canSend,
    required this.send,
    required this.choose,
    required this.remember,
    this.place = _nowhere,
    this.covered = _never,
    this.interrupted = _never,
    this.staged = _nowhere,
    this.timeout = const Duration(seconds: 10),
  });

  static Object? _nowhere() => null;
  static bool _never() => false;

  final SessionSelectionHost Function() host;
  final String? Function() server;
  final TextEditingController Function() text;

  /// Puts the reply's text in the field, ending what else writes there.
  final void Function(QuickReply reply) insert;

  /// The field holds a shell command: a reply only adds to it.
  final bool Function() insertOnly;
  final bool Function() canSend;

  /// The composer's own Send; it must not send once [isCurrent] is false.
  final Future<void> Function(bool Function() isCurrent) send;

  /// Asks for what this server lacks of the selection; null gives up.
  final Future<QuickReplySelection?> Function(QuickReplySelection wanted)
  choose;
  final Future<bool> Function(
    QuickReply reply,
    String server,
    QuickReplySelection choice,
  )
  remember;

  /// The conversation or draft shown; a run ends once it is another one.
  final Object? Function() place;

  /// Another page covers the composer, so nothing is sent on its behalf.
  final bool Function() covered;

  /// The server's live view is lost. A run that went through that leaves the
  /// send to the user, also when it came back meanwhile.
  final bool Function() interrupted;

  /// What is attached; a reply sends itself only with what was there.
  final Object? Function() staged;

  /// The most to wait for the catalog, and for each switch.
  final Duration timeout;

  int _token = 0;
  bool _running = false;
  bool _disposed = false;
  final _waiting = <VoidCallback>{};

  bool get running => _running;

  /// Ends the run in hand: the composer now shows another conversation. A
  /// switch already asked for stays with its session.
  void cancel() {
    _token++;
    for (final look in _waiting.toList()) {
      look();
    }
    _setRunning(false);
  }

  Future<QuickReplyOutcome> run(QuickReply reply) async {
    if (_running || _disposed) return QuickReplyOutcome.busy;
    final token = ++_token;
    final start = place();
    bool alive() => token == _token && place() == start;
    _setRunning(true);
    final host = this.host();
    final field = text();
    // Anything that writes in the field but the reply, even when undone,
    // leaves the send to the user.
    var expected = field.text;
    var touched = false;
    void changed() => touched |= field.text != expected;
    final attached = staged();
    var lost = interrupted();
    void watch() => lost |= interrupted();
    field.addListener(changed);
    host.addListener(watch);
    try {
      return await _run(
        reply,
        host,
        alive: alive,
        untouched: () => !touched && staged() == attached,
        connected: () => !lost && !interrupted(),
        kept: () => field.text.isNotEmpty && field.text == expected,
        put: () {
          field.removeListener(changed);
          insert(reply);
          expected = field.text;
          field.addListener(changed);
        },
      );
    } finally {
      field.removeListener(changed);
      host.removeListener(watch);
      if (token == _token) _setRunning(false);
    }
  }

  Future<QuickReplyOutcome> _run(
    QuickReply reply,
    SessionSelectionHost host, {
    required bool Function() alive,
    required bool Function() untouched,
    required bool Function() connected,
    required VoidCallback put,
    required bool Function() kept,
  }) async {
    var target = reply.selection;
    if (insertOnly()) {
      put();
      return QuickReplyOutcome.inserted;
    }
    if (target != null && (!host.supportsSelection || host.isChild)) {
      put();
      return reply.sendsItself
          ? QuickReplyOutcome.selectionLocked
          : QuickReplyOutcome.inserted;
    }
    if (target != null) {
      final wanted = target;
      final limit = _Limit(timeout);
      final readable = await _until(
        host,
        limit,
        alive,
        () => _catalogReady(host.selectionState, wanted),
      );
      limit.end();
      if (!alive()) return QuickReplyOutcome.cancelled;
      if (!readable) {
        put();
        return QuickReplyOutcome.selectionUnavailable;
      }
      final server = this.server();
      target = wanted.filledFrom(
        reply.substitutes[server],
        host.selectionState,
      );
      if (target.missing(host.selectionState)) {
        final choice = await choose(target);
        if (!alive() || choice == null) return QuickReplyOutcome.cancelled;
        target = choice;
        if (server != null) unawaited(remember(reply, server, choice));
      }
    }
    put();
    if (insertOnly()) return QuickReplyOutcome.inserted;
    if (target != null && !await _switch(host, target, alive)) {
      return !alive()
          ? QuickReplyOutcome.cancelled
          : insertOnly()
          ? QuickReplyOutcome.inserted
          : QuickReplyOutcome.switchFailed;
    }
    if (!alive()) return QuickReplyOutcome.cancelled;
    if (!reply.sendsItself || !untouched() || insertOnly()) {
      return QuickReplyOutcome.inserted;
    }
    bool current() =>
        alive() &&
        untouched() &&
        !insertOnly() &&
        !covered() &&
        connected() &&
        (target == null ||
            (host.selectionSettled &&
                target.matches(host.selectionState.selection)));
    if (!current() || !canSend()) return QuickReplyOutcome.notSent;
    var withdrawn = false;
    await send(() {
      final still = current();
      withdrawn |= !still;
      return still;
    });
    // A composer that took the text cleared it; one that did not, for any
    // reason of its own, left it there.
    return withdrawn || kept()
        ? QuickReplyOutcome.notSent
        : QuickReplyOutcome.sent;
  }

  /// Null while the lists [wanted] needs may still come.
  static bool? _catalogReady(
    SessionSelectionState state,
    QuickReplySelection wanted,
  ) {
    if (state.loading) return null;
    // A list read and found empty lacks what the reply asks for, like any
    // other that does not offer it.
    bool? ready(
      bool needed,
      List<Object> list,
      SessionSelectionUnavailable? why,
    ) =>
        !needed ||
            list.isNotEmpty ||
            why == SessionSelectionUnavailable.emptyCatalog
        ? true
        : why == null
        ? null
        : false;
    final agents = ready(
      wanted.agentId != null,
      state.agents,
      state.agentUnavailable,
    );
    final models = ready(wanted.hasModel, state.models, state.modelUnavailable);
    return agents == false || models == false
        ? false
        : agents == null || models == null
        ? null
        : true;
  }

  /// The agent first, then the model, so the model asked for is the last
  /// word. One already in use is not switched again.
  Future<bool> _switch(
    SessionSelectionHost host,
    QuickReplySelection target,
    bool Function() alive,
  ) async {
    Future<bool> step(
      bool Function() done,
      Future<void> Function() pick,
    ) async {
      final limit = _Limit(timeout);
      try {
        if (!await _until(
          host,
          limit,
          alive,
          () => host.selectionSettled ? true : null,
        )) {
          return false;
        }
        if (done()) return true;
        // In the shell no switch begins; one under way is left to settle.
        if (insertOnly()) return false;
        final ended = Completer<void>();
        void look() {
          if (!alive() && !ended.isCompleted) ended.complete();
        }

        _waiting.add(look);
        try {
          await Future.any([pick(), limit.passed, ended.future]);
        } on Object {
          // The text is in the field, and the caller says what failed.
          return false;
        } finally {
          _waiting.remove(look);
        }
        return await _until(host, limit, alive, () {
          final state = host.selectionState;
          if (state.notice != SessionSelectionNotice.none ||
              state.phase == SessionSelectionPhase.unconfirmed) {
            return false;
          }
          return host.selectionSettled ? done() : null;
        });
      } finally {
        limit.end();
      }
    }

    final agent = target.agentIn(host.selectionState);
    final model = target.modelIn(host.selectionState);
    if ((target.agentId != null && agent == null) ||
        (target.hasModel && model == null)) {
      return false;
    }
    if (agent != null &&
        !await step(
          () => target.agentMatches(host.selectionState.selection),
          // An agent brings back the model it last used, unless the reply
          // names one.
          () => host.selectAgent(agent, restoreModel: model == null),
        )) {
      return false;
    }
    return model == null ||
        await step(
          () => target.modelMatches(host.selectionState.selection),
          () => host.selectModel(model, variant: target.variant),
        );
  }

  /// Waits for [check] to answer; false once [limit] passes or the run ends.
  Future<bool> _until(
    Listenable on,
    _Limit limit,
    bool Function() alive,
    bool? Function() check,
  ) {
    final done = Completer<bool>();
    void look() {
      if (done.isCompleted) return;
      final answer = alive() && !limit.isPassed ? check() : false;
      if (answer != null) done.complete(answer);
    }

    look();
    if (done.isCompleted) return done.future;
    on.addListener(look);
    _waiting.add(look);
    unawaited(limit.passed.then((_) => look()));
    return done.future.whenComplete(() {
      _waiting.remove(look);
      on.removeListener(look);
    });
  }

  void _setRunning(bool running) {
    if (_disposed || _running == running) return;
    _running = running;
    notifyListeners();
  }

  @override
  void dispose() {
    _token++;
    for (final look in _waiting.toList()) {
      look();
    }
    _disposed = true;
    super.dispose();
  }
}

/// One span of time shared by the waits of a step.
final class _Limit {
  _Limit(Duration span) {
    _timer = Timer(span, _passed.complete);
  }

  final _passed = Completer<void>();
  late final Timer _timer;

  Future<void> get passed => _passed.future;
  bool get isPassed => _passed.isCompleted;
  void end() => _timer.cancel();
}
