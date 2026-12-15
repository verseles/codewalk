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
    this.timeout = const Duration(seconds: 10),
  });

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
    _setRunning(true);
    try {
      return await _run(reply, token);
    } finally {
      if (token == _token) _setRunning(false);
    }
  }

  Future<QuickReplyOutcome> _run(QuickReply reply, int token) async {
    final host = this.host();
    if (insertOnly()) {
      insert(reply);
      return QuickReplyOutcome.inserted;
    }
    var target = reply.selection;
    if (target != null && (!host.supportsSelection || host.isChild)) {
      insert(reply);
      return reply.sendsItself
          ? QuickReplyOutcome.selectionLocked
          : QuickReplyOutcome.inserted;
    }
    if (target != null) {
      final wanted = target;
      final readable = await _until(
        host,
        token,
        () => _catalogReady(host.selectionState, wanted),
      );
      if (token != _token) return QuickReplyOutcome.cancelled;
      if (!readable) {
        insert(reply);
        return QuickReplyOutcome.selectionUnavailable;
      }
      final server = this.server();
      target = wanted.filledFrom(
        reply.substitutes[server],
        host.selectionState,
      );
      if (target.missing(host.selectionState)) {
        final choice = await choose(target);
        if (token != _token || choice == null) {
          return QuickReplyOutcome.cancelled;
        }
        target = choice;
        if (server != null) unawaited(remember(reply, server, choice));
      }
    }
    insert(reply);
    // Any later change of the text, even one undone, leaves the send to the
    // user.
    final field = text();
    final written = field.text;
    var touched = false;
    void changed() => touched |= field.text != written;
    field.addListener(changed);
    try {
      if (target != null && !await _switch(host, target, token)) {
        return token == _token
            ? QuickReplyOutcome.switchFailed
            : QuickReplyOutcome.cancelled;
      }
      if (token != _token) return QuickReplyOutcome.cancelled;
      if (!reply.sendsItself || touched) return QuickReplyOutcome.inserted;
      bool current() =>
          token == _token &&
          (target?.matches(host.selectionState.selection) ?? true);
      if (!current()) return QuickReplyOutcome.switchFailed;
      if (!canSend()) return QuickReplyOutcome.notSent;
      await send(current);
      return QuickReplyOutcome.sent;
    } finally {
      field.removeListener(changed);
    }
  }

  /// Null while the lists [wanted] needs may still come.
  static bool? _catalogReady(
    SessionSelectionState state,
    QuickReplySelection wanted,
  ) {
    if (state.loading) return null;
    if (wanted.agentId != null && state.agents.isEmpty) {
      return state.agentUnavailable == null ? null : false;
    }
    if (wanted.hasModel && state.models.isEmpty) {
      return state.modelUnavailable == null ? null : false;
    }
    return true;
  }

  /// The agent first, then the model, so the model asked for is the last
  /// word. One already in use is not switched again.
  Future<bool> _switch(
    SessionSelectionHost host,
    QuickReplySelection target,
    int token,
  ) async {
    Future<bool> step(
      bool Function() done,
      Future<void> Function() pick,
    ) async {
      if (!await _until(
        host,
        token,
        () => host.selectionSettled ? true : null,
      )) {
        return false;
      }
      if (done()) return true;
      await pick().timeout(timeout, onTimeout: () {});
      if (token != _token) return false;
      return _until(host, token, () {
        final state = host.selectionState;
        if (state.notice != SessionSelectionNotice.none ||
            state.phase == SessionSelectionPhase.unconfirmed) {
          return false;
        }
        return host.selectionSettled ? done() : null;
      });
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

  /// Waits for [check] to answer; false once [timeout] passes or the run is
  /// cancelled.
  Future<bool> _until(Listenable on, int token, bool? Function() check) {
    final done = Completer<bool>();
    void look() {
      if (done.isCompleted) return;
      final answer = token == _token ? check() : false;
      if (answer != null) done.complete(answer);
    }

    look();
    if (done.isCompleted) return done.future;
    on.addListener(look);
    _waiting.add(look);
    final timer = Timer(timeout, () {
      if (!done.isCompleted) done.complete(false);
    });
    return done.future.whenComplete(() {
      timer.cancel();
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
