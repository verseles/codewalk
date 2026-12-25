import 'dart:io';

import 'package:codewalk/app/app_dependencies.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/agent/agent_instructions.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../hosts/fakes.dart';
import '../sessions/fakes.dart';
import '../sessions/live_fakes.dart';
import '../storage/storage_fakes.dart';

// #702: Settings > About asks the agent to write down what CodeWalk shows.
void main() {
  late AppDependencies app;
  late CatalogRig rig;
  final copied = <String>[];

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> open(WidgetTester tester, {bool server = true}) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    copied.clear();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    rig = CatalogRig(withFeed: false);
    addTearDown(rig.dispose);
    if (server) await rig.save('a');
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    app = createAppDependencies(
      initialLink: Uri(path: '/sessions'),
      metadataStore: metadata,
      workspaceDraftStore: WorkspaceDraftStore(
        payloads: PreferencesPayloadStore(metadata),
        index: metadata,
      ),
      profileRepository: rig.repository,
      endpointProber: FakeProber(),
      sessionCatalogFactory: rig.create,
      sessionActionFactory: (_, _) => FakeActionSource(),
      sessionLiveDirectory: LiveDirectory.new,
    );
    app.preferences.setLocale(const Locale('en'));
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: app,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pump(const Duration(milliseconds: 300));
    if (server) {
      final source = rig.sources.last;
      source.respond([source.row('old', directory: '/work/alpha')]);
    }
    await tester.pumpAndSettle();
    app.router.go('/settings?section=about');
    await tester.pumpAndSettle();
  }

  testWidgets('the request is written in a new conversation, never sent', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(key('about_agent_instructions_write'));
    await tester.pumpAndSettle();
    final drafts = app.workspaceDrafts!;
    // The draft's record is read outside the test's own clock.
    for (var i = 0; i < 50 && drafts.draft.text.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(drafts.isDraftActive, isTrue);
    expect(drafts.draft.text, agentInstructionsRequest);
    expect(drafts.sending, isFalse);
    // Asked twice it is written once, and what is written stays.
    await tester.runAsync(() async {
      expect(await drafts.openDraftWith(agentInstructionsRequest), isTrue);
      expect(drafts.draft.text, agentInstructionsRequest);
      drafts.draft.text = 'Mine';
      expect(await drafts.openDraftWith('More'), isTrue);
      expect(drafts.draft.text, 'Mine\n\nMore');
      // Another project taken meanwhile keeps its own draft.
      final late = drafts.openDraftWith('Late');
      final other = drafts.openDraft(directory: '/work/beta');
      expect(await late, isFalse);
      await other;
      expect(drafts.draft.text, isEmpty);
      await drafts.openDraft(directory: '/work/alpha');
      expect(drafts.draft.text, 'Mine\n\nMore');
    });
  });

  testWidgets('without a server it can be copied', (tester) async {
    await open(tester, server: false);
    expect(key('about_agent_instructions_write'), findsNothing);
    await tester.tap(key('about_agent_instructions_copy'));
    await tester.pumpAndSettle();
    expect(copied, [agentInstructionsRequest]);
    expect(find.text('Copied to clipboard'), findsOneWidget);
  });

  test('the README asks the same, and the rules say how to renew them', () {
    final readme = File('README.md').readAsStringSync();
    final asked = [
      for (final line in agentInstructionsRequest.split('\n'))
        line.isEmpty ? line : '  $line',
    ].join('\n');
    expect(readme, contains(asked));
    final rules = File('docs/agent-instructions.md').readAsStringSync();
    const begin = '<!-- codewalk:begin -->\n';
    const end = '<!-- codewalk:end -->\n';
    expect(rules, startsWith(begin));
    expect(rules, endsWith(end));
    final address = RegExp(
      r'https://raw\S+/docs/agent-instructions\.md',
    ).stringMatch(agentInstructionsRequest);
    expect(address, isNotNull);
    expect(rules, contains(address));
    // One block, whose own text never looks like the end of it.
    expect('codewalk:begin'.allMatches(rules), hasLength(1));
    expect('codewalk:end'.allMatches(rules), hasLength(1));
  });
}
