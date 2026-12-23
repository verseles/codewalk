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
      'token=aaaaaaaa': 'three',
      'token=bbbbbbbb': 'four',
    });
    final value = kept.value! as Map<String, Object?>;
    expect(value.values, ['one', 'two', 'three', 'four']);
    expect(kept.cut, isTrue);
  });

  group('credentials', () {
    test('go by their name, whatever its spelling and their type', () {
      final kept = approvalInput({
        'password': 'hunter2',
        'X-Api-Key': 'abc',
        'githubToken': 'abc',
        'Proxy-Authorization': 'abc',
        'headers': {
          'set-cookie': ['a=b'],
        },
        'client_secret': {'value': 'abc'},
        'pinToken': 1234,
        'nested': {'apiKey': 'x', 'q': 'a longer value than the key'},
        'keep': 'abc',
        'isSecret': false,
        'token': null,
      });
      expect(kept.value, {
        'password': '[redacted]',
        'X-Api-Key': '[redacted]',
        'githubToken': '[redacted]',
        'Proxy-Authorization': '[redacted]',
        'headers': {'set-cookie': '[redacted]'},
        'client_secret': '[redacted]',
        'pinToken': '[redacted]',
        'nested': {'apiKey': '[redacted]', 'q': 'a longer value than the key'},
        'keep': 'abc',
        // Neither holds a credential, and a flag may change what runs.
        'isSecret': false,
        'token': null,
      });
      expect(kept.cut, isFalse);
    });

    test('go from a command given as a list', () {
      final kept = approvalInput({
        'args': ['--token', 'hunter2', '--force', 'x', '--password', '--yes'],
      });
      expect(kept.value, {
        'args': [
          '--token',
          '[redacted]',
          '--force',
          'x',
          '--password',
          '--yes',
        ],
      });
    });

    test('never cross a cut, at either end', () {
      const secret = 'Zq9-very-long-private-credential-value-0123456789';
      // Slides a credential over both cuts of a 200-character limit.
      for (var at = 0; at < 400; at++) {
        final text =
            '${'a ' * (at ~/ 2)}${at.isOdd ? ' ' : ''}password=$secret '
            '${'b ' * 200}';
        final (text: shown, :cut) = approvalText(text, limit: 200);
        expect(cut, isTrue);
        for (var i = 0; i + 8 <= secret.length; i++) {
          expect(shown, isNot(contains(secret.substring(i, i + 8))));
        }
      }
    });

    test('a private key past both cuts leaves nothing of it', () {
      final text = 'echo a; -----BEGIN PRIVATE KEY-----\n${'SECRET\n' * 20000}';
      final (text: shown, :cut) = approvalText(text);
      expect(cut, isTrue);
      expect(shown, isNot(contains('SECRET')));
      expect(shown, startsWith('echo a; [redacted]'));
    });
  });

  test('a cut never leaves half of a character', () {
    for (var limit = 11; limit < 20; limit++) {
      final (:text, cut: _) = approvalText('😀' * 50, limit: limit);
      expect(utf8.decode(utf8.encode(text)), text);
    }
  });
}
