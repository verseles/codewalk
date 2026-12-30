import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_terminal.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

final class _Connection implements SshConnection {
  final _done = Completer<void>();
  @override
  Future<void> get done => _done.future;
  @override
  Future<void> close() async => _done.complete();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Pty implements ClaudePty {
  // Match the actual SSH session's stream type, including its runtime type.
  final out = StreamController<Uint8List>();
  final err = StreamController<Uint8List>();
  final exit = Completer<int?>();
  final input = <int>[];
  final sizes = <(int, int)>[];
  int closes = 0;

  @override
  Stream<List<int>> get stdout => out.stream;
  @override
  Stream<List<int>> get stderr => err.stream;
  @override
  Future<int?> get exitCode => exit.future;
  @override
  void send(List<int> bytes) => input.addAll(bytes);
  @override
  void resize(int cols, int rows) => sizes.add((cols, rows));
  @override
  void close() {
    closes++;
    if (!out.isClosed) unawaited(out.close());
    if (!err.isClosed) unawaited(err.close());
    if (!exit.isCompleted) exit.complete(null);
  }
}

Matcher _failure(SessionTerminalFailure failure) =>
    isA<SessionTerminalException>().having(
      (error) => error.failure,
      'failure',
      failure,
    );

void main() {
  test(
    'single flight, quoted project directory, UTF-8, input, resize, and exit',
    () async {
      final connection = _Connection();
      addTearDown(connection.close);
      final pty = _Pty();
      final opened = Completer<ClaudePty>();
      final calls = <(String, int, int)>[];
      const directory = "/project space/quote'\$variable";
      final terminals = ClaudeTerminals(
        () => connection,
        open: (ssh, {required command, required cols, required rows}) {
          expect(ssh, same(connection));
          calls.add((command, cols, rows));
          return opened.future;
        },
      );
      addTearDown(terminals.close);
      final port = terminals.port(directory, () => true);
      expect(port.persistent, isFalse);
      final first = port.open(cols: 90, rows: 20);
      final second = port.open(cols: 100, rows: 30);
      expect(port.current?.phase, SessionTerminalPhase.connecting);
      opened.complete(pty);
      final terminal = await first;
      expect(await second, same(terminal));
      expect(calls.single, (
        '/bin/sh -c ${claudeShellQuote('cd ${claudeShellQuote(directory)} || exit 1\n'
        r'TERM=xterm-256color COLORTERM=truecolor; export TERM COLORTERM; exec "${SHELL:-/bin/sh}" -i')}',
        90,
        20,
      ));
      expect(pty.sizes, [(100, 30)]);
      await terminal.sendText('é');
      await terminal.sendBytes([13]);
      await terminal.resize(cols: 110, rows: 40);
      expect(pty.sizes.last, (110, 40));
      expect(pty.input, [...utf8.encode('é'), 13]);
      final output = terminal.output.join();
      pty.out.add(Uint8List.fromList([0xC3]));
      pty.out.add(Uint8List.fromList([0xA9]));
      pty.exit.complete(3);
      unawaited(pty.out.close());
      unawaited(pty.err.close());
      expect(await output, 'é');
      expect(terminal.phase, SessionTerminalPhase.exited);
      expect(terminal.exitCode, 3);
      expect(terminal.cursor, 1);
      expect(await terminal.output.join(), 'é');
      expect(port.current, isNull);
    },
  );

  test(
    'SSH loss stales the PTY and a new connection opens a fresh one',
    () async {
      final first = _Connection();
      final second = _Connection();
      addTearDown(second.close);
      var active = first;
      final shells = <_Pty>[];
      final terminals = ClaudeTerminals(
        () => active,
        open: (_, {required command, required cols, required rows}) async {
          final shell = _Pty();
          shells.add(shell);
          return shell;
        },
      );
      addTearDown(terminals.close);
      final port = terminals.port('/project', () => true);
      final old = await port.open();
      final stale = old.phases.first;
      await first.close();
      expect(await stale, SessionTerminalPhase.stale);
      expect(port.canOpen, isFalse);
      expect(shells.first.closes, 1);
      await expectLater(
        old.reconnect(),
        throwsA(_failure(SessionTerminalFailure.notFound)),
      );
      active = second;
      final fresh = await port.open();
      expect(fresh.id, isNot(old.id));
      await old.detach();
      expect(port.current, same(fresh));
      await port.closeTerminal();
      expect(fresh.phase, SessionTerminalPhase.exited);
      expect(shells.last.closes, 1);
      expect(port.current, isNull);
    },
  );

  test(
    'closing during spawn rejects the open and closes the late shell',
    () async {
      final connection = _Connection();
      addTearDown(connection.close);
      final opening = Completer<ClaudePty>();
      final terminals = ClaudeTerminals(
        () => connection,
        open: (_, {required command, required cols, required rows}) =>
            opening.future,
      );
      addTearDown(terminals.close);
      final port = terminals.port('/project', () => true);
      final rejected = expectLater(
        port.open(),
        throwsA(_failure(SessionTerminalFailure.stale)),
      );
      await port.closeTerminal();
      await rejected;
      final shell = _Pty();
      opening.complete(shell);
      await Future<void>.delayed(Duration.zero);
      expect(shell.closes, 1);
    },
  );

  test('terminal capabilities omit persistence and one-shot shell mode', () {
    expect(ClaudeTerminals.capabilities(available: true).keys, [
      TerminalCapabilities.pty,
    ]);
    expect(ClaudeTerminals.capabilities(available: false), isEmpty);
  });
}
