@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/endpoints/local_opencode_io.dart';
import 'package:codewalk/platform/endpoints/opencode_installer_io.dart';
import 'package:codewalk/shared/releases/apk_update.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _asset = 'opencode-linux-x64.tar.gz';

/// The files OpenCode publishes, as the test wants them.
final class _Vendor implements ApkAssetFetcher {
  _Vendor(this.rig);
  final _Rig rig;
  final asked = <Uri>[];
  int closed = 0;

  @override
  Future<String> fetchText(Uri uri, {int maxBytes = 0}) async {
    asked.add(uri);
    await rig.onRelease?.call();
    return rig.release;
  }

  @override
  Future<ApkDownloadResult> download(
    Uri uri,
    String partPath, {
    required void Function(int received, int? total) onProgress,
    required bool Function() isCancelled,
    int? expectedBytes,
    String? expectedSha256,
  }) async {
    asked.add(uri);
    await rig.onDownload?.call(partPath);
    if (isCancelled()) {
      throw const ApkDownloadException(ApkUpdateFailure.cancelled);
    }
    final bytes = rig.served ?? rig.archive;
    await File(partPath).writeAsBytes(bytes);
    onProgress(bytes.length, expectedBytes);
    return ApkDownloadResult(
      bytes: bytes.length,
      sha256: sha256.convert(bytes).toString(),
    );
  }

  @override
  void cancelActive() => rig.onCancel?.call();
  @override
  void close() => closed++;
}

/// A computer that never had OpenCode.
final class _Rig {
  _Rig() {
    pack({'opencode': script('2.7.0')});
  }

  final home = Directory(
    Directory.systemTemp.createTempSync('cw-inst-').resolveSymbolicLinksSync(),
  );
  String path = '/usr/bin:/bin';
  String? dataHome;
  late List<int> archive;
  List<int>? served;
  String? body;
  Future<void> Function()? onRelease;
  Future<void> Function(String partPath)? onDownload;
  void Function()? onCancel;
  late final vendor = _Vendor(this);

  /// It makes folders in its home, as the real one, and its trial run refuses
  /// to be given the user's variables.
  static String script(String version) =>
      '#!/bin/sh\nmkdir -p "\$HOME/.local/share/opencode"\n'
      '[ -z "\$SECRET" ] || [ ! -e ../download ] || exit 9\necho "opencode v$version"\n';

  void pack(Map<String, String> files, {List<String> extra = const []}) {
    final work = Directory.systemTemp.createTempSync('cw-pack-');
    for (final MapEntry(:key, :value) in files.entries) {
      File('${work.path}/$key').writeAsStringSync(value);
    }
    final result = Process.runSync('tar', [
      '-czf',
      '${work.path}.tgz',
      '-C',
      work.path,
      ...extra,
      ...files.keys,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    archive = File('${work.path}.tgz').readAsBytesSync();
    File('${work.path}.tgz').deleteSync();
    work.deleteSync(recursive: true);
  }

  String get release => body ?? releaseOf();

  String releaseOf({String version = '2.7.0', String? url, String? digest}) =>
      jsonEncode({
        'channel': 'latest',
        'name': 'cli',
        'distribution': 'opencode',
        'version': version,
        'metadata': {
          'files': {
            _asset: {
              'url': url ?? 'https://opencode.ai/files/bin/$version/$_asset',
              'sha256': digest ?? sha256.convert(archive).toString(),
              'size': archive.length,
            },
          },
        },
      });

  Future<LocalHostConnection> open({bool refresh = false}) async =>
      LocalHostConnection(
        LocalEnvironment(
          login: {
            'HOME': home.path,
            'PATH': path,
            'SECRET': 'token',
            'XDG_DATA_HOME': ?dataHome,
          },
          stateHome: '${home.path}/.local/state',
        ),
      );

  late final service = LocalOpenCode(open: open);
  OpenCodeInstaller installer() => OpenCodeInstaller(
    open: open,
    service: service,
    fetcher: () => vendor,
    asset: _asset,
  );

  String get program => '${home.path}/.opencode/bin/opencode';
  bool get left => Directory('${home.path}/.opencode').existsSync();

  void put(String name, String text) => File('${home.path}/$name')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);
}

Matcher _fails(HarnessInstallFailure failure) => throwsA(
  isA<HarnessInstallException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());
  tearDown(() => rig.home.deleteSync(recursive: true));

  Future<HarnessInstalled> install(
    OpenCodeInstaller installer,
    HarnessInstallPlan plan, {
    bool Function()? cancelled,
    void Function(double?)? progress,
  }) => installer.install(
    plan,
    onProgress: progress ?? (_) {},
    isCancelled: cancelled ?? () => false,
  );

  test('it puts the published program in place and starts nothing', () async {
    final installer = rig.installer();
    final plan = await installer.plan('opencode');
    expect(rig.left, isFalse, reason: 'a plan changes nothing');
    expect(
      (plan.version, plan.destination, plan.bytes, '${plan.source}'),
      (
        '2.7.0',
        rig.program,
        rig.archive.length,
        'https://opencode.ai/files/bin/2.7.0/$_asset',
      ),
    );

    final progress = <double?>[];
    final done = await install(installer, plan, progress: progress.add);

    expect(File(rig.program).readAsStringSync(), _Rig.script('2.7.0'));
    expect(File(rig.program).statSync().modeString(), 'rwxr-xr-x');
    expect(
      Directory('${rig.home.path}/.opencode/bin').listSync(),
      hasLength(1),
      reason: 'nothing of the download stays',
    );
    // Its trial run had a home of its own.
    expect(
      Directory('${rig.home.path}/.local/share/opencode').existsSync(),
      isFalse,
    );
    expect(progress, [0, 1, null]);
    expect(done.pathCommand, r'export PATH="$HOME/.opencode/bin:$PATH"');
    expect(rig.vendor.asked, [OpenCodeInstaller.release, plan.source]);
    expect(rig.vendor.closed, 2);
    expect(
      (await rig.service.checkInstallation()).status,
      EndpointStatus.compatible,
    );
  });

  test('no line to add when the terminal already finds it', () async {
    rig.path = '${rig.home.path}/.opencode/bin:/usr/bin:/bin';
    final installer = rig.installer();
    final done = await install(installer, await installer.plan('opencode'));
    expect(done.pathCommand, isNull);
  });

  test('a plan is good once, and only the latest', () async {
    final installer = rig.installer();
    final old = await installer.plan('opencode');
    final plan = await installer.plan('opencode');
    await expectLater(
      install(installer, old),
      _fails(HarnessInstallFailure.notFresh),
    );
    await install(installer, plan);
    await expectLater(
      install(installer, plan),
      _fails(HarnessInstallFailure.notFresh),
    );
  });

  for (final (name, prepare) in <(String, void Function(_Rig))>[
    ('a program', (rig) => rig.put('.opencode/bin/opencode', 'mine')),
    (
      'a dangling link',
      (rig) {
        Directory('${rig.home.path}/.opencode/bin').createSync(recursive: true);
        Link(rig.program).createSync('/nowhere');
      },
    ),
    (
      'a linked folder',
      (rig) =>
          Link('${rig.home.path}/.opencode')
              .createSync(Directory.systemTemp.path),
    ),
    ('earlier data', (rig) => rig.put('.local/share/opencode/auth.json', '{}')),
  ]) {
    test('$name is not a computer without OpenCode', () async {
      prepare(rig);
      await expectLater(
        rig.installer().plan('opencode'),
        _fails(HarnessInstallFailure.notFresh),
      );
    });
  }

  test('a service that may be alive is not one either', () async {
    final service = await Process.start('/bin/sh', [
      '-c',
      'sleep 30; exit',
      'opencode',
    ]);
    addTearDown(service.kill);
    rig.put('.local/state/opencode/service.json', '{"pid": ${service.pid}}');
    await expectLater(
      rig.installer().plan('opencode'),
      _fails(HarnessInstallFailure.notFresh),
    );
  });

  test('a program that appears meanwhile stays as it is', () async {
    final installer = rig.installer();
    final plan = await installer.plan('opencode');
    rig.onDownload = (_) async => rig.put('.opencode/bin/opencode', 'mine');
    await expectLater(
      install(installer, plan),
      _fails(HarnessInstallFailure.notFresh),
    );
    expect(File(rig.program).readAsStringSync(), 'mine');
    expect(
      Directory('${rig.home.path}/.opencode/bin').listSync(),
      hasLength(1),
    );
  });

  test('two installations at once are one', () async {
    final first = rig.installer();
    final second = rig.installer();
    final plans = (await first.plan('opencode'), await second.plan('opencode'));
    final started = Completer<void>();
    final go = Completer<void>();
    rig.onDownload = (_) {
      started.complete();
      return go.future;
    };
    final running = install(first, plans.$1);
    await started.future;
    await expectLater(
      install(second, plans.$2),
      _fails(HarnessInstallFailure.notFresh),
    );
    go.complete();
    await running;
    expect(File(rig.program).existsSync(), isTrue);
  });

  test('an older plan that comes late does not void the newer', () async {
    final installer = rig.installer();
    final slow = Completer<void>();
    final reached = Completer<void>();
    rig.onRelease = () {
      reached.complete();
      return slow.future;
    };
    final old = expectLater(
      installer.plan('opencode'),
      _fails(HarnessInstallFailure.cancelled),
    );
    await reached.future;
    rig.onRelease = null;
    final plan = await installer.plan('opencode');
    slow.complete();
    await old;
    await install(installer, plan);
    expect(File(rig.program).existsSync(), isTrue);
  });

  test('giving up ends a download that went quiet', () async {
    final installer = rig.installer();
    final plan = await installer.plan('opencode');
    final quiet = Completer<void>();
    var cancelled = false;
    rig.onDownload = (_) {
      cancelled = true;
      return quiet.future;
    };
    rig.onCancel = () {
      if (!quiet.isCompleted) {
        quiet.completeError(
          const ApkDownloadException(ApkUpdateFailure.network),
        );
      }
    };
    await expectLater(
      install(installer, plan, cancelled: () => cancelled),
      _fails(HarnessInstallFailure.cancelled),
    );
    expect(rig.left, isFalse);
    rig.onDownload = null;
    await install(installer, await installer.plan('opencode'));
  });

  test('a relative data folder in the environment is not followed', () async {
    rig.dataHome = 'elsewhere';
    rig.put('.local/share/opencode/auth.json', '{}');
    await expectLater(
      rig.installer().plan('opencode'),
      _fails(HarnessInstallFailure.notFresh),
    );
  });

  test('giving up leaves nothing', () async {
    final installer = rig.installer();
    final plan = await installer.plan('opencode');
    var cancelled = false;
    rig.onDownload = (_) async => cancelled = true;
    await expectLater(
      install(installer, plan, cancelled: () => cancelled),
      _fails(HarnessInstallFailure.cancelled),
    );
    expect(rig.left, isFalse);
  });

  test('giving up while it is checked leaves nothing', () async {
    final installer = rig.installer();
    final plan = await installer.plan('opencode');
    var cancelled = false;
    await expectLater(
      install(
        installer,
        plan,
        cancelled: () => cancelled,
        progress: (value) => cancelled = value == null,
      ),
      _fails(HarnessInstallFailure.cancelled),
    );
    expect(rig.left, isFalse);
  });

  test('what an ended app left does not stand in the way', () async {
    rig.put('.opencode/bin/.codewalk-install/download', 'half');
    final installer = rig.installer();
    await install(installer, await installer.plan('opencode'));
    expect(
      Directory('${rig.home.path}/.opencode/bin').listSync(),
      hasLength(1),
    );
  });

  test('a download that differs is not installed', () async {
    final installer = rig.installer();
    final plan = await installer.plan('opencode');
    rig.served = [...rig.archive]..last ^= 1;
    await expectLater(
      install(installer, plan),
      _fails(HarnessInstallFailure.integrity),
    );
    expect(rig.left, isFalse);
  });

  for (final (name, failure, prepare)
      in <(String, HarnessInstallFailure, void Function(_Rig))>[
        (
          'another file too',
          HarnessInstallFailure.integrity,
          (rig) => rig.pack({'opencode': _Rig.script('2.7.0'), 'more': 'x'}),
        ),
        (
          'another name',
          HarnessInstallFailure.integrity,
          (rig) => rig.pack({'other': _Rig.script('2.7.0')}),
        ),
        (
          'a path',
          HarnessInstallFailure.integrity,
          (rig) => rig.pack(
            {'opencode': _Rig.script('2.7.0')},
            extra: ['--transform=s,^,../,', '-P'],
          ),
        ),
        (
          'another version',
          HarnessInstallFailure.integrity,
          (rig) => rig.pack({'opencode': _Rig.script('2.6.0')}),
        ),
        (
          'a program that does not run here',
          HarnessInstallFailure.unsupported,
          (rig) => rig.pack({'opencode': '#!/bin/sh\nexit 132\n'}),
        ),
      ]) {
    test('an archive with $name is refused', () async {
      prepare(rig);
      final installer = rig.installer();
      final plan = await installer.plan('opencode');
      await expectLater(install(installer, plan), _fails(failure));
      expect(rig.left, isFalse);
    });
  }

  for (final (name, change) in <(String, String Function(_Rig))>[
    ('of version 1', (rig) => rig.releaseOf(version: '1.18.0')),
    ('that is no release', (rig) => rig.releaseOf(version: '2.8.0-beta.1')),
    (
      'from elsewhere',
      (rig) => rig.releaseOf(url: 'https://example.com/$_asset'),
    ),
    ('without a digest', (rig) => rig.releaseOf(digest: 'abc')),
    ('that is not JSON', (rig) => '<html>'),
  ]) {
    test('a release $name is refused', () async {
      rig.body = change(rig);
      await expectLater(
        rig.installer().plan('opencode'),
        _fails(HarnessInstallFailure.integrity),
      );
    });
  }

  test('only OpenCode, and only its own host', () {
    expect(rig.installer().installs('codex'), isFalse);
    for (final (uri, allowed) in [
      ('https://opencode.ai/files/x', true),
      ('http://opencode.ai/files/x', false),
      ('https://opencode.ai.example.com/x', false),
      ('https://user@opencode.ai/x', false),
      ('https://opencode.ai:444/x', false),
    ]) {
      expect(OpenCodeInstaller.isOpenCodeUri(Uri.parse(uri)), allowed);
    }
  });
}
