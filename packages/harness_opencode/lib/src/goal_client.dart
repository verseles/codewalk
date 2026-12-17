import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'goal_projection.dart';
import 'session_projection.dart';

/// Why a goal could not be read: [unsupported] is a server without the goal
/// plugin, [failed] anything else, which proves nothing.
enum OpenCodeGoalReadFailure { unsupported, failed }

final class OpenCodeGoalReadException implements Exception {
  const OpenCodeGoalReadException(this.failure);
  final OpenCodeGoalReadFailure failure;
}

/// Reads a session's goal with the plugin RPC
/// `POST /api/rpc/opencode.goal/get` (`{input: {sessionID}}` ->
/// `{output: Goal.State | null}`). A server without the plugin answers 400
/// `rpc.unavailable` or `rpc.method_not_found`, an older one 404.
final class OpenCodeGoalClient {
  OpenCodeGoalClient(
    this.transport, {
    this.deadline = const Duration(seconds: 10),
    this.maxBytes = 256 * 1024,
  });

  final EndpointHttpTransport transport;
  final Duration deadline;
  final int maxBytes;

  Future<GoalObservation> read(
    SessionRef session, {
    String? directory,
    RequestCancellation? cancellation,
  }) async {
    const failed = OpenCodeGoalReadException(OpenCodeGoalReadFailure.failed);
    if (cancellation?.isCancelled ?? false) throw failed;
    final local = RequestCancellation();
    final parent = cancellation?.onCancel.listen((_) => local.cancel());
    TransportResponse? response;
    var timedOut = false;
    try {
      return await () async {
        final current = response = await transport.send(
          TransportRequest(
            method: 'POST',
            path: Uri(
              pathSegments: const ['api', 'rpc', openCodeGoalRpc, 'get'],
              queryParameters: directory == null
                  ? null
                  : {'location[directory]': directory},
            ).toString(),
            headers: const {
              'accept': 'application/json',
              'content-type': 'application/json',
            },
            body: utf8.encode(
              jsonEncode({
                'input': {'sessionID': openCodeSessionId(session.nativeId)},
              }),
            ),
          ),
          cancellation: local,
        );
        if (timedOut) {
          current.cancel();
          throw failed;
        }
        if (current.statusCode == 404) {
          throw const OpenCodeGoalReadException(
            OpenCodeGoalReadFailure.unsupported,
          );
        }
        if (current.statusCode != 200 && current.statusCode != 400) {
          throw failed;
        }
        final json = jsonDecode(
          utf8.decode(
            await current.readBytes(
              maxBytes: maxBytes,
              inactivityTimeout: deadline,
            ),
          ),
        );
        if (json is! Map<String, Object?>) throw failed;
        if (current.statusCode == 400) {
          throw OpenCodeGoalReadException(switch (json['type']) {
            'rpc.unavailable' ||
            'rpc.method_not_found' => OpenCodeGoalReadFailure.unsupported,
            _ => OpenCodeGoalReadFailure.failed,
          });
        }
        if (!json.containsKey('output')) throw failed;
        final goal = json['output'];
        return GoalObservation(goal == null ? null : openCodeGoal(goal));
      }().timeout(deadline);
    } on OpenCodeGoalReadException {
      rethrow;
    } on TimeoutException {
      timedOut = true;
      local.cancel();
      throw failed;
    } on Exception {
      throw failed;
    } finally {
      response?.cancel();
      await parent?.cancel();
    }
  }
}

/// One read of [ref]'s goal as the event that applies it at [position], taken
/// when the read starts. Null when it failed; a server without goals reports
/// no observation.
Future<GoalChanged?> readOpenCodeGoal(
  EndpointHttpTransport transport,
  SessionRef ref, {
  required String? directory,
  required String sourceVersion,
  required StreamPosition position,
  required DateTime Function() now,
  RequestCancellation? cancellation,
}) async {
  GoalObservation? observation;
  try {
    observation = await OpenCodeGoalClient(
      transport,
    ).read(ref, directory: directory, cancellation: cancellation);
  } on OpenCodeGoalReadException catch (error) {
    if (error.failure != OpenCodeGoalReadFailure.unsupported) return null;
  }
  return openCodeGoalChangedEvent(
    observation,
    ref,
    sourceVersion: sourceVersion,
    position: position,
    receivedAt: now(),
  );
}
