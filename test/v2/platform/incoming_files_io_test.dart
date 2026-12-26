import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/media/incoming_files_io.dart';
import 'package:codewalk/shared/media/attachment_sniff.dart';
import 'package:codewalk/shared/media/incoming_files.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _name = 'com.verseles.codewalk/v2-incoming-files';
const _codec = StandardMethodCodec();

/// A file of one byte that answers at once.
final class _File extends Fake implements File {
  _File(this.path);
  @override
  final String path;
  @override
  Future<int> length() async => 1;
}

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

  test('a copy is read by its path, and the runner alone deletes it', () async {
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
    });
    final batch = await batches.single;
    expect(batch.files.first.name, 'photo.png');
    expect(batch.files.last.byteSize, greaterThan(maxAttachmentFileBytes));
    await batch.release();
    await pumpEventQueue();
    expect(calls('release').map((call) => call.arguments), [2]);
    expect(folder.existsSync(), isTrue, reason: 'one owner, not two');
  });

  test('a drag that may be of words is told as such', () async {
    await told('over', {'x': 1.0, 'y': 2.0, 'text': true});
    await told('over', {'x': 1.0, 'y': 2.0});
    expect(
      [for (final event in events) (event as IncomingDragOver).mayBeText],
      [true, false],
    );
  });

  testWidgets('a path that never answers loses no other', (tester) async {
    IncomingBatch? batch;
    IOOverrides.runZoned(
      () => unawaited(
        port
            .batchOf({
              'id': 3,
              'files': [
                {'path': '/x/first'},
                {'path': '/gone/stuck'},
                {'path': '/x/last'},
              ],
              'refused': ['folder'],
            })
            .then((value) => batch = value),
      ),
      fseGetType: (path, _) => path.contains('stuck')
          ? Completer<FileSystemEntityType>().future
          : Future.value(FileSystemEntityType.file),
      createFile: _File.new,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(batch, isNull);
    await tester.pump(const Duration(seconds: 20));
    expect(batch?.files.map((file) => file.name), ['first', 'last']);
    expect(batch?.refused, {
      IncomingRefusal.folder,
      IncomingRefusal.unreadable,
    });
  });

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
    expect(calls('release').map((call) => call.arguments), [
      5,
    ], reason: 'what the runner holds goes at the limit');
    await told('files', {'id': 5, 'files': <Object>[]});
    await tester.pump();
    expect(calls('release').map((call) => call.arguments), [5, 5]);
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

    String part(String source, String from, String to) {
      final start = at(source, from);
      final end = source.indexOf(to, start + from.length);
      expect(end, isNonNegative, reason: to);
      return source.substring(start, end);
    }

    int count(String source, Pattern text) => text.allMatches(source).length;

    test('Android lets go in one place, each thing once unused', () {
      final settle = part(kotlin, 'private fun settle(', '\n    }\n');
      expect(
        settle,
        stringContainsInOrder([
          'item.reading || stream == null || !(item.ended || batch.released)',
          'item.stream = null',
          'close(stream)',
          'if (batch.released && batch.working == 0) '
              'batch.permission?.release()',
        ]),
      );
      expect(count(kotlin, 'permission?.release()'), 1);
      expect(count(kotlin, 'close(stream)'), 1);
      expect(
        part(kotlin, 'private fun <T> work(', '\n    }\n'),
        stringContainsInOrder([
          'batch.working++',
          'executor.execute',
          'mainHandler.post',
          'batch.working--',
          'then(outcome)',
          'settle(batch)',
        ]),
      );
      expect(
        part(kotlin, 'private fun release(', '\n    }\n'),
        stringContainsInOrder([
          'batch.released = true',
          'endLooks(batch)',
          'settle(batch)',
        ]),
      );
    });

    test('Android bounds the calls of all drops, and not the closing', () {
      expect(
        part(kotlin, 'private fun <T> work(', '\n    }\n'),
        stringContainsInOrder([
          'if (batch.released) return then(null)',
          'if (calls == CALLS_AT_ONCE) {',
          'waiting.addLast(',
          'calls++',
          'executor.execute',
          'calls--',
          'waiting.removeFirstOrNull()',
        ]),
      );
      expect(
        part(kotlin, 'private fun release(', '\n    }\n'),
        stringContainsInOrder([
          'batch.released = true',
          'waiting.removeAll(mine)',
          'settle(batch)',
        ]),
      );
      expect(kotlin, contains('executor.execute { close(stream) }'));
    });

    test('Android reads a file with one hand at a time', () {
      expect(
        part(kotlin, 'private fun read(', '\n    }\n'),
        stringContainsInOrder([
          'item.reading || item.ended',
          'item.reading = true',
          'work(batch',
          'item.reading = false',
          'item.ended = piece == null || piece.isEmpty()',
        ]),
      );
      expect(
        part(kotlin, 'private fun piece(context', '\n    }\n'),
        stringContainsInOrder([
          'if (batch.released) return null',
          'openInputStream',
          'batch.released) null else piece(stream)',
        ]),
      );
    });

    test('Android asks about few files at once, and stops asking', () {
      final hand = part(kotlin, 'private fun hand(', '\n    }\n');
      expect(
        hand,
        stringContainsInOrder([
          'endLooks(batch)',
          'it?.refusal ?: "unreadable"',
          'if (next == uris.size || batch.looked) return',
          'val signal = CancellationSignal()',
          'batch.looks += signal',
          'work(batch, { look(context, signal, uris[index]) })',
          'batch.looks -= signal',
          'if (--missing == 0) tell.run() else lookAtNext()',
          'postDelayed(tell, DESCRIBED_WITHIN_MS)',
          'repeat(LOOKS_AT_ONCE) { lookAtNext() }',
        ]),
      );
      expect(
        part(kotlin, 'private fun endLooks(', '\n    }\n'),
        allOf(
          contains('removeCallbacks(it)'),
          contains('looks.forEach { it.cancel() }'),
        ),
      );
      expect(
        part(kotlin, 'private fun look(', '\n    }\n'),
        stringContainsInOrder([
          'if (signal.isCanceled) return null',
          'getType(uri)',
          'if (signal.isCanceled) return null',
          'describe(context, signal, uri)',
        ]),
      );
      expect(
        part(kotlin, 'contentResolver.query(', ')?.use'),
        contains('signal,'),
      );
      expect(kotlin, contains('DESCRIBED_WITHIN_MS = 90_000L'));
    });

    test('Android takes words for words', () {
      final drop = part(kotlin, 'private fun drop(', '\n    }\n');
      expect(
        at(drop, 'if (uris.all { it == null }) return false'),
        lessThan(at(drop, 'requestDragAndDropPermissions')),
      );
      expect(kotlin, contains('startsWith("text/")'));
      expect(kotlin, contains('("text" to mayBeText)'));
      // A list of addresses, or no type at all, may well be of files.
      expect(kotlin, contains('types.mimeTypeCount > 0 &&'));
      expect(kotlin, contains('!= ClipDescription.MIMETYPE_TEXT_URILIST'));
    });

    test('Linux is not called once it is gone', () {
      final free = part(linux, 'void incoming_files_free(', '\n}\n');
      expect(
        at(free, 'fl_method_channel_set_method_call_handler'),
        lessThan(at(free, 'g_free(self)')),
      );
    });

    test('Windows asks for each length and lets go before the view', () {
      expect(windows, contains('DragQueryFileW(drop, i, nullptr, 0)'));
      expect(count(windows, 'OleInitialize('), 1);
      expect(count(windows, 'OleUninitialize('), 1);
      final window = read('windows/runner/flutter_window.cpp');
      expect(
        at(window, 'incoming_files_ = nullptr'),
        lessThan(at(window, 'flutter_controller_ = nullptr')),
      );
    });

    test('Windows deletes every folder it makes', () {
      // Made in one place, handed on, and deleted by Release or, for a window
      // closed meanwhile, at once.
      expect(count(windows, ' MakeFolder()'), 2, reason: 'and its one use');
      expect(
        part(
          windows,
          'EncodableMap files = ReadFiles(data, &folder);',
          '\n  }',
        ),
        stringContainsInOrder([
          'if (owner_ == nullptr) {',
          'DeleteFolder(folder);',
          'return S_OK;',
          'owner_->folders_[drop] = folder;',
          'owner_->Tell("files"',
        ]),
      );
      expect(
        part(windows, 'void IncomingFiles::Release(', '\n}\n'),
        stringContainsInOrder(['DeleteFolder(', 'folders_.erase(']),
      );
      expect(
        part(windows, 'IncomingFiles::~IncomingFiles()', '\n}\n'),
        contains('while (!folders_.empty()) {\n    Release('),
      );
      expect(windows, isNot(contains('EncodableValue("folder")')));
    });

    test('Windows trusts neither a size nor a kind of memory', () {
      expect(windows, isNot(contains('std::max(declared')));
      expect(
        part(windows, 'bool GetBlock(', '\n}\n'),
        stringContainsInOrder([
          'medium->tymed != TYMED_HGLOBAL || medium->hGlobal == nullptr',
          'ReleaseStgMedium(medium)',
          'return false',
        ]),
      );
      expect(count(windows, 'GetBlock(data, '), 2);
    });

    test('Windows asks for a stream, and for a block only if small', () {
      expect(
        part(windows, 'Copied CopyContents(', '\n}\n'),
        stringContainsInOrder([
          'Format(ContentsFormat(), index, TYMED_ISTREAM)',
          'format.tymed = TYMED_HGLOBAL',
          'declared == 0 || declared > kMaxBlockBytes ||',
          'FAILED(data->GetData(&format, &medium))',
        ]),
      );
      expect(windows, isNot(contains('TYMED_ISTREAM | TYMED_HGLOBAL')));
    });

    test('Windows counts only the copies it made', () {
      final read = part(windows, 'std::wstring ReadDescribed(', '\n}\n');
      expect(count(read, 'copies++'), 1);
      expect(
        read,
        stringContainsInOrder([
          'if (i == kMaxLooked) {\n      AddRefusal(refused, "unreadable")',
          'if (result == Copied::kDone) {\n      copies++;',
          'result == Copied::kEmpty ? 0 : kMaxFileBytes + 1',
        ]),
      );
    });

    test("Windows takes a browser's picture, not its link", () {
      expect(
        part(windows, 'bool HasFiles(', '\n}\n'),
        stringContainsInOrder(['CF_HDROP', 'OffersLink', 'IsShortcut']),
      );
      expect(
        windows,
        stringContainsInOrder([
          'if (from_link && IsShortcut(name)) {',
          'AddRefusal(refused, "notAFile")',
        ]),
      );
    });

    test('macOS lets go in one place, on every way out', () {
      final letGo = part(swift, 'static func letGo(', '\n  }\n');
      for (final (text, times) in [
        ('stopAccessingSecurityScopedResource()', 1),
        ('removeItem(at: folder)', 1),
        (r'removeItem(atPath: $0)', 1),
      ]) {
        expect(count(swift, text), times, reason: text);
        expect(letGo, contains(text));
      }
      expect(count(swift, 'startAccessingSecurityScopedResource'), 1);
      expect(letGo, contains('whole || !batch.writing'));
      expect(
        part(swift, 'private func close() {', '\n  }\n'),
        stringContainsInOrder([
          'setMethodCallHandler(nil)',
          'cancelAllOperations()',
          'letGo(batch, whole: true)',
          'removeAll()',
        ]),
      );
      expect(swift, contains('NSApplication.willTerminateNotification'));
      expect(part(swift, 'deinit {', '\n  }\n'), contains('close()'));
      expect(
        part(swift, 'static func written(', '\n  }\n'),
        stringContainsInOrder([
          'writer.answers += 1',
          'else if batch.told',
          'removeItem(at: url)',
          'if batch.released { letGo(batch) }',
        ]),
      );
    });

    test('macOS remembers a drop until its folder is gone', () {
      expect(count(swift, 'batches[id] = nil'), 1);
      expect(swift, isNot(contains('removeValue(')));
      expect(
        swift,
        contains(
          'if batch.released && batch.folder == nil { batches[id] = nil }',
        ),
      );
    });

    test('macOS waits for each app on its own, to one fixed limit', () {
      final receive = part(swift, 'private func receive(', '\n  }\n');
      expect(count(swift, 'Timer.scheduledTimer('), 1);
      expect(
        receive,
        stringContainsInOrder([
          'if !batch.writing { self?.finish(id, batch) }',
          'self?.forget(id, batch)',
          'Timer.scheduledTimer(',
          'IncomingFilesView.writtenWithin',
        ]),
      );
      expect(swift, contains('writtenWithin: TimeInterval = 90'));
      expect(
        part(swift, 'var missing: Int {', '\n    }\n'),
        stringContainsInOrder([
          'receiver.fileNames.count',
          'if names == 0 && failed { return 0 }',
          'answers',
        ]),
      );
    });

    test('macOS takes files and promises of one drop', () {
      expect(
        part(swift, 'private func read(', '\n  }\n'),
        stringContainsInOrder([
          'if !urls.isEmpty && promising.count == receivers.count {',
          'availableType(from: [.fileURL]) == nil',
          'batch.failed = receivers.count < onlyPromised.count',
          'receive(receivers, id: id, batch)',
        ]),
      );
    });

    test('macOS puts nothing over Flutter', () {
      expect(swift, contains('view.addSubview(controller.view)'));
      expect(swift, isNot(contains('controller.view.addSubview')));
      expect(swift, contains('self.initialFirstResponder = shown.subviews'));
    });
  });
}
