import 'package:codewalk/features/sessions/session_context_refresh.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late List<(String, CatalogTask)> reads;
  late List<(String, SessionContextSnapshot)> published;
  late SessionContextRefresh refresh;
  late DateTime clock;

  SessionContextRefresh create({void Function()? failed}) =>
      SessionContextRefresh(
        read: (directory) {
          final task = CatalogTask();
          reads.add((directory, task));
          return task;
        },
        publish: (directory, snapshot) => published.add((directory, snapshot)),
        failed: failed,
        now: () => clock,
      );

  setUp(() {
    reads = [];
    published = [];
    clock = DateTime.utc(2026, 10, 26);
    refresh = create();
  });

  testWidgets('a pass with a failed read says so until a good one', (
    tester,
  ) async {
    var failures = 0;
    refresh = create(failed: () => failures++);
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.unavailable),
    );
    await tester.pump();
    expect(refresh.failing, isTrue);
    expect(failures, 1);
    refresh.refresh();
    expect(refresh.failing, isFalse);
    await tester.pump(Duration.zero);
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
    expect(refresh.failing, isFalse);
    expect(failures, 1);
  });

  testWidgets('contexts are read one at a time and new ones at once', (
    tester,
  ) async {
    refresh.track(['/a', '/b']);
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(reads.map((r) => r.$1), ['/a']);
    reads.single.$2.completion.complete(Page(items: const []));
    await tester.pump();
    expect(reads.map((r) => r.$1), ['/a', '/b']);
    reads.last.$2.completion.complete(
      Page(items: const [], nextCursor: 'next'),
    );
    await tester.pump();
    expect(published.map((p) => (p.$1, p.$2.complete)), [
      ('/a', true),
      // An empty page ends the list even with a cursor.
      ('/b', true),
    ]);
    // Known contexts are not read again on a track alone.
    refresh.track(['/a', '/b'], known: {'/a', '/b'});
    await tester.pump(Duration.zero);
    expect(reads, hasLength(2));
  });

  testWidgets('server changes coalesce into one pass after the interval', (
    tester,
  ) async {
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.single.$2.completion.complete(Page(items: const []));
    await tester.pump();
    refresh
      ..changed()
      ..changed()
      ..changed();
    await tester.pump(const Duration(seconds: 9));
    expect(reads, hasLength(1));
    clock = clock.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
    expect(reads, hasLength(2));
  });

  testWidgets('a fourth automatic pass runs after three unavailable failures', (
    tester,
  ) async {
    var failures = 0;
    refresh = create(failed: () => failures++);
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    expect(reads, hasLength(1));
    reads.last.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.unavailable),
    );
    await tester.pump();
    for (final (seconds, expected) in [(10, 2), (20, 3)]) {
      clock = clock.add(Duration(seconds: seconds));
      await tester.pump(Duration(seconds: seconds));
      expect(reads, hasLength(expected));
      reads.last.$2.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.unavailable),
      );
      await tester.pump();
    }
    clock = clock.add(const Duration(seconds: 40));
    await tester.pump(const Duration(seconds: 40));
    expect(reads, hasLength(4));
    expect(failures, 3);
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
    expect(refresh.failing, isFalse);
  });

  testWidgets('a cancelled failure does not count and changed resumes', (
    tester,
  ) async {
    var failures = 0;
    refresh = create(failed: () => failures++);
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.cancelled),
    );
    await tester.pump();
    expect(refresh.failing, isFalse);
    expect(failures, 0);
    // No automatic pass until the reload ends.
    await tester.pump(const Duration(minutes: 1));
    expect(reads, hasLength(1));
    refresh.changed();
    await tester.pump(Duration.zero);
    expect(reads, hasLength(2));
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
    expect(published, hasLength(1));
  });

  testWidgets('a synchronous cancelled read start is not a failure', (
    tester,
  ) async {
    var failures = 0;
    var starts = 0;
    final interrupted = SessionContextRefresh(
      read: (_) {
        starts++;
        throw const SessionCatalogException(SessionCatalogFailure.cancelled);
      },
      publish: (directory, snapshot) => published.add((directory, snapshot)),
      failed: () => failures++,
      now: () => clock,
    );
    interrupted.track(['/a']);
    await tester.pump(Duration.zero);
    expect(starts, 1);
    expect(failures, 0);
    expect(interrupted.failing, isFalse);
    await tester.pump(const Duration(minutes: 1));
    expect(starts, 1);
    interrupted.changed();
    await tester.pump(Duration.zero);
    expect(starts, 2);
    interrupted.cancel();
  });

  testWidgets('authenticationRequired stops until an explicit refresh', (
    tester,
  ) async {
    var failures = 0;
    refresh = create(failed: () => failures++);
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.single.$2.completion.completeError(
      const SessionCatalogException(
        SessionCatalogFailure.authenticationRequired,
      ),
    );
    await tester.pump();
    expect(refresh.failing, isTrue);
    expect(failures, 1);
    await tester.pump(const Duration(minutes: 1));
    refresh.changed();
    await tester.pump(const Duration(minutes: 1));
    expect(reads, hasLength(1));
    refresh.refresh();
    await tester.pump(Duration.zero);
    expect(reads, hasLength(2));
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
    expect(refresh.failing, isFalse);
  });

  testWidgets('eight failed passes stop the automatic passes', (tester) async {
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.last.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.unavailable),
    );
    await tester.pump();
    var expected = 1;
    for (final seconds in [10, 20, 40, 80, 160, 160, 160]) {
      clock = clock.add(Duration(seconds: seconds));
      await tester.pump(Duration(seconds: seconds));
      expected++;
      expect(reads, hasLength(expected));
      reads.last.$2.completion.completeError(
        const SessionCatalogException(SessionCatalogFailure.unavailable),
      );
      await tester.pump();
    }
    expect(reads, hasLength(8));
    await tester.pump(const Duration(hours: 1));
    expect(reads, hasLength(8));
    refresh.changed();
    await tester.pump(const Duration(hours: 1));
    expect(reads, hasLength(8));
    refresh.refresh();
    await tester.pump(Duration.zero);
    expect(reads, hasLength(9));
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
  });

  testWidgets('a rate limit waits the capped 160 s at once', (tester) async {
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.rateLimited),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 159));
    expect(reads, hasLength(1));
    clock = clock.add(const Duration(seconds: 160));
    await tester.pump(const Duration(seconds: 1));
    expect(reads, hasLength(2));
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
  });

  testWidgets('changed during a backoff does not shorten the wait', (
    tester,
  ) async {
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    reads.single.$2.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.unavailable),
    );
    await tester.pump();
    refresh.changed();
    await tester.pump(const Duration(seconds: 9));
    expect(reads, hasLength(1));
    clock = clock.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
    expect(reads, hasLength(2));
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
  });

  testWidgets('a refresh asked during a pass runs after it, however it ends', (
    tester,
  ) async {
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    for (final failure in [
      SessionCatalogFailure.incompatibleResponse,
      SessionCatalogFailure.unavailable,
      SessionCatalogFailure.cancelled,
    ]) {
      final before = reads.length;
      refresh.refresh();
      reads.last.$2.completion.completeError(SessionCatalogException(failure));
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(reads, hasLength(before + 1), reason: failure.name);
    }
    reads.last.$2.completion.complete(Page(items: const []));
    await tester.pump();
    expect(refresh.failing, isFalse);
    await tester.pump(const Duration(minutes: 5));
    expect(reads, hasLength(4));
  });

  testWidgets('a cancelled pass drops its late answer and its read', (
    tester,
  ) async {
    refresh.track(['/a']);
    await tester.pump(Duration.zero);
    final task = reads.single.$2;
    refresh.cancel();
    expect(task.cancelled, isTrue);
    task.completion.complete(Page(items: const []));
    await tester.pump();
    expect(published, isEmpty);
    refresh.changed();
    await tester.pump(const Duration(minutes: 1));
    expect(reads, hasLength(1));
  });
}
