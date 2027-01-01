import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../endpoints/local_host_io.dart';
import 'windows_codex.dart';

/// One saved Codex server in use: its connection and the threads followed on
/// it, shared by the list, the conversations and every other reader.
final class CodexServer {
  CodexServer(
    this.profile,
    this.link, {
    required this.previousAccess,
    required this.owedAccess,
    DateTime Function()? now,
  }) : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    sessions = CodexSessions(link: link, harness: harness, now: now);
  }

  final EndpointProfile profile;
  final HarnessRef harness;
  final CodexLink link;
  late final CodexSessions sessions;

  /// The access of each thread lifted here, from before.
  final Map<SessionRef, Json> previousAccess;

  /// The threads whose switch was turned off here before they could be
  /// restricted.
  final Set<SessionRef> owedAccess;

  SessionRef ref(String id) => SessionRef(harness.host, harness.harness, id);

  Future<List<Json>>? _models;

  /// The models the account offers, read once per connection.
  Future<List<Json>> models() {
    final generation = link.generation;
    if (_models case final known? when _modelsOf == generation) return known;
    _modelsOf = generation;
    final reading = _readModels();
    _models = reading;
    reading
        .then<void>(
          (_) {},
          onError: (Object _) {
            if (identical(_models, reading)) _models = null;
          },
        )
        .ignore();
    return reading;
  }

  int _modelsOf = -1;

  Future<bool>? _unrestricted;
  int _requirementsOf = -1;

  Future<bool> unrestrictedAllowed() {
    final generation = link.generation;
    if (_unrestricted case final known? when _requirementsOf == generation) {
      return known;
    }
    _requirementsOf = generation;
    late final Future<bool> reading;
    return _unrestricted = reading = _readUnrestrictedRequirements()
        .onError<CodexCallException>((error, _) {
          // Fail open so the server still enforces its own requirements, but
          // only a successful read or an unsupported method is remembered
          // for this connection.
          if (error.failure != CodexCallFailure.unsupported &&
              identical(_unrestricted, reading)) {
            _unrestricted = null;
          }
          return true;
        });
  }

  Future<bool> _readUnrestrictedRequirements() async {
    final answer = await link.call('configRequirements/read', const {});
    final requirements = jsonObject(answer['requirements']);
    bool allows(String key, String value) => switch (requirements?[key]) {
      final List<Object?> allowed => allowed.contains(value),
      _ => true,
    };
    return allows('allowedApprovalPolicies', 'never') &&
        allows('allowedSandboxModes', 'danger-full-access');
  }

  Future<Json> config(String directory) async {
    try {
      final answer = await link.call('config/read', {'cwd': directory});
      return jsonObject(answer['config']) ?? const {};
    } on CodexCallException {
      return const {};
    }
  }

  /// Makes [call], of [method], on [turn]. Codex tells of a turn a moment
  /// before it can be steered or stopped, and refuses until then; a refusal
  /// did nothing, so it is asked again while that turn runs.
  Future<Json> callOnTurn(
    SessionRef session,
    String turn,
    String method,
    Future<Json> Function() call,
  ) async {
    for (var tries = 1; ; tries++) {
      try {
        return await call();
      } on CodexCallException catch (error) {
        if (error.failure != CodexCallFailure.refused ||
            tries == 10 ||
            sessions.runningTurn(session) != turn) {
          rethrow;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (sessions.runningTurn(session) != turn) {
        throw CodexCallException(CodexCallFailure.refused, method);
      }
    }
  }

  Future<List<Json>>? _modes;
  int _modesOf = -1;
  bool? _plans;

  /// Whether this Codex has a Plan mode; null until [modes] was answered with
  /// a list that tells.
  bool? get offersPlan => _modesOf == link.generation ? _plans : null;

  /// Its collaboration modes; empty on a Codex without them. A list with a row
  /// that is no mode known here says nothing about Plan, and is read again.
  Future<List<Json>> modes() {
    if (_modes case final known? when _modesOf == link.generation) return known;
    _modesOf = link.generation;
    _plans = null;
    late final Future<List<Json>> reading;
    void learn(bool? plans) {
      // A newer read, as after a reconnect, tells for itself.
      if (!identical(_modes, reading)) return;
      _plans = plans;
      if (plans == null) _modes = null;
    }

    return _modes = reading = link
        .call('collaborationMode/list', const {})
        .then((answer) {
          final rows = answer['data'];
          final modes = jsonObjects(rows).where(_isMode).toList();
          final whole = rows is List<Object?> && rows.length == modes.length;
          learn(whole ? modes.any((mode) => mode['mode'] == 'plan') : null);
          return modes;
        })
        .onError<CodexCallException>((error, _) {
          // Only a Codex without them is remembered as such.
          learn(error.failure == CodexCallFailure.unsupported ? false : null);
          return const [];
        });
  }

  static bool _isMode(Json row) =>
      jsonText(row['name']) != null &&
      const {'default', 'plan'}.contains(row['mode']);

  Future<List<Json>> _readModels() async {
    final all = <Json>[];
    String? cursor;
    for (var page = 0; page < 10; page++) {
      final answer = await link.call('model/list', {
        'limit': 100,
        'cursor': ?cursor,
      });
      all.addAll(jsonObjects(answer['data']));
      cursor = jsonText(answer['nextCursor']);
      if (cursor == null) break;
    }
    return all;
  }

  Future<void> _close() async {
    await sessions.close();
    await link.close();
  }
}

/// A hold on a [CodexServer]; the connection outlives the last one briefly,
/// since screens hand it to each other.
final class CodexLease {
  CodexLease._(this._servers, this._entry);
  final CodexServers _servers;
  final _Entry _entry;
  bool _released = false;
  CodexServer get server => _entry.server;

  void release() {
    if (_released) return;
    _released = true;
    _servers._release(_entry);
  }
}

/// Codex on this computer, whose daemon starts if it does not run.
Future<CodexSsh> openLocalCodex() async => switch (WindowsCodex.here()) {
  final windows? => CodexSsh.on(windows),
  null => CodexSsh.fromConnection(
    await openLocalHost(),
    startCommand: CodexSsh.localDaemonStart,
  ),
};

typedef CodexConnect = CodexLink Function(Uri endpoint, SshAccess? access);

final class CodexServers {
  CodexServers({
    CodexConnect? connect,
    SshConnectionPool? pool,
    this.linger = const Duration(seconds: 20),
    this.now,
  }) : _pool = pool ?? SshConnectionPool.shared,
       _connect =
           connect ??
           ((endpoint, access) => access == null
               ? CodexLink.over(openLocalCodex, clientVersion: '2')
               : CodexLink.ssh(
                   endpoint,
                   access,
                   clientVersion: '2',
                   open:
                       ({
                         required host,
                         required port,
                         required login,
                         required timeout,
                       }) => (pool ?? SshConnectionPool.shared).connect(
                         host: host,
                         port: port,
                         login: login,
                         timeout: timeout,
                       ),
                 ));

  /// The servers of the running app.
  static final shared = CodexServers();

  final SshConnectionPool _pool;
  final CodexConnect _connect;
  final Duration linger;
  final DateTime Function()? now;
  final _entries = <String, _Entry>{};
  // The last lease can close and the connection can expire during an app run.
  final _previousAccess = <(String, Uri), Map<SessionRef, Json>>{};
  final _owedAccess = <(String, Uri), Set<SessionRef>>{};

  static String _digest(Uri endpoint, String secret) =>
      SshPoolKey.registryDigest(endpoint, secret);

  static String _entryKey(String profileId, String digest) =>
      '$profileId:$digest';

  /// Throws a [FormatException] when the saved sign-in cannot be read.
  CodexLease acquire(EndpointProfile profile, EndpointCredential credential) {
    final access = SshAccess.forEndpoint(profile.endpoint, credential.secret);
    final digest = _digest(profile.endpoint, credential.secret);
    final key = _entryKey(profile.id, digest);
    var entry = _entries[key];
    entry ??= _entries[key] = _Entry(
      key,
      digest,
      CodexServer(
        profile,
        _connect(profile.endpoint, access),
        previousAccess: _previousAccess.putIfAbsent((
          profile.id,
          profile.endpoint,
        ), () => {}),
        owedAccess: _owedAccess.putIfAbsent((
          profile.id,
          profile.endpoint,
        ), () => {}),
        now: now,
      ),
    );
    entry
      ..holds += 1
      ..idle?.cancel();
    return CodexLease._(this, entry);
  }

  SshConnectionPool get pool => _pool;

  void _release(_Entry entry) {
    if (--entry.holds > 0) return;
    entry.idle = Timer(linger, () {
      if (entry.holds > 0) return;
      if (identical(_entries[entry.key], entry)) _entries.remove(entry.key);
      unawaited(entry.server._close());
    });
  }

  /// What the open connection already tells of this address, so checking it
  /// signs in to nothing. A lost or refused one tells nothing of now.
  EndpointAssessment? known(Uri endpoint, String secret) {
    final digest = _digest(EndpointProfile.validateEndpoint(endpoint), secret);
    for (final entry in _entries.values) {
      if (entry.digest != digest) continue;
      final link = entry.server.link;
      if (link.phase == CodexLinkPhase.live) return link.assessment;
    }
    return null;
  }

  /// A check just reached this address: what waits or gave up tries now.
  void recovered(Uri endpoint, String secret) {
    final digest = _digest(EndpointProfile.validateEndpoint(endpoint), secret);
    for (final entry in _entries.values) {
      if (entry.digest == digest) {
        entry.server.link.wake(retryRefused: true);
      }
    }
  }

  void wake({bool resumed = false}) {
    for (final entry in _entries.values.toList()) {
      entry.server.link.wake(resumed: resumed);
    }
  }
}

final class _Entry {
  _Entry(this.key, this.digest, this.server);
  final String key;
  final String digest;
  final CodexServer server;
  int holds = 0;
  Timer? idle;
}
