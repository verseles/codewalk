import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/media/incoming_files_io.dart';
import 'package:codewalk/shared/media/attachment_sniff.dart';
import 'package:codewalk/shared/media/incoming_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _name = 'com.verseles.codewalk/v2-incoming-files';
const _codec = StandardMethodCodec();

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory temp;
  late List<MethodCall> asked;
  late List<Uint8List?> pieces;
  late ChannelIncomingFiles port;
  late List<IncomingDragEvent> events;
  late List<Future<IncomingBatch>> batches;
  StreamSubscription<IncomingDragEvent>? listening;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('cw-incoming-test');
    asked = [];
    pieces = [];
    events = [];
    batches = [];
    messenger.setMockMethodCallHandler(const MethodChannel(_name), (
      call,
    ) async {
      asked.add(call);
      return call.method == 'read' ? pieces.removeAt(0) : null;
    });
    port = ChannelIncomingFiles();
    listening = port.drags.listen((event) {
      events.add(event);
      if (event is IncomingDropped) batches.add(event.take()!);
    });
  });
  tearDown(() async {
    await listening?.cancel();
    messenger.setMockMethodCallHandler(const MethodChannel(_name), null);
    temp.deleteSync(recursive: true);
  });

  Future<void> told(String method, [Object? arguments]) =>
      messenger.handlePlatformMessage(
        _name,
        _codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );

  Iterable<MethodCall> calls(String method) =>
      asked.where((call) => call.method == method);

  test('a drag is told in place, and the answer goes back once', () async {
    await told('over', {'x': 10.0, 'y': 20.5});
    expect(
      (events.single as IncomingDragOver).position,
      const Offset(10, 20.5),
    );
    port
      ..accept('a', true)
      ..accept('b', true)
      ..accept('a', false);
    expect(calls('accept').map((call) => call.arguments), [true]);
    port.accept('b', false);
    expect(calls('accept').map((call) => call.arguments), [true, false]);
    await told('left');
    expect(events.last, isA<IncomingDragLeft>());
  });

  test(
    'desktop files are read from their paths, and only regular ones',
    () async {
      final file = File('${temp.path}/a file é.txt')
        ..writeAsStringSync('hello');
      final pipe = '${temp.path}/pipe';
      Process.runSync('mkfifo', [pipe]);
      await told('dropped', {'id': 1, 'x': 1.0, 'y': 2.0});
      await told('files', {
        'id': 1,
        'files': [
          {'path': temp.path},
          {'path': file.path},
          {'path': '${temp.path}/missing'},
          {'path': pipe},
        ],
        'refused': <String>[],
      });
      final batch = await batches.single;
      final only = batch.files.single;
      expect(only.name, 'a file é.txt', reason: 'never its folder');
      expect(only.byteSize, 5);
      expect(await only.openRead().expand((piece) => piece).toList(), [
        ...'hello'.codeUnits,
      ]);
      expect(batch.refused, {
        IncomingRefusal.folder,
        IncomingRefusal.unreadable,
        if (!Platform.isWindows) IncomingRefusal.notAFile,
      });
      await batch.release();
      await batch.release();
      expect(calls('release').map((call) => call.arguments), [1]);
      expect(file.existsSync(), isTrue, reason: "the user's own file stays");
    },
  );

  test('an Android file comes in pieces until its end', () async {
    await told('dropped', {'id': 7, 'x': 0.0, 'y': 0.0});
    await told('files', {
      'id': 7,
      'files': [
        {'name': 'a.pdf', 'size': null, 'mime': 'application/pdf'},
        {'name': 'b.bin', 'size': 3, 'mime': null},
      ],
      'refused': ['folder', 'something new'],
    });
    final batch = await batches.single;
    expect(batch.refused, {IncomingRefusal.folder, IncomingRefusal.unreadable});
    expect(batch.files.first.byteSize, isNull);
    expect(batch.files.first.mimeHint, 'application/pdf');
    pieces = [
      Uint8List.fromList([1, 2]),
      Uint8List.fromList([3]),
      Uint8List(0),
    ];
    expect(await batch.files.last.openRead().toList(), [
      [1, 2],
      [3],
    ]);
    expect(calls('read').map((call) => call.arguments), [
      for (var i = 0; i < 3; i++) {'id': 7, 'index': 1},
    ]);
  });

  test(
    'a copy made for the drop goes with the batch, and nothing else',
    () async {
      final folder = Directory('${temp.path}/cw2_incoming_1')..createSync();
      File('${folder.path}/0').writeAsStringSync('copy');
      await told('dropped', {'id': 2, 'x': 0.0, 'y': 0.0});
      await told('files', {
        'id': 2,
        'files': [
          {'name': 'photo.png', 'path': '${folder.path}/0'},
          {'name': 'huge.iso', 'size': maxAttachmentFileBytes + 1},
        ],
        'refused': <String>[],
        'folder': folder.path,
      });
      final batch = await batches.single;
      expect(batch.files.first.name, 'photo.png');
      expect(batch.files.last.byteSize, greaterThan(maxAttachmentFileBytes));
      await batch.release();
      expect(folder.existsSync(), isFalse);

      // Another folder named as if it were ours stays.
      await told('dropped', {'id': 3, 'x': 0.0, 'y': 0.0});
      await told('files', {'id': 3, 'files': <Object>[], 'folder': temp.path});
      await (await batches.last).release();
      expect(temp.existsSync(), isTrue);
    },
  );

  test('files that come for no drop are released at once', () async {
    await told('files', {'id': 9, 'files': <Object>[]});
    await pumpEventQueue();
    expect(calls('release').map((call) => call.arguments), [9]);
  });

  test('a drop nobody takes is released when its files come', () async {
    await listening!.cancel();
    listening = port.drags.listen((_) {});
    await told('dropped', {'id': 4, 'x': 0.0, 'y': 0.0});
    await told('files', {'id': 4, 'files': <Object>[]});
    await pumpEventQueue();
    expect(calls('release').map((call) => call.arguments), [4]);
  });

  testWidgets('files that never come end the wait, and are released late', (
    tester,
  ) async {
    await told('dropped', {'id': 5, 'x': 0.0, 'y': 0.0});
    IncomingBatch? batch;
    unawaited(batches.single.then((value) => batch = value));
    await tester.pump(const Duration(minutes: 3));
    expect(batch?.refused, {IncomingRefusal.unreadable});
    await told('files', {'id': 5, 'files': <Object>[]});
    await tester.pump();
    expect(calls('release').map((call) => call.arguments), [5]);
  });

  group('the runners', () {
    String read(String path) => File(path).readAsStringSync();
    final kotlin = read(
      'android/app/src/main/kotlin/com/verseles/codewalk/'
      'IncomingFilesBridge.kt',
    );
    final linux = read('linux/runner/incoming_files.cc');
    final windows = read('windows/runner/incoming_files.cpp');
    final swift = read('macos/Runner/MainFlutterWindow.swift');

    int at(String source, String text) {
      final index = source.indexOf(text);
      expect(index, isNonNegative, reason: text);
      return index;
    }

    test('speak of the same channel and folder', () {
      for (final source in [kotlin, linux, windows, swift]) {
        expect(source, contains('"$_name"'));
      }
      for (final source in [windows, swift]) {
        expect(source, contains('"${ChannelIncomingFiles.temporaryPrefix}"'));
      }
      expect(
        maxAttachmentFileBytes,
        100 * 1024 * 1024,
        reason: 'kMaxFileBytes in windows/runner/incoming_files.cpp',
      );
    });

    test('Android asks before it reads, and holds it until the release', () {
      final drop = kotlin.substring(at(kotlin, 'private fun drop('));
      expect(
        at(drop, 'requestDragAndDropPermissions'),
        lessThan(at(drop, 'hand(')),
      );
      expect('permission?.release()'.allMatches(kotlin), hasLength(1));
      expect(
        at(kotlin, 'permission?.release()'),
        greaterThan(at(kotlin, 'private fun release(')),
      );
      expect(kotlin, contains('PIECE = 256 * 1024'));
      expect(
        read(
          'android/app/src/main/kotlin/com/verseles/codewalk/MainActivity.kt',
        ),
        allOf(
          contains('IncomingFilesBridge.listen('),
          contains('IncomingFilesBridge.attach('),
          contains('IncomingFilesBridge.detach(this)'),
        ),
      );
    });

    test("Android never opens a path or CodeWalk's own files", () {
      expect(
        kotlin,
        stringContainsInOrder([
          'uri.scheme != ContentResolver.SCHEME_CONTENT) return false',
          "substringAfterLast('@')",
          r'authority == own || authority.startsWith("$own.")) return false',
          'resolveContentProvider(authority, 0)?.packageName != own',
        ]),
      );
      expect(kotlin, contains('!isForeignContent(context, uri)'));
      // Dart hears a name, a size and a type, never where the file is.
      expect(kotlin, isNot(contains('uri.toString()')));
    });

    test('Linux takes no plain text and fetches nothing', () {
      expect(linux, contains('gtk_drag_dest_add_uri_targets'));
      expect(linux, isNot(contains('add_text_targets')));
      expect(linux, isNot(contains('"STRING"')));
      expect(linux, isNot(contains('g_file_new_for_uri')));
    });

    test('Windows asks for each length and lets go before the view', () {
      expect(windows, contains('DragQueryFileW(drop, i, nullptr, 0)'));
      expect('OleInitialize('.allMatches(windows), hasLength(1));
      expect('OleUninitialize('.allMatches(windows), hasLength(1));
      final window = read('windows/runner/flutter_window.cpp');
      expect(
        at(window, 'incoming_files_ = nullptr'),
        lessThan(at(window, 'flutter_controller_ = nullptr')),
      );
    });

    test('macOS ends every access it starts', () {
      expect(
        'startAccessingSecurityScopedResource'.allMatches(swift),
        hasLength(1),
      );
      expect(
        'stopAccessingSecurityScopedResource'.allMatches(swift),
        hasLength(1),
      );
    });
  });
}
