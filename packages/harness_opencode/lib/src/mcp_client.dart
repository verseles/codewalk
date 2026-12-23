import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'json_writes.dart';
import 'session_reader.dart';
import 'shell_projection.dart' show openCodeBoundedText;

/// The MCP servers of a location: their state, connecting them, and signing
/// in and out of them (#698, ADR-078). Whoever signs in, the server keeps the
/// token; `GET /api/credential`, which answers with secrets, is never read.
/// The transport is borrowed.
final class OpenCodeMcpClient {
  OpenCodeMcpClient(
    this.transport, {
    this.deadline = const Duration(seconds: 20),
    this.slowDeadline = const Duration(seconds: 60),
    this.maxBodyBytes = 1024 * 1024,
    // It names every provider and its sign-in methods.
    this.maxIntegrationBytes = 4 * 1024 * 1024,
    this.maxEntries = 5000,
  });

  final EndpointHttpTransport transport;
  final Duration deadline;

  /// For what waits for another party: a server that starts, 30 s by default,
  /// or the service one signs in to.
  final Duration slowDeadline;
  final int maxBodyBytes;
  final int maxIntegrationBytes;
  final int maxEntries;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  late final _writes = OpenCodeJsonWrites(transport);
  bool _disposed = false;

  void _checkOpen() {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  /// The MCP servers of [directory], in the server's order.
  Future<List<McpServer>> list({required String directory}) async =>
      (await _load(directory)).servers;

  Future<
    ({List<McpServer> servers, Map<String, ({String id, String method})> ways})
  >
  _load(String directory) async {
    _checkOpen();
    final [servers, integrations] = await Future.wait([
      _rows('api/mcp', directory, maxBodyBytes),
      _rows('api/integration', directory, maxIntegrationBytes),
    ]);
    final known = <String, Map<String, Object?>>{
      for (final row in integrations)
        if (row['id'] case final String id) id: row,
    };
    final holders = <String, List<String>>{};
    for (final MapEntry(key: id, value: row) in known.entries) {
      final name = row['name'];
      for (final account in _accounts(row)) {
        (holders[account.id] ??= []).add(
          redactApprovalText(name is String && name.isNotEmpty ? name : id),
        );
      }
    }
    final ways = <String, ({String id, String method})>{};
    final result = <McpServer>[];
    for (final row in servers) {
      final name = row['name'];
      if (name is! String || name.isEmpty) {
        throw const FormatException('Malformed MCP server.');
      }
      final id = row['integrationID'];
      // A provider's integration is never taken for an MCP server's.
      final integration = switch (known[id]) {
        final row? when _isMcp(row) => row,
        _ => null,
      };
      final (support, method) = _signIn(integration);
      if (method != null) ways[name] = (id: id as String, method: method);
      result.add(
        _server(name, row, support, [
          if (integration != null)
            for (final account in _accounts(integration))
              McpAccount(
                id: account.id,
                sharedWith: _others(
                  holders[account.id]!,
                  integration['name'],
                  account.identity,
                ),
              ),
        ]),
      );
    }
    return (servers: result, ways: ways);
  }

  Future<List<Map<String, Object?>>> _rows(
    String path,
    String directory,
    int maxBytes,
  ) => _reads.read(
    Uri(path: path, queryParameters: _query(directory)).toString(),
    (value) {
      if (value case {
        'location': {'directory': final Object? answered},
        'data': final List<Object?> rows,
      } when answered == directory && rows.length <= maxEntries) {
        return [
          for (final row in rows)
            if (row is Map<String, Object?>)
              row
            else
              throw const FormatException('Malformed row.'),
        ];
      }
      throw const FormatException('Malformed answer, or of another location.');
    },
    null,
    maxBytes: maxBytes,
  );

  static Map<String, String> _query(String directory) => {
    'location[directory]': directory,
  };

  static bool _isMcp(Map<String, Object?> integration) =>
      switch (integration['metadata']) {
        {'source': 'mcp'} => true,
        _ => false,
      };

  static Iterable<({String id, String? identity})> _accounts(
    Map<String, Object?> integration,
  ) sync* {
    final connections = integration['connections'];
    if (connections is! List) return;
    for (final connection in connections) {
      if (connection case {
        'type': 'credential',
        'id': final String id,
      } when id.isNotEmpty) {
        yield (
          id: id,
          identity: switch (connection['experimental']) {
            {'identity': final String identity} => identity,
            _ => null,
          },
        );
      }
    }
  }

  /// The other [holders] of a sign-in, or the identity it belongs to when no
  /// other is listed.
  static List<String> _others(
    List<String> holders,
    Object? own,
    String? identity,
  ) {
    final others = [...holders]
      ..remove(own is String ? redactApprovalText(own) : null);
    return others.isEmpty && identity != null
        ? [redactApprovalText(identity)]
        : others;
  }

  /// How [integration] signs in, with the browser method to use. A method
  /// with a form, a command or a key needs the computer, and so does the one
  /// of a shared identity, which would replace its account everywhere.
  static (McpSignInSupport, String?) _signIn(
    Map<String, Object?>? integration,
  ) {
    final methods = integration?['methods'];
    if (methods is! List || methods.isEmpty) {
      return (McpSignInSupport.none, null);
    }
    for (final method in methods) {
      if (method case {'type': 'oauth', 'id': final String id}) {
        final form = method['form'];
        if (!id.startsWith('identity:') &&
            (form == null || form is List && form.isEmpty)) {
          return (McpSignInSupport.browser, id);
        }
      }
    }
    return (McpSignInSupport.elsewhere, null);
  }

  static McpServer _server(
    String name,
    Map<String, Object?> row,
    McpSignInSupport signIn,
    List<McpAccount> accounts,
  ) {
    final status = switch (row['status']) {
      final Map<String, Object?> status => status,
      _ => const <String, Object?>{},
    };
    final native = status['status'];
    final error = status['error'];
    final title = row['title'];
    return McpServer(
      name: name,
      title: title is String && title.trim().isNotEmpty
          ? redactApprovalText(title)
          : null,
      status: switch (native) {
        'connected' => const OpenValue.known(McpServerStatus.connected),
        'pending' => const OpenValue.known(McpServerStatus.starting),
        'disabled' => const OpenValue.known(McpServerStatus.disabled),
        'failed' => const OpenValue.known(McpServerStatus.failed),
        'needs_auth' => const OpenValue.known(McpServerStatus.needsSignIn),
        final String other when other.isNotEmpty => OpenValue.unknown(other),
        _ => OpenValue.unknown('?'),
      },
      problem: error is String && error.trim().isNotEmpty
          ? openCodeProblemText(error, 2000)
          : null,
      signIn: signIn,
      accounts: accounts,
    );
  }

  /// Connects or disconnects one server, until OpenCode restarts. Its state is
  /// read right before: connecting one that another device just connected
  /// would restart it, so then nothing is sent.
  Future<OpenCodeWriteAnswer> setConnected(
    String name, {
    required String directory,
    required bool connected,
  }) async {
    final Object? now;
    try {
      final rows = await _rows('api/mcp', directory, maxBodyBytes);
      now = switch (rows.where((row) => row['name'] == name).firstOrNull) {
        {'status': {'status': final Object? status}} => status,
        _ => null,
      };
    } on OpenCodeSessionReadException {
      return const OpenCodeWriteAnswer(OpenCodeWriteState.notSent);
    }
    if (connected
        ? now == 'connected' || now == 'pending'
        : now == 'disabled') {
      return const OpenCodeWriteAnswer(OpenCodeWriteState.accepted);
    }
    return _writes.send(
      method: 'POST',
      path: [
        'api',
        'experimental',
        'mcp',
        name,
        connected ? 'connect' : 'disconnect',
      ],
      query: _query(directory),
      expected: 204,
      deadline: slowDeadline,
    );
  }

  /// Removes the sign-ins of [ids] one by one, and no other; stops at the
  /// first that is not accepted.
  Future<OpenCodeWriteAnswer> signOut(Iterable<String> ids) async {
    var answer = const OpenCodeWriteAnswer(OpenCodeWriteState.notSent);
    for (final id in ids) {
      answer = await _writes.send(
        method: 'DELETE',
        path: ['api', 'credential', id],
        expected: 204,
        deadline: deadline,
      );
      if (answer.state != OpenCodeWriteState.accepted) break;
    }
    return answer;
  }

  /// Begins a sign-in in a browser. The attempt is null unless the server
  /// accepted one this app can finish; any other it began is cancelled, also
  /// when [wanted] says no by the time the answer comes, since an attempt
  /// left alone may hold its callback port for 10 minutes.
  Future<({OpenCodeWriteAnswer answer, McpSignInAttempt? attempt})> startSignIn(
    String name, {
    required String directory,
    required bool Function() wanted,
  }) async {
    final ({String id, String method})? way;
    try {
      way = (await _load(directory)).ways[name];
    } on OpenCodeSessionReadException {
      return (
        answer: const OpenCodeWriteAnswer(OpenCodeWriteState.notSent),
        attempt: null,
      );
    }
    if (way == null || !wanted()) {
      return (
        answer: const OpenCodeWriteAnswer(OpenCodeWriteState.notSent),
        attempt: null,
      );
    }
    final answer = await _writes.send(
      method: 'POST',
      path: ['api', 'integration', way.id, 'connect', 'oauth'],
      query: _query(directory),
      body: {'methodID': way.method},
      expected: 200,
      deadline: slowDeadline,
    );
    if (answer.state != OpenCodeWriteState.accepted) {
      return (answer: answer, attempt: null);
    }
    final data = switch (answer.json) {
      {'data': final Map<String, Object?> data} => data,
      _ => const <String, Object?>{},
    };
    final id = data['attemptID'];
    if (id is! String || id.isEmpty) {
      return (
        answer: OpenCodeWriteAnswer(
          OpenCodeWriteState.uncertain,
          status: answer.status,
        ),
        attempt: null,
      );
    }
    final attempt = _attempt(id, way.id, data);
    if (attempt == null || !wanted()) {
      await _cancel(way.id, id, directory);
      return (
        answer: OpenCodeWriteAnswer(
          OpenCodeWriteState.refused,
          status: answer.status,
        ),
        attempt: null,
      );
    }
    return (
      // Without the body, whose address identifies the sign-in.
      answer: OpenCodeWriteAnswer(answer.state, status: answer.status),
      attempt: attempt,
    );
  }

  static const _loopback = {'localhost', '127.0.0.1', '::1'};

  static McpSignInAttempt? _attempt(
    String id,
    String service,
    Map<String, Object?> data,
  ) {
    final url = data['url'];
    final address = url is String ? Uri.tryParse(url) : null;
    if (data['mode'] != 'auto' ||
        address == null ||
        address.host.isEmpty ||
        address.scheme != 'https' &&
            !(address.scheme == 'http' && _loopback.contains(address.host))) {
      return null;
    }
    final lifetime = switch (data['time']) {
      {'created': final num created, 'expires': final num expires}
          when expires > created =>
        Duration(milliseconds: (expires - created).round()),
      _ => const Duration(minutes: 10),
    };
    final notice = data['notice'];
    return McpSignInAttempt(
      id: id,
      service: service,
      authorization: address,
      lifetime: lifetime,
      takesReturnAddress: data['paste'] == true,
      notice: notice is String && notice.trim().isNotEmpty
          ? openCodeBoundedText(redactCredentialText(notice), 2000).text.trim()
          : null,
    );
  }

  static List<String> _path(String service, String id, [String? action]) => [
    'api',
    'integration',
    service,
    'connect',
    'oauth',
    id,
    ?action,
  ];

  /// How [attempt] goes. The server keeps a finished one for a minute only.
  /// Its words for a failure are left behind: they may repeat the code.
  Future<McpSignInState> signInState(
    McpSignInAttempt attempt, {
    required String directory,
  }) async {
    _checkOpen();
    try {
      return await _reads.read(
        Uri(
          pathSegments: _path(attempt.service, attempt.id),
          queryParameters: _query(directory),
        ).toString(),
        (value) => switch (value) {
          {'data': {'status': 'pending'}} => McpSignInState.pending,
          {'data': {'status': 'complete'}} => McpSignInState.complete,
          {'data': {'status': 'failed'}} => McpSignInState.failed,
          {'data': {'status': 'expired'}} => McpSignInState.expired,
          _ => throw const FormatException('Malformed sign-in state.'),
        },
        null,
      );
    } on OpenCodeSessionReadException catch (error) {
      if (error.failure != OpenCodeSessionReadFailure.notFound) rethrow;
      return McpSignInState.gone;
    }
  }

  /// Hands [address], where the browser ended, to the server once. The answer
  /// carries no words of the server, which may repeat the code, and accepted
  /// only means that the server took it: [signInState] tells the rest.
  Future<OpenCodeWriteAnswer> finishSignIn(
    McpSignInAttempt attempt, {
    required String directory,
    required String address,
  }) async {
    final answer = await _writes.send(
      method: 'POST',
      path: _path(attempt.service, attempt.id, 'complete'),
      query: _query(directory),
      body: {'code': address.trim()},
      expected: 204,
      deadline: slowDeadline,
    );
    return OpenCodeWriteAnswer(answer.state, status: answer.status);
  }

  /// Ends [attempt] on the server, a token exchange in progress included.
  Future<OpenCodeWriteAnswer> cancelSignIn(
    McpSignInAttempt attempt, {
    required String directory,
  }) => _cancel(attempt.service, attempt.id, directory);

  Future<OpenCodeWriteAnswer> _cancel(
    String service,
    String id,
    String directory,
  ) => _writes.send(
    method: 'DELETE',
    path: _path(service, id),
    query: _query(directory),
    expected: 204,
    deadline: deadline,
  );
}
