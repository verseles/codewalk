import 'package:file_picker/file_picker.dart';
import 'package:file_picker_web/file_picker_web.dart';
import 'package:web/web.dart' as web;

import '../../shared/media/attachment_picker.dart';
import 'attachment_picker_stub.dart' as unsupported;

/// The browser's own file dialog. Opening a saved attachment or a map
/// location from the page stays unavailable, as before.
AttachmentPickerPort createAttachmentPickerPort() =>
    const _BrowserAttachmentPicker();

AttachmentFileOpener createAttachmentFileOpener() =>
    unsupported.createAttachmentFileOpener();

MapUriLauncher createMapUriLauncher() => unsupported.createMapUriLauncher();

final class _BrowserAttachmentPicker implements AttachmentPickerPort {
  const _BrowserAttachmentPicker();

  @override
  Future<List<PickedAttachmentFile>> pick(
    AttachmentPickCategory category, {
    required int maxBytes,
  }) async {
    final (type, extensions) = switch (category) {
      AttachmentPickCategory.image => (
        FileType.custom,
        const ['png', 'jpg', 'jpeg', 'gif', 'webp'],
      ),
      AttachmentPickCategory.audio => (
        FileType.custom,
        const ['mp3', 'm4a', 'wav', 'ogg', 'opus', 'flac', 'aac'],
      ),
      AttachmentPickCategory.file => (FileType.any, null),
    };
    final picked = await FilePicker.pickFiles(
      type: type,
      allowedExtensions: extensions,
      // Unread until staged: its size comes from the browser's file handle
      // and its bytes are read from that handle in slices, so a file the
      // composer refuses for its size is never loaded into the page.
      webOptions: const FilePickerWebOptions(
        withData: false,
        withReadStream: true,
      ),
    );
    final files = <PickedAttachmentFile>[];
    for (final file in picked) {
      final size = await file.length();
      // The picker also mints a blob URL per file, which would keep the file
      // alive until the page closes; the read stream does not need it.
      if (file.uri.scheme == 'blob') {
        web.URL.revokeObjectURL(file.uri.toString());
      }
      // Staging reads each file once.
      files.add(
        PickedAttachmentFile(
          name: file.name,
          byteSize: size,
          openRead: file.readAsByteStream,
        ),
      );
    }
    return files;
  }
}
