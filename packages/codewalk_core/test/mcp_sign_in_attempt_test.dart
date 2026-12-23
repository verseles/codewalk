import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  McpSignInAttempt attempt({
    String authorization = 'https://login.test/authorize?state=s1&scope=a',
    bool paste = true,
  }) => McpSignInAttempt(
    id: 'con_1',
    service: 'mcp_1',
    authorization: Uri.parse(authorization),
    lifetime: const Duration(minutes: 10),
    takesReturnAddress: paste,
  );

  test('takes only the return address of its own sign-in', () {
    for (final (address, accepted) in [
      ('http://127.0.0.1:1455/callback?code=abc&state=s1', true),
      ('  http://localhost:1/cb?state=s1&code=abc \n', true),
      // The service refused: the server ends the sign-in with it.
      ('http://localhost:1/cb?error=access_denied&state=s1', true),
      ('http://localhost:1/cb?code=abc&state=s2', false),
      ('http://localhost:1/cb?code=abc', false),
      ('http://localhost:1/cb?state=s1', false),
      ('https://login.test/authorize?state=s1&scope=a', false),
      ('localhost:1/cb?code=abc&state=s1', false),
      ('javascript:alert(1)?code=abc&state=s1', false),
      ('abc', false),
      ('', false),
      ('http://localhost:1/cb?code=%E0%A4%A&state=s1', false),
      ('http://localhost:1/cb?code=${'a' * 9000}&state=s1', false),
    ]) {
      expect(attempt().accepts(address), accepted, reason: address);
    }
  });

  test('an authorization address without a state cannot check it', () {
    final open = attempt(authorization: 'https://login.test/authorize');
    expect(open.accepts('http://localhost:1/cb?code=abc&state=x'), isTrue);
    expect(open.accepts('http://localhost:1/cb?state=x'), isFalse);
  });

  test('a server that takes no address gets none', () {
    expect(
      attempt(paste: false).accepts('http://localhost:1/cb?code=a&state=s1'),
      isFalse,
    );
  });

  test('its text tells nothing', () {
    expect('${attempt()}', isNot(contains('s1')));
    expect('${attempt()}', isNot(contains('con_1')));
  });
}
