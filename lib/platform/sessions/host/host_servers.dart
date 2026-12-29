import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/detached.dart';
import 'package:flutter/foundation.dart' show protected;

import '../../endpoints/local_host_io.dart';
import 'host_failures.dart';

enum HostServerPhase { connecting, live, waiting, refused, closed }

typedef HostConnect =
    Future<HostConnection> Function(Uri endpoint, SshAccess? access);

/// What a look at a machine found of a harness there.
typedef HostFound<P> = ({EndpointAssessment assessment, P probe});

/// How a [HostServer] reaches its machine.
final class HostServerSetup {
  const HostServerSetup({
    required this.connect,
    required this.access,
    this.backoff = const [1, 2, 4, 8, 15, 30],
    this.now = DateTime.now,
    this.runShell,
  });
  final HostConnect connect;
  final SshAccess? access;
  final List<int> backoff;
  final DateTime Function() now;
  final HostShell? runShell;
}

/// One saved server of a harness that CodeWalk drives through shell scripts,
/// in use: its connection and the shell over it, shared by every reader. [P]
/// is what a probe tells of the harness there.
abstract base class HostServer<P extends Object> {
  HostServer(this.profile, HostServerSetup setup)
    : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
      _connect = setup.connect,
      _access = setup.access,
      _backoff = setup.backoff,
      _now = setup.now,
      _runShell = setup.runShell;

  final EndpointProfile profile;
  final HarnessRef harness;
  final HostConnect _connect;
  final SshAccess? _access;
  final List<int> _backoff;
  final DateTime Function() _now;
  final HostShell? _runShell;

  /// Runs scripts over the connection, waiting for one being opened.
  late final HostShell shell = _runShell ?? _PooledShell(this);

  /// Looks for the harness through [shell], or gives up with null once the
  /// answer is [overtaken] by another connection.
  @protected
  Future<HostFound<P>?> examine(HostShell shell, bool Function() overtaken);

  /// What a failure to reach the machine says of the endpoint.
  @protected
  EndpointAssessment unreachable(SshException error);

  /// What [ready] throws when there is no connection to wait for.
  @protected
  Object get refusal;

  /// The version as the harness printed it.
  @protected
  String? get printedVersion;

  /// What [error], one of this harness's own, means; null for any other.
  HostFailureKind? failureOf(Object error);

  /// Folders of the machine that project files never show, by absolute path.
  Iterable<String> get hiddenRoots;

  /// The folder of this harness inside CodeWalk's state on the machine.
  String get stateFolder;

  /// The canonical version of the live server, for the projector's provenance.
  String get version {
    final known = _assessment?.version;
    if (known != null && known.trim().isNotEmpty) return known;
    final first = (printedVersion ?? '').trim().split(RegExp(r'\s+')).first;
    return first.isEmpty ? 'unreported' : first;
  }

  /// Opens the first connection.
  void start() => unawaited(_connectNow());

  /// Takes a connection just proven by a probe.
  void adopt(
    HostConnection connection,
    EndpointAssessment assessment,
    P? probe,
  ) => _adopt(connection, assessment, probe);

  final _changes = StreamController<HostServerPhase>.broadcast(sync: true);
  HostServerPhase _phase = HostServerPhase.connecting;
  EndpointAssessment? _assessment;
  P? _probe;
  HostConnection? _connection;
  Timer? _retry;
  DateTime? _retryAt;
  int _failures = 0;
  int _generation = 0;
  bool _dialing = false;
  bool _closed = false;

  HostServerPhase get phase => _phase;
  Stream<HostServerPhase> get changes => _changes.stream;

  /// What the last connection found.
  EndpointAssessment? get assessment => _assessment;

  /// The reduced probe answer of the live connection, when it was probed.
  P? get probe => _probe;

  DateTime? get retryAt => _retryAt;

  /// Whether the app can open a terminal there: only SSH gives it one.
  bool get hasTerminal => _access != null;

  /// The connection now, or null.
  HostConnection? get connection =>
      _phase == HostServerPhase.live ? _connection : null;

  /// The open connection, waiting for one being opened.
  Future<HostConnection> ready({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final live = connection;
    if (live != null) return live;
    final refused = refusal;
    if (_phase == HostServerPhase.refused || _phase == HostServerPhase.closed) {
      throw refused;
    }
    if (_phase == HostServerPhase.waiting) wake();
    if (_phase == HostServerPhase.connecting) {
      final settled = Completer<void>();
      final watch = _changes.stream.listen((phase) {
        if (phase != HostServerPhase.connecting && !settled.isCompleted) {
          settled.complete();
        }
      });
      if (_phase != HostServerPhase.connecting && !settled.isCompleted) {
        settled.complete();
      }
      try {
        await settled.future.timeout(timeout);
      } on TimeoutException {
        throw refused;
      } finally {
        await watch.cancel();
      }
    }
    final opened = connection;
    if (opened == null) throw refused;
    return opened;
  }

  /// Tries now instead of at [retryAt]; [retryRefused] retries a connection
  /// that refused the sign-in or the server.
  void wake({bool resumed = false, bool retryRefused = false}) {
    switch (_phase) {
      case HostServerPhase.refused when !retryRefused && _needsUser:
        break;
      case HostServerPhase.waiting || HostServerPhase.refused:
        _failures = 0;
        _retry?.cancel();
        _retryAt = null;
        unawaited(_connectNow());
      case HostServerPhase.live when resumed:
        break;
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

  Future<void> _connectNow() async {
    if (_closed || _dialing || _phase == HostServerPhase.closed) return;
    _dialing = true;
    _retry?.cancel();
    _retryAt = null;
    _setPhase(HostServerPhase.connecting);
    HostConnection? connection;
    EndpointAssessment found;
    P? probe;
    try {
      connection = await _connect(profile.endpoint, _access);
      if (_closed || _phase == HostServerPhase.live) {
        await _closeConnection(connection);
        _dialing = false;
        return;
      }
      final seen = await examine(
        _runShell ?? SshHostShell(connection),
        () => _closed || _phase == HostServerPhase.live,
      );
      if (seen == null) {
        await _closeConnection(connection);
        _dialing = false;
        return;
      }
      found = seen.assessment;
      probe = seen.probe;
      if (found.canUse) {
        _dialing = false;
        _adopt(connection, found, probe);
        return;
      }
      await _closeConnection(connection);
      _dialing = false;
      if (_closed) return;
      _assessment = found;
      _setPhase(HostServerPhase.refused);
      return;
    } on SshException catch (error) {
      found = unreachable(error);
    } on FormatException {
      found = const EndpointAssessment(EndpointStatus.unrecognized);
    } on Object {
      found = const EndpointAssessment(EndpointStatus.unreachable);
    }
    if (connection != null) await _closeConnection(connection);
    _dialing = false;
    if (_closed) return;
    _assessment = found;
    switch (found.status) {
      case EndpointStatus.unreachable ||
          EndpointStatus.serviceFailed ||
          EndpointStatus.serviceUnavailable ||
          EndpointStatus.unrecognized:
        _later();
      case _:
        _setPhase(HostServerPhase.refused);
    }
  }

  void _adopt(
    HostConnection connection,
    EndpointAssessment assessment,
    P? probe,
  ) {
    if (connection is SharedSshLease) connection.promoteFromProbe();
    final previous = _connection;
    // When sharing the same pooled transport on a live server, keep the
    // existing lease, generation, and channels untouched.
    if (_phase == HostServerPhase.live &&
        previous != null &&
        sameSshTransport(previous, connection)) {
      _assessment = assessment;
      _probe = probe;
      _failures = 0;
      _retry?.cancel();
      _retryAt = null;
      unawaited(_closeConnection(connection));
      return;
    }
    _connection = connection;
    _assessment = assessment;
    _probe = probe;
    _failures = 0;
    _retry?.cancel();
    _retryAt = null;
    final generation = ++_generation;
    unawaited(
      connection.done.then(
        (_) => _dropped(connection, generation),
        onError: (Object _) => _dropped(connection, generation),
      ),
    );
    _setPhase(HostServerPhase.live);
    if (previous != null && !identical(previous, connection)) {
      unawaited(_closeConnection(previous));
    }
  }

  void _dropped(HostConnection connection, int generation) {
    if (_closed ||
        generation != _generation ||
        !identical(_connection, connection)) {
      return;
    }
    _connection = null;
    _probe = null;
    unawaited(_closeConnection(connection));
    _later();
  }

  void _later() {
    if (_closed) return;
    final wait = Duration(
      seconds: _backoff[_failures.clamp(0, _backoff.length - 1)],
    );
    _failures++;
    _retryAt = _now().add(wait);
    _retry?.cancel();
    _retry = Timer(wait, () => unawaited(_connectNow()));
    _setPhase(HostServerPhase.waiting);
  }

  void _setPhase(HostServerPhase phase) {
    if (_phase == phase && phase != HostServerPhase.waiting) return;
    _phase = phase;
    if (!_changes.isClosed) _changes.add(phase);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _retry?.cancel();
    _retry = null;
    _retryAt = null;
    final connection = _connection;
    _connection = null;
    _probe = null;
    _setPhase(HostServerPhase.closed);
    await _closeConnection(connection);
    await _changes.close();
  }
}

Future<void> _closeConnection(HostConnection? connection) async {
  if (connection == null) return;
  try {
    await connection.close();
  } on Object {
    // It is gone either way.
  }
}

final class _PooledShell implements HostShell {
  _PooledShell(this._server);
  final HostServer<Object> _server;

  @override
  Future<HostShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async => SshHostShell(
    await _server.ready(),
  ).run(script, args, stdin: stdin, timeout: timeout);

  @override
  Future<HostShellProcess> start(String script, List<String> args) async =>
      SshHostShell(await _server.ready()).start(script, args);
}

/// A hold on a [HostServer]; the connection outlives the last one
/// briefly, since screens hand it to each other.
final class HostLease<S extends HostServer<Object>> {
  HostLease._(this._entry, this._release);
  final _Entry<S> _entry;
  final void Function() _release;
  bool _released = false;
  S get server => _entry.server;

  void release() {
    if (_released) return;
    _released = true;
    _release();
  }
}

/// The servers of one harness that the app uses, by profile and sign-in.
abstract base class HostServers<S extends HostServer<P>, P extends Object> {
  HostServers({
    HostConnect? connect,
    SshConnectionPool? pool,
    this.linger = const Duration(seconds: 20),
    this.now,
    this.backoff = const [1, 2, 4, 8, 15, 30],
    this.runShell,
  }) : _pool = pool ?? SshConnectionPool.shared,
       _connect =
           connect ??
           ((endpoint, access) => access == null
               ? openLocalHost()
               : (pool ?? SshConnectionPool.shared).connect(
                   host: endpoint.host,
                   port: endpoint.hasPort ? endpoint.port : 22,
                   login: access,
                 ));

  final SshConnectionPool _pool;
  final HostConnect _connect;
  final Duration linger;
  final DateTime Function()? now;
  final List<int> backoff;
  final HostShell? runShell;
  final _entries = <String, _Entry<S>>{};
  final _recovered = <String, _Recovered<P>>{};

  SshConnectionPool get pool => _pool;

  /// A server of [profile] that did not connect yet.
  @protected
  S build(EndpointProfile profile, HostServerSetup setup);

  static String _digest(Uri endpoint, String secret) =>
      SshPoolKey.registryDigest(endpoint, secret);

  static String _entryKey(String profileId, String digest) =>
      '$profileId:$digest';

  /// Throws a [FormatException] when the saved sign-in cannot be read.
  HostLease<S> acquire(EndpointProfile profile, EndpointCredential credential) {
    final access = SshAccess.forEndpoint(profile.endpoint, credential.secret);
    final digest = _digest(profile.endpoint, credential.secret);
    final key = _entryKey(profile.id, digest);
    final recovered = _recovered.remove(digest);
    var entry = _entries[key];
    if (entry == null) {
      final server = build(
        profile,
        HostServerSetup(
          connect: _connect,
          access: access,
          backoff: backoff,
          now: now ?? DateTime.now,
          runShell: runShell,
        ),
      );
      if (recovered == null) {
        server.start();
      } else {
        server.adopt(
          recovered.connection,
          recovered.assessment,
          recovered.probe,
        );
      }
      recovered?.cancel();
      entry = _entries[key] = _Entry<S>(key, digest, server);
    } else if (recovered != null) {
      recovered.cancel();
      entry.server.adopt(
        recovered.connection,
        recovered.assessment,
        recovered.probe,
      );
    }
    entry
      ..holds += 1
      ..idle?.cancel();
    final held = entry;
    return HostLease._(held, () => _release(held));
  }

  void _release(_Entry<S> entry) {
    if (--entry.holds > 0) return;
    entry.idle = Timer(linger, () {
      if (entry.holds > 0) return;
      if (identical(_entries[entry.key], entry)) _entries.remove(entry.key);
      unawaited(entry.server.close());
    });
  }

  /// What the open connection already tells of this address, so checking it
  /// signs in to nothing.
  EndpointAssessment? known(Uri endpoint, String secret) {
    final digest = _digest(EndpointProfile.validateEndpoint(endpoint), secret);
    for (final entry in _entries.values) {
      if (entry.digest != digest) continue;
      if (entry.server.phase == HostServerPhase.live) {
        final assessment = entry.server.assessment;
        if (assessment != null) return assessment;
      }
    }
    return _recovered[digest]?.assessment;
  }

  /// A successful probe hands over its connection to the next server that
  /// uses this address and sign-in.
  void recovered(
    Uri endpoint,
    String secret,
    HostConnection connection,
    EndpointAssessment assessment, {
    P? probe,
  }) {
    final digest = _digest(EndpointProfile.validateEndpoint(endpoint), secret);
    final matches = _entries.values
        .where((entry) => entry.digest == digest)
        .toList();
    if (matches.isNotEmpty) {
      matches.first.server.adopt(connection, assessment, probe);
      for (final other in matches.skip(1)) {
        other.server.wake(retryRefused: true);
      }
      return;
    }
    final previous = _recovered.remove(digest);
    if (previous != null) {
      previous.cancel();
      unawaited(_closeConnection(previous.connection));
    }
    final pending = _Recovered<P>(connection, assessment, probe);
    _recovered[digest] = pending;
    pending.timer = Timer(linger, () {
      if (!identical(_recovered[digest], pending)) return;
      _recovered.remove(digest);
      unawaited(_closeConnection(connection));
    });
    void gone() {
      if (!identical(_recovered[digest], pending)) return;
      _recovered.remove(digest);
      pending.cancel();
    }

    unawaited(
      connection.done.then((_) => gone(), onError: (Object _) => gone()),
    );
  }

  void wake({bool resumed = false}) {
    for (final entry in _entries.values.toList()) {
      entry.server.wake(resumed: resumed);
    }
  }
}

final class _Entry<S extends HostServer<Object>> {
  _Entry(this.key, this.digest, this.server);
  final String key;
  final String digest;
  final S server;
  int holds = 0;
  Timer? idle;
}

final class _Recovered<P extends Object> {
  _Recovered(this.connection, this.assessment, this.probe);
  final HostConnection connection;
  final EndpointAssessment assessment;
  final P? probe;
  Timer? timer;

  void cancel() {
    timer?.cancel();
    timer = null;
  }
}
