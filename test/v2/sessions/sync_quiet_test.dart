import 'package:codewalk/features/sessions/session_composer_status.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'live_fakes.dart';

void main() {
  testWidgets('a sync is told only once it lasts 7 seconds, each time', (
    tester,
  ) async {
    final rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    final directory = LiveDirectory();
    final summary = CatalogSource(profile('a')).row('one');
    final ref = summary.info.ref;
    final live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
    );
    final l10n = lookupV2Localizations(const Locale('en'));
    String? told() => liveStatus(live, l10n)?.label;
    Future<void> show(SessionLivePhase phase) async {
      directory.handles.last.emit(
        SessionLiveView(
          session: ref,
          phase: phase,
          lastSyncedAt: DateTime.utc(2026),
          stale: phase != SessionLivePhase.live,
          state: liveState(ref),
        ),
      );
      await tester.pump();
    }

    // Just opened.
    final opening = live.start();
    directory.grant(ref);
    await opening;
    await show(SessionLivePhase.hydrating);
    expect(told(), isNull);
    expect(live.composer.canSend, isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(told(), isNull);
    var changes = 0;
    live.addListener(() => changes++);
    await tester.pump(const Duration(seconds: 1));
    expect(changes, 1);
    expect(told(), l10n.liveHydrating);

    // A short drop says nothing; one through several phases counts as one.
    await show(SessionLivePhase.live);
    await show(SessionLivePhase.reconnecting);
    await tester.pump(const Duration(seconds: 4));
    expect(told(), isNull);
    await show(SessionLivePhase.hydrating);
    await tester.pump(const Duration(seconds: 3));
    expect(told(), l10n.liveHydrating);

    // What does not pass by itself is told at once.
    await show(SessionLivePhase.live);
    await show(SessionLivePhase.degraded);
    expect(told(), l10n.liveDegraded);
    live.dispose();
    rig.dispose();
  });
}
