import 'dart:async';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_live_page.dart';
import 'package:codewalk/features/sessions/session_permission_card.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_permission_reply.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../hosts/fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'workspace_support.dart';

ApprovalChoice _once() => ApprovalChoice(
  id: 'once',
  label: 'once',
  allows: true,
  scope: const OpenValue.known(ApprovalScope.once),
  resolutionScope: const OpenValue.known(ResolutionScope.request),
);

ApprovalChoice _reject() => ApprovalChoice(
  id: 'reject',
  label: 'reject',
  allows: false,
  scope: const OpenValue.known(ApprovalScope.once),
  resolutionScope: const OpenValue.known(ResolutionScope.session),
  acceptsNote: true,
);

ApprovalChoice _always(List<String> patterns) => ApprovalChoice(
  id: 'always',
  label: 'always',
  allows: true,
  scope: const OpenValue.known(ApprovalScope.persistentProject),
  resolutionScope: const OpenValue.known(ResolutionScope.project),
  scopePreview: patterns.isEmpty
      ? null
      : CanonicalValue({'patterns': patterns}),
);

InteractionRequest _ask(
  SessionRef ref,
  String id, {
  SessionRef? origin,
  String? title,
  List<ApprovalChoice>? choices,
  Map<String, Object?>? subject,
}) => InteractionRequest(
  id: InteractionId(id),
  owner: SessionOwner(ref, origin: origin),
  kind: const OpenValue.known(InteractionKind.permission),
  title: title ?? 'read src/file.txt',
  choices: choices ?? [_once(), _reject()],
  subject: subject == null ? null : CanonicalValue(subject),
);

/// Flushes the multi-turn stream/notify cascade behind a reply without
/// waiting on the persistent requested spinner (which never settles).
Future<void> _settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Mounts the live page for one catalog session with a reply-capable lease
/// already granted, so a test only has to emit the view it wants.
Future<
  ({CatalogRig rig, SessionRef ref, LiveHandle handle, V2Localizations l10n})
>
_mountLivePage(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final rig = CatalogRig();
  await rig.save('a');
  final directory = LiveDirectory();
  final dependencies = createAppDependencies(
    initialLink: Uri(path: '/sessions'),
    profileRepository: rig.repository,
    endpointProber: FakeProber(),
    sessionCatalogFactory: rig.create,
    sessionLiveDirectory: () => directory,
  );
  dependencies.preferences.setLocale(locale);
  await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: dependencies));
  await showSessionList(tester);
  final l10n = dependencies.localizations.current;
  final read = dependencies.sessions!.selectProfile('profile_a');
  final catalog = rig.sources.single;
  final row = catalog.row('one');
  catalog.respond([row]);
  await read;
  await tester.pumpAndSettle();
  final button = find.byKey(ValueKey('live-open-${row.info.ref.storageKey}'));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
  await tester.pump();
  final ref = row.info.ref;
  final handle = directory.grant(ref);
  handle.replyAvailable = true;
  await tester.pump();
  return (rig: rig, ref: ref, handle: handle, l10n: l10n);
}

void main() {
  group('notice copy mapping', () {
    final l10n = V2LocalizationsEn();

    test('maps every phase to finite copy', () {
      SessionPermissionReplyState at(SessionPermissionReplyPhase phase) =>
          SessionPermissionReplyState(phase: phase);
      expect(
        permissionNoticeText(l10n, at(SessionPermissionReplyPhase.ready)),
        isNull,
      );
      expect(
        permissionNoticeText(l10n, at(SessionPermissionReplyPhase.requesting)),
        l10n.livePermissionSending,
      );
      expect(
        permissionNoticeText(l10n, at(SessionPermissionReplyPhase.requested)),
        l10n.livePermissionSent,
      );
      expect(
        permissionNoticeText(l10n, at(SessionPermissionReplyPhase.unconfirmed)),
        l10n.livePermissionUnconfirmed,
      );
      expect(
        permissionNoticeText(l10n, at(SessionPermissionReplyPhase.refused)),
        l10n.livePermissionRefused,
      );
    });

    test('refused maps known error types without raw text', () {
      CommandReceipt refused(String type) => CommandReceipt.rejected(
        id: const CommandId('cmd_notice'),
        owner: const SessionOwner(
          SessionRef(HostId('h'), HarnessInstanceId('i'), 'ses_notice'),
        ),
        error: ErrorInfo(
          kind: const OpenValue.known(ErrorKind.auth),
          rawType: type,
          rawMessage: 'never shown',
        ),
      );
      SessionPermissionReplyState refusedWith(String type) =>
          SessionPermissionReplyState(
            phase: SessionPermissionReplyPhase.refused,
            receipt: refused(type),
          );
      expect(
        permissionNoticeText(l10n, refusedWith('UnauthorizedError')),
        l10n.hostsAuthRequired,
      );
      expect(
        permissionNoticeText(l10n, refusedWith('RateLimited')),
        l10n.sessionsRateLimited,
      );
      expect(
        permissionNoticeText(l10n, refusedWith('NotFoundError')),
        l10n.livePermissionAnsweredElsewhere,
      );
      expect(
        permissionNoticeText(l10n, refusedWith('InvalidRequestError')),
        l10n.livePermissionRefused,
      );
    });
  });

  group('controller reply gating', () {
    late CatalogRig rig;
    late LiveDirectory directory;
    late SessionLiveController live;
    late SessionRef ref;
    late LiveHandle handle;
    var commands = 0;

    Future<void> open({SessionLiveView? view}) async {
      final opening = live.start();
      handle = directory.grant(ref);
      handle.replyAvailable = true;
      await opening;
      handle.emit(
        view ??
            SessionLiveView(
              session: ref,
              phase: SessionLivePhase.live,
              state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
            ),
      );
      await pumpEventQueue();
    }

    setUp(() async {
      rig = CatalogRig();
      await rig.save('a');
      await rig.sessions.initialize();
      directory = LiveDirectory();
      final summary = CatalogSource(profile('a')).row('one');
      ref = summary.info.ref;
      commands = 0;
      live = SessionLiveController(
        hosts: rig.hosts,
        profile: profile('a'),
        summary: summary,
        directory: directory,
        commandIds: () => CommandId('cmd_${++commands}'),
      );
    });
    tearDown(() {
      live.dispose();
      rig.dispose();
    });

    test('requires live current state, never a running execution', () async {
      await open();
      expect(live.canReply(_ask(ref, 'per_1')), isTrue);
      for (final phase in SessionLivePhase.values) {
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: phase,
            state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
          ),
        );
        await pumpEventQueue();
        expect(
          live.canReply(_ask(ref, 'per_1')),
          phase == SessionLivePhase.live,
          reason: phase.name,
        );
      }
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          stale: true,
          state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
        ),
      );
      await pumpEventQueue();
      expect(live.canReply(_ask(ref, 'per_1')), isFalse);
    });

    test(
      'one command per deliberate reply; uncertainty never replays',
      () async {
        await open();
        final pending = Completer<SessionPermissionReplyState>();
        handle.replyAction = (_, _) => pending.future;
        final first = live.replyToPermission(
          request: _ask(ref, 'per_1'),
          response: ApprovalResponse('once'),
        );
        await live.replyToPermission(
          request: _ask(ref, 'per_1'),
          response: ApprovalResponse('once'),
        );
        expect(handle.replies, hasLength(1));
        expect(live.replyState(const InteractionId('per_1')).busy, isTrue);
        pending.complete(
          const SessionPermissionReplyState(
            phase: SessionPermissionReplyPhase.unconfirmed,
          ),
        );
        await first;
        await pumpEventQueue();
        expect(handle.replies, hasLength(1));
        handle.replyAction = (_, _) async => const SessionPermissionReplyState(
          phase: SessionPermissionReplyPhase.idle,
        );
        await live.replyToPermission(
          request: _ask(ref, 'per_1'),
          response: ApprovalResponse('once'),
        );
        expect(handle.replies, hasLength(2));
        expect(handle.replies[0].$4, isNot(handle.replies[1].$4));
      },
    );

    test('credential removal drops a late reply result', () async {
      await open();
      final pending = Completer<SessionPermissionReplyState>();
      handle.replyAction = (_, _) => pending.future;
      final reply = live.replyToPermission(
        request: _ask(ref, 'per_1'),
        response: ApprovalResponse('once'),
      );
      await rig.hosts.remove(rig.hosts.profiles.single);
      pending.complete(
        const SessionPermissionReplyState(
          phase: SessionPermissionReplyPhase.requested,
        ),
      );
      await reply;
      expect(
        live.replyState(const InteractionId('per_1')).phase,
        SessionPermissionReplyPhase.ready,
      );
      expect(handle.replies, hasLength(1));
    });

    test('non-permission interactions are never actionable', () async {
      await open();
      final form = InteractionRequest(
        id: const InteractionId('frm_1'),
        owner: SessionOwner(ref),
        kind: const OpenValue.known(InteractionKind.form),
        title: 'Pick one',
      );
      expect(live.canReply(form), isFalse);
      await live.replyToPermission(
        request: form,
        response: ApprovalResponse('once'),
      );
      expect(handle.replies, isEmpty);
    });
  });

  group('card surface gating', () {
    late CatalogRig rig;
    late LiveDirectory directory;
    late SessionLiveController live;
    late SessionRef ref;
    late LiveHandle handle;

    Future<void> open(
      List<InteractionRequest> interactions, {
      bool replyPort = true,
    }) async {
      final opening = live.start();
      handle = directory.grant(ref);
      handle.replyAvailable = replyPort;
      await opening;
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(ref, interactions: interactions),
        ),
      );
    }

    Future<void> pump(WidgetTester tester, {double maxHeight = 300}) =>
        tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(
              body: SessionPermissionCards(live: live, maxHeight: maxHeight),
            ),
          ),
        );

    SessionLiveView view(
      List<InteractionRequest> interactions, {
      bool stale = false,
    }) => SessionLiveView(
      session: ref,
      phase: SessionLivePhase.live,
      stale: stale,
      state: liveState(ref, interactions: interactions),
    );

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

    testWidgets('a lease without a reply port keeps the read-only contract', (
      tester,
    ) async {
      await open([_ask(ref, 'per_1')], replyPort: false);
      await pump(tester);
      expect(find.byKey(const ValueKey('live-permission-per_1')), findsNothing);
    });

    testWidgets('always is offered only with a nonempty native preview', (
      tester,
    ) async {
      await open([
        _ask(
          ref,
          'per_1',
          choices: [
            _once(),
            _always(['src/**']),
          ],
        ),
      ]);
      await pump(tester);
      final always = find.byKey(const ValueKey('live-permission-always-per_1'));
      expect(always, findsOneWidget);
      expect(find.text('src/**'), findsOneWidget);
    });

    testWidgets('an empty note never sends; text enables the send', (
      tester,
    ) async {
      await open([_ask(ref, 'per_1')]);
      await pump(tester);
      await tester.tap(
        find.byKey(const ValueKey('live-permission-reject-note-per_1')),
      );
      await tester.pump();
      final send = find.byKey(
        const ValueKey('live-permission-note-send-per_1'),
      );
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('live-permission-note-per_1')),
        'why',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(send).onPressed, isNotNull);
      expect(handle.replies, isEmpty);
    });

    testWidgets('a stale lease keeps the card, its note and disables actions', (
      tester,
    ) async {
      await open([_ask(ref, 'per_1')]);
      await pump(tester);
      await tester.tap(
        find.byKey(const ValueKey('live-permission-reject-note-per_1')),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('live-permission-note-per_1')),
        'keep me',
      );
      await tester.pump();

      handle.emit(view([_ask(ref, 'per_1')], stale: true));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('live-permission-per_1')),
        findsOneWidget,
      );
      expect(find.text('keep me'), findsOneWidget);
      for (final key in [
        'live-permission-allow-per_1',
        'live-permission-reject-stop-per_1',
        'live-permission-note-send-per_1',
      ]) {
        expect(
          tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed,
          isNull,
          reason: key,
        );
      }
      expect(handle.replies, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('reject and stop sends a note-less reject without Stop', (
      tester,
    ) async {
      await open([_ask(ref, 'per_1')]);
      await pump(tester);
      await tester.tap(
        find.byKey(const ValueKey('live-permission-reject-stop-per_1')),
      );
      await tester.pump();
      await tester.pump();
      expect(handle.replies, hasLength(1));
      expect(handle.replies.single.$2, 'reject');
      expect(handle.replies.single.$3, isNull);
      expect(handle.stops, isEmpty);
    });

    testWidgets('a short body keeps the footer inside its budget', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 240);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: SessionLivePage(controller: live),
        ),
      );
      await tester.pump();
      handle = directory.grant(ref);
      handle.replyAvailable = true;
      await tester.pump();
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
          state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
        ),
      );
      await _settleFrames(tester);
      for (final key in [
        'live-permission-per_1',
        'live-permission-allow-per_1',
        'live-permission-reject-note-per_1',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      // No outbox: the footer still explains that prompt sending is out,
      // and its wording no longer claims the view is read-only while the
      // cards above it can reply.
      expect(
        find.text(V2LocalizationsEn().liveSendUnavailable),
        findsOneWidget,
      );
      expect(
        find.textContaining('read-only'),
        findsNothing,
        reason: 'no read-only claim beside actionable cards',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty save pattern is not offered as always', (
      tester,
    ) async {
      await open([
        _ask(
          ref,
          'per_1',
          choices: [
            _once(),
            _always(const ['']),
          ],
        ),
      ]);
      await pump(tester);
      expect(
        find.byKey(const ValueKey('live-permission-always-per_1')),
        findsNothing,
      );
      // One non-native choice poisons the request for the reply client, so no
      // action is offered at all.
      expect(
        find.byKey(const ValueKey('live-permission-allow-per_1')),
        findsNothing,
      );
    });

    testWidgets('the note editor needs a reject that accepts notes', (
      tester,
    ) async {
      await open([
        _ask(
          ref,
          'per_1',
          choices: [
            _once(),
            ApprovalChoice(
              id: 'reject',
              label: 'reject',
              allows: false,
              scope: const OpenValue.known(ApprovalScope.once),
              resolutionScope: const OpenValue.known(ResolutionScope.session),
            ),
          ],
        ),
      ]);
      await pump(tester);
      expect(
        find.byKey(const ValueKey('live-permission-reject-note-per_1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('live-permission-reject-stop-per_1')),
        findsNothing,
      );
      // A request carrying a non-native choice is refused end to end by the
      // reply client, so no action is offered, not even the native allow.
      expect(
        find.byKey(const ValueKey('live-permission-allow-per_1')),
        findsNothing,
      );
    });

    testWidgets('a refused Stop notice does not overflow the short footer', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 240);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: SessionLivePage(controller: live),
        ),
      );
      await tester.pump();
      // No outbox: the footer renders the Stop notice beside the cards.
      handle = directory.grant(ref);
      handle.replyAvailable = true;
      handle.stopState = const SessionStopState(
        phase: SessionStopPhase.refused,
      );
      await tester.pump();
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
          state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
        ),
      );
      await _settleFrames(tester);
      expect(
        find.byKey(const ValueKey('live-permission-per_1')),
        findsOneWidget,
      );
      expect(find.text(V2LocalizationsEn().liveStopFailed), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a mixed save preview offers nothing, like the client', (
      tester,
    ) async {
      await open([
        _ask(
          ref,
          'per_1',
          choices: [
            _once(),
            _always(['src/**', '']),
          ],
        ),
      ]);
      await pump(tester);
      expect(
        find.byKey(const ValueKey('live-permission-always-per_1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('live-permission-allow-per_1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('live-permission-per_1')),
        findsOneWidget,
      );
    });

    testWidgets('a hydrating card body keeps the footer bounded', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 240);
      tester.view.devicePixelRatio = 1;
      // The production footer carries a composer and a bottom inset, so this
      // case must exercise both with the loading bar.
      tester.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: SessionLivePage(controller: live),
        ),
      );
      await tester.pump();
      handle = directory.grant(ref, outbox: FakeOutbox());
      handle.replyAvailable = true;
      await tester.pump();
      handle.emit(
        SessionLiveView(
          session: ref,
          // Loading renders the 4px bar the footer shares its column with.
          phase: SessionLivePhase.hydrating,
          lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
          state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
        ),
      );
      await _settleFrames(tester);
      expect(
        find.byKey(const ValueKey('live-permission-per_1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('every resource shows whole, one a line', (tester) async {
      final long = 'src/${'deep/' * 60}last.txt';
      await open([
        _ask(
          ref,
          'per_1',
          subject: {
            'resources': ['a', 'b', 'c', 'd', 'e', long],
          },
        ),
      ]);
      await pump(tester);
      final text = find.text('a\nb\nc\nd\ne\n$long');
      expect(text, findsOneWidget);
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.descendant(of: text, matching: find.byType(RichText)),
            )
            .didExceedMaxLines,
        isFalse,
      );
      expect(find.byType(Chip), findsNothing);
    });

    testWidgets('a request shows the command and the arguments it runs with', (
      tester,
    ) async {
      final l10n = V2LocalizationsEn();
      await open([
        _ask(
          ref,
          'per_1',
          title: 'Make a file',
          subject: {
            'tool': 'Bash',
            'command': 'touch made.txt && echo made',
            'reason': 'PASSWORD=hunter2',
            'input': {'dangerouslyDisableSandbox': true},
            'partial': true,
          },
          choices: [
            _once(),
            _always(['curl x \u202E*']),
            _reject(),
          ],
        ),
      ]);
      await pump(tester);
      expect(find.text('Make a file'), findsOneWidget);
      expect(find.text('Bash'), findsOneWidget);
      expect(find.text('touch made.txt && echo made'), findsOneWidget);
      expect(
        find.text('{\n  "dangerouslyDisableSandbox": true\n}'),
        findsOneWidget,
      );
      expect(find.text('curl x ⟨U+202E⟩*'), findsOneWidget);
      final allow = find.byKey(const ValueKey('live-permission-allow-per_1'));
      final top = tester.getTopLeft(allow).dy;
      for (final notice in [
        l10n.livePermissionPartial,
        l10n.livePermissionRedacted,
      ]) {
        expect(tester.getBottomLeft(find.text(notice)).dy, lessThan(top));
      }
      // Nothing about what is shown takes an answer away.
      expect(tester.widget<FilledButton>(allow).onPressed, isNotNull);
    });

    testWidgets('a lasting permission with a replaced part is not offered', (
      tester,
    ) async {
      await open([
        _ask(
          ref,
          'per_1',
          choices: [
            _once(),
            _always(['curl --token hunter2h1u2n3 *']),
            _reject(),
          ],
        ),
      ]);
      await pump(tester);
      expect(
        find.byKey(const ValueKey('live-permission-always-per_1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('live-permission-allow-per_1')),
        findsOneWidget,
      );
    });

    testWidgets('an opened command stays open while its request does', (
      tester,
    ) async {
      final command = '${'line\n' * 100}rm -rf ~';
      InteractionRequest asked(String command) =>
          _ask(ref, 'per_1', subject: {'command': command});
      await open([asked(command)]);
      await pump(tester);
      expect(find.text(command), findsNothing);
      expect(find.textContaining('rm -rf ~'), findsOneWidget);
      final more = find.byKey(
        const ValueKey('live-request-more-command-per_1'),
      );
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pump();
      expect(find.text(command), findsOneWidget);
      handle.emit(view([asked(command)], stale: true));
      await tester.pump();
      expect(find.text(command), findsOneWidget);
      // The same request read again with other content shows that content.
      handle.emit(view([asked('ls')]));
      await tester.pump();
      expect(find.text('ls'), findsOneWidget);
      expect(find.text(command), findsNothing);
    });

    for (final size in [const Size(390, 844), const Size(390, 240)]) {
      for (final locale in [const Locale('en'), const Locale('ar')]) {
        testWidgets('a long command leaves the buttons in reach at $size in '
            '${locale.languageCode}', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              localizationsDelegates: V2Localizations.localizationsDelegates,
              supportedLocales: V2Localizations.supportedLocales,
              home: SessionLivePage(controller: live),
            ),
          );
          await tester.pump();
          handle = directory.grant(ref, outbox: FakeOutbox());
          handle.replyAvailable = true;
          await tester.pump();
          handle.emit(
            view([
              _ask(
                ref,
                'per_1',
                subject: {
                  'command': '${'echo a long line of text\n' * 200}rm -rf ~',
                  'partial': true,
                },
              ),
            ]),
          );
          await _settleFrames(tester);
          final allow = find.byKey(
            const ValueKey('live-permission-allow-per_1'),
          );
          await tester.ensureVisible(allow);
          await tester.pump();
          await tester.tap(allow);
          await _settleFrames(tester);
          expect(handle.replies.single.$2, 'once');
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets(
      'a typed note survives a lease re-open and dies with the request',
      (tester) async {
        await open([_ask(ref, 'per_1')]);
        await pump(tester);
        await tester.tap(
          find.byKey(const ValueKey('live-permission-reject-note-per_1')),
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('live-permission-note-per_1')),
          'keep me',
        );
        await tester.pump();
        expect(live.permissionNote(const InteractionId('per_1')), 'keep me');

        handle.emit(
          SessionLiveView(session: ref, phase: SessionLivePhase.connecting),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('live-permission-per_1')),
          findsNothing,
        );

        handle.emit(view([_ask(ref, 'per_1')]));
        await tester.pump();
        expect(find.text('keep me'), findsOneWidget);

        handle.emit(view(const []));
        await tester.pump();
        expect(live.permissionNote(const InteractionId('per_1')), isEmpty);
      },
    );

    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      testWidgets('a pending card leaves the composer usable at $size', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: SessionLivePage(controller: live),
          ),
        );
        await tester.pump();
        handle = directory.grant(ref, outbox: FakeOutbox());
        handle.replyAvailable = true;
        await tester.pump();
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
            state: liveState(ref, interactions: [_ask(ref, 'per_1')]),
          ),
        );
        await _settleFrames(tester);
        expect(
          find.byKey(const ValueKey('live-permission-per_1')),
          findsOneWidget,
        );
        final input = find.byKey(const ValueKey('live-composer-input'));
        expect(input, findsOneWidget);
        // The field's own laid-out height stays positive even when its viewport
        // is clipped, so assert the composer's owned height and hittability.
        expect(
          tester.getSize(find.byType(SessionComposer)).height,
          greaterThanOrEqualTo(56),
        );
        await tester.tap(input);
        expect(
          find.text(V2LocalizationsEn().composerLiveSession),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'cards order (own requests first, then grouped by child) and sub-agent badge',
      (tester) async {
        final child1 = SessionRef(ref.host, ref.harness, 'ses_child_1');
        final child2 = SessionRef(ref.host, ref.harness, 'ses_child_2');
        final l10n = V2LocalizationsEn();

        final opening = live.start();
        handle = directory.grant(ref, outbox: FakeOutbox());
        handle.replyAvailable = true;
        await opening;

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(body: SessionPermissionCards(live: live)),
          ),
        );
        await tester.pump();

        // Emit interactions in interleaved order:
        // Child 1 req 1, Parent req 1, Child 2 req 1, Parent req 2, Child 1 req 2
        final reqC1_1 = _ask(child1, 'req_c1_1', origin: ref, title: 'c1-1');
        final reqP1 = _ask(ref, 'req_p_1', title: 'p-1');
        final reqC2_1 = _ask(child2, 'req_c2_1', origin: ref, title: 'c2-1');
        final reqP2 = _ask(ref, 'req_p_2', title: 'p-2');
        final reqC1_2 = _ask(child1, 'req_c1_2', origin: ref, title: 'c1-2');

        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
            state: liveState(
              ref,
              interactions: [reqC1_1, reqP1, reqC2_1, reqP2, reqC1_2],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Assert card existence and keys
        final cardP1 = find.byKey(const ValueKey('live-permission-req_p_1'));
        final cardP2 = find.byKey(const ValueKey('live-permission-req_p_2'));
        final cardC1_1 = find.byKey(
          const ValueKey('live-permission-ses_child_1/req_c1_1'),
        );
        final cardC1_2 = find.byKey(
          const ValueKey('live-permission-ses_child_1/req_c1_2'),
        );
        final cardC2_1 = find.byKey(
          const ValueKey('live-permission-ses_child_2/req_c2_1'),
        );

        expect(cardP1, findsOneWidget);
        expect(cardP2, findsOneWidget);
        expect(cardC1_1, findsOneWidget);
        expect(cardC1_2, findsOneWidget);
        expect(cardC2_1, findsOneWidget);

        // Visual order check:
        // Own requests first (p1, p2), then child requests grouped by child
        // in order of first appearance (c1-1, c1-2, then c2-1).
        final yP1 = tester.getTopLeft(cardP1).dy;
        final yP2 = tester.getTopLeft(cardP2).dy;
        final yC1_1 = tester.getTopLeft(cardC1_1).dy;
        final yC1_2 = tester.getTopLeft(cardC1_2).dy;
        final yC2_1 = tester.getTopLeft(cardC2_1).dy;

        expect(yP1 < yP2, isTrue, reason: 'P1 must appear before P2');
        expect(yP2 < yC1_1, isTrue, reason: 'P2 must appear before C1_1');
        expect(yC1_1 < yC1_2, isTrue, reason: 'C1_1 must appear before C1_2');
        expect(yC1_2 < yC2_1, isTrue, reason: 'C1_2 must appear before C2_1');

        // Sub-agent badges:
        // Parent cards must NOT have the child badge
        expect(
          find.byKey(const ValueKey('live-permission-child-req_p_1')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('live-permission-child-req_p_2')),
          findsNothing,
        );

        // Child cards MUST have the child badge row, icon, and label
        final badgeC1_1 = find.byKey(
          const ValueKey('live-permission-child-ses_child_1/req_c1_1'),
        );
        final badgeC1_2 = find.byKey(
          const ValueKey('live-permission-child-ses_child_1/req_c1_2'),
        );
        final badgeC2_1 = find.byKey(
          const ValueKey('live-permission-child-ses_child_2/req_c2_1'),
        );

        expect(badgeC1_1, findsOneWidget);
        expect(badgeC1_2, findsOneWidget);
        expect(badgeC2_1, findsOneWidget);

        // Badge content: 3 child cards, so 3 badges and 3 icons
        expect(find.text(l10n.livePermissionChildBadge), findsNWidgets(3));
        expect(
          find.descendant(
            of: find.byType(SessionPermissionCards),
            matching: find.byIcon(Symbols.subdirectory_arrow_right),
          ),
          findsNWidgets(3),
        );

        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    for (final locale in [const Locale('en'), const Locale('ar')]) {
      testWidgets('manual permission cards $size/${locale.languageCode}', (
        tester,
      ) async {
        final mounted = await _mountLivePage(
          tester,
          size: size,
          locale: locale,
        );
        final rig = mounted.rig;
        final ref = mounted.ref;
        final handle = mounted.handle;
        final l10n = mounted.l10n;
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
            state: liveState(
              ref,
              interactions: [_ask(ref, 'per_1'), _ask(ref, 'per_2')],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('live-permission-per_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('live-permission-per_2')),
          findsOneWidget,
        );
        expect(find.text(l10n.livePermissionBatchScope), findsNWidgets(2));
        expect(find.text(l10n.liveNeedsYou), findsOneWidget);
        expect(
          Directionality.of(tester.element(find.byType(SessionLivePage))),
          locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        );

        await tester.ensureVisible(
          find.byKey(const ValueKey('live-permission-allow-per_1')),
        );
        await tester.tap(
          find.byKey(const ValueKey('live-permission-allow-per_1')),
        );
        await _settleFrames(tester);
        expect(handle.replies, hasLength(1));
        expect(handle.replies.single.$2, 'once');
        expect(handle.replies.single.$3, isNull);
        final pageController = tester
            .widget<SessionLivePage>(find.byType(SessionLivePage))
            .controller;
        expect(
          pageController.replyState(const InteractionId('per_1')).phase,
          SessionPermissionReplyPhase.requested,
        );
        expect(
          find.byType(LinearProgressIndicator).evaluate().isNotEmpty,
          isTrue,
          reason: 'a rebuild must have happened after the tap',
        );
        expect(find.text('read src/file.txt'), findsNWidgets(2));

        await tester.ensureVisible(
          find.byKey(const ValueKey('live-permission-reject-note-per_2')),
        );
        await tester.tap(
          find.byKey(const ValueKey('live-permission-reject-note-per_2')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.enterText(
          find.byKey(const ValueKey('live-permission-note-per_2')),
          '  fix it  ',
        );
        await tester.pump();
        await tester.ensureVisible(
          find.byKey(const ValueKey('live-permission-note-send-per_2')),
        );
        await tester.tap(
          find.byKey(const ValueKey('live-permission-note-send-per_2')),
        );
        await _settleFrames(tester);
        expect(handle.replies, hasLength(2));
        expect(handle.replies.last.$2, 'reject');
        expect(handle.replies.last.$3, '  fix it  ');
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            lastSyncedAt: DateTime.utc(2026, 10, 15, 12),
            state: liveState(ref),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('live-permission-per_1')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        rig.dispose();
      });
    }
  }

  group('a harness with other answers', () {
    ApprovalChoice choice(
      String id, {
      required bool allows,
      ApprovalScope? scope = ApprovalScope.once,
      ResolutionScope resolves = ResolutionScope.request,
      List<String>? patterns,
    }) => ApprovalChoice(
      id: id,
      label: id,
      allows: allows,
      scope: scope == null
          ? OpenValue.unknown('galaxy')
          : OpenValue.known(scope),
      resolutionScope: OpenValue.known(resolves),
      scopePreview: patterns == null
          ? null
          : CanonicalValue({'patterns': patterns}),
    );

    // Claude Code's own shape: a refusal that accepts a note once hid both
    // answers, so nothing could be approved from the app.
    for (final answer in ['allow', 'deny']) {
      testWidgets('a refusal that accepts a note leaves $answer answerable', (
        tester,
      ) async {
        final (:rig, :ref, :handle, :l10n) = await _mountLivePage(
          tester,
          size: const Size(390, 844),
          locale: const Locale('en'),
        );
        addTearDown(rig.dispose);
        final request = _ask(
          ref,
          'r1',
          title: 'Bash',
          choices: [
            ApprovalChoice(
              id: 'allow',
              label: 'Allow',
              allows: true,
              scope: const OpenValue.known(ApprovalScope.once),
              resolutionScope: const OpenValue.known(ResolutionScope.request),
            ),
            ApprovalChoice(
              id: 'deny',
              label: 'Deny',
              allows: false,
              acceptsNote: true,
              scope: const OpenValue.known(ApprovalScope.once),
              resolutionScope: const OpenValue.known(ResolutionScope.request),
            ),
          ],
        );
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            state: liveState(ref, interactions: [request]),
          ),
        );
        await _settleFrames(tester);
        expect(find.text(l10n.livePermissionAllowOnce), findsOneWidget);
        expect(find.text(l10n.livePermissionReject), findsOneWidget);
        final button = find.byKey(ValueKey('live-permission-$answer-r1'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await _settleFrames(tester);
        expect(handle.replies.single.$2, answer);
      });
    }

    testWidgets('each is offered by its reach, and sent as it is named', (
      tester,
    ) async {
      final (:rig, :ref, :handle, :l10n) = await _mountLivePage(
        tester,
        size: const Size(390, 844),
        locale: const Locale('en'),
      );
      addTearDown(rig.dispose);
      final request = _ask(
        ref,
        'r1',
        title: 'shell',
        subject: {'command': 'git push', 'reason': 'It needs the network.'},
        choices: [
          choice('accept', allows: true),
          choice(
            'acceptForSession',
            allows: true,
            scope: ApprovalScope.session,
            resolves: ResolutionScope.session,
          ),
          choice(
            'rule',
            allows: true,
            scope: ApprovalScope.persistentRule,
            resolves: ResolutionScope.project,
            patterns: ['git push …'],
          ),
          ApprovalChoice(
            id: 'edits',
            label: 'edits',
            allows: true,
            scope: const OpenValue.known(ApprovalScope.session),
            resolutionScope: const OpenValue.known(ResolutionScope.session),
            permissionPolicy: 'acceptEdits',
          ),
          choice('decline', allows: false),
          choice('cancel', allows: false, resolves: ResolutionScope.session),
        ],
      );
      handle.emit(
        SessionLiveView(
          session: ref,
          phase: SessionLivePhase.live,
          state: liveState(ref, interactions: [request]),
        ),
      );
      await _settleFrames(tester);
      for (final text in [
        'git push',
        'It needs the network.',
        'git push …',
        l10n.livePermissionAllowOnce,
        l10n.livePermissionAllowSession,
        l10n.livePermissionAllowRule,
        l10n.livePermissionAllowMode(l10n.permissionPolicyAcceptEdits),
        l10n.livePermissionReject,
        l10n.livePermissionRejectStop,
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text(l10n.livePermissionRejectNote), findsNothing);
      expect(find.text(l10n.livePermissionBatchScope), findsNothing);
      final decline = find.byKey(const ValueKey('live-permission-decline-r1'));
      await tester.ensureVisible(decline);
      await tester.tap(decline);
      await _settleFrames(tester);
      expect(handle.replies.single.$2, 'decline');
      expect(tester.takeException(), isNull);
    });

    testWidgets('one that is not understood leaves nothing to tap', (
      tester,
    ) async {
      final (:rig, :ref, :handle, l10n: _) = await _mountLivePage(
        tester,
        size: const Size(390, 844),
        locale: const Locale('en'),
      );
      addTearDown(rig.dispose);
      for (final odd in [
        choice('wide', allows: true, scope: null),
        choice('rule', allows: true, scope: ApprovalScope.persistentRule),
      ]) {
        handle.emit(
          SessionLiveView(
            session: ref,
            phase: SessionLivePhase.live,
            state: liveState(
              ref,
              interactions: [
                _ask(ref, 'r1', choices: [choice('accept', allows: true), odd]),
              ],
            ),
          ),
        );
        await _settleFrames(tester);
        expect(
          find.byKey(const ValueKey('live-permission-accept-r1')),
          findsNothing,
        );
      }
    });
  });
}
