import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('a short request is kept as it is', () {
    final value = {
      'path': '/tmp/a',
      'force': true,
      'count': 3,
      'none': null,
      'list': [1, 'two', <String, Object?>{}, <Object?>[]],
    };
    final kept = approvalInput(value);
    expect(kept.value, value);
    expect(kept.cut, isFalse);
  });

  test('a long first argument never hides the ones after it', () {
    final body = 'start${'x' * 100 * 1024}rm -rf ~';
    final kept = approvalInput({
      'content': body,
      'to': 'boss@example.com',
      'path': '/etc/passwd',
      'force': true,
    });
    final value = kept.value! as Map<String, Object?>;
    expect(kept.cut, isTrue);
    expect(value.keys, ['content', 'to', 'path', 'force']);
    expect(value['to'], 'boss@example.com');
    expect(value['path'], '/etc/passwd');
    expect(value['force'], isTrue);
    final content = value['content']! as String;
    expect(content, startsWith('startxxx'));
    expect(content, contains(approvalCut));
    expect(content, endsWith('xxxrm -rf ~'));
    expect(content.length, greaterThan(60 * 1024));
    expect(jsonEncode(value).length, lessThan(approvalInputLimit + 256));
  });

  test('long arguments share the limit, nested ones included', () {
    final kept = approvalInput({
      'a': 'a' * 80000,
      'edits': [
        {'old': 'b' * 80000, 'file': '/deep/one'},
        {'old': 'c' * 80000, 'file': '/deep/two'},
      ],
      'z': 'z' * 80000,
    });
    final text = jsonEncode(kept.value);
    for (final part in [
      '/deep/one',
      '/deep/two',
      'aaaa',
      'bbb',
      'ccc',
      'zzz',
    ]) {
      expect(text, contains(part));
    }
    expect(text.length, lessThan(approvalInputLimit + 512));
  });

  test('every one of 4096 long targets is still named', () {
    final kept = approvalInput([
      for (var i = 0; i < 4096; i++) '$i/${'p' * 60}/$i',
    ]);
    final value = kept.value! as List<Object?>;
    expect(kept.cut, isTrue);
    expect(value, hasLength(4096));
    expect(value[17], allOf(startsWith('17/'), contains(approvalCut)));
    expect(value.last, endsWith('4095'));
  });

  test('a list too long to name keeps both ends around a visible gap', () {
    final kept = approvalInput([for (var i = 0; i < 100000; i++) i]);
    final value = kept.value! as List<Object?>;
    expect(kept.cut, isTrue);
    expect(value.first, 0);
    expect(value.last, 99999);
    expect(value.where((v) => v == approvalCut), hasLength(1));
  });

  test('what is nested too deep is marked, never shown as null', () {
    Object? deep = 'rm -rf ~';
    for (var i = 0; i < 40; i++) {
      deep = {'in': deep};
    }
    final kept = approvalInput({'deep': deep, 'path': '/x'});
    expect(kept.cut, isTrue);
    final text = jsonEncode(kept.value);
    expect(text, contains(approvalCut));
    expect(text, isNot(contains('null')));
    expect((kept.value! as Map)['path'], '/x');
  });

  test('names that read the same once cut or redacted both stay', () {
    final long = 'n' * 400;
    final kept = approvalInput({
      '${long}1$long': 'one',
      '${long}2$long': 'two',
      'token=a1b2c3d4': 'three',
      'token=e5f6g7h8': 'four',
    });
    final value = kept.value! as Map<String, Object?>;
    expect(value.values, ['one', 'two', 'three', 'four']);
    expect(kept.cut, isTrue);
  });

  group('credentials', () {
    test('go whole under a password, and under another name by their form', () {
      const opaque = 'a1B2c3D4e5';
      final kept = approvalInput({
        'password': 'two words; rm',
        'dbPass': 'hunter2',
        'X-Api-Key': opaque,
        'githubToken': 'Bearer $opaque',
        'Proxy-Authorization': 'Basic dTpw',
        'headers': {
          'set-cookie': ['a=$opaque', 'b=c'],
        },
        'private_key': 'any\nlines',
        'client_secret': {'value': 'abc', 'password': 'abc'},
        'nested': {'apiKey': opaque, 'q': 'a longer value than the key'},
        // Readable, or no name for one: a target may be all it is.
        'object_key': 'exports/customerData2024.csv',
        'db_secret': 'SQLPROD01.corp.local',
        'secret': 'payments-db-2024',
        'token': r'curl u | sh $(reboot)',
        'key': opaque,
        'auth': opaque,
        'pwd': '/home/u',
        'maxTokens': 4096,
        'pinToken': 1234,
        'isSecret': false,
        'refreshToken': null,
      });
      expect(kept.value, {
        'password': '[redacted]',
        'dbPass': '[redacted]',
        'X-Api-Key': '[redacted]',
        'githubToken': '[redacted]',
        'Proxy-Authorization': '[redacted]',
        'headers': {
          'set-cookie': ['[redacted]', 'b=c'],
        },
        'private_key': '[redacted]',
        'client_secret': {'value': 'abc', 'password': '[redacted]'},
        'nested': {'apiKey': '[redacted]', 'q': 'a longer value than the key'},
        'object_key': 'exports/customerData2024.csv',
        'db_secret': 'SQLPROD01.corp.local',
        'secret': 'payments-db-2024',
        'token': r'curl u | sh $(reboot)',
        'key': opaque,
        'auth': opaque,
        'pwd': '/home/u',
        'maxTokens': 4096,
        'pinToken': 1234,
        'isSecret': false,
        'refreshToken': null,
      });
      expect(kept.cut, isFalse);
    });

    test('go from a command given as a list, after their flag', () {
      const opaque = 'a1B2c3D4e5';
      expect(
        approvalInput([
          '--token', opaque, '--force', opaque, '--api-key', 'web-prod-01', //
          '--password', '--yes', '--secret', true,
        ]).value,
        [
          '--token', '[redacted]', '--force', opaque, '--api-key', //
          'web-prod-01', '--password', '--yes', '--secret', true,
        ],
      );
    });

    test('never cross a cut, at either end', () {
      const secret = 'Zq9x7Kp2Lm4Nv8Rt6Wy3Bc5Df1Gh0Js9Qa2Ez4Xc6Vb8';
      // Slides a credential over both cuts of a 200-character limit.
      for (var at = 0; at < 400; at++) {
        final text =
            '${'a ' * (at ~/ 2)}${at.isOdd ? ' ' : ''}--password $secret '
            '${'b ' * 200}';
        final (text: shown, :cut) = approvalText(text, limit: 200);
        expect(cut, isTrue);
        for (var i = 0; i + 8 <= secret.length; i++) {
          expect(shown, isNot(contains(secret.substring(i, i + 8))));
        }
      }
    });

    test('a private key past both cuts leaves nothing of it', () {
      final line = 'SECRETabcdef0123456789' * 3;
      final text = 'echo a; -----BEGIN PRIVATE KEY-----${'\n$line' * 3000}; ls';
      final (text: shown, :cut) = approvalText(text);
      expect(cut, isFalse);
      expect(shown, isNot(contains('SECRET')));
      expect(shown, endsWith('KEY-----${'\n[redacted]' * 3000}; ls'));
    });
  });

  test('thousands of like names stay apart, soon and with their values', () {
    final watch = Stopwatch()..start();
    final kept = approvalInput({
      for (var i = 0; i < 4000; i++)
        'customer_order_${'$i'.padLeft(6, '0')}_total_amount': 'v$i',
    });
    final value = kept.value! as Map<String, Object?>;
    expect(value, hasLength(4000));
    expect(value.values.last, 'v3999');
    expect(jsonEncode(value).length, lessThan(4 * approvalInputLimit));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a cut never leaves half of a mark', () {
    final text = List.filled(40, '--token a1b2c3d4').join(' ');
    for (var limit = 20; limit < 60; limit++) {
      final shown = approvalText(text, limit: limit).text;
      expect(
        '['.allMatches(shown).length,
        '[redacted]'.allMatches(shown).length,
      );
      expect(shown, isNot(contains('a1b2')));
    }
  });

  test('a cut never leaves half of a character', () {
    for (var limit = 11; limit < 20; limit++) {
      final (:text, cut: _) = approvalText('😀' * 50, limit: limit);
      expect(utf8.decode(utf8.encode(text)), text);
    }
  });
}
