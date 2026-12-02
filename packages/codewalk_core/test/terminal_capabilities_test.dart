import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('TerminalCapabilities defines exact v2-plan §6.7 canonical keys', () {
    expect(TerminalCapabilities.pty, 'terminal.pty');
    expect(TerminalCapabilities.persistent, 'terminal.persistent');
    expect(TerminalCapabilities.userShell, 'terminal.userShell');
    expect(TerminalCapabilities.keys, [
      'terminal.pty',
      'terminal.persistent',
      'terminal.userShell',
    ]);
  });
}
