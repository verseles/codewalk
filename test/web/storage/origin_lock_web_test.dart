@TestOn('browser')
library;

import 'dart:async';

import 'package:codewalk/platform/storage/origin_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('work under one lock name runs one at a time', () async {
    final order = <String>[];
    final started = Completer<void>();
    final gate = Completer<void>();
    final first = runExclusive('cw2.test.lock', () async {
      order.add('first start');
      started.complete();
      await gate.future;
      order.add('first end');
      return 1;
    });
    final second = runExclusive('cw2.test.lock', () async {
      order.add('second');
      return 2;
    });
    // The browser grants the lock in its own time, slowly on a busy host.
    await started.future;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(order, ['first start']);
    gate.complete();
    expect(await first, 1);
    expect(await second, 2);
    expect(order, ['first start', 'first end', 'second']);
  });

  test('a failure is rethrown and releases the lock', () async {
    await expectLater(
      runExclusive<void>('cw2.test.fail', () async => throw StateError('x')),
      throwsStateError,
    );
    expect(await runExclusive('cw2.test.fail', () async => 'next'), 'next');
  });
}
