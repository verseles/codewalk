@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:codewalk/platform/media/incoming_files_web.dart';
import 'package:codewalk/shared/media/incoming_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

@JS('Uint8Array')
extension type _Bytes._(JSObject _) implements JSObject {
  external factory _Bytes(int length);
}

void main() {
  late BrowserIncomingFiles port;
  late List<IncomingDragEvent> events;
  late List<IncomingBatch> batches;
  var accepts = false;

  setUp(() {
    port = BrowserIncomingFiles();
    events = [];
    batches = [];
    accepts = false;
    port.drags.listen((event) async {
      events.add(event);
      if (event is IncomingDragOver) port.accept('composer', accepts);
      if (event is IncomingDropped) batches.add(await event.take()!);
    });
  });
  tearDown(() => port.dispose());

  /// What [clipboard] gives. Let go after the test: a picture is held until
  /// then, and the next one refused.
  Future<IncomingBatch> open(IncomingClipboard clipboard) async {
    final batch = await clipboard.open();
    addTearDown(batch.release);
    return batch;
  }

  web.DataTransfer files([List<web.File> files = const []]) {
    final data = web.DataTransfer();
    for (final file in files) {
      data.items.add(file);
    }
    return data;
  }

  web.File file(String name, List<int> size) => web.File(
    [for (final length in size) _Bytes(length)].toJS,
    name,
    web.FilePropertyBag(type: 'text/plain'),
  );

  /// Fires [type] on the page; whether the browser may still act on it.
  bool fire(String type, web.DataTransfer data, {Offset at = Offset.zero}) =>
      web.document.body!.dispatchEvent(
        web.DragEvent(
          type,
          web.DragEventInit(
            bubbles: true,
            cancelable: true,
            dataTransfer: data,
            clientX: at.dx.toInt(),
            clientY: at.dy.toInt(),
          ),
        ),
      );

  test('a file never makes the browser leave the app', () async {
    final data = files([
      file('a.txt', [3]),
    ]);
    // Nobody takes it, and the browser is still told not to open it.
    expect(fire('dragenter', data), isFalse);
    expect(fire('dragover', data), isFalse);
    expect(fire('drop', data), isFalse);
    await pumpEventQueue();
    expect(batches, isEmpty);
    expect(events.last, isA<IncomingDragLeft>());
  });

  test('a drag of text stays the browser\'s', () {
    final data = web.DataTransfer()..setData('text/plain', 'words');
    for (final type in ['dragenter', 'dragover', 'drop']) {
      expect(fire(type, data), isTrue, reason: type);
    }
    expect(events, isEmpty);
  });

  test(
    'files dropped where they are taken keep name, size and bytes',
    () async {
      accepts = true;
      final data = files([
        file('a.txt', [3]),
        // Longer than one slice.
        file('b.bin', [1024 * 1024, 5]),
      ]);
      fire('dragover', data, at: const Offset(30, 40));
      expect((events.last as IncomingDragOver).position, const Offset(30, 40));
      expect(port.accepted, isTrue);
      expect(fire('drop', data), isFalse);
      await pumpEventQueue();
      final batch = batches.single;
      expect(batch.refused, isEmpty);
      expect([for (final file in batch.files) file.name], ['a.txt', 'b.bin']);
      expect(batch.files.last.byteSize, 1024 * 1024 + 5);
      final pieces = await batch.files.last.openRead().toList();
      expect([for (final piece in pieces) piece.length], [1024 * 1024, 5]);
    },
  );

  test('a drop without a readable file is refused, not lost', () {
    final batch = BrowserIncomingFiles.batchOf(web.DataTransfer());
    expect(batch.files, isEmpty);
    expect(batch.refused, {IncomingRefusal.notAFile});
  });

  test('files leave only when they leave the page', () {
    final data = files([
      file('a.txt', [1]),
    ]);
    fire('dragover', data);
    web.document.body!.dispatchEvent(
      web.DragEvent(
        'dragleave',
        web.DragEventInit(
          bubbles: true,
          dataTransfer: data,
          relatedTarget: web.document.documentElement,
        ),
      ),
    );
    expect(events.last, isA<IncomingDragOver>());
    fire('dragleave', data);
    expect(events.last, isA<IncomingDragLeft>());
  });

  bool paste(web.DataTransfer data) => web.document.body!.dispatchEvent(
    web.ClipboardEvent(
      'paste',
      web.ClipboardEventInit(
        bubbles: true,
        cancelable: true,
        clipboardData: data,
      ),
    ),
  );

  test('a paste goes on in the browser unless its files are taken', () async {
    final pastes = <IncomingPaste>[];
    var take = false;
    port.pastes.listen((paste) {
      pastes.add(paste);
      paste.taken = take;
    });
    expect(paste(web.DataTransfer()..setData('text/plain', 'words')), isTrue);
    expect(pastes, isEmpty, reason: 'text alone is not told');

    final data = files([
      file('a.txt', [3]),
    ])..setData('text/plain', 'a.txt');
    expect(paste(data), isTrue);
    final clipboard = pastes.single.clipboard;
    expect(clipboard.text, 'a.txt');
    expect(clipboard.names, ['a.txt']);
    expect((clipboard.files, clipboard.image), (true, false));

    take = true;
    expect(paste(data), isFalse);
    final batch = await open(pastes.last.clipboard);
    expect(batch.files.single.name, 'a.txt');
  });

  test('a file keeps its name, also the one browsers give a picture', () async {
    final picture = web.File(
      [_Bytes(4)].toJS,
      'image.png',
      web.FilePropertyBag(type: 'image/png'),
    );
    final clipboard = BrowserIncomingFiles.clipboardOf(files([picture]))!;
    expect(clipboard.image, isTrue);
    expect((await open(clipboard)).files.single.name, 'image.png');
  });

  test('the menu finds a copied picture, and the text beside it', () async {
    web.Blob blob(String type, JSAny part) =>
        web.Blob([part].toJS, web.BlobPropertyBag(type: type));
    final item = web.ClipboardItem(
      {
            'text/plain': blob('text/plain', 'words'.toJS),
            'image/png': blob('image/png', _Bytes(4)),
          }.jsify()!
          as JSObject,
    );
    final found = await BrowserIncomingFiles.clipboardOfItems([item]);
    expect((found.text, found.image, found.files), ('words', true, false));
    final batch = await open(found);
    expect(batch.refused, isEmpty);
    final file = batch.files.single;
    expect((file.name, file.byteSize), ('', 4));
    expect(await file.openRead().single, hasLength(4));
  });

  test('the menu takes every picture, in order, each at its best', () async {
    final asked = <String>[];
    web.ClipboardItem item(String name, List<String> types) =>
        _Fake.copied(
              types: [for (final type in types) type.toJS].toJS,
              getType: ((JSString type) {
                asked.add('$name ${type.toDart}');
                if (name == 'gone') throw StateError('gone');
                return Future<JSAny?>.value(
                  web.Blob(
                    [_Bytes(4)].toJS,
                    web.BlobPropertyBag(type: type.toDart),
                  ),
                ).toJS;
              }).toJS,
            )
            as web.ClipboardItem;
    final found = await BrowserIncomingFiles.clipboardOfItems([
      item('a', ['image/svg+xml', 'image/webp', 'image/png']),
      item('gone', ['image/png']),
      item('b', ['image/tiff', 'image/gif', 'image/jpeg']),
      item('c', ['image/avif']),
    ]);
    expect(found.image, isTrue);
    expect(asked, isEmpty, reason: 'nothing is read before it is wanted');
    final batch = await open(found);
    expect(
      [for (final file in batch.files) file.mimeHint],
      ['image/png', 'image/jpeg', 'image/avif'],
    );
    expect(batch.refused, {IncomingRefusal.unreadable});
  });

  test('a folder is told apart from the files beside it', () {
    final folder = _entry(isDirectory: true);
    final batch = BrowserIncomingFiles.batchOf(
      _transfer([
        _item(folder, null),
        _item(_entry(isDirectory: false), file('a.txt', [1])),
      ]),
    );
    expect(batch.refused, {IncomingRefusal.folder});
    expect(batch.files.single.name, 'a.txt');
  });
}

// A script cannot make a DataTransfer that holds a folder, so these stand in.
extension type _Fake._(JSObject _) implements JSObject {
  external factory _Fake.entry({bool isDirectory});
  external factory _Fake.item({
    String kind,
    JSFunction webkitGetAsEntry,
    JSFunction getAsFile,
  });
  external factory _Fake.copied({JSArray<JSString> types, JSFunction getType});
  external factory _Fake.transfer({JSArray<JSObject> items});
}

JSObject _entry({required bool isDirectory}) =>
    _Fake.entry(isDirectory: isDirectory);

JSObject _item(JSObject entry, web.File? file) => _Fake.item(
  kind: 'file',
  webkitGetAsEntry: (() => entry).toJS,
  getAsFile: (() => file).toJS,
);

web.DataTransfer _transfer(List<JSObject> items) =>
    _Fake.transfer(items: items.toJS) as web.DataTransfer;
