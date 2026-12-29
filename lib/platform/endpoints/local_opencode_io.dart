import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'local_host_io.dart';

EndpointHttpTransport createLocalOpenCodeTransport({
  Duration headerTimeout = const Duration(seconds: 30),
  bool starts = false,
}) => LocalOpenCodeTransport(
  LocalOpenCode.shared,
  headerTimeout: headerTimeout,
  starts: starts,
);

EndpointWebSocketTransport createLocalOpenCodeWebSocketTransport() =>
    LocalOpenCodeWebSocketTransport(LocalOpenCode.shared);

/// What OpenCode writes about its running service, in the file its own clients
/// find it by. The password lives only here, in memory.
final class LocalOpenCodeRegistration {
  const LocalOpenCodeRegistration({
    required this.url,
    required this.pid,
    this.version,
    this.password,
    this.id,
  });

  /// Always this computer.
  final Uri url;
  final int pid;
  final String? version;
  final String? password;
  final String? id;

  bool same(LocalOpenCodeRegistration other) =>
      url == other.url &&
      pid == other.pid &&
      version == other.version &&
      password == other.password &&
      id == other.id;

  /// Null when [text] is no registration, or one of a service that does not
  /// answer on this computer's own addresses: its password is not for a
  /// network.
  static LocalOpenCodeRegistration? parse(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final url = switch (json['url']) {
      final String value => loopback(value),
      _ => null,
    };
    final pid = json['pid'];
    if (url == null || pid is! int || pid <= 1) return null;
    String? nonempty(Object? value) =>
        value is String && value.isNotEmpty ? value : null;
    return LocalOpenCodeRegistration(
      url: url,
      pid: pid,
      version: nonempty(json['version']),
      password: nonempty(json['password']),
      id: nonempty(json['id']),
    );
  }

  /// [address] on the loopback interface, when it is one or listens on all of
  /// them.
  static Uri? loopback(String address) {
    final uri = Uri.tryParse(address);
    if (uri == null ||
        uri.scheme != 'http' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port <= 0) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (host == '0.0.0.0') return uri.replace(host: '127.0.0.1');
    if (host == 'localhost') return uri;
    final parsed = InternetAddress.tryParse(host);
    if (parsed == null) return null;
    if (parsed.type == InternetAddressType.IPv6 &&
        parsed.rawAddress.every((byte) => byte == 0)) {
      return uri.replace(host: '::1');
    }
    return parsed.isLoopback ? uri : null;
  }
}

typedef _Found = ({
  EndpointAssessment assessment,
  LocalOpenCodeRegistration? registration,
  String? pidStart,
});

/// A verified registration together with the process start token observed when
/// it was verified, returned atomically so callers never pair a new
/// registration with a cleared token.
typedef LocalOpenCodeTarget = ({
  LocalOpenCodeRegistration registration,
  String? pidStart,
});

enum _PidState { openCode, otherOrDead, unknown }

/// The OpenCode service of this computer (#763): found as its own clients find
/// it, and started by its own command. CodeWalk never stops, replaces or
/// configures it.
final class LocalOpenCode {
  LocalOpenCode({
    this.open = openLocalHost,
    this.settle = const Duration(milliseconds: 500),
    this.pause = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final shared = LocalOpenCode();

  final Future<LocalHostConnection> Function({bool refresh}) open;

  /// Between two looks at a service that has just come up.
  final Duration settle;

  /// How long a start that failed is not tried again by itself.
  final Duration pause;
  final DateTime Function() _now;

  LocalOpenCodeRegistration? _verified;
  String? _verifiedStart;
  Future<_Found>? _starting;
  DateTime? _failedAt;

  static const _prefix =
      r'PATH="$PATH:$HOME/.opencode/bin:$HOME/.local/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin"; '
      r'scope=${CODEWALK_SCOPE-}; unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE; '
      'command -v opencode >/dev/null 2>&1 || exit 127; ';

  static const _stopped = EndpointAssessment(
    EndpointStatus.serviceUnavailable,
    detail: EndpointDetail.notStarted,
  );

  static File _file(LocalEnvironment environment) {
    final state = environment.variables['XDG_STATE_HOME'];
    return File(
      '${state == null || state.isEmpty ? '${environment.home}/.local/state' : state}'
      '/opencode/service.json',
    );
  }

  static Future<String?> _read(File file) async {
    try {
      return await file.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// The running service, once it proved to be the registered one. A service
  /// that is being started is waited for.
  Future<LocalOpenCodeRegistration?> connection() async =>
      (await verifiedConnection())?.registration;

  /// The running service and its verified process start token, returned
  /// together so a concurrent invalidation cannot split them.
  Future<LocalOpenCodeTarget?> verifiedConnection() async {
    if (_starting case final starting?) {
      final found = await starting;
      final registration = found.registration;
      return registration == null
          ? null
          : (registration: registration, pidStart: found.pidStart);
    }
    final host = await open();
    final text = await _read(_file(host.environment));
    final registration = text == null
        ? null
        : LocalOpenCodeRegistration.parse(text);
    final known = _verified;
    final knownStart = _verifiedStart;
    if (known != null &&
        registration != null &&
        known.same(registration) &&
        await _sameProcess(registration.pid, knownStart)) {
      return (registration: known, pidStart: knownStart);
    }
    final found = await _find(host);
    final kept = found.registration;
    return kept == null ? null : (registration: kept, pidStart: found.pidStart);
  }

  /// Forgets what was proved of [registration], which did not answer.
  void doubt(LocalOpenCodeRegistration registration) {
    if (identical(_verified, registration)) {
      _verified = null;
      _verifiedStart = null;
    }
  }

  /// Looks, and starts nothing.
  Future<EndpointAssessment> discover() async {
    if (_starting case final starting?) return (await starting).assessment;
    return (await _find(await open())).assessment;
  }

  /// Checks the CLI that a new connection would use, independently of any
  /// service already running another version.
  Future<EndpointAssessment> checkInstallation() async {
    final host = await open(refresh: true);
    try {
      return await _cliAssessment(host);
    } finally {
      await host.close();
    }
  }

  /// Starts the service when none runs. One start serves everyone who asks
  /// meanwhile; one that failed is tried again after [pause], or when the user
  /// [asked].
  Future<EndpointAssessment> ensure({bool asked = false}) async =>
      (await _ensure(asked: asked)).assessment;

  Future<_Found> _ensure({bool asked = false}) {
    if (_starting case final starting?) return starting;
    final failedAt = _failedAt;
    final waits =
        !asked && failedAt != null && _now().difference(failedAt) < pause;
    return _starting = _start(refresh: asked, mayStart: !waits)
        .onError((Object _, _) {
          _failedAt = _now();
          return _nothing(const EndpointAssessment(EndpointStatus.unreachable));
        })
        .whenComplete(() => _starting = null);
  }

  Future<_Found> _start({required bool refresh, required bool mayStart}) async {
    final host = await open(refresh: refresh);
    var found = await _find(host);
    // One that was just started by another client may not listen yet.
    for (var i = 0; i < 6 && _comingUp(found.assessment); i++) {
      await Future<void>.delayed(settle);
      found = await _find(host);
    }
    if (found.assessment.detail != EndpointDetail.notStarted || !mayStart) {
      return found;
    }
    _Found failed(EndpointAssessment assessment) {
      _failedAt = _now();
      return (assessment: assessment, registration: null, pidStart: null);
    }

    final disabled = await host.run(
      '${_prefix}exec opencode service get disabled',
      timeout: const Duration(seconds: 15),
    );
    if (disabled.exitCode == 0 &&
        utf8.decode(disabled.stdout, allowMalformed: true).trim() == 'true') {
      return failed(
        const EndpointAssessment(
          EndpointStatus.serviceUnavailable,
          detail: EndpointDetail.serviceDisabled,
        ),
      );
    }
    final started = await host.run(
      '${_prefix}exec \$scope opencode service start',
      timeout: const Duration(seconds: 60),
    );
    if (started.exitCode != 0) {
      return failed(
        EndpointAssessment(
          EndpointStatus.serviceFailed,
          message:
              harnessMessage(
                utf8.decode(started.stderr, allowMalformed: true),
              ) ??
              harnessMessage(utf8.decode(started.stdout, allowMalformed: true)),
        ),
      );
    }
    for (var i = 0; i < 20; i++) {
      found = await _find(host);
      if (found.registration != null) {
        _failedAt = null;
        return found;
      }
      await Future<void>.delayed(settle);
    }
    return failed(
      found.assessment.detail == EndpointDetail.notStarted
          ? const EndpointAssessment(EndpointStatus.serviceFailed)
          : found.assessment,
    );
  }

  static bool _comingUp(EndpointAssessment found) => const {
    EndpointStatus.unreachable,
    EndpointStatus.serviceStarting,
    EndpointStatus.serviceStopping,
  }.contains(found.status);

  Future<_Found> _find(LocalHostConnection host) async {
    final text = await _read(_file(host.environment));
    if (text == null) return _absent(host);
    final registration = LocalOpenCodeRegistration.parse(text);
    if (registration == null) {
      // Written by a service CodeWalk may not speak to; it is not replaced.
      final pid = _pidOf(text);
      return pid != null && await _pidState(host, pid) != _PidState.otherOrDead
          ? _nothing(const EndpointAssessment(EndpointStatus.unreachable))
          : _absent(host);
    }
    // Check the registered process is alive and OpenCode before sending the
    // service password to its port. An unknown result must neither send the
    // password nor start a replacement.
    final before = await _pidState(host, registration.pid);
    if (before == _PidState.unknown) {
      _verified = null;
      _verifiedStart = null;
      return _nothing(const EndpointAssessment(EndpointStatus.unreachable));
    }
    if (before == _PidState.otherOrDead) {
      _verified = null;
      _verifiedStart = null;
      return await _absent(host);
    }
    final pidStart = await _pidStart(registration.pid, host: host);
    if (pidStart == null) {
      _verified = null;
      _verifiedStart = null;
      return _nothing(const EndpointAssessment(EndpointStatus.unreachable));
    }
    final transport = _transportTo(registration, pidStart: pidStart);
    try {
      final probe = OpenCodeEndpointProbe(
        transport,
        deadline: const Duration(seconds: 10),
      );
      final found = await probe.detect();
      final server = probe.lastServerInfo;
      if (server != null) {
        if (server.pid == registration.pid &&
            (registration.version == null ||
                registration.version == server.version) &&
            await _sameProcess(registration.pid, pidStart, host: host)) {
          if (found.canUse) {
            final known = _verified;
            final kept = known != null && known.same(registration)
                ? known
                : registration;
            _verified = kept;
            _verifiedStart = pidStart;
            return (assessment: found, registration: kept, pidStart: pidStart);
          }
          _verified = null;
          _verifiedStart = null;
          return (assessment: found, registration: null, pidStart: null);
        }
        // Another service took the address of one that ended.
      } else if (found.status != EndpointStatus.unreachable &&
          found.status != EndpointStatus.unrecognized &&
          found.status != EndpointStatus.authenticationRequired &&
          found.status != EndpointStatus.legacyServer) {
        _verified = null;
        _verifiedStart = null;
        return _nothing(found);
      }
      _verified = null;
      _verifiedStart = null;
      if (await _pidState(host, registration.pid) != _PidState.otherOrDead) {
        // Alive or unknown: OpenCode's own start would end an unresponsive one.
        return _nothing(const EndpointAssessment(EndpointStatus.unreachable));
      }
      return await _absent(host);
    } finally {
      transport.close();
    }
  }

  static _Found _nothing(EndpointAssessment assessment) =>
      (assessment: assessment, registration: null, pidStart: null);

  /// No service runs: whether one could.
  Future<_Found> _absent(LocalHostConnection host) async {
    _verified = null;
    _verifiedStart = null;
    final found = await _cliAssessment(host);
    return _nothing(found.canUse ? _stopped : found);
  }

  Future<EndpointAssessment> _cliAssessment(LocalHostConnection host) async {
    final result = await host.run(
      '${_prefix}exec opencode --version',
      timeout: const Duration(seconds: 15),
    );
    if (result.exitCode == 127) {
      return const EndpointAssessment(EndpointStatus.harnessMissing);
    }
    final version = RegExp(r'\d+\.\d+\.\d+[0-9A-Za-z.+-]*')
        .firstMatch(utf8.decode(result.stdout, allowMalformed: true))
        ?.group(0);
    if (result.exitCode != 0 || version == null) {
      return const EndpointAssessment(EndpointStatus.unrecognized);
    }
    if (OpenCodeCompatibility.parse(version)?.major == 1) {
      return EndpointAssessment(EndpointStatus.legacyServer, version: version);
    }
    return OpenCodeCompatibility.assess(version);
  }

  static int? _pidOf(String text) {
    try {
      final json = jsonDecode(text);
      final pid = json is Map ? json['pid'] : null;
      return pid is int && pid > 1 ? pid : null;
    } on FormatException {
      return null;
    }
  }

  /// A number may belong to another program by now, as after a restart of the
  /// computer. A failed inspection returns [_PidState.unknown] so we neither
  /// send credentials nor start a replacement over a live service.
  static Future<_PidState> _pidState(LocalHostConnection host, int pid) async {
    final result = await host.run(
      'ps -o args= -p $pid',
      timeout: const Duration(seconds: 5),
    );
    if (result.exitCode == 0) {
      return utf8
              .decode(result.stdout, allowMalformed: true)
              .toLowerCase()
              .contains('opencode')
          ? _PidState.openCode
          : _PidState.otherOrDead;
    }
    if (result.exitCode == 1 &&
        result.stdout.isEmpty &&
        result.stderr.isEmpty) {
      return _PidState.otherOrDead;
    }
    return _PidState.unknown;
  }

  /// Fixed locale and time zone so login-shell and GUI-app `ps lstart` tokens
  /// always match on macOS (#249).
  static const macPidStartEnv = {'LC_ALL': 'C', 'TZ': 'UTC'};

  /// Parses `ps -o state=,lstart= -p <pid>` output into a start token, or null
  /// when unavailable, malformed, or a zombie (`Z*`).
  static String? parseMacPidStart(String output) {
    final split = RegExp(r'^(\S+)\s+(.+)$').firstMatch(output.trim());
    if (split == null || split.group(1)!.startsWith('Z')) return null;
    return split.group(2)!.trim();
  }

  /// Process start identity while the process is not a zombie: Linux reads
  /// `/proc/<pid>/stat` (field 22) without a subprocess; macOS reads
  /// `/bin/ps -o state=,lstart= -p <pid>` under [macPidStartEnv]. Null when
  /// unavailable, zombie or gone.
  static Future<String?> _pidStart(int pid, {LocalHostConnection? host}) async {
    if (pid <= 1) return null;
    if (Platform.isLinux) {
      try {
        final stat = File('/proc/$pid/stat').readAsStringSync();
        final close = stat.lastIndexOf(')');
        if (close < 0 || close + 2 >= stat.length) return null;
        final fields = stat.substring(close + 2).split(' ');
        if (fields.length <= 19 || fields[0] == 'Z') return null;
        return fields[19];
      } on FileSystemException {
        return null;
      }
    }
    try {
      final String output;
      if (host != null) {
        final result = await host.run(
          'LC_ALL=C TZ=UTC /bin/ps -o state=,lstart= -p $pid',
          timeout: const Duration(seconds: 5),
        );
        if (result.exitCode != 0) return null;
        output = utf8.decode(result.stdout, allowMalformed: true);
      } else {
        final result = await Process.run(
          '/bin/ps',
          ['-o', 'state=,lstart=', '-p', '$pid'],
          environment: macPidStartEnv,
          includeParentEnvironment: false,
        ).timeout(const Duration(seconds: 5));
        if (result.exitCode != 0) return null;
        output = '${result.stdout}';
      }
      return parseMacPidStart(output);
    } on Object {
      return null;
    }
  }

  static Future<bool> _sameProcess(
    int pid,
    String? expectedStart, {
    LocalHostConnection? host,
    Future<String?> Function(int pid)? readStart,
  }) async {
    if (expectedStart == null) return false;
    final current = readStart != null
        ? await readStart(pid)
        : await _pidStart(pid, host: host);
    return current != null && current == expectedStart;
  }

  static IoNetworkOptions loopbackOptions({
    required int pid,
    required String? pidStart,
    Future<List<InternetAddress>> Function(String host)? lookup,
    Future<String?> Function(int pid)? readStart,
  }) => IoNetworkOptions(
    findProxy: (_) => 'DIRECT',
    connectionFactory: (uri, proxyHost, proxyPort) async {
      if (proxyHost != null || proxyPort != null) {
        throw const SocketException('Proxy is forbidden for local OpenCode');
      }
      if (!await _sameProcess(pid, pidStart, readStart: readStart)) {
        throw const SocketException('Local OpenCode process changed');
      }
      if ((uri.scheme != 'http' && uri.scheme != 'ws') ||
          uri.userInfo.isNotEmpty ||
          uri.port <= 0) {
        throw const SocketException('Local OpenCode must be loopback');
      }
      final host = uri.host;
      final literal = InternetAddress.tryParse(host);
      final List<InternetAddress> addresses;
      if (literal != null) {
        if (!literal.isLoopback) {
          throw const SocketException('Local OpenCode must be loopback');
        }
        addresses = [literal];
      } else {
        final found = await (lookup ?? InternetAddress.lookup)(host);
        if (found.isEmpty || found.any((item) => !item.isLoopback)) {
          throw const SocketException(
            'Local OpenCode must resolve to loopback',
          );
        }
        addresses = found;
      }
      var cancelled = false;
      ConnectionTask<Socket>? current;
      Future<Socket> dial() async {
        SocketException? last;
        for (final address in addresses) {
          if (cancelled) throw const SocketException('Connection cancelled');
          if (!await _sameProcess(pid, pidStart, readStart: readStart)) {
            throw const SocketException('Local OpenCode process changed');
          }
          final task = await Socket.startConnect(address, uri.port);
          current = task;
          try {
            final socket = await task.socket;
            if (cancelled) {
              socket.destroy();
              throw const SocketException('Connection cancelled');
            }
            if (!await _sameProcess(pid, pidStart, readStart: readStart)) {
              socket.destroy();
              throw const SocketException('Local OpenCode process changed');
            }
            return socket;
          } on SocketException catch (error) {
            last = error;
          } finally {
            if (identical(current, task)) current = null;
          }
        }
        throw last ?? const SocketException('No loopback address answered');
      }

      return ConnectionTask.fromSocket(dial(), () {
        cancelled = true;
        current?.cancel();
      });
    },
  );

  static EndpointHttpTransport _transportTo(
    LocalOpenCodeRegistration registration, {
    Duration headerTimeout = const Duration(seconds: 30),
    String? pidStart,
  }) => IoEndpointHttpTransport(
    endpoint: registration.url,
    headers: switch (registration.password) {
      final password? => basicEndpointHeaders(
        endpoint: registration.url,
        username: 'opencode',
        secret: () => password,
      ),
      null => null,
    },
    connectionTimeout: const Duration(seconds: 5),
    headerTimeout: headerTimeout,
    networkOptions: loopbackOptions(pid: registration.pid, pidStart: pidStart),
  );

  static EndpointWebSocketTransport _webSocketTo(
    LocalOpenCodeRegistration registration, {
    String? pidStart,
  }) => IoEndpointWebSocketTransport(
    endpoint: registration.url,
    networkOptions: loopbackOptions(pid: registration.pid, pidStart: pidStart),
  );
}

/// HTTP to the OpenCode service of this computer, wherever it listens now.
///
/// Its [endpoint] is the saved one, which stays the same when the service comes
/// back at another address or with another password.
final class LocalOpenCodeTransport implements EndpointHttpTransport {
  LocalOpenCodeTransport(
    this._service, {
    this.headerTimeout = const Duration(seconds: 30),
    bool starts = false,
  }) : _mayStart = starts;

  final LocalOpenCode _service;
  final Duration headerTimeout;

  /// Only until it worked: a service the user stops meanwhile stays stopped.
  bool _mayStart;
  bool _closed = false;
  LocalOpenCodeRegistration? _registration;
  String? _pidStart;
  EndpointHttpTransport? _inner;

  @override
  Uri get endpoint => EndpointProfile.localEndpoint;

  @override
  bool get isClosed => _closed;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _inner?.close();
    _inner = null;
  }

  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    final first = await _reach(cancellation);
    try {
      return await first.$2.send(request, cancellation: cancellation);
    } on TransportException catch (error) {
      if (error.failure == TransportFailure.connection && !_closed) {
        _service.doubt(first.$1);
        // Only what changes nothing is asked again, of a service that moved.
        if (request.method == 'GET' && !(cancellation?.isCancelled ?? false)) {
          final second = await _reach(cancellation);
          if (!first.$1.same(second.$1)) {
            return second.$2.send(request, cancellation: cancellation);
          }
        }
      }
      rethrow;
    }
  }

  Future<(LocalOpenCodeRegistration, EndpointHttpTransport)> _reach(
    RequestCancellation? cancellation,
  ) async {
    void check() {
      if (_closed) throw const TransportException(TransportFailure.closed);
      if (cancellation?.isCancelled ?? false) {
        throw const TransportException(TransportFailure.cancelled);
      }
    }

    check();
    final gone = Completer<Never>()..future.ignore();
    final listener = cancellation?.onCancel.listen((_) {
      if (!gone.isCompleted) {
        gone.completeError(
          const TransportException(TransportFailure.cancelled),
        );
      }
    });
    final LocalOpenCodeTarget? found;
    try {
      found = await Future.any([_connection(), gone.future]);
    } on TransportException {
      rethrow;
    } on Object {
      throw const TransportException(TransportFailure.connection);
    } finally {
      unawaited(listener?.cancel());
    }
    check();
    if (found == null) {
      throw const TransportException(TransportFailure.connection);
    }
    _mayStart = false;
    final registration = found.registration;
    final pidStart = found.pidStart;
    final inner = _inner;
    if (inner != null &&
        _registration!.same(registration) &&
        _pidStart == pidStart) {
      return (registration, inner);
    }
    inner?.close();
    _registration = registration;
    _pidStart = pidStart;
    return (
      registration,
      _inner = LocalOpenCode._transportTo(
        registration,
        headerTimeout: headerTimeout,
        pidStart: pidStart,
      ),
    );
  }

  Future<LocalOpenCodeTarget?> _connection() async {
    final found = await _service.verifiedConnection();
    if (found != null || !_mayStart) return found;
    final started = await _service._ensure();
    final registration = started.registration;
    return registration == null
        ? null
        : (registration: registration, pidStart: started.pidStart);
  }
}

/// The terminals of the OpenCode service of this computer.
final class LocalOpenCodeWebSocketTransport
    implements EndpointWebSocketTransport {
  LocalOpenCodeWebSocketTransport(this._service);

  final LocalOpenCode _service;
  LocalOpenCodeRegistration? _registration;
  String? _pidStart;
  EndpointWebSocketTransport? _inner;
  bool _closed = false;

  @override
  Uri get endpoint => EndpointProfile.localEndpoint;

  @override
  bool get isClosed => _closed;

  @override
  Future<EndpointWebSocket> connect(
    String path, {
    Map<String, String> headers = const {},
    RequestCancellation? cancellation,
  }) async {
    final LocalOpenCodeTarget? found;
    try {
      found = await _service.verifiedConnection();
    } on Object {
      throw const TransportException(TransportFailure.connection);
    }
    if (_closed) throw const TransportException(TransportFailure.closed);
    if (found == null) {
      throw const TransportException(TransportFailure.connection);
    }
    final registration = found.registration;
    final pidStart = found.pidStart;
    if (_inner == null ||
        _registration!.url != registration.url ||
        _registration!.pid != registration.pid ||
        _pidStart != pidStart) {
      _inner?.close();
      _registration = registration;
      _pidStart = pidStart;
      _inner = LocalOpenCode._webSocketTo(registration, pidStart: pidStart);
    }
    return _inner!.connect(path, headers: headers, cancellation: cancellation);
  }

  @override
  void close() {
    _closed = true;
    _inner?.close();
  }
}
