import 'package:codewalk_net/codewalk_net.dart';
import 'package:pub_semver/pub_semver.dart';

import 'json_reads.dart';
import 'json_writes.dart';
import 'server_info.dart';
import 'session_reader.dart';
import 'version_policy.dart';

/// Whether the endpoint can notify this phone (#688).
enum OpenCodePushSupport {
  offered,

  /// Too old, or without the experimental route.
  missing,
  unauthorized,

  /// It could not be asked: nothing is known.
  unknown,
}

enum OpenCodePushOutcome { done, refused, unknown }

/// The experimental push routes of one endpoint. The transport is borrowed.
final class OpenCodePushClient {
  OpenCodePushClient(
    this.transport, {
    this.deadline = const Duration(seconds: 20),
  });

  /// The first release that takes any https relay, not only OpenCode's own.
  static final minimum = Version(2, 4, 5);

  final EndpointHttpTransport transport;
  final Duration deadline;

  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: 1024 * 1024,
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

  static const _path = ['api', 'experimental', 'push'];

  static bool offeredBy(String version) {
    final parsed = OpenCodeCompatibility.parse(version);
    return parsed != null && parsed >= minimum;
  }

  /// Which phones the endpoint notifies and whether it paused them, by reading
  /// alone.
  Future<
    ({
      OpenCodePushSupport support,
      Set<String> devices,
      Set<String> paused,
      bool allPaused,
    })
  >
  read() async {
    ({
      OpenCodePushSupport support,
      Set<String> devices,
      Set<String> paused,
      bool allPaused,
    })
    only(OpenCodePushSupport support) => (
      support: support,
      devices: const {},
      paused: const {},
      allPaused: false,
    );
    try {
      _checkOpen();
      final version = await _reads.read(
        'api/info',
        (value) =>
            OpenCodeServerInfo.tryParse(value)?.version ??
            (throw const FormatException('Malformed server information.')),
        null,
      );
      if (!offeredBy(version)) return only(OpenCodePushSupport.missing);
      return await _reads.read(_path.join('/'), (value) {
        if (value case {
          'data': {
            'settings': {'paused': final bool all},
            'devices': final List<Object?> rows,
          },
        }) {
          final devices = <String>{};
          final paused = <String>{};
          for (final row in rows) {
            if (row case {'id': final String id}) {
              devices.add(id);
              if (all || row['paused'] == true) paused.add(id);
            }
          }
          return (
            support: OpenCodePushSupport.offered,
            devices: devices,
            paused: paused,
            allPaused: all,
          );
        }
        throw const FormatException('Malformed push settings.');
      }, null);
    } on OpenCodeSessionReadException catch (error) {
      return only(switch (error.failure) {
        OpenCodeSessionReadFailure.authenticationRequired =>
          OpenCodePushSupport.unauthorized,
        OpenCodeSessionReadFailure.notFound => OpenCodePushSupport.missing,
        _ => OpenCodePushSupport.unknown,
      });
    }
  }

  /// Registers or renews the phone [id]: the endpoint then posts to [url]
  /// until [until]. With [attentionOnly] it sends no ends of turns. Returns
  /// the endpoint's key once it is done.
  Future<({OpenCodePushOutcome outcome, String? serverKey})> register({
    required String id,
    required Uri url,
    required String publicKey,
    required DateTime until,
    required String name,
    required bool attentionOnly,
  }) async {
    final answer = await _writes.send(
      method: 'PUT',
      path: [..._path, 'device', id],
      body: {
        'callbackURL': url.toString(),
        'expiresAt': until.millisecondsSinceEpoch,
        'publicKey': publicKey,
        'platform': 'android',
        'name': name,
        'settings': {'default': attentionOnly ? 'attention' : 'all'},
      },
      expected: 200,
      deadline: deadline,
    );
    final key = switch (answer.json) {
      {'data': {'publicKey': final String key}} => key,
      _ => null,
    };
    return (
      outcome: _outcome(answer, done: key != null),
      serverKey: answer.state == OpenCodeWriteState.accepted ? key : null,
    );
  }

  /// Stops the notifications to the phone [id].
  Future<OpenCodePushOutcome> remove(String id) async => _outcome(
    await _writes.send(
      method: 'DELETE',
      path: [..._path, 'device', id],
      expected: 204,
      deadline: deadline,
    ),
  );

  static OpenCodePushOutcome _outcome(
    OpenCodeWriteAnswer answer, {
    bool done = true,
  }) => switch (answer.state) {
    OpenCodeWriteState.accepted when done => OpenCodePushOutcome.done,
    OpenCodeWriteState.refused => OpenCodePushOutcome.refused,
    _ => OpenCodePushOutcome.unknown,
  };
}
