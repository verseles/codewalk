import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/push/push_secrets.dart';
import 'package:codewalk/platform/storage/credential_factory_io.dart';
import 'package:codewalk/platform/storage/login_keychain_io.dart';
import 'package:codewalk/platform/voice/speech_key_store_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// `/usr/bin/security`, as far as CodeWalk uses it.
class FakeSecurity {
  FakeSecurity({
    this.keychainPath = '/Users/Test User/Library/Keychains/login.keychain-db',
  });

  final String keychainPath;
  final items = <String, String>{};
  final arguments = <String>[];
  final calls = <String>[];

  /// The exit code of the commands that store an account with this end. The
  /// random name before it may contain the same characters (#768).
  final refusals = <String, int>{};

  /// The exit code of the next delete command that removes this account.
  final deleteRefusals = <String, int>{};
  int? broken;
  Completer<void>? gate;
  int findCalls = 0;
  final findAccounts = <String>[];

  Future<({int exitCode, String output})> call(
    List<String> command, {
    String? input,
  }) async {
    arguments.addAll(command);
    calls.add(command.first);
    if (gate case final wait?) {
      gate = null;
      await wait.future;
    }
    if (command.first == 'login-keychain') {
      if (broken case final code?) return (exitCode: code, output: '');
      return (exitCode: 0, output: '    "$keychainPath"\n');
    }
    if (broken case final code?) return (exitCode: code, output: '');
    if (command.first == '-i') {
      expect(input!.length, lessThan(4096));
      final line = input.trimRight();
      expect(line, startsWith('add-generic-password -U '));
      expect(line, endsWith(' "$keychainPath"'));
      final words = line.split(' ');
      final account = words[words.indexOf('-a') + 1];
      final code = refusals.entries
          .where((entry) => account.endsWith(entry.key))
          .firstOrNull
          ?.value;
      if (code == null) items[account] = words[words.indexOf('-w') + 1];
      return (exitCode: code ?? 0, output: '');
    }
    findCalls += command.first == 'find-generic-password' ? 1 : 0;
    expect(command.last, keychainPath);
    final account = command[command.indexOf('-a') + 1];
    if (command.first == 'find-generic-password') findAccounts.add(account);
    if (!items.containsKey(account)) return (exitCode: 44, output: '');
    if (command.first == 'delete-generic-password') {
      final code = deleteRefusals.entries
          .where((entry) => account.contains(entry.key))
          .firstOrNull
          ?.value;
      if (code != null) return (exitCode: code, output: '');
      items.remove(account);
      return (exitCode: 0, output: '');
    }
    return (exitCode: 0, output: '${items[account]}\n');
  }
}

void main() {
  final long = 'segredo é ' * 1200;

  test('it keeps, replaces and removes values of any length', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    expect(await keychain.read('cw2.a'), isNull);
    for (final value in ['one', long, 'dois\n"x" \$y', '$long!', '']) {
      await keychain.write('cw2.a', value);
      expect(await keychain.read('cw2.a'), value);
    }
    expect(tool.items, hasLength(1), reason: 'no part of an old value stays');
    await keychain.write('cw2.a', long);
    expect(tool.items.length, greaterThan(2));
    await keychain.remove('cw2.a');
    expect(tool.items, isEmpty);
    await keychain.remove('cw2.a');
  });

  test('no value is ever an argument, which others could list', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    await keychain.write('cw2.a', 'disposable');
    await keychain.read('cw2.a');
    await keychain.remove('cw2.a');
    expect(tool.arguments.toSet(), {
      'login-keychain',
      '-i',
      'find-generic-password',
      'delete-generic-password',
      '-s',
      'com.verseles.codewalk',
      '-a',
      'cw2.a',
      'cw2.a.pending',
      '-w',
      tool.keychainPath,
    });
  });

  test('a write that fails half way keeps the old value and does not re-read '
      'head before head was attempted', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    await keychain.write('cw2.a', 'old');
    for (final code in [1, 0]) {
      tool.findCalls = 0;
      tool.findAccounts.clear();
      // The second part, then the same with a tool that hides its failure.
      tool.refusals['.1'] = code;
      await expectLater(
        keychain.write('cw2.a', long),
        throwsA(isA<LoginKeychainException>()),
      );
      // Read old head (1), pending (2), verify pending (3), verify part.0 (4),
      // and verify part.1 only when exitCode was 0 (5). The catch branch never
      // re-reads cw2.a.
      expect(tool.findCalls, code == 0 ? 5 : 4);
      expect(tool.findAccounts.where((a) => a == 'cw2.a'), hasLength(1));
      expect(await keychain.read('cw2.a'), 'old');
      expect(tool.items, hasLength(1));
    }
  });

  test('replacing multipart values journals both generations and keeps pending '
      'on refused deletion', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    await keychain.write('cw2.a', long);
    final firstHead = tool.items['cw2.a']!;
    final firstId = firstHead.split(':')[1];
    // Simulate a refused deletion of the old generation's first part.
    tool.deleteRefusals['$firstId.0'] = 51;
    await keychain.write('cw2.a', '$long!');
    final secondHead = tool.items['cw2.a']!;
    expect(tool.items['cw2.a.pending'], '$secondHead|$firstHead');
    expect(await keychain.read('cw2.a'), '$long!');

    // Once deletions succeed, the next write reclaims the old generation and
    // clears pending even when replacing with a single-item value.
    tool.deleteRefusals.clear();
    await keychain.write('cw2.a', 'short');
    expect(tool.items.keys, ['cw2.a']);
    expect(await keychain.read('cw2.a'), 'short');

    // Simulate a crash after swapping parts -> whole before dropping old parts.
    await keychain.write('cw2.a', long);
    final thirdHead = tool.items['cw2.a']!;
    final thirdId = thirdHead.split(':')[1];
    tool.deleteRefusals['$thirdId.0'] = 51;
    await keychain.write('cw2.a', 'tiny');
    expect(tool.items['cw2.a.pending'], thirdHead);
    // While stale cleanup still fails, overwrite/remove/read(null) fail closed
    // instead of dropping the pointer to orphaned parts.
    await expectLater(
      keychain.write('cw2.a', long),
      throwsA(isA<LoginKeychainException>()),
    );
    await expectLater(
      keychain.write('cw2.a', 'other'),
      throwsA(isA<LoginKeychainException>()),
    );
    await expectLater(
      keychain.remove('cw2.a'),
      throwsA(isA<LoginKeychainException>()),
    );
    expect(tool.items['cw2.a.pending'], thirdHead);
    expect(await keychain.read('cw2.a'), 'tiny');
    tool.deleteRefusals.clear();
    await keychain.remove('cw2.a');
    expect(tool.items, isEmpty);
  });

  test('timeout stops multipart cleanup at the first hung deletion', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    await keychain.write('cw2.a', long);
    final head = tool.items['cw2.a']!;
    final id = head.split(':')[1];
    tool.deleteRefusals['$id.0'] = -1;
    tool.calls.clear();
    await keychain.write('cw2.a', 'short');
    expect(tool.items['cw2.a.pending'], head);
    expect(
      tool.calls.where((c) => c == 'delete-generic-password'),
      hasLength(1),
    );
    tool.deleteRefusals.clear();
    await keychain.remove('cw2.a');
    expect(tool.items, isEmpty);
  });

  test('a crashed multipart write leaves a pending marker that the next write '
      'or remove reclaims', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    tool.items['cw2.a.pending'] = 'parts:0123456789abcdef:2';
    tool.items['cw2.a.0123456789abcdef.0'] = 'stale0';
    tool.items['cw2.a.0123456789abcdef.1'] = 'stale1';
    await keychain.write('cw2.a', 'fresh');
    expect(tool.items.keys, ['cw2.a']);
    expect(await keychain.read('cw2.a'), 'fresh');

    tool.items['cw2.a.pending'] = 'parts:fedcba9876543210:1';
    tool.items['cw2.a.fedcba9876543210.0'] = 'stale';
    await keychain.remove('cw2.a');
    expect(tool.items, isEmpty);
  });

  test('a refusal is a failure, never an absent secret', () async {
    final tool = FakeSecurity()..broken = 51;
    final keychain = LoginKeychain(tool: tool.call);
    final refused = throwsA(isA<LoginKeychainException>());
    await expectLater(keychain.read('cw2.a'), refused);
    await expectLater(keychain.write('cw2.a', 'x'), refused);
    await expectLater(keychain.remove('cw2.a'), refused);
    tool.broken = null;
    tool.items['cw2.a'] = 'of another program';
    await expectLater(keychain.read('cw2.a'), throwsFormatException);
  });

  test(
    'a removal that was cut short finishes reclaiming parts on read',
    () async {
      final tool = FakeSecurity();
      final keychain = LoginKeychain(tool: tool.call);
      await keychain.write('cw2.a', long);
      tool.items.remove(
        tool.items.keys.firstWhere((key) => key.endsWith('.0')),
      );
      expect(await keychain.read('cw2.a'), isNull);
      expect(tool.items, isEmpty);
    },
  );

  test('concurrent reads and writes serialize across instances', () async {
    final tool = FakeSecurity();
    final first = LoginKeychain(tool: tool.call);
    final second = LoginKeychain(tool: tool.call);
    final gate = Completer<void>();
    tool.gate = gate;
    final w1 = first.write('cw2.a', long);
    final r1 = second.read('cw2.a');
    final w2 = second.write('cw2.a', 'final');
    gate.complete();
    await Future.wait([w1, r1, w2]);
    expect(await first.read('cw2.a'), 'final');
    expect(tool.items.keys, ['cw2.a']);
  });

  test('a name that could end the command is refused', () async {
    final keychain = LoginKeychain(tool: FakeSecurity().call);
    for (final name in ['a b', 'a\nb', '', 'a"']) {
      await expectLater(keychain.write(name, 'x'), throwsArgumentError);
    }
  });

  test('servers, push and voice keep their secrets in it', () async {
    final tool = FakeSecurity();
    final keychain = LoginKeychain(tool: tool.call);
    final credentials = SecureEndpointCredentialBackend(storage: keychain);
    final credential = 'cw2.auth.${'a' * 64}';
    await credentials.write(credential, 'one');
    expect(await credentials.read(credential), 'one');
    final push = SecurePushSecrets(storage: keychain);
    await push.write('cw2.push.x', 'two');
    expect(await push.read('cw2.push.x'), 'two');
    final voice = SecureSpeechKeys(storage: keychain);
    await voice.write('custom https://voz.example/v1', 'three');
    expect(await voice.read('custom https://voz.example/v1'), 'three');
    expect(tool.items, hasLength(3));
    await credentials.remove(credential);
    await push.remove('cw2.push.x');
    await voice.write('custom https://voz.example/v1', null);
    expect(tool.items, isEmpty);
  });

  test('the real login keychain', () async {
    final keychain = LoginKeychain(service: 'com.verseles.codewalk.test-$pid');
    addTearDown(() => keychain.remove('cw2.a'));
    expect(await keychain.read('cw2.a'), isNull);
    for (final value in ['one', long, 'dois']) {
      await keychain.write('cw2.a', value);
      expect(await keychain.read('cw2.a'), value);
    }
    await keychain.remove('cw2.a');
    expect(await keychain.read('cw2.a'), isNull);
  }, skip: !Platform.isMacOS);
}
