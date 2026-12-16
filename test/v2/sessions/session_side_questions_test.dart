import 'dart:async';

import 'package:codewalk/app/workspace_chrome.dart';
import 'package:codewalk/app/workspace_chrome_controller.dart';
import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/session_builtin_commands.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_side_questions.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/features/sessions/sessions_controller.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_side_question.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

final class _Port implements SessionSideQuestionPort {
  @override
  final Object scope = Object();

  final asked = <String>[];
  final pending = <Completer<SessionSideAnswer>>[];

  @override
  bool get canAsk => true;

  @override
  Future<SessionSideAnswer> ask(String question) {
    asked.add(question);
    final answer = Completer<SessionSideAnswer>();
    pending.add(answer);
    return answer.future;
  }
}

void main() {
  test('/btw keeps the words after its name (#617)', () {
    expect(
      parseSessionBuiltinCommand('/btw where is the config?'),
      SessionBuiltinCommand.btw,
    );
    expect(
      sessionBuiltinArguments('/btw  where is\nthe config? '),
      'where is\nthe config?',
    );
    expect(sessionBuiltinArguments('/btw'), '');
  });

  testWidgets('the panel asks, waits and shows each answer', (tester) async {
    final port = _Port();
    final log = SideQuestionLog.forTest();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SideQuestionsPanel(log: log, port: () => port),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('side-questions-field')),
      'Which file?',
    );
    await tester.tap(find.byKey(const ValueKey('side-questions-send')));
    await tester.pump();
    expect(port.asked, ['Which file?']);
    expect(find.text('Which file?'), findsOneWidget);
    port.pending.single.complete((
      outcome: SessionSideQuestionOutcome.answered,
      text: 'lib/a.dart',
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('lib/a.dart', findRichText: true), findsWidgets);
    await tester.enterText(
      find.byKey(const ValueKey('side-questions-field')),
      'And?',
    );
    await tester.tap(find.byKey(const ValueKey('side-questions-send')));
    await tester.pump();
    port.pending.last.complete((
      outcome: SessionSideQuestionOutcome.failed,
      text: null,
    ));
    await tester.pumpAndSettle();
    expect(find.text('No answer. Try again.'), findsOneWidget);
    // An empty answer is no answer too.
    await tester.enterText(
      find.byKey(const ValueKey('side-questions-field')),
      'Empty?',
    );
    await tester.tap(find.byKey(const ValueKey('side-questions-send')));
    await tester.pump();
    port.pending.last.complete((
      outcome: SessionSideQuestionOutcome.answered,
      text: '  ',
    ));
    await tester.pumpAndSettle();
    expect(find.text('No answer. Try again.'), findsNWidgets(2));
  });

  testWidgets('the menu and /btw alone go back to the answers (#637)', (
    tester,
  ) async {
    final rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    final selecting = rig.sessions.selectProfile('profile_a');
    final row = rig.sources.single.row('one');
    rig.sources.single.respond([row]);
    await selecting;
    final directory = LiveDirectory();
    final live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: row,
      directory: directory,
    );
    addTearDown(live.dispose);
    final start = live.start();
    final handle = directory.grant(row.info.ref);
    await start;
    final health = EndpointHealthController(
      hosts: rig.hosts,
      now: () => tester.binding.clock.now().toUtc(),
    );
    addTearDown(health.dispose);
    final tabs = SessionTabsController(
      catalog: rig.sessions,
      store: SessionTabsStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    addTearDown(tabs.dispose);
    await tabs.initialize();
    final chrome = WorkspaceChromeController(
      health: health,
      catalog: rig.sessions,
      tabs: tabs,
    );
    addTearDown(chrome.dispose);
    final ref = row.info.ref;
    tabs.live(ref, () => live);
    chrome.locationChanged('/s/${ref.host.value}/${ref.nativeId}');

    late BuildContext page;
    Future<void> pump() async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider<SessionsController?>.value(
                value: rig.sessions,
              ),
              ChangeNotifierProvider<WorkspaceChromeController?>.value(
                value: chrome,
              ),
            ],
            child: Scaffold(
              appBar: AppBar(
                actions: const [WorkspaceAppBarActions(compact: true)],
              ),
              body: Builder(
                builder: (context) {
                  page = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final item = find.byKey(const ValueKey('workspace-side-questions'));
    Future<void> openMenu() async {
      await tester.tap(find.byKey(const ValueKey('workspace-actions')));
      await tester.pumpAndSettle();
    }

    // A server that does not answer side questions offers no item.
    await pump();
    await openMenu();
    expect(item, findsNothing);

    final port = _Port();
    handle.sideQuestions = port;
    unawaited(SideQuestionLog.of(ref, port.scope).ask(port, 'Which file?'));
    port.pending.single.complete((
      outcome: SessionSideQuestionOutcome.answered,
      text: 'lib/a.dart',
    ));
    await pump();
    await openMenu();
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
    final answer = find.textContaining('lib/a.dart', findRichText: true);
    expect(answer, findsWidgets);
    expect(port.asked, ['Which file?']);
    await tester.tap(find.byKey(const ValueKey('side-questions-close')));
    await tester.pumpAndSettle();
    expect(answer, findsNothing);
    await runSessionBuiltinCommand(page, SessionBuiltinCommand.btw, live: live);
    await tester.pumpAndSettle();
    expect(answer, findsWidgets);
    expect(port.asked, ['Which file?']);
  });
}
