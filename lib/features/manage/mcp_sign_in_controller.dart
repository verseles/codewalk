import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/manage/server_manage.dart';

enum McpSignInStep {
  starting,

  /// The browser has the word; the return address can be handed over.
  waiting,

  /// The address is on its way.
  sending,

  /// The server has the address, or may have it, and finishes.
  finishing,
  done,

  /// The server did not begin the sign-in.
  refused,
  failed,
  expired;

  bool get ended => switch (this) {
    done || refused || failed || expired => true,
    _ => false,
  };
}

/// What is wrong with the address last given.
enum McpAddressProblem {
  /// It is not the one this sign-in returns to. Nothing was sent.
  wrong,
  refused,
}

/// One sign-in of an MCP server from this device: it is begun, finished in a
/// browser and told by the server's own state (ADR-078).
///
/// The return address may hold a one-time code. It is only an argument here:
/// checked, sent once and never kept, shown or logged.
class McpSignInController extends ChangeNotifier {
  McpSignInController({
    required McpServersPort port,
    required this.server,
    required this.directory,
    required this.signedIn,
  }) : _port = port {
    unawaited(_start());
  }

  final McpServersPort _port;
  final McpServer server;
  final String directory;

  /// Reads the list again and tells whether the server no longer needs a
  /// sign-in; null when that is not known. Asked once the attempt is gone.
  final Future<bool?> Function() signedIn;

  static const _pace = Duration(seconds: 2);

  McpSignInStep _step = McpSignInStep.starting;
  McpSignInAttempt? _attempt;
  ManageResult? _refusal;
  McpAddressProblem? _problem;
  Timer? _poll;
  Timer? _limit;
  bool _visible = true;
  bool _reading = false;
  bool _handedOver = false;
  bool _overdue = false;
  bool _disposed = false;

  McpSignInStep get step => _step;
  McpSignInAttempt? get attempt => _attempt;
  McpAddressProblem? get problem => _problem;

  /// Why the server did not begin it.
  ManageResult? get refusal => _refusal;

  Future<void> _start() async {
    McpSignInStart started;
    try {
      started = await _port.startSignIn(
        server,
        directory: directory,
        wanted: () => !_disposed,
      );
    } on Object {
      started = (
        result: const ManageResult(ManageOutcome.uncertain),
        attempt: null,
      );
    }
    if (_disposed) return;
    final attempt = _attempt = started.attempt;
    if (attempt == null) {
      _refusal = started.result;
      _end(McpSignInStep.refused);
      return;
    }
    // The server ends it by itself; this only stops asking, after a last read:
    // it may have finished while the app was away.
    _limit = Timer(attempt.lifetime + const Duration(minutes: 1), () {
      _overdue = true;
      if (_visible) unawaited(_check());
    });
    _go(McpSignInStep.waiting);
    _schedule();
  }

  void _go(McpSignInStep step) {
    if (_disposed || _step.ended) return;
    _step = step;
    notifyListeners();
  }

  void _end(McpSignInStep step) {
    _poll?.cancel();
    _limit?.cancel();
    _go(step);
  }

  /// The connection closed: the credential of the server changed.
  void lose() => _end(McpSignInStep.failed);

  void setVisible(bool visible) {
    if (_disposed || visible == _visible) return;
    _visible = visible;
    _poll?.cancel();
    if (visible) unawaited(_check());
  }

  void _schedule() {
    _poll?.cancel();
    if (_disposed || _step.ended || !_visible) return;
    _poll = Timer(_pace, () => unawaited(_check()));
  }

  Future<void> _check() async {
    final attempt = _attempt;
    if (attempt == null || _reading || _step.ended || _disposed) return;
    _reading = true;
    McpSignInState? state;
    try {
      state = await _port.signInState(attempt, directory: directory);
    } on Object {
      // A read that failed says nothing: the next one tells.
    } finally {
      _reading = false;
    }
    if (_disposed || _step.ended) return;
    switch (state) {
      case McpSignInState.complete:
        _end(McpSignInStep.done);
      case McpSignInState.failed:
        _end(McpSignInStep.failed);
      case McpSignInState.expired:
        _end(McpSignInStep.expired);
      case McpSignInState.gone:
        // It ended a while ago, one way or the other: the list tells.
        _poll?.cancel();
        final signedIn = await this.signedIn();
        if (_disposed) return;
        if (signedIn == null) {
          _overdue ? _end(McpSignInStep.expired) : _schedule();
        } else {
          _end(signedIn ? McpSignInStep.done : McpSignInStep.failed);
        }
      case McpSignInState.pending || null:
        _overdue ? _end(McpSignInStep.expired) : _schedule();
    }
  }

  /// Hands over [address], where the browser ended. A wrong one stays here; a
  /// right one is sent once, and after a lost answer only the server's state
  /// tells what became of it.
  Future<void> finish(String address) async {
    final attempt = _attempt;
    if (attempt == null || _step != McpSignInStep.waiting) return;
    if (!attempt.accepts(address)) {
      _problem = McpAddressProblem.wrong;
      notifyListeners();
      return;
    }
    _problem = null;
    _go(McpSignInStep.sending);
    ManageOutcome outcome;
    // From here on a cancel would end the exchange of the code.
    _handedOver = true;
    try {
      outcome = await _port.finishSignIn(
        attempt,
        directory: directory,
        address: address,
      );
    } on Object {
      outcome = ManageOutcome.uncertain;
    }
    if (_disposed || _step.ended) return;
    switch (outcome) {
      case ManageOutcome.done || ManageOutcome.uncertain:
        _go(McpSignInStep.finishing);
        unawaited(_check());
      case ManageOutcome.refused || ManageOutcome.notSent:
        // The server refuses only the address; the sign-in goes on.
        _handedOver = false;
        _problem = McpAddressProblem.refused;
        _go(McpSignInStep.waiting);
    }
  }

  /// Leaves the sign-in. The server ends it too, unless it has or may have
  /// the address, or it already ended.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _poll?.cancel();
    _limit?.cancel();
    final attempt = _attempt;
    if (attempt != null && !_handedOver && !_step.ended) {
      unawaited(
        _port
            .cancelSignIn(attempt, directory: directory)
            .onError((Object _, StackTrace _) {}),
      );
    }
    super.dispose();
  }
}
