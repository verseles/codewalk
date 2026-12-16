import 'package:codewalk_net/codewalk_net.dart';

import 'fixed_shell_client.dart';

/// Reads account rate limits from Codex on the OpenCode server.
///
/// The fixed command runs outside any session, starts no turn, and keeps
/// authentication on the server.
final class OpenCodeCodexUsageClient {
  OpenCodeCodexUsageClient(
    EndpointHttpTransport transport, {
    Duration deadline = OpenCodeFixedShellClient.defaultDeadline,
    Duration poll = OpenCodeFixedShellClient.defaultPoll,
    int maxOutputBytes = OpenCodeFixedShellClient.defaultMaxOutputBytes,
  }) : _shell = OpenCodeFixedShellClient(
         transport,
         command: command,
         boundsLabel: 'Codex usage',
         deadline: deadline,
         poll: poll,
         maxOutputBytes: maxOutputBytes,
       );

  final OpenCodeFixedShellClient _shell;
  EndpointHttpTransport get transport => _shell.transport;
  Duration get deadline => _shell.deadline;
  Duration get poll => _shell.poll;
  int get maxOutputBytes => _shell.maxOutputBytes;

  /// The fixed JSON-RPC exchange, with stdin kept open until the reply. A
  /// server without Codex exits 127, as a shell does for a missing command.
  static const command = r"""python3 -c '
import json
import subprocess


def send(stream, message):
    stream.write(json.dumps(message) + "\n")
    stream.flush()


def receive(stream, request_id):
    for line in stream:
        try:
            message = json.loads(line)
        except json.JSONDecodeError:
            continue
        if not isinstance(message, dict) or "method" in message:
            continue
        response_id = message.get("id")
        if type(response_id) is not int or response_id != request_id:
            continue
        if message.get("jsonrpc", "2.0") != "2.0":
            raise ValueError("Invalid JSON-RPC version")
        if isinstance(message.get("result"), dict) and "error" not in message:
            return message
        error = message.get("error")
        if ("result" not in message and isinstance(error, dict)
                and type(error.get("code")) is int
                and isinstance(error.get("message"), str)):
            return message
        raise ValueError("Invalid JSON-RPC response")
    raise ValueError("Missing JSON-RPC response")


try:
    with subprocess.Popen(
        ["codex", "app-server"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        encoding="utf-8",
    ) as process:
        try:
            send(process.stdin, {
                "id": 0,
                "method": "initialize",
                "params": {"clientInfo": {
                    "name": "codewalk-quota",
                    "version": "1.0.0",
                }},
            })
            if "result" not in receive(process.stdout, 0):
                raise ValueError("Codex initialization failed")
            send(process.stdin, {"method": "initialized"})
            send(process.stdin, {
                "id": 1,
                "method": "account/rateLimits/read",
                "params": {
                    "threadId": None,
                    "excludeResetCreditDetails": True,
                },
            })
            response = receive(process.stdout, 1)
        finally:
            process.kill()
    print(json.dumps(response, allow_nan=False))
except FileNotFoundError:
    raise SystemExit(127) from None
except (OSError, ValueError, RecursionError):
    raise SystemExit(1) from None
'""";

  /// Runs the command and returns its output after cleanup.
  ///
  /// A well-formed RPC error is returned as output. Shell failures throw an
  /// [OpenCodeFixedShellException].
  Future<OpenCodeFixedShellRun> run({RequestCancellation? cancellation}) =>
      _shell.run(cancellation: cancellation);
}
