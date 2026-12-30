import 'package:codewalk/features/terminal/terminal_controller.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/sessions/terminal_output_log.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a program in the terminal asks is answered once (#772).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const where = '\x1b[6n';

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
    port.session.log.add(where);
    await pumpEventQueue();
    expect(port.session.sent, ['\x1b[1;1R']);
    port.session.log.add('ab\r\ncde$where');
    await pumpEventQueue();
    expect(port.session.sent.last, '\x1b[2;4R');
  });

  test('a question from before the first view is answered', () async {
    final port = _Port();
    port.session.log.add('\$ $where');
    await view(port);
    expect(port.session.sent, ['\x1b[1;3R']);
  });

  test('a new view draws the old output and answers nothing in it', () async {
    final port = _Port();
    final first = await view(port);
    port.session.log.add('\$ $where\x1b[c\x1b[>c\x1b[5n\x1b[18t');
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

final class _Port implements SessionTerminalPort {
  final session = _Session();
  @override
  bool get canOpen => true;
  @override
  bool get persistent => true;
  @override
  String? get directory => '/work/app';
  @override
  SessionTerminalSession? get current => session;
  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) async =>
      session;
  @override
  Future<void> closeTerminal() async {}
}

final class _Session implements SessionTerminalSession {
  final log = TerminalOutputLog();
  final sent = <String>[];
  @override
  String get id => 'pty';
  @override
  int get cursor => 0;
  @override
  SessionTerminalPhase get phase => SessionTerminalPhase.live;
  @override
  int? get exitCode => null;
  @override
  Stream<SessionTerminalOutput> get output => log.stream;
  @override
  Stream<SessionTerminalPhase> get phases => const Stream.empty();
  @override
  Future<void> sendText(String text) async => sent.add(text);
  @override
  Future<void> sendBytes(List<int> bytes) async {}
  @override
  Future<void> resize({required int cols, required int rows}) async {}
  @override
  Future<void> reconnect() async {}
  @override
  Future<void> detach() async {}
}
