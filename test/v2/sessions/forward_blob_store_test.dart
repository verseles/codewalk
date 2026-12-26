import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/storage/attachment_blob_store_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a restart reaps only abandoned forward pin owners', () async {
    final directory = await Directory.systemTemp.createTemp('g8-forward-pins');
    addTearDown(() => directory.delete(recursive: true));
    final stale = 'a' * 64;
    final kept = 'b' * 64;
    final current = 'c' * 64;
    final live = 'd' * 64;
    final old = DateTime.now()
        .subtract(const Duration(hours: 25))
        .microsecondsSinceEpoch;
    await File('${directory.path}/$stale.bin').writeAsBytes([1]);
    await File('${directory.path}/$kept.bin').writeAsBytes([2]);
    await File('${directory.path}/$live.bin').writeAsBytes([3]);
    await File('${directory.path}/$current.bin').writeAsBytes([4]);
    await File('${directory.path}/pins.json').writeAsString(
      jsonEncode({
        'forward:$old:abandoned': [stale],
        'stage:$old:att_1': [stale],
        'forward:${DateTime.now().microsecondsSinceEpoch}:other': [live],
        'outbox:command': [kept],
      }),
    );
    final store = FileAttachmentBlobStore(
      directory: () async => directory,
      maxBytes: 1,
    );
    await store.pin('forward:current', [current]);
    expect(await store.readBytes(stale), isNull);
    expect(await store.readBytes(kept), [2]);
    expect(await store.readBytes(live), [3]);
  });
}
