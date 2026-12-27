import 'dart:async';

import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/features/sessions/session_plan_card.dart';
import 'package:codewalk/features/sessions/session_subagent_capsule.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_permission_reply.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';

ApprovalChoice _choice(String id, {required bool allows}) => ApprovalChoice(
  id: id,
  label: id,
  allows: allows,
  acceptsNote: !allows,
  scope: const OpenValue.known(ApprovalScope.once),
  resolutionScope: const OpenValue.known(ResolutionScope.request),
);

InteractionRequest _plan(
  SessionRef ref,
  String id, {
  SessionRef? origin,
  String? plan = '# Steps\n\n1. Read **a.txt**\n2. Append a line',
  bool partial = false,
}) => InteractionRequest(
  id: InteractionId(id),
  owner: SessionOwner(ref, origin: origin),
  kind: const OpenValue.known(InteractionKind.planApproval),
  title: 'NativeToolName',
  choices: [_choice('go', allows: true), _choice('stay', allows: false)],
  subject: CanonicalValue({'plan': ?plan, if (partial) 'partial': true}),
);

final _longPlan = [
  for (var i = 1; i <= 80; i++) '$i. Step number $i of a long plan',
].join('\n');

Finder _key(String key) => find.byKey(ValueKey('live-plan-$key'));

void main() {
  final l10n = V2LocalizationsEn();
  late CatalogRig rig;
  late LiveDirectory directory;
  late SessionLiveController live;
  late SessionRef ref;
  late LiveHandle handle;

  setUp(() async {
    rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    directory = LiveDirectory();
    final summary = CatalogSource(profile('a')).row('one');
    ref = summary.info.ref;
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
    );
  });
  tearDown(() {
    live.dispose();
    rig.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void window(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  SessionLiveView view(List<InteractionRequest> requests) => SessionLiveView(
    session: ref,
    phase: SessionLivePhase.live,
    lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
    state: liveState(ref, interactions: requests),
  );

  Widget app(Widget home) => MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: home,
  );

  Future<void> show(
    WidgetTester tester,
    List<InteractionRequest> requests, {
    Size size = const Size(360, 800),
    double maxHeight = 300,
  }) async {
    window(tester, size);
    final opening = live.start();
    handle = directory.grant(ref)..replyAvailable = true;
    await opening;
    handle.emit(view(requests));
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SessionPlanCards(live: live, maxHeight: maxHeight),
        ),
      ),
    );
    await settle(tester);
  }

  /// Mounts the whole live page with [requests] pending.
  Future<void> page(
    WidgetTester tester,
    List<InteractionRequest> requests,
    Size size,
  ) async {
    window(tester, size);
    await tester.pumpWidget(app(SessionLivePage(controller: live)));
    await tester.pump();
    handle = directory.grant(ref, outbox: FakeOutbox())..replyAvailable = true;
    await tester.pump();
    handle.emit(view(requests));
    await settle(tester);
  }

  testWidgets('shows the plan as Markdown and approves it', (tester) async {
    await show(tester, [_plan(ref, 'p')]);
    expect(find.text(l10n.livePlanTitle), findsOneWidget);
    expect(find.text('NativeToolName'), findsNothing);
    expect(find.byType(CanonicalMessageBody), findsOneWidget);
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.textContaining('Append a line'), findsOneWidget);
    expect(find.text(l10n.livePlanApprove), findsOneWidget);

    await tester.tap(_key('go-p'));
    await settle(tester);
    expect(handle.replies.single.$2, 'go');
    expect(handle.replies.single.$3, isNull);
    expect(find.text(l10n.livePermissionSent), findsOneWidget);
    expect(tester.widget<FilledButton>(_key('go-p')).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps planning with a note, or without one', (tester) async {
    await show(tester, [_plan(ref, 'p'), _plan(ref, 'q')], maxHeight: 700);
    await tester.tap(_key('stay-p'));
    await settle(tester);
    expect(handle.replies, isEmpty);
    await tester.enterText(_key('note-p'), ' Add tests first ');
    await tester.pump();
    await tester.ensureVisible(_key('note-send-p'));
    await tester.tap(_key('note-send-p'));
    await settle(tester);
    expect(handle.replies.single.$1.value, 'p');
    expect(handle.replies.single.$2, 'stay');
    expect(handle.replies.single.$3, 'Add tests first');

    await tester.ensureVisible(_key('stay-q'));
    await tester.tap(_key('stay-q'));
    await settle(tester);
    await tester.ensureVisible(_key('note-send-q'));
    await tester.tap(_key('note-send-q'));
    await settle(tester);
    expect(handle.replies.last.$1.value, 'q');
    expect(handle.replies.last.$3, isNull);
  });

  testWidgets('a plan may be approved with the mode to go on in (#723)', (
    tester,
  ) async {
    final plan = _plan(ref, 'p');
    await show(tester, [
      InteractionRequest(
        id: plan.id,
        owner: plan.owner,
        kind: plan.kind,
        title: plan.title,
        choices: [
          plan.choices.first,
          ApprovalChoice(
            id: 'go-edits',
            label: 'x',
            allows: true,
            scope: const OpenValue.known(ApprovalScope.session),
            resolutionScope: const OpenValue.known(ResolutionScope.session),
            permissionPolicy: 'acceptEdits',
          ),
          plan.choices.last,
        ],
        subject: plan.subject,
      ),
    ]);
    expect(find.text(l10n.livePlanApprove), findsOneWidget);
    final label = find.text(
      l10n.livePlanApproveMode(l10n.permissionPolicyAcceptEdits),
    );
    await tester.ensureVisible(label);
    await tester.tap(label);
    await settle(tester);
    expect(handle.replies.single.$2, 'go-edits');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file opens from the card and from its window', (tester) async {
    const inside = '/srv/app/lib/main.dart';
    final opened = <String>[];
    window(tester, const Size(360, 800));
    final opening = live.start();
    handle = directory.grant(ref)..replyAvailable = true;
    await opening;
    handle.emit(view([_plan(ref, 'p', plan: 'Edit $inside first.')]));
    await tester.pumpWidget(
      app(
        Scaffold(
          body: FileLinkScope(
            root: '/srv/app',
            child: SessionPlanCards(
              live: live,
              onTapFilePath: (path, _, _) => opened.add(path),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tapOnText(find.textRange.ofSubstring(inside));
    await settle(tester);
    expect(opened, [inside]);
    await tester.tap(_key('read-p'));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring(inside).last);
    await settle(tester);
    expect(opened, [inside, inside]);
  });

  testWidgets('a titled link of the plan opens its file (#747)', (tester) async {
    final opened = <(String, int?)>[];
    final opening = live.start();
    handle = directory.grant(ref)..replyAvailable = true;
    await opening;
    handle.emit(view([_plan(ref, 'p', plan: 'See [the guide](docs/a.md:7).')]));
    await tester.pumpWidget(
      app(
        Scaffold(
          body: FileLinkScope(
            root: '/srv/app',
            child: SessionPlanCards(
              live: live,
              onTapFilePath: (path, line, _) => opened.add((path, line)),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tapOnText(find.textRange.ofSubstring('the guide'));
    await settle(tester);
    expect(opened, [('docs/a.md', 7)]);
  });

  testWidgets('the note cannot change while it is being sent', (tester) async {
    await show(tester, [_plan(ref, 'p')], maxHeight: 700);
    await tester.tap(_key('stay-p'));
    await settle(tester);
    await tester.enterText(_key('note-p'), 'Add tests first');
    final reply = Completer<SessionPermissionReplyState>();
    handle.replyAction = (_, _) => reply.future;
    await tester.tap(_key('note-send-p'));
    await settle(tester);
    expect(tester.widget<TextField>(_key('note-p')).enabled, isFalse);
    expect(
      tester.widget<TextButton>(find.byType(TextButton)).onPressed,
      isNull,
    );
    reply.complete(
      const SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.unconfirmed,
      ),
    );
    await settle(tester);
    expect(tester.widget<TextField>(_key('note-p')).enabled, isTrue);
    expect(find.text('Add tests first'), findsOneWidget);
  });

  testWidgets('a reply that fails says so and keeps the note', (tester) async {
    await show(tester, [_plan(ref, 'p')], maxHeight: 700);
    Future<void> answer(SessionPermissionReplyState state) async {
      handle.replyAction = (_, _) async => state;
      await tester.ensureVisible(_key('note-send-p'));
      await tester.tap(_key('note-send-p'));
      await settle(tester);
    }

    CommandReceipt refused(String type) => CommandReceipt.rejected(
      id: const CommandId('c'),
      owner: SessionOwner(ref),
      error: ErrorInfo(
        kind: const OpenValue.known(ErrorKind.protocol),
        rawType: type,
        rawMessage: 'never shown',
      ),
    );

    await tester.tap(_key('stay-p'));
    await settle(tester);
    await tester.enterText(_key('note-p'), 'Add tests first');
    await answer(
      const SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.unconfirmed,
      ),
    );
    expect(find.text(l10n.livePermissionUnconfirmed), findsOneWidget);
    await answer(
      SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.refused,
        receipt: refused('Other'),
      ),
    );
    expect(find.text(l10n.livePermissionRefused), findsOneWidget);
    await answer(
      SessionPermissionReplyState(
        phase: SessionPermissionReplyPhase.refused,
        receipt: refused('NotFoundError'),
      ),
    );
    expect(find.text(l10n.livePermissionAnsweredElsewhere), findsOneWidget);
    expect(handle.replies, hasLength(3));

    // Built again, as after a reconnect.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      app(Scaffold(body: SessionPlanCards(live: live, maxHeight: 700))),
    );
    await settle(tester);
    expect(find.text('Add tests first'), findsOneWidget);
  });

  testWidgets('a plan without its text says so and can be answered', (
    tester,
  ) async {
    await show(tester, [_plan(ref, 'p', plan: null)]);
    expect(find.text(l10n.livePlanMissing), findsOneWidget);
    expect(_key('read-p'), findsNothing);
    await tester.tap(_key('go-p'));
    await settle(tester);
    expect(handle.replies.single.$2, 'go');
  });

  testWidgets('a plan that lost its middle says so above its buttons', (
    tester,
  ) async {
    await page(tester, [
      _plan(ref, 'p', plan: _longPlan, partial: true),
    ], const Size(360, 640));
    final notice = find.text(l10n.livePermissionPartial);
    expect(notice.hitTestable(), findsOneWidget);
    expect(_key('go-p').hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(notice).dy,
      lessThan(tester.getTopLeft(_key('go-p')).dy),
    );
  });

  testWidgets('a plan with a replaced part says so', (tester) async {
    await show(tester, [_plan(ref, 'p', plan: 'Use --token [redacted]')]);
    expect(find.text(l10n.livePermissionRedacted), findsOneWidget);
    expect(find.text(l10n.livePermissionPartial), findsNothing);
  });

  testWidgets('a sub-agent plan comes after and wears the badge', (
    tester,
  ) async {
    final child = SessionRef(ref.host, ref.harness, 'kid');
    final asked = _plan(child, 'c', origin: ref);
    await show(tester, [asked, _plan(ref, 'p')], maxHeight: 700);
    expect(
      tester.getTopLeft(_key('p')).dy,
      lessThan(tester.getTopLeft(_key('kid/c')).dy),
    );
    expect(_key('child-kid/c'), findsOneWidget);
    expect(_key('child-p'), findsNothing);
    final work = WorkItem(
      id: const WorkId('w'),
      owner: SessionOwner(ref),
      child: child,
      status: const OpenValue.known(WorkStatus.running),
      completionScope: const OpenValue.known(CompletionScope.work),
    );
    expect(
      subagentStatus(work, liveState(ref, interactions: [asked])),
      WorkStatus.waiting,
    );
  });

  for (final size in [
    const Size(360, 640),
    const Size(390, 844),
    const Size(1280, 800),
  ]) {
    testWidgets('a long plan leaves its buttons in reach at $size', (
      tester,
    ) async {
      await page(tester, [_plan(ref, 'p', plan: _longPlan)], size);
      expect(find.text(l10n.liveNeedsYou), findsOneWidget);
      // No scrolling first.
      expect(_key('go-p').hitTestable(), findsOneWidget);
      expect(_key('stay-p').hitTestable(), findsOneWidget);

      await tester.tap(_key('read-p'));
      await settle(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byKey(const ValueKey('live-plan-copy')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('live-plan-close')));
      await settle(tester);
      expect(find.byType(Dialog), findsNothing);

      // The composer still takes text.
      expect(
        tester.getSize(find.byType(SessionComposer)).height,
        greaterThanOrEqualTo(56),
      );
      await tester.enterText(
        find.byKey(const ValueKey('live-composer-input')),
        'meanwhile',
      );
      expect(find.text('meanwhile'), findsOneWidget);

      await tester.tap(_key('go-p'));
      await settle(tester);
      expect(handle.replies.single.$2, 'go');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a phone on its side reaches the plan and its buttons', (
    tester,
  ) async {
    await page(tester, [
      _plan(ref, 'p', plan: _longPlan),
    ], const Size(780, 360));
    // Too low for the plan itself: it opens in its own window.
    expect(_key('scroll-p'), findsNothing);
    await tester.ensureVisible(_key('read-p'));
    await tester.tap(_key('read-p'));
    await settle(tester);
    expect(find.textContaining('Step number 1 of'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('live-plan-close')));
    await settle(tester);
    await tester.ensureVisible(_key('go-p'));
    await tester.tap(_key('go-p'));
    await settle(tester);
    expect(handle.replies.single.$2, 'go');
    expect(tester.takeException(), isNull);
  });
}
