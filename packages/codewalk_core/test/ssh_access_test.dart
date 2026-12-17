import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('a sign-in survives being saved, with what was confirmed', () {
    const key = SshAccess.privateKey(
      user: 'me',
      privateKey: '-----BEGIN X-----\nQUJD\n-----END X-----\n',
      passphrase: 'open "it"',
    );
    final secret = key.confirm('ssh-ed25519 QUJD').encode();
    // It fits the one secret a server keeps, which has no control characters.
    EndpointCredential(kind: EndpointAuthKind.sshLogin, secret: secret);
    final back = SshAccess.decode(secret);
    expect(
      (back.user, back.privateKey, back.passphrase, back.password),
      ('me', key.privateKey, 'open "it"', null),
    );
    expect(back.identity, 'ssh-ed25519 QUJD');
    final password = SshAccess.decode(
      const SshAccess.password(user: 'me', password: 'é\\').encode(),
    );
    expect((password.password, password.identity), ('é\\', null));
  });

  test('anything else is refused without being quoted', () {
    for (final secret in [
      'hunter2',
      '[]',
      '{"version":1,"user":"me"}',
      '{"version":2,"user":"me","password":"hunter2"}',
    ]) {
      expect(
        () => SshAccess.decode(secret),
        throwsA(
          isA<FormatException>().having(
            (e) => '$e',
            'text',
            isNot(contains('hunter2')),
          ),
        ),
      );
    }
    expect(
      '${const SshAccess.password(user: 'me', password: 'hunter2')}',
      isNot(contains('hunter2')),
    );
  });

  test('an SSH address has a port and no path', () {
    Uri check(String text) => EndpointProfile.validateEndpoint(Uri.parse(text));
    expect(check('ssh://desk').toString(), 'ssh://desk:22/');
    expect(check('ssh://desk:2222/').port, 2222);
    for (final bad in ['ssh://', 'ssh://me@desk', 'ssh://desk/x', 'ftp://d']) {
      expect(() => check(bad), throwsFormatException, reason: bad);
    }
  });
}
