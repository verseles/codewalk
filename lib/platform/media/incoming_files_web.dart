import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui';

import 'package:web/web.dart' as web;

import '../../shared/media/attachment_picker.dart';
import '../../shared/media/incoming_files.dart';

IncomingFilesPort? createIncomingFilesPort() => BrowserIncomingFiles();

/// Files dragged over the page. The browser would open one that is dropped
/// anywhere, and so leave the app, unless the page answers every such drag;
/// one of text or a link stays the browser's.
final class BrowserIncomingFiles extends IncomingFilesBase {
  BrowserIncomingFiles() {
    _listen('dragenter', _over);
    _listen('dragover', _over);
    _listen('dragleave', _leave);
    _listen('drop', _drop);
    _listen('paste', _paste);
  }

  final _handlers = <String, JSFunction>{};

  void _listen<E extends web.Event>(String type, void Function(E) handler) {
    final listener = _handlers[type] = ((web.Event event) => handler(
      event as E,
    )).toJS;
    web.window.addEventListener(type, listener, true.toJS);
  }

  /// For tests; the app's own lives as long as the page.
  void dispose() {
    _handlers.forEach(
      (type, handler) =>
          web.window.removeEventListener(type, handler, true.toJS),
    );
  }

  static bool _hasFiles(web.DragEvent event) =>
      event.dataTransfer?.types.toDart.any((type) => type.toDart == 'Files') ??
      false;

  static Offset _position(web.DragEvent event) =>
      Offset(event.clientX.toDouble(), event.clientY.toDouble());

  void _over(web.DragEvent event) {
    if (!_hasFiles(event)) return;
    event.preventDefault();
    tell(IncomingDragOver(_position(event)));
    event.dataTransfer!.dropEffect = accepted ? 'copy' : 'none';
  }

  void _leave(web.DragEvent event) {
    // Between two elements of the page, the one entered is named.
    if (_hasFiles(event) && event.relatedTarget == null) {
      tell(const IncomingDragLeft());
    }
  }

  void _drop(web.DragEvent event) {
    if (!_hasFiles(event)) return;
    event.preventDefault();
    if (!accepted) return tell(const IncomingDragLeft());
    // Its items can be read only during the event.
    final batch = batchOf(event.dataTransfer!);
    tell(IncomingDropped(_position(event), Future.value(batch)));
  }

  /// The browser goes on with a paste nobody takes, so text stays its own.
  void _paste(web.ClipboardEvent event) {
    final data = event.clipboardData;
    if (data == null) return;
    final clipboard = clipboardOf(data);
    if (clipboard == null) return;
    final paste = IncomingPaste(clipboard);
    tellPaste(paste);
    if (!paste.taken) return;
    event
      ..preventDefault()
      ..stopImmediatePropagation();
  }

  /// The browser may ask the user first.
  @override
  Duration get clipboardWithin => const Duration(seconds: 30);

  /// For the menu, whose paste is no event of the browser's: a copied picture,
  /// and the text beside it. Pages cannot read copied files this way. Asked for
  /// before anything is awaited, since browsers allow it only in the gesture.
  @override
  Future<IncomingClipboard?> readClipboard() async {
    final clipboard = web.window.navigator.getProperty<JSObject?>(
      'clipboard'.toJS,
    );
    // Missing on an insecure page, or in an older browser.
    if (clipboard == null || !clipboard.has('read')) return null;
    return clipboardOfItems(
      (await (clipboard as web.Clipboard).read().toDart).toDart,
    );
  }

  /// The kinds of picture a message shows, the best first.
  static const _pictures = [
    'image/png',
    'image/jpeg',
    'image/gif',
    'image/webp',
  ];

  static Future<IncomingClipboard> clipboardOfItems(
    List<web.ClipboardItem> items,
  ) async {
    final pictures = <(web.ClipboardItem, String)>[];
    final text = <String>[];
    for (final item in items) {
      final types = [for (final type in item.types.toDart) type.toDart];
      if (types.contains('text/plain')) {
        final words = await item.getType('text/plain').toDart;
        text.add((await words.text().toDart).toDart);
      }
      final kind =
          _pictures.where(types.contains).firstOrNull ??
          types.where((type) => type.startsWith('image/')).firstOrNull;
      if (kind != null) pictures.add((item, kind));
    }
    return IncomingClipboard(
      text: text.join('\n'),
      image: pictures.isNotEmpty,
      open: () async {
        final files = <PickedAttachmentFile>[];
        final refused = <IncomingRefusal>{};
        for (final (item, kind) in pictures) {
          try {
            final picture = await item.getType(kind).toDart;
            files.add(
              PickedAttachmentFile(
                name: '',
                byteSize: picture.size,
                mimeHint: picture.type,
                openRead: () => _slices(picture),
              ),
            );
          } on Object {
            refused.add(IncomingRefusal.unreadable);
          }
        }
        return IncomingBatch(files: files, refused: refused);
      },
    );
  }

  /// What [data] holds besides text, or null for text alone.
  static IncomingClipboard? clipboardOf(web.DataTransfer data) {
    final names = <String>[];
    var pictures = 0;
    for (var i = 0; i < data.items.length; i++) {
      final item = data.items[i];
      if (item.kind != 'file') continue;
      if (item.type.startsWith('image/')) pictures++;
      names.add(item.webkitGetAsEntry()?.name ?? item.getAsFile()?.name ?? '');
    }
    if (names.isEmpty) return null;
    // Its items can be read only during the event.
    final batch = batchOf(data);
    return IncomingClipboard(
      text: data.getData('text/plain'),
      names: names,
      files: true,
      image: pictures == names.length,
      open: () => Future.value(batch),
    );
  }

  /// The files of [data], whose handles outlive the event.
  static IncomingBatch batchOf(web.DataTransfer data) {
    final files = <PickedAttachmentFile>[];
    final refused = <IncomingRefusal>{};
    for (var i = 0; i < data.items.length; i++) {
      final item = data.items[i];
      if (item.kind != 'file') continue;
      if (item.webkitGetAsEntry()?.isDirectory ?? false) {
        refused.add(IncomingRefusal.folder);
        continue;
      }
      final file = item.getAsFile();
      if (file == null) {
        refused.add(IncomingRefusal.unreadable);
        continue;
      }
      files.add(
        PickedAttachmentFile(
          name: file.name,
          byteSize: file.size,
          mimeHint: file.type,
          openRead: () => _slices(file),
        ),
      );
    }
    if (files.isEmpty && refused.isEmpty) {
      refused.add(IncomingRefusal.notAFile);
    }
    return IncomingBatch(files: files, refused: refused);
  }

  static const _slice = 1024 * 1024;

  static Stream<List<int>> _slices(web.Blob file) async* {
    for (var start = 0; start < file.size; start += _slice) {
      final end = start + _slice < file.size ? start + _slice : file.size;
      final bytes = await file.slice(start, end).arrayBuffer().toDart;
      yield bytes.toDart.asUint8List();
    }
  }
}
