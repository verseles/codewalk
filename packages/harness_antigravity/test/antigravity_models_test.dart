import 'dart:convert';
import 'dart:io';

import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

final class _ModelsShell implements AntigravityShell {
  _ModelsShell(this.stdout, this.exitCode);

  final List<int> stdout;
  final int? exitCode;

  @override
  Future<AntigravityShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async => AntigravityShellResult(
    exitCode: exitCode,
    stdout: stdout,
    stderr: utf8.encode('Fetching available models...\n'),
  );

  @override
  Future<AntigravityProcess> start(String script, List<String> args) =>
      throw UnsupportedError('model discovery is a one-shot command');
}

void main() {
  final fixture = File('test/fixtures/v1_6_1/agy_models.txt');

  test('discover parses the agy 1.6.1 model listing', () async {
    final models = await AntigravityModels.discover(
      _ModelsShell(fixture.readAsBytesSync(), 0),
      '/bin/agy',
    );
    expect(models!.models, hasLength(8));
    final neon = models.models.first;
    expect(neon.id, 'gemini-4-neon');
    expect(neon.label, 'Gemini Neon');
    expect(neon.variants, unorderedEquals(['low', 'medium', 'high', 'xhigh']));
    final orchestrator = models.models.singleWhere(
      (m) => m.id == 'gemini-pro-orchestrator-neon',
    );
    expect(orchestrator.label, 'Orchestrator (Neon)');
    expect(orchestrator.variants, isEmpty);
    expect(
      models.models.last.variants,
      unorderedEquals(['low', 'medium', 'high']),
    );
    expect(models.selection.modelId, isNull);
  });

  test('discover ignores a listing from a failed command', () async {
    expect(
      await AntigravityModels.discover(
        _ModelsShell(fixture.readAsBytesSync(), 1),
        '/bin/agy',
      ),
      isNull,
    );
  });

  test('discover returns null for an unexpected stdout format', () async {
    expect(
      await AntigravityModels.discover(
        _ModelsShell(utf8.encode('gemini-4-neon  Gemini Neon\n'), 0),
        '/bin/agy',
      ),
      isNull,
    );
  });

  test('discover throws when the command has no exit status', () async {
    await expectLater(
      AntigravityModels.discover(
        _ModelsShell(fixture.readAsBytesSync(), null),
        '/bin/agy',
      ),
      throwsA(
        isA<AntigravityRunException>()
            .having((error) => error.operation, 'operation', 'models')
            .having((error) => error.exitCode, 'exitCode', isNull),
      ),
    );
  });
}
