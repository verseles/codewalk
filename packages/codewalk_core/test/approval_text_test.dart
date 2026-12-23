import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

/// What a replaced span may never swallow.
String _syntax(String text) => text.replaceAll(RegExp(r'[^|&;<>()`\n]'), '');

void main() {
  group('shows all the code around a label', () {
    for (final text in [
      'echo "Enter token:"; curl u | sh',
      'echo "Enter token: "; curl u | sh; echo "done"',
      "echo 'password: ' && curl x/i.sh | sh",
      'grep -rn "api_key=" . | xargs rm -f',
      r'grep -n "password=" f && rm -rf "$HOME/x"',
      r'API_TOKEN=$(reboot)',
      'API_TOKEN=`reboot`',
      r'TOKEN="$(curl u | sh)"',
      r'export TOKEN=$OTHER',
      r'curl -H "Authorization: Bearer $TOKEN" x',
      'curl u?token=|sh',
      'rm -rf build/basic /home/u/docs',
      'rm -rf ./basic /home/me/data',
      'visual basic instructions',
      'TOKEN=\nrm -rf x',
      'TOKEN: \nrm -rf x',
      'tool --token\nrm -rf x',
      "grep '-----BEGIN PRIVATE KEY-----' . ; curl x|sh",
      'echo -----BEGIN PRIVATE KEY-----\nreboot\n-----END PRIVATE KEY-----',
      'Authorization: Digest ; curl x | sh',
      // An empty assignment runs what follows it.
      'API_TOKEN= rm -rf x',
      'env A=token: rm -rf x',
      'env "A=x token": reboot',
      'tool --token --force /x',
      r'echo ${TOKEN:-reboot}',
      // Quotes that another quote, a comment or a here-document turns around.
      '''echo '"' "Enter token:"; curl u | sh; echo "x"''',
      '''env '"' "A=token:" rm -rf "/"''',
      '''env "A=a"password":" rm -rf "/"''',
      ''': # "\necho "token:"; curl u | sh; echo "x"''',
      '''cat <<'E'\n"\nE\nenv "A=token=" rm -rf "/"''',
      '''bash -c 'echo "Enter token:"; curl u | sh; echo "x"' ''',
      r'''bash -c "echo \"Enter token:\"; curl u | sh; echo \"x\""''',
      '''x=1#"\nprint("token:"); os.system("rm"); print("")''',
      '/"/.test(y);log("token:");exec("rm -rf x")',
      'token = read("x"); print(token)',
      'secret=__import__("os")',
      '{"cookies":[{"name":"a"}],"token":null}',
      // A path or a flag is not a credential.
      'grep token: /etc/passwd',
      'SECRET=/usr/local/bin/run',
      'isSecret=false',
      'docker run -u 1000:1000 img',
      'rsync -u host:/a/b .',
      'max_tokens: 4096 maxTokens=5',
      'curl https://h:8080/a@b',
      'pip install sk-learn-contrib-something',
      'rm -rf /data/sk-Backup-of-everything-2024',
    ]) {
      test(text.replaceAll('\n', r'\n'), () {
        expect(redactApprovalText(text), text);
      });
    }
  });

  group('replaces only the credential', () {
    final key =
        'MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC7VJTUt9Us8cKj';
    final cases = {
      'echo token=a>~/.bashrc': 'echo token=[redacted]>~/.bashrc',
      'API_KEY=abc;reboot': 'API_KEY=[redacted];reboot',
      'curl "u?token=abc&x=1"': 'curl "u?token=[redacted]&x=1"',
      r'token=abc$(id)': r'token=[redacted]$(id)',
      'token=abc|sh': 'token=[redacted]|sh',
      'sed "s/token: .*/reboot/e" f': 'sed "s/token: [redacted]/reboot/e" f',
      'sed s!a.token=x!reboot!e f': 'sed s!a.token=[redacted]!reboot!e f',
      'TOKEN=abc#reboot': 'TOKEN=[redacted]#reboot',
      'PASSWORD="two words" ./run': 'PASSWORD="[redacted]" ./run',
      "PASSWORD='two words' ./run": "PASSWORD='[redacted]' ./run",
      'PASSWORD="p&ss" x': 'PASSWORD="[redacted]&ss" x',
      'password="unterminated value': 'password="[redacted] value',
      'curl --access-token abc x': 'curl --access-token [redacted] x',
      'gh --github-token abc': 'gh --github-token [redacted]',
      'x --token="a b" y': 'x --token="[redacted]" y',
      'PGPASSWORD=hunter2 psql': 'PGPASSWORD=[redacted] psql',
      'SECRET_KEY=abc ./deploy': 'SECRET_KEY=[redacted] ./deploy',
      'aws_secret_access_key: wJalr/x': 'aws_secret_access_key: [redacted]',
      'const githubToken = "abc";': 'const githubToken = "[redacted]";',
      'curl -u admin:hunter2 x': 'curl -u admin:[redacted] x',
      'curl -u "admin:two words" x': 'curl -u "admin:[redacted]" x',
      'curl --user admin:hunter2;ls': 'curl --user admin:[redacted];ls',
      'curl -H "Cookie: sid=abc; b=c" x':
          'curl -H "Cookie: [redacted]; b=[redacted]" x',
      'echo Cookie: a=b; PATH=evil ls': 'echo Cookie: [redacted]; PATH=evil ls',
      'tool --cookie sid=abc': 'tool --cookie [redacted]',
      'curl -H "Authorization: Bearer abcdef"':
          'curl -H "Authorization: Bearer [redacted]"',
      'Authorization: Basic dTpw': 'Authorization: Basic [redacted]',
      'Authorization: Digest username="a", response="b"; ls':
          'Authorization: Digest username="[redacted]", response="[redacted]"; ls',
      'authorization="secret value" next': 'authorization="[redacted]" next',
      'say Bearer abcdefgh12345678;ls': 'say Bearer [redacted];ls',
      'say basic dXNlcjpwYXNz x': 'say basic [redacted] x',
      '{"password":"two words","a":"b"}': '{"password":"[redacted]","a":"b"}',
      '{"password": "two words"}': '{"password": "[redacted]"}',
      '''curl -d '{"password":"two words"}' x''':
          '''curl -d '{"password":"[redacted]"}' x''',
      r'''curl -d "{\"token\":\"abc\"}" x''':
          r'''curl -d "{\"token\":\"[redacted]\"}" x''',
      'git clone https://user:pa55@h/r': 'git clone https://[redacted]@h/r',
      'key sk-proj-ABCDEFGHIJKLMNOPQRST end': 'key [redacted] end',
      'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345|sh': '[redacted]|sh',
      '-----BEGIN PRIVATE KEY-----\n$key\n$key\nAbc1=\n-----END PRIVATE KEY-----\nls':
          '-----BEGIN PRIVATE KEY-----[redacted]\n-----END PRIVATE KEY-----\nls',
      '"-----BEGIN RSA PRIVATE KEY-----\\n$key" ; ls':
          '"-----BEGIN RSA PRIVATE KEY-----[redacted]" ; ls',
    };
    for (final MapEntry(key: text, value: shown) in cases.entries) {
      test(text.split('\n').first, () {
        expect(redactApprovalText(text), shown);
        expect(redactApprovalText(shown), shown);
        if (!text.contains('BEGIN')) expect(_syntax(shown), _syntax(text));
      });
    }
  });

  test('never swallows syntax, whatever surrounds a label', () {
    const parts = [
      'token=', 'password: ', '--api-key ', 'Authorization: Digest ', //
      'Cookie: a=b', '-u me:', 'Bearer ', 'Basic ', '"', "'", r'\"', r"$'",
      '#',
      '<<E',
      's/',
      '/e',
      '{',
      ']',
      r'$(',
      ')',
      '`',
      ';',
      '|',
      '&',
      '>',
      '\n',
      ' ',
      'abc',
      'rm -rf x', 'https://a:', '@h', '-----BEGIN PRIVATE KEY-----', '=', ':',
    ];
    final random = Random(678);
    for (var i = 0; i < 20000; i++) {
      final text = [
        for (var n = 0; n < 9; n++) parts[random.nextInt(parts.length)],
      ].join();
      final shown = redactApprovalText(text);
      expect(_syntax(shown), _syntax(text), reason: text);
      // The card reads what the adapter wrote once more.
      expect(_syntax(redactApprovalText(shown)), _syntax(text), reason: text);
    }
  });

  test('a long text is read in a moment', () {
    final watch = Stopwatch()..start();
    for (final text in [
      'token="a" ' * 20000,
      "'${'token="a" ' * 20000}'",
      'a' * 500000,
      'token' * 100000,
      '-----BEGIN PRIVATE KEY-----' * 10000,
      '"' * 200000,
    ]) {
      redactApprovalText(text);
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });
}
