import 'dart:js_interop';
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
  }

  final _handlers = <String, JSFunction>{};

  void _listen(String type, void Function(web.DragEvent) handler) {
    final listener = _handlers[type] = handler.toJS;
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

  static Stream<List<int>> _slices(web.File file) async* {
    for (var start = 0; start < file.size; start += _slice) {
      final end = start + _slice < file.size ? start + _slice : file.size;
      final bytes = await file.slice(start, end).arrayBuffer().toDart;
      yield bytes.toDart.asUint8List();
    }
  }
}
