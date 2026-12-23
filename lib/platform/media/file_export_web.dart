import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:web/web.dart' as web;

import '../../shared/media/file_export.dart';

FileExportPort? createFileExportPort() => BrowserFileExport();

final class _BrowserFile implements ReceivedFile {
  _BrowserFile(this.blob, this.name);
  web.Blob? blob;
  final String name;

  @override
  Future<void> discard() async => blob = null;
}

/// Copies to the page's memory, then the browser's own download.
final class BrowserFileExport implements FileExportPort {
  @override
  int maxBytesFor(FileExportAction action) => 64 * 1024 * 1024;

  @override
  Set<FileExportAction> actionsFor(String name) => const {
    FileExportAction.save,
  };

  @override
  Future<bool> onMobileNetwork() async => false;

  @override
  Future<void> sweep() async {}

  @override
  Future<ReceivedFile> receive(
    Stream<List<int>> chunks, {
    required String name,
    required FileExportAction action,
    void Function(int total)? onReceived,
  }) async {
    final parts = <JSAny>[];
    var total = 0;
    await for (final chunk in chunks) {
      parts.add(Uint8List.fromList(chunk).toJS);
      onReceived?.call(total += chunk.length);
    }
    return _BrowserFile(
      web.Blob(
        parts.toJS,
        // No type of its own, so the browser saves it and never shows it.
        web.BlobPropertyBag(type: 'application/octet-stream'),
      ),
      exportFileName(name),
    );
  }

  @override
  Future<FileExportOutcome> deliver(
    ReceivedFile file,
    FileExportAction action, {
    Rect? origin,
    Future<bool?> Function(String name)? confirmReplace,
  }) async {
    final blob = (file as _BrowserFile).blob;
    if (blob == null || action != FileExportAction.save) {
      return FileExportOutcome.failed;
    }
    final url = web.URL.createObjectURL(blob);
    final link = web.HTMLAnchorElement()
      ..href = url
      ..download = file.name;
    web.document.body!.append(link);
    link
      ..click()
      ..remove();
    // The browser reads the page's copy after the click returns.
    Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
    return FileExportOutcome.saved;
  }
}
