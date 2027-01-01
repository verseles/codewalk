@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:test/test.dart';

void main() {
  Future<ProcessChannel> open({
    String mode = 'echo',
    Duration patience = const Duration(seconds: 20),
  }) async {
    final process = await Process.start(Platform.resolvedExecutable, [
      File('test/support/relay_child.dart').absolute.path,
      mode,
    ]);
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    return ProcessChannel(process, patience: patience);
  }

  test('carries bytes both ways, and closing it ends the process', () async {
    final channel = await open();
    final read = channel.input.transform(latin1.decoder).join();
    final sent = List.generate(200000, (i) => i & 127);
    channel.add(sent);
    await channel.close();
    // Its input ended, and it went by itself.
    expect(await channel.exitCode, 0);
    expect(
      (await read).replaceFirst(RegExp(r'^pid \d+\r?\n'), ''),
      latin1.decode(sent),
    );
    // Neither does anything any more.
    channel.add([1]);
    await channel.close();
  });

  test('the end of the process ends it, with the last it said', () async {
    final channel = await open(mode: 'quit');
    await channel.input.drain<void>();
    expect(await channel.exitCode, 3);
    final said = utf8.decode(channel.errors);
    expect(said, endsWith('xthe end'));
    expect(said, hasLength(ProcessChannel.maxErrorBytes));
    channel.add([1]);
    await channel.close();
  });

  test('a process that goes on without input is ended', () async {
    final channel = await open(
      mode: 'deaf',
      patience: const Duration(milliseconds: 200),
    );
    final ended = channel.input.drain<void>();
    await channel.close();
    expect(await channel.exitCode, isNot(0));
    await ended;
  });

  test('one that nobody reads still ends', () async {
    final channel = await open();
    final reading = channel.input.listen((_) {})..pause();
    channel.add(List.filled(1 << 20, 65));
    await channel.close();
    expect(await channel.exitCode, 0);
    await reading.cancel();
  });
}
