import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/composer_attach_button.dart';
import 'package:codewalk/features/sessions/composer_attachments_controller.dart';
import 'package:codewalk/features/sessions/composer_drop_zone.dart';
import 'package:codewalk/features/sessions/composer_extras_panel.dart';
import 'package:codewalk/features/sessions/composer_input.dart';
import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/platform/sessions/attachment_staging_store.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store_io.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/attachment_picker.dart';
import 'package:codewalk/shared/media/incoming_files.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/widgets/app_snack_bar.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'incoming_fakes.dart';
import 'live_fakes.dart';
import 'outbox_fakes.dart';

final _here = find.byKey(const ValueKey('composer-drop-here'));
final _bubble = find.byKey(const ValueKey('composer-bubble'));
final _liveInput = find.byKey(const ValueKey('live-composer-input'));
final _l10n = lookupV2Localizations(const Locale('en'));

/// A system picker that answers when told to.
final class _SlowPicker implements AttachmentPickerPort {
  final answer = Completer<List<PickedAttachmentFile>>();
  @override
  Future<List<PickedAttachmentFile>> pick(
    AttachmentPickCategory category, {
    required int maxBytes,
  }) => answer.future;
}

/// Payloads that are read when told to.
final class _SlowStore extends OutboxStore {
  Completer<void>? reading;
  @override
  Future<String?> read(String key) async {
    await reading?.future;
    return super.read(key);
  }
}

final class _Shell implements SessionShellRunPort {
  @override
  bool get canRun => true;
  @override
  Future<SessionShellRunOutcome> run(String command) async =>
      SessionShellRunOutcome.accepted;
}

List<String?> _names(ComposerAttachmentsController attachments) => [
  for (final item in attachments.items) item.name,
];

/// Lets a drop be staged: what the zone draws alone asks for no more frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('the queue', () {
    late MemoryAttachmentBlobStore blobs;
    late AttachmentStagingStore staging;
    late ComposerAttachmentsController attachments;
    setUp(() {
      blobs = MemoryAttachmentBlobStore();
      staging = AttachmentStagingStore(payloads: OutboxStore(), blobs: blobs);
      attachments = ComposerAttachmentsController(store: staging);
    });
    tearDown(() => attachments.dispose());

    test('takes batches in turn and is busy until the last ends', () async {
      final slow = StreamController<List<int>>();
      final first = attachments.stagePickedFiles([
        textFile('first', read: () => slow.stream),
      ], blobs);
      final second = attachments.stagePickedFiles([textFile('second')], blobs);
      await pumpEventQueue();
      expect(attachments.items, isEmpty, reason: 'the second waits its turn');
      slow.add([65]);
      await slow.close();
      await first;
      expect(attachments.picking, isTrue, reason: 'one is still waiting');
      await second;
      expect(attachments.picking, isFalse);
      expect(_names(attachments), ['first', 'second']);
    });

    test('files still on their way keep their turn', () async {
      final coming = Completer<List<PickedAttachmentFile>>();
      final first = attachments.stagePickedFiles(coming.future, blobs);
      final second = attachments.stagePickedFiles([textFile('second')], blobs);
      expect(attachments.picking, isTrue);
      await pumpEventQueue();
      coming.complete([textFile('first')]);
      await first;
      await second;
      expect(_names(attachments), ['first', 'second']);
    });

    test('counts the cap at each turn', () async {
      List<PickedAttachmentFile> five(String batch) => [
        for (var i = 0; i < 5; i++) textFile('$batch$i'),
      ];
      final first = attachments.stagePickedFiles(five('a'), blobs);
      final second = await attachments.stagePickedFiles(five('b'), blobs);
      expect((await first).failures, isEmpty);
      expect(second.added, 3);
      expect(second.failures, {AttachmentStageFailure.tooMany});
      expect(attachments.items, hasLength(8));
      expect(_names(attachments).last, 'b2');
    });

    test(
      'a bad file keeps out none of the good, and each reason is told',
      () async {
        final outcome = await attachments.stagePickedFiles([
          textFile('huge', size: 101 * 1024 * 1024, read: () => fail('read')),
          textFile('one'),
          textFile('empty', size: 0),
          textFile('broken', read: () => Stream.error(StateError('gone'))),
          textFile('two'),
        ], blobs);
        expect(_names(attachments), ['one', 'two']);
        expect(outcome.failures, {
          AttachmentStageFailure.tooLarge,
          AttachmentStageFailure.emptyFile,
          AttachmentStageFailure.readFailed,
        });
      },
    );

    test('files belong to the conversation of the call', () async {
      await attachments.bindScope('a');
      final slow = StreamController<List<int>>();
      final reading = attachments.stagePickedFiles([
        textFile('reading', read: () => slow.stream),
      ], blobs);
      final waiting = attachments.stagePickedFiles([
        textFile('waiting', read: () => fail('read')),
      ], blobs);
      await pumpEventQueue();
      await attachments.bindScope('b');
      expect(attachments.picking, isFalse);
      // The other conversation is not held up by a file that never ends.
      final own = await attachments.stagePickedFiles([textFile('own')], blobs);
      expect(own.added, 1);
      slow.add([65]);
      for (final batch in [reading, waiting]) {
        final outcome = await batch;
        expect(outcome.cut, isTrue);
        expect(outcome.added, 0);
      }
      expect(slow.hasListener, isFalse, reason: 'reading stopped');
      expect(_names(attachments), ['own']);
      expect(await staging.load('a'), isEmpty);
      await slow.close();
    });

    group('on a small disk', () {
      late Directory folder;
      late FileAttachmentBlobStore disk;
      setUp(() {
        folder = Directory.systemTemp.createTempSync('cw-drop-disk');
        disk = FileAttachmentBlobStore(
          directory: () async => folder,
          maxBytes: 20,
        );
        attachments.dispose();
        attachments = ComposerAttachmentsController(
          store: AttachmentStagingStore(payloads: OutboxStore(), blobs: disk),
        );
      });
      tearDown(() => folder.deleteSync(recursive: true));

      Object? pins() =>
          jsonDecode(File('${folder.path}/pins.json').readAsStringSync());

      test('no file of a batch pushes out another', () async {
        await attachments.bindScope('a');
        // Each fits alone, and not with the next.
        final outcome = await attachments.stagePickedFiles([
          for (var i = 0; i < 4; i++) textFile('file $i'),
        ], disk);
        expect(outcome.added, 4);
        for (final item in attachments.items) {
          expect(await disk.readBytes(item.sha256!), isNotNull);
        }
        expect((pins()! as Map).keys, ['draft-attach:a'], reason: 'one holder');
      });

      test('a file is held from the moment it is there', () async {
        await attachments.bindScope('a');
        // Other writes, as of pictures shown meanwhile, at every step.
        var busy = true;
        var i = 0;
        Future<void> others() async {
          while (busy) {
            await disk.putBytes(utf8.encode('other ${i++}'.padRight(18)));
          }
        }

        final writing = [for (var n = 0; n < 4; n++) others()];
        for (var n = 0; n < 4; n++) {
          await attachments.stagePickedFiles([
            textFile('file $n'),
            textFile('next $n'),
          ], disk);
          if (n == 1) await attachments.clear();
        }
        busy = false;
        await Future.wait(writing);
        expect(attachments.items, hasLength(4));
        for (final item in attachments.items) {
          expect(await disk.byteSizeOf(item.sha256!), isNotNull);
        }
      });

      test('a batch cut short holds nothing', () async {
        await attachments.bindScope('a');
        final slow = StreamController<List<int>>();
        final staged = attachments.stagePickedFiles([
          textFile('one'),
          textFile('slow', read: () => slow.stream),
        ], disk);
        while (!slow.hasListener) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect((pins()! as Map).keys.single, startsWith('stage:'));
        await attachments.bindScope('b');
        slow.add([65]);
        expect((await staged).cut, isTrue);
        expect(pins(), isEmpty);
        await slow.close();
      });
    });

    test('a draft that cannot be saved gets no file, and says so', () async {
      final payloads = OutboxStore();
      final blobs = MemoryAttachmentBlobStore(maxBytes: 30);
      final store = AttachmentStagingStore(payloads: payloads, blobs: blobs);
      final draft = ComposerAttachmentsController(store: store);
      addTearDown(draft.dispose);
      await draft.bindScope('a');
      await draft.stagePickedFiles([textFile('before')], blobs);
      payloads.failWrite = true;
      final outcome = await draft.stagePickedFiles([textFile('new')], blobs);
      expect(outcome.added, 0);
      expect(outcome.failures, {AttachmentStageFailure.storageFailed});
      final refused = sha256.convert(utf8.encode('body of new')).toString();
      expect(await blobs.byteSizeOf(refused), isNotNull);
      await blobs.putBytes(Uint8List(16));
      expect(
        await blobs.byteSizeOf(refused),
        isNull,
        reason: 'nobody holds it',
      );
      expect(
        await draft.addLocation(GeoPoint(latitude: 1, longitude: 2)),
        AttachmentStageFailure.storageFailed,
      );
      expect(_names(draft), ['before']);
      payloads.failWrite = false;
      expect((await store.load('a')).single.name, 'before');
    });

    testWidgets('a file that stalls keeps out no other', (tester) async {
      // Neither its bytes nor its end ever come.
      // ignore: close_sinks
      final stuck = StreamController<List<int>>(
        onCancel: () => Completer<void>().future,
      );
      AttachmentStageOutcome? outcome;
      unawaited(
        attachments
            .stagePickedFiles([
              textFile('stuck', read: () => stuck.stream),
              textFile('good'),
            ], blobs)
            .then((value) => outcome = value),
      );
      await tester.pump(const Duration(seconds: 50));
      stuck.add([65]);
      await tester.pump(const Duration(seconds: 50));
      expect(outcome, isNull, reason: 'it gave something meanwhile');
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
      expect(outcome?.failures, {AttachmentStageFailure.readFailed});
      expect(_names(attachments), ['good']);
      expect(attachments.picking, isFalse);
    });

    test('waits for what the draft has already', () async {
      final payloads = _SlowStore();
      final store = AttachmentStagingStore(payloads: payloads, blobs: blobs);
      final before = ComposerAttachmentsController(store: store);
      await before.bindScope('a');
      await before.stagePickedFiles([
        for (var i = 0; i < 7; i++) textFile('saved$i'),
      ], blobs);
      before.dispose();

      final reading = payloads.reading = Completer<void>();
      final after = ComposerAttachmentsController(store: store);
      addTearDown(after.dispose);
      final bound = after.bindScope('a');
      final staged = after.stagePickedFiles([
        textFile('new'),
        textFile('one too many'),
      ], blobs);
      final place = after.addLocation(GeoPoint(latitude: 1, longitude: 2));
      await pumpEventQueue();
      expect(after.items, isEmpty);
      reading.complete();
      await bound;
      expect((await staged).failures, {AttachmentStageFailure.tooMany});
      await place;
      expect(_names(after).take(7), [for (var i = 0; i < 7; i++) 'saved$i']);
      expect(after.items, hasLength(8));
      expect(await store.load('a'), hasLength(8));
    });

    test('naming the same conversation again keeps what is coming', () async {
      await attachments.bindScope('a');
      final coming = Completer<List<PickedAttachmentFile>>();
      final staged = attachments.stagePickedFiles(coming.future, blobs);
      await attachments.bindScope('a');
      coming.complete([textFile('one')]);
      expect((await staged).cut, isFalse);
      expect(_names(attachments), ['one']);
    });
  });

  group('the zone', () {
    late FakeIncomingFiles port;
    late ComposerAttachmentsController attachments;
    setUp(() {
      port = FakeIncomingFiles();
      attachments = ComposerAttachmentsController();
    });
    tearDown(() => attachments.dispose());

    Widget zone({
      bool accepts = true,
      bool shown = true,
      AttachmentBlobRepository? blobs,
      bool withBlobs = true,
      TextDirection direction = TextDirection.ltr,
      bool still = false,
    }) => MultiProvider(
      providers: [
        Provider<IncomingFilesPort?>.value(value: port),
        Provider<AttachmentBlobRepository?>.value(
          value: withBlobs ? blobs ?? MemoryAttachmentBlobStore() : null,
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        // As the app's own on a phone, over the middle of the composer.
        theme: ThemeData(
          snackBarTheme: const SnackBarThemeData(
            behavior: SnackBarBehavior.floating,
            insetPadding: EdgeInsets.fromLTRB(16, 8, 16, 16),
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Visibility(
              visible: shown,
              maintainState: true,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: ComposerDropZone(
                  attachments: attachments,
                  accepts: accepts,
                  child: const ComposerBubble(child: SizedBox(height: 34)),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('offers itself as files enter the window, and nothing moves', (
      tester,
    ) async {
      await tester.pumpWidget(zone());
      final before = tester.getRect(_bubble);
      expect(before.height, 42);
      expect(_here, findsNothing);

      port.over(const Offset(100, 100));
      await tester.pump();
      expect(find.text(_l10n.composerDropHere), findsOneWidget);
      expect(port.accepted, isFalse, reason: 'not over the target yet');
      final target = tester.getRect(_here);
      expect(target.height, ComposerDropZone.minTarget);
      expect(target.bottom, before.bottom);
      expect((target.left, target.right), (before.left, before.right));
      expect(tester.getRect(_bubble), before);
      Color color() =>
          (tester.widget<AnimatedContainer>(_here).decoration! as BoxDecoration)
              .color!;
      final far = color();

      // Above the bubble, inside the grown target.
      port.over(target.topCenter + const Offset(0, 4));
      await tester.pump();
      expect(port.accepted, isTrue);
      expect(color(), isNot(far));

      port.leave();
      await tester.pump();
      expect(_here, findsNothing);
      expect(port.accepted, isFalse);
      expect(attachments.items, isEmpty);
    });

    testWidgets('says it to a screen reader once per drag', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(zone(still: true));
      port.over(const Offset(100, 100));
      await tester.pump();
      final node = tester.getSemantics(find.text(_l10n.composerDropHere));
      expect(node.flagsCollection.isLiveRegion, isTrue);
      expect(node.label, _l10n.composerDropHere);
      expect(
        tester.widget<AnimatedContainer>(_here).duration,
        Duration.zero,
        reason: 'reduced motion',
      );
      port.over(tester.getCenter(_bubble));
      await tester.pump();
      final after = tester.getSemantics(find.text(_l10n.composerDropHere));
      expect(after.id, node.id, reason: 'the same region, said once');
      expect(after.label, node.label);
      semantics.dispose();
    });

    testWidgets('the target follows the composer in right-to-left text', (
      tester,
    ) async {
      await tester.pumpWidget(zone(direction: TextDirection.rtl));
      port.over(const Offset(1, 1));
      await tester.pump();
      final bubble = tester.getRect(_bubble);
      final target = tester.getRect(_here);
      expect((target.left, target.right), (bubble.left, bubble.right));
      expect(tester.takeException(), isNull);
    });

    Future<void> expectRefused(WidgetTester tester, Offset at) async {
      port.over(at);
      await tester.pump();
      expect(_here, findsNothing);
      expect(port.accepted, isFalse);
      port.drop(at, [textFile('no')]);
      await tester.pumpAndSettle();
      expect(attachments.items, isEmpty);
      expect(port.released, 1, reason: 'files nobody takes are released');
    }

    testWidgets('refuses while the composer does', (tester) async {
      await tester.pumpWidget(zone(accepts: false));
      await expectRefused(tester, tester.getCenter(_bubble));
    });

    testWidgets('refuses without a place for the files', (tester) async {
      await tester.pumpWidget(zone(withBlobs: false));
      await expectRefused(tester, tester.getCenter(_bubble));
    });

    testWidgets('refuses on a hidden page', (tester) async {
      await tester.pumpWidget(zone());
      final at = tester.getCenter(_bubble);
      await tester.pumpWidget(zone(shown: false));
      await expectRefused(tester, at);
    });

    testWidgets('refuses under a dialog', (tester) async {
      await tester.pumpWidget(zone());
      final at = tester.getCenter(_bubble);
      unawaited(
        showDialog<void>(
          context: tester.element(_bubble),
          builder: (_) => const AlertDialog(content: Text('on top')),
        ),
      );
      await tester.pumpAndSettle();
      await expectRefused(tester, at);
    });

    testWidgets('only what is free of a passing message takes files', (
      tester,
    ) async {
      await tester.pumpWidget(zone());
      showAppSnackBar(
        ScaffoldMessenger.of(tester.element(_bubble)),
        'a message',
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester
            .getRect(find.byKey(const ValueKey('app-snack-bar-dismiss')))
            .contains(tester.getCenter(_bubble)),
        isTrue,
      );
      final at = tester.getCenter(_bubble);
      port.over(at);
      await tester.pump();
      expect(_here, findsOneWidget);
      expect(port.accepted, isFalse, reason: 'the message is there');
      port.drop(at, [textFile('no')]);
      await tester.pump();
      expect(port.released, 1);
      port.over(tester.getRect(_bubble).bottomCenter - const Offset(0, 3));
      expect(port.accepted, isTrue, reason: 'the composer is there');
      port.leave();
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(attachments.items, isEmpty);
    });

    testWidgets('a panel over the strip above keeps files out there', (
      tester,
    ) async {
      await tester.pumpWidget(zone());
      final at = tester.getRect(_bubble).topCenter - const Offset(0, 20);
      port.over(at);
      expect(port.accepted, isTrue, reason: 'only the page is there');
      final panel = OverlayEntry(
        builder: (_) => Positioned(
          left: 0,
          right: 0,
          top: at.dy - 10,
          height: 20,
          child: const ColoredBox(color: Colors.red),
        ),
      );
      Overlay.of(tester.element(_bubble)).insert(panel);
      await tester.pump();
      port.over(at);
      expect(port.accepted, isFalse);
      port.over(tester.getCenter(_bubble));
      expect(port.accepted, isTrue);
      port.leave();
      panel
        ..remove()
        ..dispose();
    });

    testWidgets('what + picked for another conversation is told, not added', (
      tester,
    ) async {
      final picker = _SlowPicker();
      await tester.pumpWidget(
        Provider<AttachmentPickerPort?>.value(value: picker, child: zone()),
      );
      await attachments.bindScope('a');
      unawaited(
        attachToComposer(
          tester.element(_bubble),
          attachments,
          ComposerAttachChoice.file,
        ),
      );
      await attachments.bindScope('b');
      picker.answer.complete([textFile('late')]);
      await _settle(tester);
      expect(attachments.items, isEmpty);
      expect(find.text(_l10n.composerAttachLeft), findsOneWidget);
    });

    testWidgets('files held still see the composer stop taking them', (
      tester,
    ) async {
      await tester.pumpWidget(zone());
      port.over(tester.getCenter(_bubble));
      await tester.pump();
      expect(port.accepted, isTrue);
      await tester.pumpWidget(zone(accepts: false));
      await tester.pump();
      expect(_here, findsNothing);
      expect(port.accepted, isFalse);
    });

    testWidgets('a page that goes away takes back its yes', (tester) async {
      await tester.pumpWidget(zone());
      port.over(tester.getCenter(_bubble));
      expect(port.accepted, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(port.accepted, isFalse);
    });

    testWidgets('what may be words is taken without an invitation', (
      tester,
    ) async {
      await tester.pumpWidget(zone());
      final at = tester.getCenter(_bubble);
      port.over(at, mayBeText: true);
      await tester.pump();
      expect(_here, findsNothing);
      expect(port.accepted, isTrue);
      port.drop(at, [textFile('notes.txt')]);
      await tester.pumpAndSettle();
      expect(_names(attachments), ['notes.txt']);
    });

    testWidgets('a drop outside the target is refused', (tester) async {
      await tester.pumpWidget(zone());
      port.drop(const Offset(20, 20), [textFile('no')]);
      await tester.pumpAndSettle();
      expect(attachments.items, isEmpty);
      expect(port.released, 1);
    });

    testWidgets('a folder is refused and the good file still attaches', (
      tester,
    ) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          final event = message! as Map;
          if (event['type'] == 'announce') {
            said.add((event['data'] as Map)['message'] as String);
          }
          return null;
        },
      );
      await tester.pumpWidget(zone());
      port.drop(
        tester.getCenter(_bubble),
        [textFile('good')],
        refused: {IncomingRefusal.folder},
      );
      await _settle(tester);
      expect(_names(attachments), ['good']);
      expect(find.text(_l10n.composerAttachFolder), findsOneWidget);
      expect(said, [_l10n.composerAttachAdded(1)]);
      expect(port.released, 1);
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      );
    });

    testWidgets('several reasons give one message', (tester) async {
      await tester.pumpWidget(zone());
      port.drop(
        tester.getCenter(_bubble),
        [textFile('empty', size: 0), textFile('good')],
        refused: {IncomingRefusal.folder},
      );
      await _settle(tester);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text(_l10n.composerAttachSome(_l10n.composerAttachFolder)),
        findsOneWidget,
      );
      expect(_names(attachments), ['good']);
    });

    testWidgets('a failed read is told and releases once', (tester) async {
      await tester.pumpWidget(zone());
      port.drop(tester.getCenter(_bubble), [
        textFile('bad', read: () => Stream.error(StateError('gone'))),
      ]);
      await _settle(tester);
      expect(find.text(_l10n.composerAttachReadFailed), findsOneWidget);
      expect(port.released, 1);
    });

    testWidgets('files that never come are told', (tester) async {
      await tester.pumpWidget(zone());
      port.tell(
        IncomingDropped(
          tester.getCenter(_bubble),
          Future.delayed(
            const Duration(milliseconds: 10),
            () => throw StateError('gone'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await _settle(tester);
      expect(find.text(_l10n.composerAttachReadFailed), findsOneWidget);
      expect(attachments.picking, isFalse);
    });

    testWidgets('leaving the conversation is told, and releases once', (
      tester,
    ) async {
      await tester.pumpWidget(zone());
      final coming = Completer<IncomingBatch>();
      port.tell(IncomingDropped(tester.getCenter(_bubble), coming.future));
      await tester.pump();
      expect(attachments.picking, isTrue);
      await attachments.bindScope('another');
      coming.complete(port.batch([textFile('late')]));
      await _settle(tester);
      expect(attachments.items, isEmpty);
      expect(find.text(_l10n.composerAttachLeft), findsOneWidget);
      expect(port.released, 1);
    });

    testWidgets('a composer gone before the files come releases them', (
      tester,
    ) async {
      final gone = ComposerAttachmentsController();
      addTearDown(() => attachments = ComposerAttachmentsController());
      attachments.dispose();
      attachments = gone;
      await tester.pumpWidget(zone());
      final at = tester.getCenter(_bubble);
      final coming = Completer<IncomingBatch>();
      port.tell(IncomingDropped(at, coming.future));
      gone.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      coming.complete(port.batch([textFile('late')]));
      await tester.pump();
      await tester.pump();
      expect(port.released, 1);
      expect(tester.takeException(), isNull);
    });
  });

  test('a batch is released once and a drop has one taker', () async {
    final port = FakeIncomingFiles();
    final batch = port.batch(const []);
    await Future.wait([batch.release(), batch.release()]);
    expect(port.released, 1);
    final dropped = IncomingDropped(Offset.zero, Future.value(batch));
    expect(dropped.take(), isNotNull);
    expect(dropped.take(), isNull);
  });

  group('the conversation', () {
    Future<
      ({
        SessionLiveController live,
        FakeIncomingFiles port,
        FakeOutbox outbox,
        FocusNode focus,
        void Function(EndpointStatus) observe,
      })
    >
    open(
      WidgetTester tester, {
      bool onlyGoal = false,
      TargetPlatform? platform,
    }) async {
      if (platform != null) {
        debugDefaultTargetPlatformOverride = platform;
      }
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final rig = CatalogRig();
      addTearDown(rig.dispose);
      await rig.save('a');
      await rig.sessions.initialize();
      final directory = LiveDirectory();
      final outbox = FakeOutbox();
      final health = EndpointHealthController(
        hosts: rig.hosts,
        now: () => DateTime.utc(2026, 12, 26),
      )..start(foreground: true);
      addTearDown(health.dispose);
      final live = SessionLiveController(
        hosts: rig.hosts,
        health: health,
        profile: profile('a'),
        summary: CatalogSource(profile('a')).row('one'),
        directory: directory,
      );
      addTearDown(live.dispose);
      final opening = live.start();
      final handle = directory.grant(
        live.session,
        outbox: outbox,
        shellRun: _Shell(),
        terminalCapabilities: openCodeTerminalCapabilities('2.0.22'),
      );
      await opening;
      handle.emit(
        SessionLiveView(
          session: live.session,
          phase: SessionLivePhase.live,
          lastSyncedAt: DateTime.utc(2026, 12, 26),
          state: liveState(live.session),
        ),
      );
      final port = FakeIncomingFiles();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<IncomingFilesPort?>.value(value: port),
            Provider<AttachmentBlobRepository?>.value(
              value: MemoryAttachmentBlobStore(),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SessionComposer(
                  controller: live.composer,
                  text: live.draft,
                  focusNode: focus,
                  maxHeight: 300,
                  onlyGoal: onlyGoal,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (
        live: live,
        port: port,
        outbox: outbox,
        focus: focus,
        observe: (status) => rig.hosts.observeAssessment(
          live.profile,
          rig.hosts.credentialFor(live.profile)!,
          EndpointAssessment(status),
        ),
      );
    }

    testWidgets('takes files and leaves text, selection and focus alone', (
      tester,
    ) async {
      final c = await open(tester);
      await tester.enterText(_liveInput, 'keep this text');
      c.live.draft.selection = const TextSelection(
        baseOffset: 5,
        extentOffset: 9,
      );
      await tester.pump();
      expect(c.focus.hasFocus, isTrue);
      final value = c.live.draft.value;
      final at = tester.getCenter(_bubble);
      c.port.over(at);
      await tester.pump();
      expect(_here, findsOneWidget);
      expect(c.focus.hasFocus, isTrue);
      c.port.drop(at, [textFile('one'), textFile('two')]);
      await tester.pumpAndSettle();
      expect(_here, findsNothing);
      expect(_names(c.live.attachments), ['one', 'two']);
      expect(c.live.draft.value, value);
      expect(c.focus.hasFocus, isTrue);
      expect(c.outbox.calls, isEmpty, reason: 'nothing is sent by itself');
    });

    testWidgets("a phone's one line grows into an easy target", (tester) async {
      try {
        final c = await open(tester, platform: TargetPlatform.android);
        final bubble = tester.getRect(_bubble);
        expect(bubble.height, lessThan(60), reason: 'one line');
        c.port.over(const Offset(10, 10));
        await tester.pump();
        expect(
          tester.getRect(_here).height,
          greaterThanOrEqualTo(ComposerDropZone.minTarget),
        );
        expect(tester.getRect(_bubble), bubble, reason: 'it stays closed');
        final above = bubble.topCenter - const Offset(0, 20);
        c.port.over(above);
        expect(c.port.accepted, isTrue);
        c.port.drop(above, [textFile('one')]);
        await tester.pumpAndSettle();
        expect(_names(c.live.attachments), ['one']);
        expect(c.focus.hasFocus, isFalse, reason: 'no keyboard opens');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Send waits for the files being prepared', (tester) async {
      final c = await open(tester);
      await tester.enterText(_liveInput, 'look at this');
      await tester.pump();
      VoidCallback? send() => tester
          .widget<IconButton>(find.byKey(const ValueKey('live-composer-send')))
          .onPressed;
      expect(send(), isNotNull);
      final slow = StreamController<List<int>>();
      c.port.drop(tester.getCenter(_bubble), [
        textFile('slow', read: () => slow.stream),
      ]);
      await tester.pump();
      expect(send(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(c.outbox.calls, isEmpty);
      slow.add([65]);
      await slow.close();
      await tester.pumpAndSettle();
      expect(send(), isNotNull);
      await tester.tap(find.byKey(const ValueKey('live-composer-send')));
      await tester.pumpAndSettle();
      expect(c.outbox.drafts.single.attachments, hasLength(1));
    });

    testWidgets('an open command list takes no files', (tester) async {
      final c = await open(tester, platform: TargetPlatform.linux);
      try {
        await tester.enterText(_liveInput, '/');
        await tester.pumpAndSettle();
        final list = find.byKey(const ValueKey('live-command-picker'));
        // The target reaches a little over it.
        final at = tester.getRect(list).bottomCenter - const Offset(0, 1);
        c.port.over(at);
        await tester.pump();
        expect(tester.getRect(_here).contains(at), isTrue);
        expect(c.port.accepted, isFalse);
        c.port.over(tester.getCenter(_bubble));
        expect(c.port.accepted, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('refuses while a send holds the field', (tester) async {
      final c = await open(tester);
      final held = c.outbox.holdSubmit = Completer<void>();
      await tester.enterText(_liveInput, 'on its way');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('live-composer-send')));
      await tester.pump();
      expect(c.live.composer.holdsField, isTrue);
      expect(c.live.draft.fileMentions!.held, isTrue);
      c.port.over(tester.getCenter(_bubble));
      await tester.pump();
      expect(_here, findsNothing);
      expect(c.port.accepted, isFalse);
      held.complete();
      await tester.pumpAndSettle();
      expect(c.live.draft.fileMentions!.held, isFalse);
      expect(_here, findsOneWidget, reason: 'the files are still held there');
      expect(c.port.accepted, isTrue);
    });

    testWidgets('refuses while the server is offline', (tester) async {
      final c = await open(tester);
      final at = tester.getCenter(_bubble);
      c.port.over(at);
      expect(c.port.accepted, isTrue);
      c.observe(EndpointStatus.unreachable);
      await tester.pump();
      await tester.pump();
      expect(c.live.endpointOffline, isTrue);
      expect(c.live.draft.fileMentions!.held, isTrue);
      expect(_here, findsNothing);
      expect(c.port.accepted, isFalse);
      c.port.drop(at, [textFile('no')]);
      await tester.pump();
      expect(c.live.attachments.isEmpty, isTrue);
      expect(c.port.released, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('refuses in shell mode', (tester) async {
      final c = await open(tester);
      await tester.enterText(_liveInput, '!');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
      c.port.over(tester.getCenter(_bubble));
      await tester.pump();
      expect(_here, findsNothing);
      expect(c.port.accepted, isFalse);
    });

    testWidgets('a composer with only the goal takes none', (tester) async {
      final c = await open(tester, onlyGoal: true);
      c.port.over(const Offset(195, 820));
      await tester.pump();
      expect(find.byType(ComposerDropZone), findsNothing);
      expect(c.port.accepted, isFalse);
    });
  });

  testWidgets(
    'New Chat takes files, waits for them, and refuses while it sends',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final rig = CatalogRig(withFeed: false);
      addTearDown(rig.dispose);
      await rig.save('a');
      final port = FakeIncomingFiles();
      final actions = FakeActionSource(
        endpointSupport: const SessionActionSupport(SessionActionReason.none),
      );
      final blobs = MemoryAttachmentBlobStore();
      final metadata = V2MetadataStore(backend: FakeMetadataBackend());
      final payloads = PreferencesPayloadStore(metadata);
      final app = createAppDependencies(
        initialLink: Uri(path: '/sessions'),
        metadataStore: metadata,
        draftStore: SessionDraftStore(payloads: payloads, index: metadata),
        workspaceDraftStore: WorkspaceDraftStore(
          payloads: payloads,
          index: metadata,
        ),
        profileRepository: rig.repository,
        endpointProber: FakeProber(),
        sessionCatalogFactory: rig.create,
        sessionActionFactory: (_, _) => actions,
        sessionLiveDirectory: LiveDirectory.new,
        attachmentBlobs: blobs,
        attachmentStaging: AttachmentStagingStore(
          payloads: OutboxStore(),
          blobs: blobs,
        ),
        incomingFiles: port,
      );
      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: app));
      for (var i = 0; i < 10 && rig.sources.isEmpty; i++) {
        await tester.pump();
      }
      final source = rig.sources.single;
      source.respond([source.row('old', directory: '/work/alpha')]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-new-chat')));
      await tester.pumpAndSettle();

      final draft = app.workspaceDrafts!;
      final field = find.byKey(const ValueKey('workspace-draft-text'));
      await tester.enterText(field, 'first prompt');
      await tester.pumpAndSettle();
      final value = draft.draft.value;
      final at = tester.getCenter(_bubble);
      port.over(at);
      await tester.pump();
      expect(_here, findsOneWidget);
      final slow = StreamController<List<int>>();
      port.drop(at, [textFile('one', read: () => slow.stream)]);
      await tester.pump();
      expect(draft.canSend, isFalse, reason: 'the file is not ready');
      slow.add([65]);
      await slow.close();
      await tester.pumpAndSettle();
      expect(_names(draft.attachments), ['one']);
      expect(draft.draft.value, value);
      expect(draft.canSend, isTrue);

      actions.createDelay = const Duration(seconds: 1);
      await tester.tap(find.byKey(const ValueKey('workspace-draft-send')));
      await tester.pump();
      expect(draft.sending, isTrue);
      port.over(tester.getCenter(_bubble));
      await tester.pump();
      expect(_here, findsNothing);
      expect(port.accepted, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 40));
    },
  );
}
