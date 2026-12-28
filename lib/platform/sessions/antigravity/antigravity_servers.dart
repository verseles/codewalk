import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../endpoints/local_host_io.dart';
import '../../storage/metadata_store.dart';
import '../../storage/preferences_backend.dart';
import 'antigravity_live_data.dart';

enum AntigravityServerPhase { connecting, live, waiting, refused, closed }

typedef AntigravityConnect =
    Future<HostConnection> Function(Uri endpoint, SshAccess? access);

/// One saved Antigravity server in use: its connection, the shell over it
/// and the runs manager shared by every reader.
final class AntigravityServer {
  AntigravityServer._(
    this.profile,
    this._connect,
    this._access,
    this._backoff,
    this._now,
    AntigravityShell? runShell,
    AntigravityLiveData? data,
  ) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)),
      data = data ?? AntigravityLiveData(),
      _runShell = runShell {
    _runs = AntigravityRuns(shell: runShell ?? _PooledShell(this));
  }

  factory AntigravityServer(
    EndpointProfile profile, {
    required AntigravityConnect connect,
    required SshAccess? access,
    List<int> backoff = const [1, 2, 4, 8, 15, 30],
    DateTime Function()? now,
    AntigravityShell? runShell,
    AntigravityLiveData? data,
  }) {
    final server = AntigravityServer._(
      profile,
      connect,
      access,
      backoff,
      now ?? DateTime.now,
      runShell,
      data,
    );
    unawaited(server._connectNow());
    return server;
  }

  /// A server whose connection was just proven by a probe.
  factory AntigravityServer.adopted(
    EndpointProfile profile, {
    required HostConnection connection,
    required EndpointAssessment assessment,
    AntigravityProbe? probe,
    required AntigravityConnect connect,
    required SshAccess? access,
    List<int> backoff = const [1, 2, 4, 8, 15, 30],
    DateTime Function()? now,
    AntigravityShell? runShell,
    AntigravityLiveData? data,
  }) {
    final server = AntigravityServer._(
      profile,
      connect,
      access,
      backoff,
      now ?? DateTime.now,
      runShell,
      data,
    );
    server._adopt(connection, assessment, probe);
    return server;
  }

  final EndpointProfile profile;
  final HarnessRef harness;
  final AntigravityLiveData data;
  final AntigravityConnect _connect;
  final SshAccess? _access;
  final List<int> _backoff;
  final DateTime Function() _now;
  final AntigravityShell? _runShell;
  late final AntigravityRuns _runs;

  final _changes = StreamController<AntigravityServerPhase>.broadcast(
    sync: true,
  );
  AntigravityServerPhase _phase = AntigravityServerPhase.connecting;
  EndpointAssessment? _assessment;
  AntigravityProbe? _probe;
  HostConnection? _connection;
  Timer? _retry;
  DateTime? _retryAt;
  int _failures = 0;
  int _generation = 0;
  bool _dialing = false;
  bool _closed = false;

  AntigravityServerPhase get phase => _phase;
  Stream<AntigravityServerPhase> get changes => _changes.stream;

  /// What the last connection found.
  EndpointAssessment? get assessment => _assessment;

  /// The reduced probe answer of the live connection, when it was probed.
  AntigravityProbe? get probe => _probe;

  String? get agyPath => _probe?.agyPath;
  DateTime? get retryAt => _retryAt;
  AntigravityRuns get runs => _runs;

  /// Whether the app can open a terminal there: only SSH gives it one.
  bool get hasTerminal => _access != null;

  /// The connection now, or null.
  HostConnection? get connection =>
      _phase == AntigravityServerPhase.live ? _connection : null;

  /// The open connection, waiting for one being opened.
  Future<HostConnection> ready({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final live = connection;
    if (live != null) return live;
    const refused = AntigravityRunException('connect', null);
    if (_phase == AntigravityServerPhase.refused ||
        _phase == AntigravityServerPhase.closed) {
      throw refused;
    }
    if (_phase == AntigravityServerPhase.waiting) wake();
    if (_phase == AntigravityServerPhase.connecting) {
      final settled = Completer<void>();
      final watch = _changes.stream.listen((phase) {
        if (phase != AntigravityServerPhase.connecting &&
            !settled.isCompleted) {
          settled.complete();
        }
      });
      if (_phase != AntigravityServerPhase.connecting && !settled.isCompleted) {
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
      case AntigravityServerPhase.refused when !retryRefused && _needsUser:
        break;
      case AntigravityServerPhase.waiting || AntigravityServerPhase.refused:
        _failures = 0;
        _retry?.cancel();
        _retryAt = null;
        unawaited(_connectNow());
      case AntigravityServerPhase.live when resumed:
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
    if (_closed || _dialing || _phase == AntigravityServerPhase.closed) return;
    _dialing = true;
    _retry?.cancel();
    _retryAt = null;
    _setPhase(AntigravityServerPhase.connecting);
    HostConnection? connection;
    EndpointAssessment found;
    AntigravityProbe? probe;
    try {
      connection = await _connect(profile.endpoint, _access);
      if (_closed || _phase == AntigravityServerPhase.live) {
        await _closeConnection(connection);
        _dialing = false;
        return;
      }
      final shell = _runShell ?? SshAntigravityShell(connection);
      probe = await runAntigravityProbe(shell);
      if (_closed || _phase == AntigravityServerPhase.live) {
        await _closeConnection(connection);
        _dialing = false;
        return;
      }
      final login = probe.compatible && probe.canKeepRunning
          ? await probe.checkLogin(shell)
          : AntigravityLogin.failed;
      if (_closed || _phase == AntigravityServerPhase.live) {
        await _closeConnection(connection);
        _dialing = false;
        return;
      }
      found = antigravityAssessment(probe, login);
      if (found.canUse) {
        _dialing = false;
        _adopt(connection, found, probe);
        return;
      }
      await _closeConnection(connection);
      _dialing = false;
      if (_closed) return;
      _assessment = found;
      _setPhase(AntigravityServerPhase.refused);
      return;
    } on SshException catch (error) {
      found = antigravitySshAssessment(error);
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
        _setPhase(AntigravityServerPhase.refused);
    }
  }

  void _adopt(
    HostConnection connection,
    EndpointAssessment assessment,
    AntigravityProbe? probe,
  ) {
    if (connection is SharedSshLease) connection.promoteFromProbe();
    final previous = _connection;
    // When sharing the same pooled transport on a live server, keep the
    // existing lease, generation, and channels untouched.
    if (_phase == AntigravityServerPhase.live &&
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
    _setPhase(AntigravityServerPhase.live);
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
    _setPhase(AntigravityServerPhase.waiting);
  }

  void _setPhase(AntigravityServerPhase phase) {
    if (_phase == phase && phase != AntigravityServerPhase.waiting) return;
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
    _setPhase(AntigravityServerPhase.closed);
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

final class _PooledShell implements AntigravityShell {
  _PooledShell(this._server);
  final AntigravityServer _server;

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async => SshAntigravityShell(
    await _server.ready(),
  ).run(script, args, stdin: stdin, timeout: timeout);

  @override
  Future<AntigravityProcess> start(String script, List<String> args) async =>
      SshAntigravityShell(await _server.ready()).start(script, args);
}

/// A hold on an [AntigravityServer]; the connection outlives the last one
/// briefly, since screens hand it to each other.
final class AntigravityLease {
  AntigravityLease._(this._servers, this._entry);
  final AntigravityServers _servers;
  final _Entry _entry;
  bool _released = false;
  AntigravityServer get server => _entry.server;

  void release() {
    if (_released) return;
    _released = true;
    _servers._release(_entry);
  }
}

final class AntigravityServers {
  AntigravityServers({
    AntigravityConnect? connect,
    SshConnectionPool? pool,
    this.linger = const Duration(seconds: 20),
    this.now,
    this.backoff = const [1, 2, 4, 8, 15, 30],
    this.runShell,
    this.catalogStore,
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

  /// The servers of the running app.
  static final shared = AntigravityServers(
    catalogStore: V2MetadataStore(backend: PreferencesMetadataBackend()),
  );

  final SshConnectionPool _pool;
  final AntigravityConnect _connect;
  final Duration linger;
  final DateTime Function()? now;
  final List<int> backoff;
  final AntigravityShell? runShell;
  final V2MetadataStore? catalogStore;
  final _entries = <String, _Entry>{};
  final _recovered = <String, _Recovered>{};
  final _data = <String, AntigravityLiveData>{};

  SshConnectionPool get pool => _pool;

  static String _digest(Uri endpoint, String secret) =>
      SshPoolKey.registryDigest(endpoint, secret);

  static String _entryKey(String profileId, String digest) =>
      '$profileId:$digest';

  /// Throws a [FormatException] when the saved sign-in cannot be read.
  AntigravityLease acquire(
    EndpointProfile profile,
    EndpointCredential credential,
  ) {
    final access = SshAccess.forEndpoint(profile.endpoint, credential.secret);
    final digest = _digest(profile.endpoint, credential.secret);
    final key = _entryKey(profile.id, digest);
    final recovered = _recovered.remove(digest);
    var entry = _entries[key];
    if (entry == null) {
      final data = _data.putIfAbsent(
        profile.id,
        () => AntigravityLiveData(
          catalogStore: catalogStore,
          catalogKey: 'cw2.antigravity.catalog.${profile.id}',
        ),
      );
      final server = recovered != null
          ? AntigravityServer.adopted(
              profile,
              connection: recovered.connection,
              assessment: recovered.assessment,
              probe: recovered.probe,
              connect: _connect,
              access: access,
              backoff: backoff,
              now: now,
              runShell: runShell,
              data: data,
            )
          : AntigravityServer(
              profile,
              connect: _connect,
              access: access,
              backoff: backoff,
              now: now,
              runShell: runShell,
              data: data,
            );
      recovered?.cancel();
      entry = _entries[key] = _Entry(key, digest, server);
    } else if (recovered != null) {
      recovered.cancel();
      entry.server._adopt(
        recovered.connection,
        recovered.assessment,
        recovered.probe,
      );
    }
    entry
      ..holds += 1
      ..idle?.cancel();
    return AntigravityLease._(this, entry);
  }

  void _release(_Entry entry) {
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
      if (entry.server.phase == AntigravityServerPhase.live) {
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
    AntigravityProbe? probe,
  }) {
    final digest = _digest(EndpointProfile.validateEndpoint(endpoint), secret);
    final matches = _entries.values
        .where((entry) => entry.digest == digest)
        .toList();
    if (matches.isNotEmpty) {
      matches.first.server._adopt(connection, assessment, probe);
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
    final pending = _Recovered(connection, assessment, probe);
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

final class _Entry {
  _Entry(this.key, this.digest, this.server);
  final String key;
  final String digest;
  final AntigravityServer server;
  int holds = 0;
  Timer? idle;
}

final class _Recovered {
  _Recovered(this.connection, this.assessment, this.probe);
  final HostConnection connection;
  final EndpointAssessment assessment;
  final AntigravityProbe? probe;
  Timer? timer;

  void cancel() {
    timer?.cancel();
    timer = null;
  }
}
