import 'dart:async';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/hosts/endpoint_health_controller.dart';
import 'package:codewalk/features/sessions/composer_attachments_controller.dart';
import 'package:codewalk/features/sessions/composer_drop_zone.dart';
import 'package:codewalk/features/sessions/composer_paste.dart';
import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/workspace_draft_controller.dart';
import 'package:codewalk/features/sessions/workspace_draft_page.dart';
import 'package:codewalk/platform/sessions/attachment_staging_store.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/attachment_picker.dart';
import 'package:codewalk/shared/media/attachment_sniff.dart';
import 'package:codewalk/shared/media/incoming_files.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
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

final _l10n = lookupV2Localizations(const Locale('en'));
final _input = find.byKey(const ValueKey('live-composer-input'));
const _png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];

final class _Shell implements SessionShellRunPort {
  @override
  bool get canRun => true;
  @override
  Future<SessionShellRunOutcome> run(String command) async =>
      SessionShellRunOutcome.accepted;
}

PickedAttachmentFile _picture() => PickedAttachmentFile(
  name: '',
  byteSize: _png.length,
  openRead: () => Stream.value(_png),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late FakeClipboardFiles port;

  /// The system's clipboard of text, and how often it was read.
  String? text;
  late int reads;

  setUp(() {
    port = FakeClipboardFiles();
    text = null;
    reads = 0;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          switch (call.method) {
            case 'Clipboard.getData':
              reads++;
              return text == null ? null : {'text': text};
            case 'Clipboard.hasStrings':
              return {'value': text != null};
          }
          return null;
        });
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<
    ({
      SessionLiveController live,
      FakeOutbox outbox,
      FocusNode focus,
      void Function(EndpointStatus) observe,
    })
  >
  open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 900);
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
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.showKeyboard(_input);
    await tester.pump();
    return (
      live: live,
      outbox: outbox,
      focus: focus,
      observe: (status) => rig.hosts.observeAssessment(
        live.profile,
        rig.hosts.credentialFor(live.profile)!,
        EndpointAssessment(status),
      ),
    );
  }

  Future<void> keys(
    WidgetTester tester, [
    LogicalKeyboardKey modifier = LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey key = LogicalKeyboardKey.keyV,
  ]) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
  }

  List<String?> names(ComposerAttachmentsController attachments) => [
    for (final item in attachments.items) item.name,
  ];

  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('text over a selection is pasted as ever, once', (tester) async {
    final c = await open(tester);
    text = 'long text ' * 20000;
    c.live.draft.value = const TextEditingValue(
      text: 'keep THIS end',
      selection: TextSelection(baseOffset: 5, extentOffset: 9),
    );
    await tester.pump();
    await keys(tester);
    await _settle(tester);
    expect(c.live.draft.text, 'keep $text end');
    expect(c.live.draft.selection.baseOffset, 5 + text!.length);
    expect((port.looks, reads), (1, 1));
    expect(c.live.attachments.isEmpty, isTrue);
  }, variant: linux);

  for (final (what, modifier, key, platform) in [
    (
      'Ctrl+V',
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.keyV,
      TargetPlatform.linux,
    ),
    (
      'Shift+Insert',
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.insert,
      TargetPlatform.windows,
    ),
    (
      'Cmd+V',
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.keyV,
      TargetPlatform.macOS,
    ),
    (
      'Ctrl+V on Android',
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.keyV,
      TargetPlatform.android,
    ),
  ]) {
    testWidgets('$what attaches a picture and leaves the text alone', (
      tester,
    ) async {
      final c = await open(tester);
      c.live.draft.value = const TextEditingValue(
        text: 'look',
        selection: TextSelection(baseOffset: 1, extentOffset: 3),
      );
      await tester.pump();
      final before = c.live.draft.value;
      port.answer = () async => port.holds([_picture()], image: true);
      await keys(tester, modifier, key);
      await _settle(tester);
      expect(names(c.live.attachments), ['Pasted image.png']);
      expect(c.live.draft.value, before);
      expect(c.focus.hasFocus, isTrue);
      expect(reads, 0, reason: 'no text was pasted');
      expect(port.released, 1);
      expect(c.outbox.calls, isEmpty, reason: 'nothing is sent by itself');
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('real text wins over the file beside it', (tester) async {
    final c = await open(tester);
    text = 'real text';
    port.answer = () async =>
        port.holds([textFile('a.txt')], text: text, names: ['/x/a.txt']);
    await keys(tester);
    await _settle(tester);
    expect(c.live.draft.text, 'real text');
    expect(c.live.attachments.isEmpty, isTrue);
    expect((reads, port.closed, port.released), (0, 1, 0));
  }, variant: linux);

  testWidgets('a folder is refused, the good file attached, the path unsaid', (
    tester,
  ) async {
    final c = await open(tester);
    text = '/x/a.txt\n/x/folder';
    port.answer = () async => port.holds(
      [textFile('a.txt')],
      text: text,
      names: ['/x/a.txt', '/x/folder'],
      refused: {IncomingRefusal.folder},
    );
    await keys(tester);
    await _settle(tester);
    expect(names(c.live.attachments), ['a.txt']);
    expect(find.text(_l10n.composerAttachFolder), findsOneWidget);
    expect(c.live.draft.text, isEmpty);
  }, variant: linux);

  for (final (what, answer)
      in <(String, Future<IncomingClipboard?> Function())>[
        ('that fails', () => Future.error(StateError('gone'))),
        ('that never answers', () => Completer<IncomingClipboard?>().future),
      ]) {
    testWidgets('a clipboard $what pastes text once', (tester) async {
      final c = await open(tester);
      text = 'words';
      port.answer = answer;
      await keys(tester);
      await tester.pump(port.clipboardWithin);
      await _settle(tester);
      expect(c.live.draft.text, 'words');
      expect(reads, 1);
    }, variant: linux);
  }

  testWidgets('an answer that comes late is let go', (tester) async {
    final c = await open(tester);
    text = 'words';
    final late = Completer<IncomingClipboard?>();
    port.answer = () => late.future;
    await keys(tester);
    await tester.pump(port.clipboardWithin);
    late.complete(port.holds([textFile('a.txt')]));
    await _settle(tester);
    expect(c.live.draft.text, 'words');
    expect(c.live.attachments.isEmpty, isTrue);
    expect(port.closed, 1);
  }, variant: linux);

  testWidgets('a paste never lands in another conversation', (tester) async {
    final c = await open(tester);
    text = 'words';
    final slow = Completer<IncomingClipboard?>();
    port.answer = () => slow.future;
    await keys(tester);
    await c.live.attachments.bindScope('another');
    slow.complete(port.holds([textFile('a.txt')]));
    await _settle(tester);
    expect(c.live.attachments.isEmpty, isTrue);
    expect(c.live.draft.text, isEmpty);
    expect((reads, port.closed), (0, 1));
    expect(find.text(_l10n.composerAttachLeft), findsOneWidget);
  }, variant: linux);

  testWidgets('a composer gone meanwhile pastes nothing', (tester) async {
    await open(tester);
    final slow = Completer<IncomingClipboard?>();
    port.answer = () => slow.future;
    await keys(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    slow.complete(port.holds([textFile('a.txt')]));
    await tester.pump();
    expect((reads, port.closed), (0, 1));
    expect(tester.takeException(), isNull);
  }, variant: linux);

  testWidgets('words selected meanwhile stay, and the text goes in', (
    tester,
  ) async {
    final c = await open(tester);
    text = ' words';
    c.live.draft.value = const TextEditingValue(
      text: 'keep me',
      selection: TextSelection.collapsed(offset: 7),
    );
    await tester.pump();
    final slow = Completer<IncomingClipboard?>();
    port.answer = () => slow.future;
    await keys(tester);
    c.live.draft.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 4,
    );
    slow.complete(null);
    await _settle(tester);
    expect(c.live.draft.text, 'keep words me');
  }, variant: linux);

  VoidCallback? send(WidgetTester tester) => tester
      .widget<IconButton>(find.byKey(const ValueKey('live-composer-send')))
      .onPressed;

  testWidgets('a paste takes its turn at the gesture', (tester) async {
    final c = await open(tester);
    await tester.enterText(_input, 'look');
    await tester.pump();
    expect(send(tester), isNotNull);
    final first = Completer<IncomingClipboard?>();
    port.answer = () => first.future;
    await keys(tester);
    expect(send(tester), isNull, reason: 'it may be of files');
    expect(c.live.attachments.preparing, isFalse, reason: 'or of none');
    port.answer = () async => port.holds([textFile('second')]);
    await keys(tester);
    await _settle(tester);
    expect(port.looks, 2, reason: 'each looks at its own clipboard');
    expect(c.live.attachments.isEmpty, isTrue, reason: 'behind the first');
    first.complete(port.holds([textFile('first')]));
    await _settle(tester);
    expect(names(c.live.attachments), ['first', 'second']);
    expect(send(tester), isNotNull);
  }, variant: linux);

  testWidgets('pastes of text keep their order, before what was typed', (
    tester,
  ) async {
    final c = await open(tester);
    c.live.draft.value = const TextEditingValue(
      text: '[]',
      selection: TextSelection.collapsed(offset: 1),
    );
    await tester.pump();
    final first = Completer<IncomingClipboard?>();
    port.answer = () => first.future;
    await keys(tester);
    port.answer = () async => port.holds([textFile('x')], text: 'two ');
    await keys(tester);
    c.live.draft.value = const TextEditingValue(
      text: '[typed]',
      selection: TextSelection.collapsed(offset: 6),
    );
    await tester.pump();
    expect(send(tester), isNull);
    first.complete(port.holds([textFile('x')], text: 'one '));
    await _settle(tester);
    expect(c.live.draft.text, '[one two typed]');
    expect(c.live.draft.selection.baseOffset, 14);
    expect(c.live.attachments.isEmpty, isTrue);
    expect(send(tester), isNotNull);
  }, variant: linux);

  testWidgets('slow files hold up no text after them', (tester) async {
    final c = await open(tester);
    final coming = Completer<IncomingBatch>();
    port.answer = () async =>
        IncomingClipboard(files: true, open: () => coming.future);
    await keys(tester);
    text = 'words';
    port.answer = () async => null;
    await keys(tester);
    await _settle(tester);
    expect(c.live.draft.text, 'words');
    expect(c.live.attachments.preparing, isTrue);
    coming.complete(port.batch([textFile('a.txt')]));
    await _settle(tester);
    expect(names(c.live.attachments), ['a.txt']);
  }, variant: linux);

  testWidgets('one copied picture is held at a time', (tester) async {
    final c = await open(tester);
    final slow = Completer<IncomingBatch>();
    port.answer = () async =>
        IncomingClipboard(files: true, open: () => slow.future);
    await keys(tester);
    var opened = 0;
    port.answer = () async => IncomingClipboard(
      image: true,
      open: () async {
        opened++;
        return port.batch([_picture()]);
      },
      close: () => port.closed++,
    );
    for (var i = 0; i < 4; i++) {
      await keys(tester);
    }
    await _settle(tester);
    expect((opened, port.closed), (1, 3), reason: 'the others are not read');
    expect(find.text(_l10n.composerAttachNotNow), findsNothing);
    slow.complete(port.batch([textFile('a.txt')]));
    await _settle(tester);
    expect(names(c.live.attachments), ['a.txt', 'Pasted image.png']);
    expect(find.text(_l10n.composerAttachNotNow), findsOneWidget);
    await keys(tester);
    await _settle(tester);
    expect(opened, 2, reason: 'the first was let go');
    expect(c.live.attachments.items, hasLength(3));
  }, variant: linux);

  testWidgets('each paste of text has the text of its own copy', (
    tester,
  ) async {
    final c = await open(tester);
    final first = Completer<Map<String, Object?>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method != 'Clipboard.getData'
          ? null
          : ++reads == 1
          ? first.future
          : {'text': text},
    );
    await keys(tester);
    text = 'two';
    await keys(tester);
    await _settle(tester);
    expect(reads, 2, reason: 'the second waits for nobody');
    text = 'three';
    first.complete({'text': 'one '});
    await _settle(tester);
    expect(c.live.draft.text, 'one two');
    expect(reads, 2);
  }, variant: linux);

  testWidgets('text is not put in a field that became another', (tester) async {
    final c = await open(tester);
    late Completer<Map<String, Object?>?> slow;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' ? slow.future : null,
    );
    // Left and come back to.
    slow = Completer();
    await keys(tester);
    await tester.pump();
    final scope = c.live.attachments.scopeKey;
    await c.live.attachments.bindScope('another');
    await c.live.attachments.bindScope(scope);
    slow.complete({'text': 'rm -rf'});
    await _settle(tester);
    expect(c.live.draft.text, isEmpty);
    expect(find.text(_l10n.composerAttachLeft), findsOneWidget);
    // A message's field, now a command's.
    slow = Completer();
    await keys(tester);
    await tester.enterText(_input, '!');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
    slow.complete({'text': 'rm -rf'});
    await _settle(tester);
    expect(c.live.draft.text, isEmpty);
  }, variant: linux);

  testWidgets('text read for one conversation never lands in another', (
    tester,
  ) async {
    final c = await open(tester);
    final slow = Completer<Map<String, Object?>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' ? slow.future : null,
    );
    await keys(tester);
    await tester.pump();
    await c.live.attachments.bindScope('another');
    slow.complete({'text': 'secret'});
    await _settle(tester);
    expect(c.live.draft.text, isEmpty);
    expect(find.text(_l10n.composerAttachLeft), findsOneWidget);
    expect(c.live.attachments.picking, isFalse);
  }, variant: linux);

  testWidgets('a clipboard whose text cannot be read is reported', (
    tester,
  ) async {
    final c = await open(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? throw PlatformException(code: 'gone')
          : null,
    );
    final reported = <Object>[];
    final before = FlutterError.onError;
    FlutterError.onError = (details) => reported.add(details.exception);
    await keys(tester);
    await _settle(tester);
    FlutterError.onError = before;
    expect(reported, [isA<PlatformException>()]);
    expect(c.live.attachments.picking, isFalse);
  }, variant: linux);

  testWidgets('files found once the composer closed are refused, never typed', (
    tester,
  ) async {
    final c = await open(tester);
    text = '/x/a.txt';
    final slow = Completer<IncomingClipboard?>();
    port.answer = () => slow.future;
    await keys(tester);
    await tester.enterText(_input, '!');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
    slow.complete(
      port.holds([textFile('a.txt')], text: text, names: ['/x/a.txt']),
    );
    await _settle(tester);
    expect(c.live.draft.text, isEmpty);
    expect(c.live.attachments.isEmpty, isTrue);
    expect(find.text(_l10n.composerAttachNotNow), findsOneWidget);
    expect((reads, port.closed), (0, 1));
  }, variant: linux);

  testWidgets('files found under a dialog are refused', (tester) async {
    final c = await open(tester);
    final slow = Completer<IncomingClipboard?>();
    port.answer = () => slow.future;
    await keys(tester);
    unawaited(
      showDialog<void>(
        context: tester.element(_input),
        builder: (_) => const AlertDialog(content: Text('on top')),
      ),
    );
    await _settle(tester);
    slow.complete(port.holds([textFile('a.txt')]));
    await _settle(tester);
    expect(c.live.attachments.isEmpty, isTrue);
    expect(find.text(_l10n.composerAttachNotNow), findsOneWidget);
    expect(port.closed, 1);
  }, variant: linux);

  test('pasted text goes where it was asked for', () {
    TextEditingValue at(String text, int from, [int? to]) => TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: from, extentOffset: to ?? from),
    );
    (String, int) pasted(TextEditingValue before, TextEditingValue now) {
      final next = pastedInto(before, now, 'P');
      expect(next.selection.isCollapsed, isTrue);
      return (next.text, next.selection.baseOffset);
    }

    // Nothing changed: over the selection.
    expect(pasted(at('abcd', 1, 3), at('abcd', 1, 3)), ('aPd', 2));
    // Typed since, in place or over the selection it was to replace.
    expect(pasted(at('ad', 1), at('axyd', 3)), ('aPxyd', 4));
    expect(pasted(at('abcd', 1, 3), at('axd', 2)), ('aPxd', 3));
    // Moved, deleted or selected since: at the cursor.
    expect(pasted(at('abcd', 1), at('abcd', 4)), ('abcdP', 5));
    expect(pasted(at('abcd', 3), at('ad', 1)), ('aPd', 2));
    expect(pasted(at('abcd', 4), at('abcd', 0, 2)), ('abPcd', 3));
  });

  testWidgets('shell mode pastes text without looking for files', (
    tester,
  ) async {
    final c = await open(tester);
    await tester.enterText(_input, '!');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
    text = 'ls';
    port.answer = () async => port.holds([textFile('a.txt')]);
    await keys(tester);
    await _settle(tester);
    expect(c.live.draft.text, 'ls');
    expect((port.looks, reads), (0, 1));
  }, variant: linux);

  testWidgets('an offline composer looks at nothing', (tester) async {
    final c = await open(tester);
    c.observe(EndpointStatus.unreachable);
    await tester.pump();
    await tester.pump();
    port.answer = () async => port.holds([textFile('a.txt')]);
    text = 'words';
    await keys(tester);
    await _settle(tester);
    expect((port.looks, reads), (0, 0));
    expect(c.live.draft.text, isEmpty);
    expect(c.live.attachments.isEmpty, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: linux);

  Future<void> menu(WidgetTester tester) async {
    await tester.tap(_input, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
  }

  testWidgets('the menu offers Paste for a picture alone, and reads nothing', (
    tester,
  ) async {
    final c = await open(tester);
    await menu(tester);
    expect(find.text('Paste'), findsOneWidget);
    expect((port.looks, reads), (0, 0));
    port.answer = () async => port.holds([_picture()], image: true);
    await tester.tap(find.text('Paste'));
    await _settle(tester);
    expect(names(c.live.attachments), ['Pasted image.png']);
    expect(find.text('Paste'), findsNothing);
  }, variant: linux);

  testWidgets('the menu over the field does not keep its files out', (
    tester,
  ) async {
    final c = await open(tester);
    tester.view.physicalSize = const Size(240, 640);
    // Paste and Select all.
    c.live.draft.text = 'a';
    await tester.pumpAndSettle();
    final field = tester.getRect(_input);
    await tester.tapAt(
      field.topLeft + const Offset(2, 2),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(composerInReach(tester.element(_input)), isFalse);
    port.answer = () async => port.holds([_picture()], image: true);
    await tester.tap(find.text('Paste'));
    await _settle(tester);
    expect(names(c.live.attachments), ['Pasted image.png']);
    expect(find.text(_l10n.composerAttachNotNow), findsNothing);
  }, variant: linux);

  testWidgets('the menu pastes text once', (tester) async {
    final c = await open(tester);
    text = 'words';
    await menu(tester);
    expect(find.text('Paste'), findsOneWidget);
    await tester.tap(find.text('Paste'));
    await _settle(tester);
    expect(c.live.draft.text, 'words');
    expect((port.looks, reads), (1, 1));
    expect(find.text('Paste'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  }, variant: linux);

  testWidgets('Paste with nothing to paste says so', (tester) async {
    await open(tester);
    await menu(tester);
    await tester.tap(find.text('Paste'));
    await _settle(tester);
    expect(find.text(_l10n.composerPasteNothing), findsOneWidget);
  }, variant: linux);

  testWidgets('nothing is said for a field that takes no text by then', (
    tester,
  ) async {
    final c = await open(tester);
    await menu(tester);
    final slow = Completer<IncomingClipboard?>();
    port.answer = () => slow.future;
    await tester.tap(find.text('Paste'));
    await tester.pump();
    c.observe(EndpointStatus.unreachable);
    await tester.pump();
    await tester.pump();
    slow.complete(null);
    await _settle(tester);
    expect(find.text(_l10n.composerPasteNothing), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: linux);

  testWidgets('in shell mode the menu offers no Paste for files', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(_input, '!');
    await tester.pumpAndSettle();
    await menu(tester);
    expect(find.text('Paste'), findsNothing);
  }, variant: linux);

  /// What the engine tells the field that its keyboard inserted.
  Future<void> insert(
    WidgetTester tester,
    List<int>? data, {
    String mimeType = 'image/png',
  }) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      SystemChannels.textInput.codec.encodeMethodCall(
        MethodCall('TextInputClient.performAction', [
          -1,
          'TextInputAction.commitContent',
          {'mimeType': mimeType, 'uri': 'content://keys/1', 'data': data},
        ]),
      ),
      null,
    );
    await _settle(tester);
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('a picture from the keyboard is attached, the text stays', (
    tester,
  ) async {
    final c = await open(tester);
    await tester.enterText(_input, 'look');
    await insert(tester, _png);
    expect(names(c.live.attachments), ['Pasted image.png']);
    // A sticker, told by its bytes and not by what the keyboard calls it.
    await insert(tester, _png, mimeType: 'image/webp');
    expect(c.live.attachments.items.last.mimeType, 'image/png');
    expect(c.live.draft.text, 'look');
    expect(reads, 0);
    expect(port.looks, 0);
  }, variant: android);

  testWidgets('one the keyboard could not read, or too large, is told', (
    tester,
  ) async {
    final c = await open(tester);
    await insert(tester, null);
    expect(find.text(_l10n.composerAttachReadFailed), findsOneWidget);
    ScaffoldMessenger.of(tester.element(_input)).clearSnackBars();
    await tester.pumpAndSettle();
    tester
        .widget<TextField>(_input)
        .contentInsertionConfiguration!
        .onContentInserted(
          KeyboardInsertedContent(
            mimeType: 'image/gif',
            uri: 'content://keys/2',
            data: Uint8List(maxAttachmentFileBytes + 1),
          ),
        );
    await _settle(tester);
    expect(find.text(_l10n.composerAttachTooLarge), findsOneWidget);
    expect(c.live.attachments.items, isEmpty);
  }, variant: android);

  testWidgets('shell mode refuses a picture from the keyboard', (tester) async {
    final c = await open(tester);
    await tester.enterText(_input, '!');
    await tester.pumpAndSettle();
    await insert(tester, _png);
    expect(find.text(_l10n.composerAttachNotNow), findsOneWidget);
    expect(c.live.attachments.items, isEmpty);
  }, variant: android);

  testWidgets('only an Android keyboard is told what the field takes', (
    tester,
  ) async {
    await open(tester);
    expect(
      tester.widget<TextField>(_input).contentInsertionConfiguration,
      isNull,
    );
  }, variant: linux);

  testWidgets('New Chat attaches a picture from the keyboard', (tester) async {
    final page = _DraftPage();
    await page.open(tester, port);
    await tester.showKeyboard(
      find.byKey(const ValueKey('workspace-draft-text')),
    );
    await tester.pump();
    await insert(tester, _png);
    expect(names(page.draft!.attachments), ['Pasted image.png']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 40));
  }, variant: android);

  testWidgets("the browser's paste is taken only for files, in its field", (
    tester,
  ) async {
    final c = await open(tester);
    IncomingPaste tell(IncomingClipboard clipboard) {
      final paste = IncomingPaste(clipboard);
      port.tellPaste(paste);
      return paste;
    }

    final real = port.holds([textFile('a.txt')], text: 'words');
    expect(tell(real).taken, isFalse, reason: 'real text');
    expect(tell(port.holds([textFile('a.txt')])).taken, isTrue);
    await _settle(tester);
    expect(names(c.live.attachments), ['a.txt']);
    c.focus.unfocus();
    await tester.pump();
    expect(tell(port.holds([textFile('b.txt')])).taken, isFalse);
    // The browser would paste nothing, and say nothing.
    await tester.enterText(_input, '!');
    await tester.pumpAndSettle();
    expect(tell(port.holds([textFile('c.txt')])).taken, isTrue);
    await _settle(tester);
    expect(names(c.live.attachments), ['a.txt']);
    expect(find.text(_l10n.composerAttachNotNow), findsOneWidget);
  });

  testWidgets('New Chat pastes files and text alike', (tester) async {
    final page = _DraftPage();
    await page.open(tester, port);
    final draft = page.draft!;
    await tester.showKeyboard(
      find.byKey(const ValueKey('workspace-draft-text')),
    );
    await tester.pump();
    port.answer = () async => port.holds([_picture()], image: true);
    await keys(tester);
    await _settle(tester);
    expect(names(draft.attachments), ['Pasted image.png']);
    port.answer = () async => null;
    text = 'words';
    await keys(tester);
    await _settle(tester);
    expect(draft.draft.text, 'words');
    expect(reads, 1);
    expect(find.byType(WorkspaceDraftPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 40));
  }, variant: linux);

  test('a pasted picture is named in the user\'s language, or in English', () {
    expect(pastedImageName('Imagem colada', 'image/png'), 'Imagem colada.png');
    expect(pastedImageName('貼り付けた画像', 'image/jpeg'), 'Pasted image.jpg');
    for (final code in ['en', 'pt', 'es', 'fr', 'de', 'it']) {
      final name = lookupV2Localizations(Locale(code)).composerPastedImage;
      expect(sanitizeAttachmentFilename(name), name, reason: code);
    }
  });
}

/// The app on its New Chat page.
final class _DraftPage {
  WorkspaceDraftController? draft;

  Future<void> open(WidgetTester tester, IncomingFilesPort port) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = CatalogRig(withFeed: false);
    addTearDown(rig.dispose);
    await rig.save('a');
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

    draft = app.workspaceDrafts;
  }
}
