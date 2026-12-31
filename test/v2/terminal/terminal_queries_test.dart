import 'dart:async';

import 'package:codewalk/features/terminal/terminal_controller.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/sessions/terminal_output_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// What a program in the terminal asks is answered once (#772).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('size and keys', _sizes);

  const where = '\x1b[6n';

  /// What a shell writes as it begins to read a line.
  const ready = '\x1b[?2004h';

  Future<SessionTerminalController> view(_Port port) async {
    final controller = SessionTerminalController(portProvider: () => port);
    addTearDown(controller.dispose);
    await controller.open();
    await pumpEventQueue();
    return controller;
  }

  test('the cursor position counts from 1', () async {
    final port = _Port();
    await view(port);
    port.session.log.add('$ready\r$where');
    await pumpEventQueue();
    expect(port.session.sent, ['\x1b[1;1R']);
    port.session.log.add('ab\r\ncde$where');
    await pumpEventQueue();
    expect(port.session.sent.last, '\x1b[2;4R');
  });

  testWidgets('a starting shell that went on gets no late answer', (
    tester,
  ) async {
    for (final output in [
      ['$where$ready\$ '],
      [where, '$ready\$ '],
    ]) {
      final port = _Port();
      port.session.log.add(output.first);
      final controller = SessionTerminalController(portProvider: () => port);
      await controller.open();
      await tester.pump();
      output.skip(1).forEach(port.session.log.add);
      await tester.pump(const Duration(seconds: 2));
      expect(port.session.sent, isEmpty);
      // From here on a program is answered at once.
      port.session.log.add(where);
      await tester.pump();
      expect(port.session.sent, ['\x1b[1;3R']);
      controller.dispose();
    }
  });

  testWidgets('typing ahead does not bring the late answer back', (
    tester,
  ) async {
    for (final (before, after) in [
      (where, '$ready\$ '),
      // Typed before the script asks.
      ('', '$where$ready\$ '),
    ]) {
      final port = _Port();
      if (before.isNotEmpty) port.session.log.add(before);
      final controller = SessionTerminalController(portProvider: () => port);
      await controller.open();
      await tester.pump();
      controller.terminal.textInput('x');
      port.session.log.add(after);
      await tester.pump(const Duration(seconds: 2));
      expect(port.session.sent, ['x']);
      controller.dispose();
    }
  });

  testWidgets('one that still waits is answered', (tester) async {
    final port = _Port();
    port.session.log.add('\$ $where');
    final controller = SessionTerminalController(portProvider: () => port);
    await controller.open();
    await tester.pump();
    expect(port.session.sent, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(port.session.sent, ['\x1b[1;3R']);
    controller.dispose();

    // A shell that never tells when it reads a line is up after a while.
    final plain = _Port();
    final later = SessionTerminalController(
      portProvider: () => plain,
      startupLimit: Duration.zero,
    );
    await later.open();
    plain.session.log.add('\$ $where');
    await tester.pump();
    expect(plain.session.sent, ['\x1b[1;3R']);
    later.dispose();
  });

  test('a new view draws the old output and answers nothing in it', () async {
    final port = _Port();
    final first = await view(port);
    port.session.log.add('$ready\$ $where\x1b[c\x1b[>c\x1b[5n\x1b[18t');
    await pumpEventQueue();
    expect(port.session.sent, hasLength(5));
    first.dispose();
    port.session.sent.clear();

    final second = await view(port);
    expect(port.session.sent, isEmpty);
    expect(second.terminal.buffer.lines[0].getText(), startsWith('\$ '));
    port.session.log.add(where);
    await pumpEventQueue();
    expect(port.session.sent, ['\x1b[1;3R']);
  });

  test('the log keeps its limit and marks what a view had', () async {
    final log = TerminalOutputLog()
      ..add('a' * TerminalOutputLog.limit)
      ..add('bc')
      ..add('old', seen: true);
    final got = <SessionTerminalOutput>[];
    log.stream.listen(got.add);
    await pumpEventQueue();
    expect(
      [for (final o in got) (o.text, o.seen)],
      [('bc', false), ('old', true)],
    );
    log
      ..add('live')
      ..add('last words', keep: false);
    await pumpEventQueue();
    expect(got.last.text, 'last words');
    expect(got.last.seen, isFalse);
    final again = <SessionTerminalOutput>[];
    log.stream.listen(again.add);
    await pumpEventQueue();
    expect(
      [for (final o in again) (o.text, o.seen)],
      [('bc', true), ('old', true), ('live', true)],
    );
    await log.close();
  });
}

/// The size a program draws in is the size on screen (#774).
void _sizes() {
  Future<(SessionTerminalController, _Port, Completer<void>)> opening() async {
    final port = _Port()..held = Completer<void>();
    final controller = SessionTerminalController(portProvider: () => port);
    addTearDown(controller.dispose);
    unawaited(controller.open());
    await pumpEventQueue();
    return (controller, port, port.held!);
  }

  test('measured while the shell was opening, told once it is there', () async {
    final (controller, port, held) = await opening();
    controller.terminal.resize(29, 18);
    expect(port.session.sizes, isEmpty);
    held.complete();
    await pumpEventQueue();
    expect(port.session.sizes, [(29, 18)]);
    controller.terminal.resize(29, 18);
    expect(port.session.sizes, hasLength(1));
  });

  test('changed while the connection was away', () async {
    final (controller, port, held) = await opening();
    held.complete();
    await pumpEventQueue();
    port.session.go(SessionTerminalPhase.reconnecting);
    await pumpEventQueue();
    controller.terminal.resize(40, 12);
    expect(port.session.sizes, isNot(contains((40, 12))));
    port.session.go(SessionTerminalPhase.live);
    await pumpEventQueue();
    expect(port.session.sizes.last, (40, 12));
  });

  test('the extra arrows follow the program', () async {
    final (controller, port, held) = await opening();
    held.complete();
    await pumpEventQueue();
    controller.sendExtraKey(TerminalExtraKey.up);
    controller.terminal.write('\x1b[?1h');
    controller
      ..sendExtraKey(TerminalExtraKey.up)
      ..toggleCtrl()
      ..sendExtraKey(TerminalExtraKey.up);
    expect(port.session.sent, ['\x1b[A', '\x1bOA', '\x1b[1;5A']);
  });

  test('closing leaves nothing that a program turned on', () async {
    final (controller, _, held) = await opening();
    held.complete();
    await pumpEventQueue();
    controller.terminal.write('\x1b[?1049h\x1b[?1000h\x1b[31m');
    await controller.closeTerminal();
    expect(controller.terminal.isUsingAltBuffer, isFalse);
    expect(controller.terminal.mouseMode, MouseMode.none);
    expect(controller.terminal.cursor.foreground, 0);
  });
}

final class _Port implements SessionTerminalPort {
  final session = _Session();
  Completer<void>? held;
  @override
  bool get canOpen => true;
  @override
  bool get persistent => true;
  @override
  String? get directory => '/work/app';
  @override
  SessionTerminalSession? get current => session;
  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) async {
    await held?.future;
    return session;
  }

  @override
  Future<void> closeTerminal() async {}
}

final class _Session implements SessionTerminalSession {
  final log = TerminalOutputLog();
  final sent = <String>[];
  final sizes = <(int, int)>[];
  final _phases = StreamController<SessionTerminalPhase>.broadcast();
  void go(SessionTerminalPhase next) => _phases.add(phase = next);
  @override
  String get id => 'pty';
  @override
  int get cursor => 0;
  @override
  SessionTerminalPhase phase = SessionTerminalPhase.live;
  @override
  int? get exitCode => null;
  @override
  Stream<SessionTerminalOutput> get output => log.stream;
  @override
  Stream<SessionTerminalPhase> get phases => _phases.stream;
  @override
  Future<void> sendText(String text) async => sent.add(text);
  @override
  Future<void> sendBytes(List<int> bytes) async {}
  @override
  Future<void> resize({required int cols, required int rows}) async =>
      sizes.add((cols, rows));
  @override
  Future<void> reconnect() async {}
  @override
  Future<void> detach() async {}
}
