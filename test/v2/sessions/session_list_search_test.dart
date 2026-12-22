import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/project_contexts_controller.dart';
import 'package:codewalk/features/sessions/sessions_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

/// A server that searches its conversations, each search held until the test
/// answers it.
class _Source extends CatalogSource implements SessionListCapabilitySource {
  _Source(super.profile, {required this.native});
  final bool native;
  final searches = <({SessionQuery query, CatalogTask task})>[];

  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: OpenValue.known(native ? Support.native : Support.unavailable),
      verified: true,
    ),
  };

  @override
  CatalogTask list(SessionQuery query) {
    if (query.search == null) return super.list(query);
    final task = CatalogTask();
    searches.add((query: query, task: task));
    return task;
  }

  void found(List<SessionSummary> rows) =>
      searches.last.task.completion.complete(Page(items: rows));
}

class _Rig extends CatalogRig {
  _Rig({required this.native});
  final bool native;

  @override
  CatalogSource create(EndpointProfile profile, EndpointCredential credential) {
    final source = _Source(profile, native: native);
    sources.add(source);
    return source;
  }

  _Source get source => sources.last as _Source;
}

typedef _App = ({
  AppDependencies dependencies,
  _Rig rig,
  V2Localizations l10n,
  ProjectContextsController contexts,
});

/// The session list over a server whose project alpha is shown; a compact
/// window opens its drawer.
Future<_App> _open(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool native = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = _Rig(native: native);
  addTearDown(rig.dispose);
  await rig.save('a');
  await rig.save('b');
  final dependencies = createAppDependencies(
    initialLink: Uri(path: '/sessions'),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: LiveDirectory.new,
    metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
  );
  await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
  await showSessionList(tester);
  final read = dependencies.sessions!.selectProfile('profile_a');
  final source = rig.source;
  source.respond([
    source.row('one', directory: '/work/alpha', title: 'Needle one'),
    source.row('two', directory: '/work/alpha', title: 'Other'),
  ]);
  await read;
  await tester.pumpAndSettle();
  await showSessionList(tester);
  await tester.pumpAndSettle();
  return (
    dependencies: dependencies,
    rig: rig,
    l10n: dependencies.localizations.current,
    contexts: tester
        .element(find.byType(SessionsPage))
        .read<ProjectContextsController>(),
  );
}

/// Types [text] and waits out the pause, so its search was asked for.
Future<void> _type(WidgetTester tester, String text) async {
  final field = find.byKey(const ValueKey('sessions-search-field'));
  if (field.evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('sessions-search')));
    await tester.pump();
  }
  await tester.enterText(field, text);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Finder _found(CatalogSource source, String id) =>
    find.byKey(ValueKey('found-${source.row(id).info.ref.storageKey}'));

Finder _listed(CatalogSource source, String id) =>
    find.byKey(ValueKey('live-open-${source.row(id).info.ref.storageKey}'));

final _loading = find.byKey(const ValueKey('sessions-search-loading'));

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  for (final size in const [Size(360, 740), Size(1280, 800)]) {
    testWidgets('lists the matches of the whole server at ${size.width}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final app = await _open(tester, size: size);
      final source = app.rig.source;
      await tester.tap(find.byKey(const ValueKey('sessions-search')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('sessions-search-field')),
        'needle',
      );
      await tester.pump();
      // The project's own rows never wait for the server.
      expect(_listed(source, 'one'), findsOneWidget);
      expect(_listed(source, 'two'), findsNothing);
      expect(source.searches, isEmpty);
      expect(_loading, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
      expect(source.searches.single.query.search, 'needle');
      expect(source.searches.single.query.limit, 30);
      expect(find.text(app.l10n.sessionsSearchElsewhere), findsNothing);
      final long = 'Needle ${'far away ' * 20}';
      source.found([
        source.row('one', directory: '/work/alpha', title: 'Needle one'),
        source.row('far', directory: '/srv/${'long' * 12}', title: long),
        source.row('child', directory: '/srv/far', parent: 'far'),
        source.row('bare', title: 'Needle bare'),
        SessionSummary(
          info: source.row('old', directory: '/srv/far').info,
          archivedAt: DateTime.utc(2026),
        ),
      ]);
      await tester.pumpAndSettle();
      expect(_loading, findsNothing);
      expect(
        tester.getSemantics(find.text(app.l10n.sessionsSearchElsewhere)),
        isSemantics(isHeader: true),
      );
      expect(_found(source, 'far'), findsOneWidget);
      expect(_found(source, 'bare'), findsOneWidget);
      expect(find.text('long' * 12), findsOneWidget);
      // Neither a row already listed, a sub-agent's nor an archived one.
      for (final id in ['one', 'child', 'old']) {
        expect(_found(source, id), findsNothing);
      }
      expect(
        tester.getTopLeft(_found(source, 'far')).dy,
        greaterThan(tester.getTopLeft(_listed(source, 'one')).dy),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await _close(tester);
    });
  }

  testWidgets('a match in another open project shows once', (tester) async {
    final app = await _open(tester);
    final source = app.rig.source;
    // Alpha stays open below beta, with its rows as a preview.
    expect(await app.contexts.openContext('/work/beta'), isTrue);
    await tester.pumpAndSettle();
    await _type(tester, 'needle');
    source.found([
      source.row('one', directory: '/work/alpha', title: 'Needle one'),
      source.row('deep', directory: '/work/alpha', title: 'Needle deep'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Needle one'), findsOneWidget);
    // Not among the rows read for alpha, it comes from the search.
    expect(_found(source, 'deep'), findsOneWidget);
    expect(find.text(app.l10n.messageForwardNoMatch), findsNothing);
    await _close(tester);
  });

  testWidgets('no other match says nothing, and none at all one line', (
    tester,
  ) async {
    final app = await _open(tester);
    final source = app.rig.source;
    await _type(tester, 'needle');
    source.found([source.row('one', directory: '/work/alpha')]);
    await tester.pumpAndSettle();
    expect(find.text(app.l10n.sessionsSearchElsewhere), findsNothing);
    expect(find.text(app.l10n.messageForwardNoMatch), findsNothing);
    await _type(tester, 'nothing');
    expect(find.text(app.l10n.messageForwardNoMatch), findsNothing);
    source.found([]);
    await tester.pumpAndSettle();
    expect(find.text(app.l10n.messageForwardNoMatch), findsOneWidget);
    // Clearing the search takes the section away.
    await tester.tap(find.byKey(const ValueKey('sessions-search-clear')));
    await tester.pumpAndSettle();
    expect(find.text(app.l10n.messageForwardNoMatch), findsNothing);
    expect(source.searches, hasLength(2));
    await _close(tester);
  });

  testWidgets('a failed search keeps the local rows and offers Retry', (
    tester,
  ) async {
    final app = await _open(tester, size: const Size(360, 740));
    final source = app.rig.source;
    await _type(tester, 'needle');
    source.searches.last.task.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.timeout),
    );
    await tester.pumpAndSettle();
    expect(_listed(source, 'one'), findsOneWidget);
    expect(find.text(app.l10n.sessionsSearchElsewhereFailed), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sessions-search-retry')));
    await tester.pump();
    expect(_loading, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 350));
    expect(source.searches, hasLength(2));
    source.found([source.row('far', directory: '/srv/far')]);
    await tester.pumpAndSettle();
    expect(find.text(app.l10n.sessionsSearchElsewhereFailed), findsNothing);
    expect(_found(source, 'far'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('without the capability only the project is searched', (
    tester,
  ) async {
    final app = await _open(tester, native: false);
    final source = app.rig.source;
    await _type(tester, 'nothing');
    await tester.pumpAndSettle();
    expect(source.searches, isEmpty);
    expect(_loading, findsNothing);
    expect(find.text(app.l10n.messageForwardNoMatch), findsNothing);
    expect(find.text(app.l10n.sessionsSearchElsewhere), findsNothing);
    await _close(tester);
  });

  testWidgets('a late answer to an older text never shows', (tester) async {
    final app = await _open(tester);
    final source = app.rig.source;
    await _type(tester, 'nee');
    final old = source.searches.single.task;
    await _type(tester, 'needle');
    expect(old.cancelled, isTrue);
    old.completion.complete(
      Page(items: [source.row('stale', directory: '/srv/far')]),
    );
    await tester.pump();
    expect(_found(source, 'stale'), findsNothing);
    expect(_loading, findsOneWidget);
    source.found([source.row('far', directory: '/srv/far')]);
    await tester.pumpAndSettle();
    expect(_found(source, 'far'), findsOneWidget);
    expect(_found(source, 'stale'), findsNothing);
    await _close(tester);
  });

  testWidgets('another server drops the results and searches again', (
    tester,
  ) async {
    final app = await _open(tester, size: const Size(1280, 800));
    final first = app.rig.source;
    await _type(tester, 'needle');
    first.found([first.row('far', directory: '/srv/far', title: 'Needle far')]);
    await tester.pumpAndSettle();
    expect(find.text('Needle far'), findsOneWidget);
    // A second search is still on its way when the server changes.
    await _type(tester, 'needle f');
    final late = first.searches.last.task;
    final read = app.dependencies.sessions!.selectProfile('profile_b');
    final second = app.rig.source;
    expect(second, isNot(same(first)));
    second.respond([second.row('b', directory: '/work/b', title: 'B')]);
    await read;
    late.completion.complete(
      Page(
        items: [first.row('late', directory: '/srv/far', title: 'Late')],
      ),
    );
    await tester.pump();
    expect(find.text('Late'), findsNothing);
    expect(find.text('Needle far'), findsNothing);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    expect(second.searches.single.query.search, 'needle f');
    second.found([second.row('there', directory: '/srv/b')]);
    await tester.pumpAndSettle();
    expect(_found(second, 'there'), findsOneWidget);
    expect(find.text('Late'), findsNothing);
    await _close(tester);
  });

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    testWidgets('a match opens with its project, not open yet, at '
        '${size.width}', (tester) async {
      final app = await _open(tester, size: size);
      final source = app.rig.source;
      await _type(tester, 'needle');
      final far = source.row('far', directory: '/srv/far', title: 'Needle far');
      source.found([far]);
      await tester.pumpAndSettle();
      expect(app.contexts.open, ['/work/alpha']);
      await tester.tap(_found(source, 'far'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        app.dependencies.router.routeInformationProvider.value.uri.path,
        '/s/profile_a/ses_far',
      );
      expect(sessionListDrawerOpen(tester), isFalse);
      source.reads.last.$2.completion.complete(far);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(app.contexts.active, '/srv/far');
      expect(app.contexts.open, containsAll(['/work/alpha', '/srv/far']));
      expect(app.contexts.viewOf('/srv/far'), far.info.ref);
      expect(app.contexts.query, 'needle');
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }
}
