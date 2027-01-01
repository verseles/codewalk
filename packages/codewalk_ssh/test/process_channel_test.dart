@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

final class _Ending extends Fake implements Process {
  final output = StreamController<List<int>>();
  final _exit = Completer<int>();
  @override
  // Closed by the channel.
  // ignore: close_sinks
  final IOSink stdin = IOSink(StreamController<List<int>>()..stream.drain());
  @override
  Stream<List<int>> get stdout => output.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;
  void exit() => _exit.complete(0);
}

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

  test('the end of the process ends it, whatever it complained', () async {
    final channel = await open(mode: 'quit');
    await channel.input.drain<void>();
    expect(await channel.exitCode, 3);
    channel.add([1]);
    await channel.close();
  });

  test('the last output is read after the end, and a later one is '
      'dropped', () async {
    final process = _Ending();
    final channel = ProcessChannel(process);
    final read = channel.input.expand((bytes) => bytes).toList();
    process.exit();
    final closing = channel.close();
    await channel.exitCode;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    process.output.add([1, 2]);
    await closing;
    expect(await read, [1, 2]);
    // A child that it left behind still writes.
    process.output.add([3]);
    await process.output.close();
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
