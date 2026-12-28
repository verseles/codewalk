import 'dart:convert';
import 'dart:io';

import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

void main() {
  test('each recorded ACP message round trips with its original id type', () {
    var files = 0;
    for (final file in Directory(
      'test/fixtures/v1_6_1',
    ).listSync().whereType<File>()) {
      if (!file.path.endsWith('.jsonl')) continue;
      files++;
      for (final line in file.readAsLinesSync()) {
        final msg = jsonDecode(line)['msg'] as AcpJson;
        final parsed = AcpMessage.parse(jsonEncode(msg));
        expect(jsonDecode(parsed.encode()), msg);
        expect(switch (parsed) {
          AcpRequest(:final id) => id,
          AcpResponse(:final id) => id,
          AcpNotification() => null,
        }, msg['id']);
      }
    }
    expect(files, greaterThanOrEqualTo(10));
  });

  test('typed ids, unknown methods, framing, client id and list guards', () {
    for (final id in [1, '1']) {
      final request = AcpRequest(id, 'unknown', {'text': 'a\nb'});
      expect(request.encode(), isNot(contains('\n')));
      final reply =
          AcpMessage.parse(request.unsupported().encode()) as AcpResponse;
      expect(reply.id, id);
      expect(reply.error?.code, -32601);
    }
    final ids = AcpIds('run-1');
    expect(ids.next(), 'cw.run-1.1');
    expect(ids.next(), 'cw.run-1.2');
    expect(() => AcpIds('../'), throwsArgumentError);
    expect(() => AcpRequest('1', AcpMethod.list, {}), throwsArgumentError);
    expect(
      () => AcpMessage.parse('{"jsonrpc":"2.0","id":true,"result":{}}'),
      throwsFormatException,
    );
    expect(
      () =>
          AcpMessage.parse('{"jsonrpc":"2.0","id":1,"result":null,"error":{}}'),
      throwsFormatException,
    );
    expect(AcpRequest.initialize('cw.init.1').params['clientCapabilities'], {
      'elicitation': {'form': {}},
    });
  });

  test('cursor counts complete UTF-8 bytes across arbitrary split points', () {
    final bytes = utf8.encode('á🌕\r\npart');
    for (var i = 0; i <= bytes.length; i++) {
      final splitter = AntigravityLineSplitter(offset: 5);
      final line = [
        ...splitter.add(bytes.sublist(0, i)),
        ...splitter.add(bytes.sublist(i)),
      ].single;
      expect(line, (text: 'á🌕', byteLength: 8, offsetAfter: 13));
      expect(splitter.pending, utf8.encode('part'));
      splitter.retreat(8);
      expect(
        AntigravityCursor(runId: 'r', offset: splitter.offset),
        AntigravityCursor(runId: 'r', offset: 5),
      );
    }
  });

  test('probe gates Linux, versions and logind policy separately', () {
    AntigravityProbe probe(
      String version, {
      String os = 'Linux',
      bool linger = true,
    }) => AntigravityProbe.fromJson({
      'os': os,
      'version': version,
      'killUserProcesses': true,
      'linger': linger,
      'sshConnectionSet': true,
      'helpers': {
        'setsid': true,
        'systemd-run': true,
        'mkfifo': true,
        'tail': true,
        'timeout': true,
        'flock': true,
      },
    });
    for (final v in ['1.6.0', 'v1.6.1', '1.5.99', '0.99.99']) {
      expect(probe(v).compatible, isFalse);
    }
    for (final v in ['1.6.1', '1.10.0', '2.0.0']) {
      expect(probe(v).compatible, isTrue);
      expect(probe(v, os: 'Darwin').canKeepRunning, isFalse);
      expect(probe(v, linger: false).canDetach, isFalse);
      expect(probe(v).canKeepRunning, isTrue);
    }
  });

  test('on this computer it needs neither SSH nor lingering (#763)', () {
    AntigravityProbe probe({String os = 'Linux', bool local = true}) =>
        AntigravityProbe.fromJson({
          'os': os,
          'version': '1.6.1',
          'killUserProcesses': true,
          'linger': false,
          'sshConnectionSet': false,
          'local': local,
          'helpers': {
            'setsid': true,
            'mkfifo': true,
            'tail': true,
            'timeout': true,
            'flock': true,
          },
        });
    expect(probe().canKeepRunning, isTrue);
    expect(probe(local: false).canKeepRunning, isFalse);
    expect(probe(os: 'Darwin').canKeepRunning, isFalse);
  });
}
