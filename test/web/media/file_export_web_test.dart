@TestOn('browser')
library;

import 'dart:async';

import 'package:codewalk/platform/media/file_export_web.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  test('a page downloads any file, empty or without an extension', () async {
    final port = BrowserFileExport();
    expect(port.actionsFor('a.exe'), {FileExportAction.save});
    final names = <String>[];
    final clicks = web.EventStreamProviders.clickEvent
        .forTarget(web.document)
        .listen((event) {
          final link = event.target! as web.HTMLAnchorElement;
          names.add(link.download);
          expect(link.href, startsWith('blob:'));
          event.preventDefault();
        });
    addTearDown(clicks.cancel);
    for (final (name, chunks) in [
      ('a.bin', const Stream<List<int>>.empty()),
      ('../LICENSE', Stream.value([1, 2, 3])),
    ]) {
      final copy = await port.receive(
        chunks,
        name: name,
        action: FileExportAction.save,
      );
      expect(
        await port.deliver(copy, FileExportAction.save),
        FileExportOutcome.saved,
      );
      await copy.discard();
      expect(
        await port.deliver(copy, FileExportAction.save),
        FileExportOutcome.failed,
      );
    }
    await pumpEventQueue();
    expect(names, ['a.bin', 'LICENSE']);
  });
}
