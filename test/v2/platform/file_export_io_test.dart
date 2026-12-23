import 'dart:async';
import 'dart:io';

import 'package:codewalk/platform/media/file_export_io.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A copy whose reading breaks after its first bytes, or before any.
final class _BrokenFile extends Fake implements File {
  _BrokenFile(this.path, {this.opens = true, this.midway});
  @override
  final String path;
  final bool opens;
  final void Function()? midway;
  @override
  Directory get parent => File(path).parent;
  @override
  Uri get uri => Uri.file(path);
  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    if (!opens) throw const FileSystemException('unreadable');
    yield [9, 9];
    midway?.call();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    throw const FileSystemException('lost');
  }
}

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
    Future<String?> Function(String name)? pickTarget,
    Future<bool> Function(Uri uri)? launch,
    Future<void> Function(File file, int mode)? setMode,
  }) => NativeFileExport(
    platform: platform,
    base: () async => temp,
    pickTarget: pickTarget,
    launch: launch,
    setMode: setMode,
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
        return target.path;
      },
    );
    final copy = await receive(linux);
    expect(
      await linux.deliver(copy, FileExportAction.save),
      FileExportOutcome.saved,
    );
    expect(offered, 'a.pdf');
    expect(await target.readAsBytes(), [1, 2, 3]);
    expect(target.parent.listSync().whereType<File>(), hasLength(1));
    final dismissed = port('linux', pickTarget: (_) async => null);
    expect(
      await dismissed.deliver(copy, FileExportAction.save),
      FileExportOutcome.cancelled,
    );
    final denied = port(
      'linux',
      pickTarget: (_) async => '${temp.path}/none/a.pdf',
    );
    expect(
      await denied.deliver(copy, FileExportAction.save),
      FileExportOutcome.failed,
    );
  });

  group('a save over an existing file', () {
    late Directory chosen;
    late File target;
    setUp(() {
      chosen = Directory('${temp.path}/chosen')..createSync();
      target = File('${chosen.path}/a.pdf')..writeAsStringSync('original');
      addTearDown(() => Process.runSync('chmod', ['755', chosen.path]));
    });
    NativeFileExport saving({String platform = 'macos'}) =>
        port(platform, pickTarget: (_) async => target.path);

    test('keeps it when the copy fails midway', () async {
      final broken = StagedFile(_BrokenFile('${temp.path}/a.pdf'));
      expect(
        await saving().deliver(broken, FileExportAction.save),
        FileExportOutcome.failed,
      );
      expect(target.readAsStringSync(), 'original');
      expect(chosen.listSync(), hasLength(1));
    });

    test('takes its place once whole, through a link too', () async {
      final link = Link('${temp.path}/link.pdf')..createSync(target.path);
      final linked = port('macos', pickTarget: (_) async => link.path);
      final copy = await receive(linked);
      expect(
        await linked.deliver(copy, FileExportAction.save),
        FileExportOutcome.saved,
      );
      expect(link.existsSync(), isTrue);
      expect(target.readAsBytesSync(), [1, 2, 3]);
      expect(chosen.listSync(), hasLength(1));
    });

    test(
      'writes in place where nothing else may, and deletes nothing',
      () async {
        Process.runSync('chmod', ['555', chosen.path]);
        final port = saving();
        expect(
          await port.deliver(await receive(port), FileExportAction.save),
          FileExportOutcome.saved,
        );
        expect(target.readAsBytesSync(), [1, 2, 3]);
        final broken = StagedFile(_BrokenFile('${temp.path}/a.pdf'));
        expect(
          await port.deliver(broken, FileExportAction.save),
          FileExportOutcome.failed,
        );
        expect(target.existsSync(), isTrue);
        // A copy that cannot be read never empties the chosen file.
        target.writeAsStringSync('original');
        final unreadable = StagedFile(
          _BrokenFile('${temp.path}/a.pdf', opens: false),
        );
        expect(
          await port.deliver(unreadable, FileExportAction.save),
          FileExportOutcome.failed,
        );
        expect(target.readAsStringSync(), 'original');
      },
    );

    test('is refused with its folder, but on macOS', () async {
      Process.runSync('chmod', ['555', chosen.path]);
      for (final platform in ['linux', 'windows']) {
        final port = saving(platform: platform);
        expect(
          await port.deliver(
            await receive(port),
            FileExportAction.save,
            confirmReplace: (_) async => true,
          ),
          FileExportOutcome.failed,
          reason: platform,
        );
        expect(target.readAsStringSync(), 'original');
      }
    });

    int modeOf(FileSystemEntity file) => file.statSync().mode & 0x1FF;

    test('keeps its permissions', () async {
      final port = saving();
      for (final mode in ['600', '700', '400']) {
        Process.runSync('chmod', [mode, target.path]);
        expect(
          await port.deliver(await receive(port), FileExportAction.save),
          FileExportOutcome.saved,
          reason: mode,
        );
        expect(modeOf(target), int.parse(mode, radix: 8));
        expect(target.readAsBytesSync(), [1, 2, 3]);
        Process.runSync('chmod', ['600', target.path]);
        target.writeAsStringSync('original');
      }
    });

    test('grows a private part, noted for the sweep', () async {
      Process.runSync('chmod', ['755', target.path]);
      final folder = Directory('${temp.path}/copy')..createSync();
      int? mode;
      String? path;
      String? noted;
      final broken = StagedFile(
        _BrokenFile(
          '${folder.path}/a.pdf',
          midway: () {
            final part = chosen.listSync().singleWhere(
              (entry) => entry.path != target.path,
            );
            mode = modeOf(part);
            path = part.path;
            noted = File('${folder.path}/ part').readAsStringSync();
          },
        ),
      );
      await saving().deliver(broken, FileExportAction.save);
      expect(mode, 0x180);
      expect(noted, path);
    });

    test('fails untouched when its permissions cannot be set', () async {
      for (final refused in [0x180, 0x1A4]) {
        Process.runSync('chmod', ['644', target.path]);
        final strict = port(
          'macos',
          pickTarget: (_) async => target.path,
          setMode: (file, mode) async {
            if (mode == refused) throw const FileSystemException('refused');
          },
        );
        expect(
          await strict.deliver(await receive(strict), FileExportAction.save),
          FileExportOutcome.failed,
        );
        expect(target.readAsStringSync(), 'original');
        expect(chosen.listSync(), hasLength(1));
      }
    });

    test('is cancelled on Linux when nobody can be asked', () async {
      final linux = saving(platform: 'linux');
      final copy = await receive(linux);
      expect(
        await linux.deliver(copy, FileExportAction.save),
        FileExportOutcome.cancelled,
      );
      expect(
        await linux.deliver(
          copy,
          FileExportAction.save,
          confirmReplace: (_) async => null,
        ),
        FileExportOutcome.cancelled,
      );
      expect(target.readAsStringSync(), 'original');
    });

    test('asks on Linux, whose dialog does not', () async {
      final linux = saving(platform: 'linux');
      final copy = await receive(linux);
      final asked = <String>[];
      expect(
        await linux.deliver(
          copy,
          FileExportAction.save,
          confirmReplace: (name) async {
            asked.add(name);
            expect(target.readAsStringSync(), 'original');
            // The dialog opens again after the first no.
            return asked.length == 2;
          },
        ),
        FileExportOutcome.saved,
      );
      expect(asked, ['a.pdf', 'a.pdf']);
      expect(target.readAsBytesSync(), [1, 2, 3]);
    });
  });

  test('the sweep removes the part of a save the app did not end', () async {
    final theirs = Directory('${temp.path}/theirs')..createSync();
    Directory leftover(String name, String noted) {
      final folder = Directory('${copies.path}/$name')
        ..createSync(recursive: true);
      File('${folder.path}/ part').writeAsStringSync('${theirs.path}/$noted');
      File('${theirs.path}/$noted').writeAsStringSync('x');
      Process.runSync('touch', ['-d', '2 days ago', folder.path]);
      return folder;
    }

    final folders = [
      leftover('copy-1', '.codewalk-0123abcd.part'),
      leftover('copy-2', 'report.pdf'),
      leftover('copy-3', '.codewalk-0123abcd.part.pdf'),
    ];
    await port('linux').sweep();
    expect(folders.where((folder) => folder.existsSync()), isEmpty);
    expect(
      theirs.listSync().map((file) => file.uri.pathSegments.last),
      unorderedEquals(['report.pdf', '.codewalk-0123abcd.part.pdf']),
    );
  });

  test('a link in place of the copies folder is not followed', () async {
    final other = Directory('${temp.path}/other')..createSync();
    final theirs = File('${other.path}/theirs')..writeAsStringSync('x');
    Process.runSync('touch', ['-d', '2 days ago', theirs.path]);
    Link(copies.path).createSync(other.path);
    await port('linux').sweep();
    await expectLater(
      receive(port('linux')),
      throwsA(isA<FileSystemException>()),
    );
    expect(other.listSync().single.path, theirs.path);
  });

  test('Android sweeps what the share sheet copied, and shares less', () async {
    final shared = Directory('${temp.path}/share_plus')..createSync();
    final old = File('${shared.path}/old.pdf')..writeAsStringSync('x');
    final recent = File('${shared.path}/new.pdf')..writeAsStringSync('x');
    Process.runSync('touch', ['-d', '2 days ago', old.path]);
    await port('linux').sweep();
    expect(old.existsSync(), isTrue);
    await port('android').sweep();
    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
    const mib = 1024 * 1024;
    expect(port('android').maxBytesFor(FileExportAction.share), 128 * mib);
    expect(port('android').maxBytesFor(FileExportAction.save), 512 * mib);
    expect(port('macos').maxBytesFor(FileExportAction.share), 2048 * mib);
  });

  test('Linux keeps its copies in the cache of this user', () async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(
      channel,
      (call) async =>
          (Directory('${temp.path}/${call.method}')..createSync()).path,
    );
    final copy =
        await NativeFileExport(
              platform: 'linux',
            ).receive(bytes(), name: 'a.pdf', action: FileExportAction.save)
            as StagedFile;
    expect(copy.file.path, contains('/getApplicationCacheDirectory/'));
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
    // Linux throws when no app takes the type.
    Future<bool> none(Uri _) => throw PlatformException(code: 'Launch Error');
    expect(
      await port(
        'linux',
        launch: none,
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
