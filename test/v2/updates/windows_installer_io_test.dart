@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:codewalk/platform/releases/windows_installer_io.dart';
import 'package:codewalk/shared/releases/apk_update.dart';
import 'package:codewalk/shared/releases/desktop_update.dart';
import 'package:codewalk/shared/releases/update_selector.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _tag = 'v2.9.0';
const _asset = 'codewalk-windows-x64.zip';

/// What CodeWalk needs, named as Windows PowerShell packs it.
Map<String, String> _bundle() => {
  'codewalk.exe': 'new app',
  'flutter_windows.dll': 'engine',
  r'data\app.so': 'aot',
  r'data\icudtl.dat': 'icu',
  r'updater\codewalk_updater.exe': 'new updater',
};

List<int> _zip(Map<String, String> files, {bool link = false}) {
  final archive = Archive();
  files.forEach((name, text) => archive.add(ArchiveFile.string(name, text)));
  if (link) {
    archive.add(ArchiveFile.string('link', '/etc/passwd')..mode = 0xa1ff);
  }
  final bytes = ZipEncoder().encode(archive);
  if (link) {
    // Only a package made on Unix has links, and says so in its directory.
    for (var i = 0; i < bytes.length - 5; i++) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4b &&
          bytes[i + 2] == 1 &&
          bytes[i + 3] == 2) {
        bytes[i + 5] = 3;
      }
    }
  }
  return bytes;
}

class _Fetcher implements ApkAssetFetcher {
  _Fetcher(this.package);
  final List<int> package;
  bool closed = false;
  String? sums;

  /// Not sendable to another isolate, as the connections of the real one.
  final connection = ReceivePort();

  String get _sha => sha256.convert(package).toString();
  @override
  Future<String> fetchText(Uri uri, {int maxBytes = 256 * 1024}) async =>
      uri.path.endsWith('SHA256SUMS')
      ? sums ?? '$_sha  $_asset\n'
      : jsonEncode({
          'schema': 1,
          'tag': _tag,
          'version': _tag.substring(1),
          'assets': {
            _asset: {
              'sha256': _sha,
              'size': package.length,
              'architecture': 'x64',
            },
          },
        });
  @override
  Future<ApkDownloadResult> download(
    Uri uri,
    String partPath, {
    required void Function(int received, int? total) onProgress,
    required bool Function() isCancelled,
    int? expectedBytes,
    String? expectedSha256,
  }) async {
    await File(partPath).writeAsBytes(package);
    return ApkDownloadResult(bytes: package.length, sha256: _sha);
  }

  @override
  void close() {
    closed = true;
    connection.close();
  }

  @override
  void cancelActive() {}
}

void main() {
  late Directory root;
  late File updater;
  final candidate = updateCandidateFor(_tag, UpdateTarget.windowsX64)!;

  String read(String path) => File('${root.path}/$path').readAsStringSync();
  bool exists(String path) =>
      FileSystemEntity.typeSync('${root.path}/$path') !=
      FileSystemEntityType.notFound;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('codewalk_windows_');
    updater = File('${root.path}/CodeWalk/updater/codewalk_updater.exe');
    await updater.create(recursive: true);
    await File(
      '${root.path}/CodeWalk/.installed-version',
    ).writeAsString('v2.8.0');
  });
  tearDown(() => root.delete(recursive: true));

  /// Stands for the updater, which answers beside itself.
  Future<void> answer(String word) async {
    await updater.writeAsString(
      '#!/bin/sh\necho "\$1 \$2 \$3" > "\$(dirname "\$0")/asked"\n'
      'printf $word > "\$(dirname "\$0")/answer"\n',
    );
    await Process.run('chmod', ['+x', updater.path]);
  }

  WindowsInstallerIo installer({
    _Fetcher? fetcher,
    String? executable,
    bool supported = true,
  }) {
    final made = WindowsInstallerIo(
      fetcher: fetcher ?? _Fetcher(_zip(_bundle())),
      root: root.path,
      executable: executable ?? '${root.path}/CodeWalk/CODEWALK.exe',
      supported: supported,
      answerTimeout: const Duration(seconds: 5),
    );
    addTearDown(made.close);
    return made;
  }

  Future<List<DesktopUpdateStatus>> install(WindowsInstallerIo target) async {
    final told = <DesktopUpdateStatus>[];
    await target.install(
      candidate,
      onProgress: (status, _) => told.add(status),
    );
    return told;
  }

  Matcher fails(DesktopUpdateFailure failure) => throwsA(
    isA<DesktopUpdateException>().having((e) => e.failure, 'why', failure),
  );

  test('only the installation of the script updates itself', () async {
    expect(await installer().available(), isTrue);
    expect(
      await installer(
        executable: '${root.path}/Portable/codewalk.exe',
      ).available(),
      isFalse,
    );
    expect(await installer(supported: false).available(), isFalse);
    // Versions before the updater.
    await updater.delete();
    expect(await installer().available(), isFalse);
    await expectLater(
      install(installer()),
      fails(DesktopUpdateFailure.unavailable),
    );
    expect(exists('CodeWalk.update'), isFalse);
  });

  test('prepares beside the installation and leaves it alone', () async {
    await answer('ready');
    final before = await updater.readAsString();
    final target = installer();
    // Left by an earlier try.
    await File(
      '${root.path}/CodeWalk.update/payload/old.dll',
    ).create(recursive: true);
    expect(await install(target), [
      DesktopUpdateStatus.downloading,
      DesktopUpdateStatus.verifying,
      DesktopUpdateStatus.installing,
    ]);
    expect(read('CodeWalk/.installed-version'), 'v2.8.0');
    expect(await updater.readAsString(), before);
    expect(read('CodeWalk.update/payload/codewalk.exe'), 'new app');
    expect(read('CodeWalk.update/payload/data/app.so'), 'aot');
    expect(read('CodeWalk.update/payload/.installed-version'), _tag);
    expect(read('CodeWalk.update/payload/.installed-channel'), 'stable');
    expect(read('CodeWalk.update/.pending-version'), _tag);
    expect(exists('CodeWalk.update/payload/old.dll'), isFalse);
    expect(exists('CodeWalk.update/$_tag.zip.part'), isFalse);

    expect(await target.restart(), isTrue);
    expect(read('CodeWalk.update/asked').trim(), '--apply $pid $_tag');
  });

  test('stays open when the updater refuses or does not answer', () async {
    final target = installer();
    await answer('busy');
    expect(await target.restart(), isFalse, reason: 'nothing prepared');
    await install(target);
    await expectLater(
      target.restart(),
      fails(DesktopUpdateFailure.otherWindow),
    );
    await answer('refused');
    expect(await target.restart(), isFalse);
    await answer('ready');
    expect(await target.restart(), isTrue);
    // Gone, as an antivirus would.
    await updater.delete();
    expect(await target.restart(), isFalse);
  });

  test('refuses what does not match or would land elsewhere', () async {
    final changed = _Fetcher(_zip(_bundle()))..sums = '${'0' * 64}  $_asset\n';
    final noUpdater = _bundle()..remove(r'updater\codewalk_updater.exe');
    for (final (at, fetcher) in [
      changed,
      _Fetcher(_zip(noUpdater)),
      _Fetcher(_zip({..._bundle(), r'..\escape.dll': 'x'})),
      _Fetcher(_zip({..._bundle(), 'data/../../escape.dll': 'x'})),
      _Fetcher(_zip({..._bundle(), r'C:\escape.dll': 'x'})),
      _Fetcher(_zip({..._bundle(), '/escape.dll': 'x'})),
      _Fetcher(_zip({..._bundle(), 'app.dll:stream': 'x'})),
      _Fetcher(_zip({..._bundle(), 'CODEWALK.EXE': 'x'})),
      _Fetcher(_zip(_bundle(), link: true)),
      _Fetcher(utf8.encode('not a package')),
    ].indexed) {
      final target = installer(fetcher: fetcher);
      await expectLater(
        install(target),
        fails(DesktopUpdateFailure.integrity),
        reason: 'package $at',
      );
      expect(exists('CodeWalk.update/.pending-version'), isFalse);
      expect(exists('escape.dll'), isFalse);
      expect(exists('CodeWalk.update/escape.dll'), isFalse);
      expect(await target.restart(), isFalse);
    }
  });

  test('a package replaced meanwhile is prepared again', () async {
    await answer('ready');
    final target = installer();
    await install(target);
    await File(
      '${root.path}/CodeWalk.update/.pending-version',
    ).writeAsString('v2.9.9');
    await expectLater(target.restart(), fails(DesktopUpdateFailure.notApplied));
    expect(exists('CodeWalk.update/asked'), isFalse);
    await install(target);
    await Directory(
      '${root.path}/CodeWalk.update/payload',
    ).delete(recursive: true);
    await expectLater(target.restart(), fails(DesktopUpdateFailure.notApplied));
    await install(target);
    expect(await target.restart(), isTrue);
  });

  test('tells once what the last restart could not put in place', () async {
    final target = installer();
    expect(await target.takeFailedTag(), isNull);
    final failed = File('${root.path}/CodeWalk.update/failed');
    await failed.create(recursive: true);
    await failed.writeAsString('$_tag\n');
    expect(await target.takeFailedTag(), _tag);
    expect(await target.takeFailedTag(), isNull);
  });
}
