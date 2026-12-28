import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'app_server_client.dart';
import 'codex_endpoint.dart';
import 'codex_json.dart';
import 'codex_ssh.dart';

/// An open way to the app-server: a channel, and what carries it.
typedef CodexLine = ({
  ByteChannel channel,
  Future<void> Function() close,
  ProjectIconRun? runIcons,
});

enum CodexLinkPhase {
  connecting,
  live,

  /// It dropped, and tries again at [CodexLink.retryAt].
  waiting,

  /// Trying again would change nothing: see [CodexLink.assessment].
  refused,
  closed,
}

/// The one connection of a server, shared by its list and its conversations.
/// It comes back by itself; what was asked meanwhile is never sent again.
final class CodexLink {
  CodexLink({
    required Future<CodexLine> Function() dial,
    required this.clientVersion,
    this.backoff = const [1, 2, 4, 8, 15, 30],
    this.probeTimeout = const Duration(seconds: 5),
    Timer Function(Duration, void Function())? schedule,
    DateTime Function()? now,
  }) : _dial = dial,
       _schedule = schedule ?? Timer.new,
       _now = now ?? DateTime.now {
    unawaited(_connect());
  }

  /// The link of a saved server.
  factory CodexLink.ssh(
    Uri endpoint,
    SshAccess access, {
    required String clientVersion,
    SshConnectionOpener? open,
  }) => CodexLink.over(
    () => connectCodexSsh(endpoint, access, open: open),
    clientVersion: clientVersion,
  );

  /// The link over whatever [connect] gives, SSH or this computer.
  factory CodexLink.over(
    Future<CodexSsh> Function() connect, {
    required String clientVersion,
  }) => CodexLink(
    clientVersion: clientVersion,
    dial: () async {
      final ssh = await connect();
      try {
        return (
          channel: await ssh.open(),
          close: ssh.close,
          runIcons: ssh.runIcons,
        );
      } on Object {
        unawaited(ssh.close().then((_) {}, onError: (Object _) {}));
        rethrow;
      }
    },
  );

  final Future<CodexLine> Function() _dial;
  final String clientVersion;

  /// Seconds before each new try; the last one repeats.
  final List<int> backoff;
  final Duration probeTimeout;
  final Timer Function(Duration, void Function()) _schedule;
  final DateTime Function() _now;

  final _changes = StreamController<CodexLinkPhase>.broadcast(sync: true);
  final _messages = StreamController<CodexMessage>.broadcast(sync: true);

  CodexLinkPhase _phase = CodexLinkPhase.connecting;
  EndpointAssessment? _assessment;
  CodexAppServerClient? _client;
  CodexLine? _line;
  Timer? _retry;
  DateTime? _retryAt;
  int _failures = 0;
  bool _dialing = false;
  bool _probing = false;

  CodexLinkPhase get phase => _phase;

  Future<Map<String, Uri>> projectIcons(Iterable<String> directories) =>
      readProjectIcons(_line?.runIcons, directories);

  /// What the last try found; its status says why a link is refused.
  EndpointAssessment? get assessment => _assessment;

  /// Whether the last connection ended on a message too big to take.
  bool get droppedTooLarge => _droppedTooLarge;
  bool _droppedTooLarge = false;
  DateTime? get retryAt => _retryAt;

  /// The connection now, or null. Each one is new: ids of requests and the
  /// order of messages start over with it.
  CodexAppServerClient? get client => _client;

  /// Counts the connections; what is asked under one belongs to no other.
  int get generation => _generation;
  int _generation = 0;

  Stream<CodexLinkPhase> get changes => _changes.stream;

  /// Everything the server says by itself, on every connection, in order.
  Stream<CodexMessage> get messages => _messages.stream;

  /// The connection, waiting for the one being opened; throws the
  /// [CodexCallException] of a call that could not be sent.
  Future<CodexAppServerClient> ready({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final client = _client;
    if (client != null) return client;
    const none = CodexCallException(CodexCallFailure.disconnected, 'connect');
    if (_phase case CodexLinkPhase.refused || CodexLinkPhase.closed) throw none;
    if (_phase == CodexLinkPhase.waiting) wake();
    final settled = Completer<void>();
    final watch = changes.listen((phase) {
      if (phase != CodexLinkPhase.connecting && !settled.isCompleted) {
        settled.complete();
      }
    });
    try {
      await settled.future.timeout(timeout);
    } on TimeoutException {
      throw none;
    } finally {
      await watch.cancel();
    }
    return _client ?? (throw none);
  }

  Future<Json> call(String method, Json params, {Duration? timeout}) async =>
      (await ready()).call(method, params, timeout: timeout);

  /// Tries now instead of at [retryAt]. With [resumed], the app was away: a
  /// connection that looks open is asked something small, since a phone that
  /// slept may have lost it unnoticed. A sign-in the server refused is tried
  /// again only when [retryRefused]: repeated, it could lock the account.
  void wake({bool resumed = false, bool retryRefused = false}) {
    switch (_phase) {
      case CodexLinkPhase.refused when !retryRefused && _needsUser:
        break;
      case CodexLinkPhase.waiting || CodexLinkPhase.refused:
        _failures = 0;
        unawaited(_connect());
      case CodexLinkPhase.live when resumed:
        unawaited(_probe());
      case _:
        break;
    }
  }

  bool get _needsUser => switch (_assessment?.status) {
    EndpointStatus.authenticationRequired ||
    EndpointStatus.credentialUnusable ||
    EndpointStatus.identityUnconfirmed ||
    EndpointStatus.identityChanged => true,
    _ => false,
  };

  Future<void> close() async {
    if (_phase == CodexLinkPhase.closed) return;
    _retry?.cancel();
    final (client, line) = (_client, _line);
    _client = null;
    _line = null;
    _set(CodexLinkPhase.closed);
    await client?.close();
    await _hangUp(line);
    await _changes.close();
    await _messages.close();
  }

  Future<void> _connect() async {
    if (_dialing || _phase == CodexLinkPhase.closed) return;
    _dialing = true;
    _retry?.cancel();
    _retryAt = null;
    _set(CodexLinkPhase.connecting);
    CodexLine? line;
    EndpointAssessment found;
    try {
      line = await _dial();
      final client = await CodexAppServerClient.connect(
        line.channel,
        clientVersion: clientVersion,
      );
      found = codexAssessment(client.serverVersion);
      if (_phase != CodexLinkPhase.closed && found.canUse) {
        _dialing = false;
        _adopt(client, line, found);
        return;
      }
      await client.close();
    } on CodexSshException catch (error) {
      found = codexSshAssessment(error);
    } on Object {
      found = const EndpointAssessment(EndpointStatus.unreachable);
    }
    _dialing = false;
    unawaited(_hangUp(line));
    if (_phase == CodexLinkPhase.closed) return;
    _assessment = found;
    switch (found.status) {
      case EndpointStatus.unreachable ||
          EndpointStatus.serviceFailed ||
          EndpointStatus.serviceUnavailable ||
          EndpointStatus.unrecognized:
        _later();
      case _:
        _set(CodexLinkPhase.refused);
    }
  }

  void _adopt(
    CodexAppServerClient client,
    CodexLine line,
    EndpointAssessment found,
  ) {
    _client = client;
    _line = line;
    _assessment = found;
    _failures = 0;
    _generation++;
    client.messages.listen((message) {
      if (identical(_client, client)) _messages.add(message);
    });
    unawaited(client.done.then((_) => _dropped(client)));
    _set(CodexLinkPhase.live);
  }

  void _dropped(CodexAppServerClient client) {
    if (!identical(_client, client)) return;
    final line = _line;
    _client = null;
    _line = null;
    _droppedTooLarge = client.endedTooLarge;
    unawaited(_hangUp(line));
    _later();
  }

  void _later() {
    final wait = Duration(
      seconds: backoff[_failures.clamp(0, backoff.length - 1)],
    );
    _failures++;
    _retryAt = _now().add(wait);
    _retry = _schedule(wait, () => unawaited(_connect()));
    _set(CodexLinkPhase.waiting);
  }

  Future<void> _probe() async {
    final client = _client;
    if (client == null || _probing) return;
    _probing = true;
    try {
      await client.call('thread/loaded/list', {
        'limit': 1,
      }, timeout: probeTimeout);
    } on CodexCallException catch (error) {
      if (error.failure == CodexCallFailure.unanswered) await client.close();
    } finally {
      _probing = false;
    }
  }

  static Future<void> _hangUp(CodexLine? line) async {
    try {
      await line?.close();
    } on Object {
      // It is gone either way.
    }
  }

  void _set(CodexLinkPhase phase) {
    if (_phase == phase && phase != CodexLinkPhase.waiting) return;
    _phase = phase;
    if (!_changes.isClosed) _changes.add(phase);
  }
}
