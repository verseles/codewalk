import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

/// A port that answers with [greeting] and then hangs up.
final class _Socket implements SSHSocket {
  _Socket({this.greeting}) {
    scheduleMicrotask(() {
      if (greeting case final text?) {
        _input.add(Uint8List.fromList(text.codeUnits));
      }
      unawaited(_input.close());
      if (!_done.isCompleted) _done.complete();
    });
  }
  final String? greeting;
  final _input = StreamController<Uint8List>();
  final _output = StreamController<List<int>>();
  final _done = Completer<void>();
  bool closed = false;
  @override
  Stream<Uint8List> get stream => _input.stream;
  @override
  StreamSink<List<int>> get sink => _output.sink;
  @override
  Future<void> get done => _done.future;
  @override
  Future<void> close() async => destroy();
  @override
  void destroy() {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> flush() async {}
}

void main() {
  const access = SshAccess.password(user: 'me', password: 'secret');

  test('a port that is not SSH, or hangs up, says nothing of the '
      'password', () async {
    for (final greeting in [null, 'HTTP/1.1 400 Bad Request\r\n\r\n']) {
      await expectLater(
        CodexSsh.connect(
          host: 'desk',
          port: 22,
          login: access,
          timeout: const Duration(seconds: 1),
          dial: (_, _, _) async => _Socket(greeting: greeting),
        ),
        throwsA(
          isA<CodexSshException>().having(
            (e) => e.failure,
            'failure',
            CodexSshFailure.unreachable,
          ),
        ),
      );
    }
  });

  test('a cancelled check answers at once', () async {
    final gate = Completer<CodexSsh>();
    final task = CodexEndpointProber(
      clientVersion: '2',
      connector: (_, _) => gate.future,
    ).start(Uri.parse('ssh://desk'), access.encode());
    task.cancel();
    expect((await task.result).status, EndpointStatus.cancelled);
  });

  test('every failure of the connection has its own meaning', () {
    EndpointStatus status(CodexSshFailure failure) =>
        codexSshAssessment(CodexSshException(failure)).status;
    expect(
      {for (final f in CodexSshFailure.values) f: status(f)},
      {
        CodexSshFailure.unreachable: EndpointStatus.unreachable,
        CodexSshFailure.unknownHostKey: EndpointStatus.identityUnconfirmed,
        CodexSshFailure.changedHostKey: EndpointStatus.identityChanged,
        CodexSshFailure.invalidPrivateKey: EndpointStatus.credentialUnusable,
        CodexSshFailure.passphraseNeeded: EndpointStatus.credentialUnusable,
        CodexSshFailure.refusedLogin: EndpointStatus.authenticationRequired,
        CodexSshFailure.codexNotFound: EndpointStatus.harnessMissing,
        CodexSshFailure.daemonFailed: EndpointStatus.serviceFailed,
        CodexSshFailure.socketRefused: EndpointStatus.serviceUnavailable,
        CodexSshFailure.disconnected: EndpointStatus.unreachable,
      },
    );
    expect(codexAssessment('0.165.9').status, EndpointStatus.belowMinimum);
    expect(codexAssessment('0.166.0').status, EndpointStatus.compatible);
    expect(codexAssessment('1.0.0').status, EndpointStatus.compatible);
    expect(codexAssessment(null).status, EndpointStatus.unrecognized);
  });

  test('an unreadable sign-in never reaches the network', () async {
    final task = CodexEndpointProber(
      clientVersion: '2',
      connector: (_, _) => fail('connected'),
    ).start(Uri.parse('ssh://desk'), 'a plain password');
    expect((await task.result).status, EndpointStatus.credentialUnusable);
  });
}
