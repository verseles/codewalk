import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/media/file_export_io.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Directory copies;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('codewalk-export-');
    addTearDown(() => temp.delete(recursive: true));
    copies = Directory('${temp.path}/codewalk_files');
  });

  NativeFileExport port(
    String platform, {
    Future<Uri?> Function(String name)? pickTarget,
    Future<bool> Function(Uri uri)? launch,
  }) => NativeFileExport(
    platform: platform,
    base: () async => temp,
    pickTarget: pickTarget,
    launch: launch,
  );
  Stream<List<int>> bytes() => Stream.fromIterable([
    [1, 2],
    [3],
  ]);
  Future<StagedFile> receive(
    NativeFileExport port, {
    String name = 'a.pdf',
    FileExportAction action = FileExportAction.save,
  }) async =>
      await port.receive(bytes(), name: name, action: action) as StagedFile;

  test('a copy lands in a folder of its own inside the app', () async {
    final totals = <int>[];
    final copy =
        await port('linux').receive(
              bytes(),
              name: '../../out/r\u00e9sum\u00e9.pdf',
              action: FileExportAction.save,
              onReceived: totals.add,
            )
            as StagedFile;
    expect(copy.name, 'r\u00e9sum\u00e9.pdf');
    expect(copy.file.parent.parent.path, copies.path);
    expect(await copy.file.readAsBytes(), [1, 2, 3]);
    expect(totals, [2, 3]);
    final twin = await receive(port('linux'));
    expect(twin.file.path, isNot(copy.file.path));
    await copy.discard();
    await copy.discard();
    expect(copy.file.parent.existsSync(), isFalse);
    expect(twin.file.existsSync(), isTrue);
  });

  test('a copy that fails leaves nothing', () async {
    await expectLater(
      port('linux').receive(
        Stream.multi((out) {
          out
            ..add([1])
            ..addError(StateError('lost'))
            ..closeSync();
        }),
        name: 'a.pdf',
        action: FileExportAction.save,
      ),
      throwsStateError,
    );
    expect(copies.listSync(), isEmpty);
  });

  test('copies of an earlier day go', () async {
    final old = Directory('${copies.path}/copy-old')
      ..createSync(recursive: true);
    File('${old.path}/a.pdf').writeAsStringSync('old');
    Process.runSync('touch', ['-d', '2 days ago', old.path]);
    final recent = await receive(port('linux'));
    expect(old.existsSync(), isFalse);
    await port('linux').sweep();
    expect(recent.file.existsSync(), isTrue);
  });

  test('a desktop save writes where the user chose', () async {
    final target = File('${temp.path}/chosen.pdf');
    String? offered;
    final linux = port(
      'linux',
      pickTarget: (name) async {
        offered = name;
        return target.uri;
      },
    );
    final copy = await receive(linux);
    expect(
      await linux.deliver(copy, FileExportAction.save),
      FileExportOutcome.saved,
    );
    expect(offered, 'a.pdf');
    expect(await target.readAsBytes(), [1, 2, 3]);
    final dismissed = port('linux', pickTarget: (_) async => null);
    expect(
      await dismissed.deliver(copy, FileExportAction.save),
      FileExportOutcome.cancelled,
    );
    final denied = port(
      'linux',
      pickTarget: (_) async => Uri.file('${temp.path}/none/a.pdf'),
    );
    expect(
      await denied.deliver(copy, FileExportAction.save),
      FileExportOutcome.failed,
    );
  });

  test('a desktop opens a document, never a program', () async {
    final opened = <Uri>[];
    final linux = port(
      'linux',
      launch: (uri) async {
        opened.add(uri);
        return true;
      },
    );
    expect(linux.actionsFor('a.pdf'), {
      FileExportAction.save,
      FileExportAction.open,
    });
    expect(linux.actionsFor('a.sh'), {FileExportAction.save});
    expect(port('windows').actionsFor('a.exe'), {
      FileExportAction.save,
      FileExportAction.share,
    });
    expect(
      port('android').actionsFor('a.apk'),
      FileExportAction.values.toSet(),
    );
    final document = await receive(linux, action: FileExportAction.open);
    expect(
      await linux.deliver(document, FileExportAction.open),
      FileExportOutcome.handed,
    );
    expect(opened.single, document.file.uri);
    // Even when asked for all the same, by its final name.
    for (final name in ['a.sh', 'a.pdf\n.desktop', 'evil.bat. ']) {
      final program = await receive(
        linux,
        name: name,
        action: FileExportAction.open,
      );
      expect(
        await linux.deliver(program, FileExportAction.open),
        FileExportOutcome.failed,
        reason: name,
      );
    }
    expect(opened, hasLength(1));
    expect(
      await port(
        'linux',
        launch: (_) async => false,
      ).deliver(document, FileExportAction.open),
      FileExportOutcome.noApp,
    );
  });

  test('Android saves through its bridge', () async {
    const channel = MethodChannel('com.verseles.codewalk/v2-file-save');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final android = port('android');
    final copy = await receive(android, name: 'app.apk');
    MethodCall? asked;
    for (final (answer, outcome) in [
      ('saved', FileExportOutcome.saved),
      ('cancelled', FileExportOutcome.cancelled),
      ('failed', FileExportOutcome.failed),
      (null, FileExportOutcome.failed),
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked = call;
        return answer;
      });
      expect(await android.deliver(copy, FileExportAction.save), outcome);
    }
    expect(asked!.method, 'save');
    expect(asked!.arguments, {'path': copy.file.path, 'name': 'app.apk'});
  });
}
