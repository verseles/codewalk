import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/releases/apk_download_policy.dart';
import '../../shared/releases/apk_update.dart';
import '../releases/apk_fetcher_io.dart';
import 'local_host_io.dart';
import 'local_opencode_io.dart';
import 'single_file_archive_io.dart';

/// Puts OpenCode where its own installer does, from the file OpenCode
/// publishes for it, on a computer that never had it (ADR-092). It runs no
/// script of the vendor, edits no shell file and starts no service.
final class OpenCodeInstaller implements HarnessInstaller {
  OpenCodeInstaller({
    this.open = openLocalHost,
    LocalOpenCode? service,
    ApkAssetFetcher Function()? fetcher,
    String? asset,
  }) : _service = service ?? LocalOpenCode.shared,
       _fetcher = fetcher ?? _createFetcher,
       _asset = asset ?? assets[Abi.current()];

  /// The published file for each qualified system.
  static const assets = {
    Abi.linuxX64: 'opencode-linux-x64.tar.gz',
    Abi.linuxArm64: 'opencode-linux-arm64.tar.gz',
  };
  static final release = Uri.https(
    'opencode.ai',
    '/update/api/latest/cli/opencode',
  );
  static const _program = 'opencode';
  static const _maxDownload = 512 * 1024 * 1024;
  static const _maxProgram = 1024 * 1024 * 1024;

  final Future<LocalHostConnection> Function({bool refresh}) open;
  final LocalOpenCode _service;
  final ApkAssetFetcher Function() _fetcher;
  final String? _asset;

  /// The one the user may agree to.
  HarnessInstallPlan? _plan;
  int _asked = 0;

  static ApkAssetFetcher _createFetcher() =>
      HttpClientApkFetcher(allows: isOpenCodeUri, maxBytes: _maxDownload);

  /// Every hop stays with the vendor.
  static bool isOpenCodeUri(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host == 'opencode.ai' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;

  @override
  bool installs(String kind) => kind == 'opencode' && _asset != null;

  @override
  Future<HarnessInstallPlan> plan(String kind) => _guard(() async {
    _plan = null;
    final asked = ++_asked;
    if (!installs(kind)) _fail(HarnessInstallFailure.unsupported);
    final host = await open(refresh: true);
    try {
      final destination = await _freshDestination(host);
      final fetcher = _fetcher();
      final String body;
      try {
        body = await fetcher.fetchText(release);
      } finally {
        fetcher.close();
      }
      final plan = _parse(body, kind, destination);
      // One asked for later is the one the user sees.
      if (asked != _asked) _fail(HarnessInstallFailure.cancelled);
      return _plan = plan;
    } finally {
      await host.close();
    }
  });

  HarnessInstallPlan _parse(String body, String kind, String destination) {
    if (jsonDecode(body)
        case {
          'channel': 'latest',
          'name': 'cli',
          'distribution': 'opencode',
          'version': final String version,
          'metadata': {'files': final Map<String, Object?> files},
        }
        when OpenCodeCompatibility.supportsV2(version)) {
      if (files[_asset]
          case {
            'url': final String url,
            'sha256': final String digest,
            'size': final int size,
          }
          when url == 'https://opencode.ai/files/bin/$version/$_asset' &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) &&
              size > 0 &&
              size <= _maxDownload) {
        return HarnessInstallPlan(
          kind: kind,
          computer: Platform.localHostname,
          source: Uri.parse(url),
          version: version,
          bytes: size,
          sha256: digest,
          destination: destination,
        );
      }
    }
    throw const FormatException('Unexpected release');
  }

  /// Where the program goes, once nothing of OpenCode was found: neither a
  /// program the terminal or CodeWalk would run, nor a service, nor the data
  /// of an earlier one, which may be OpenCode 1's.
  Future<String> _freshDestination(LocalHostConnection host) async {
    final environment = host.environment;
    final home = environment.home;
    if (!home.startsWith('/') || home == '/') {
      _fail(HarnessInstallFailure.unsupported);
    }
    final found = await _service.discover();
    if (found.status != EndpointStatus.harnessMissing) {
      _fail(HarnessInstallFailure.notFresh);
    }
    final data = environment.variables['XDG_DATA_HOME'] ?? '';
    final directory = '$home/.opencode/bin';
    for (final (path, mayBeDirectory) in [
      ('$home/.opencode', true),
      (directory, true),
      ('$directory/$_program', false),
      ('${data.startsWith('/') ? data : '$home/.local/share'}/opencode', false),
    ]) {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          !(mayBeDirectory && type == FileSystemEntityType.directory)) {
        _fail(HarnessInstallFailure.notFresh);
      }
    }
    return '$directory/$_program';
  }

  @override
  Future<HarnessInstalled> install(
    HarnessInstallPlan plan, {
    required void Function(double? progress) onProgress,
    required bool Function() isCancelled,
  }) => _guard(() async {
    if (!identical(plan, _plan)) _fail(HarnessInstallFailure.notFresh);
    _plan = null;
    void check() {
      if (isCancelled()) _fail(HarnessInstallFailure.cancelled);
    }

    check();
    final host = await open(refresh: true);
    try {
      return await _alone(host.environment, () async {
        if (await _freshDestination(host) != plan.destination) {
          _fail(HarnessInstallFailure.notFresh);
        }
        return _inStage(host, plan.destination, (stage) async {
          final archive = '$stage/download';
          final program = '$stage/$_program';
          await _download(plan, archive, onProgress, isCancelled);
          check();
          onProgress(null);
          await _extract(archive, program);
          check();
          await _prove(host, stage, program, plan.version);
          if (await _freshDestination(host) != plan.destination) {
            _fail(HarnessInstallFailure.notFresh);
          }
          check();
          await _publish(host, program, plan.destination);
          return HarnessInstalled(pathCommand: await _pathCommand(host, plan));
        });
      });
    } finally {
      await host.close();
    }
  });

  static bool _busy = false;

  /// One installation at a time, among every CodeWalk of this user. The system
  /// lets go of the lock when the app ends.
  static Future<T> _alone<T>(
    LocalEnvironment environment,
    Future<T> Function() run,
  ) async {
    // The lock of the system does not hold back its own process.
    if (_busy) _fail(HarnessInstallFailure.notFresh);
    _busy = true;
    RandomAccessFile? handle;
    try {
      final file = File('${environment.stateHome}/codewalk/install-opencode');
      await file.parent.create(recursive: true);
      handle = await file.open(mode: FileMode.append);
      try {
        await handle.lock();
      } on FileSystemException {
        _fail(HarnessInstallFailure.notFresh);
      }
      return await run();
    } finally {
      await handle?.close();
      _busy = false;
    }
  }

  /// Runs with a private folder beside the program, so that it is put in place
  /// in one step, and leaves nothing of it behind.
  static Future<T> _inStage<T>(
    LocalHostConnection host,
    String destination,
    Future<T> Function(String stage) run,
  ) async {
    final folder = File(destination).parent;
    final made = [
      for (final directory in [folder, folder.parent])
        if (!directory.existsSync()) directory,
    ];
    final stage = Directory('${folder.path}/.codewalk-install');
    try {
      await folder.create(recursive: true);
      // Left by an app that ended half way: only the holder of the lock is
      // here. Deleting a link does not follow it.
      await _delete(stage);
      final created = await host.run(
        shellCommand(r'umask 077; mkdir -- "$1"', [stage.path]),
        timeout: const Duration(seconds: 15),
      );
      if (created.exitCode != 0) _fail(HarnessInstallFailure.storage);
      return await run(stage.path);
    } finally {
      try {
        await _delete(stage);
        // Only while empty, so never after the program was put there.
        for (final directory in made) {
          await directory.delete();
        }
      } on FileSystemException {
        // The next installation clears what is left.
      }
    }
  }

  static Future<void> _delete(Directory stage) async {
    final type = FileSystemEntity.typeSync(stage.path, followLinks: false);
    switch (type) {
      case FileSystemEntityType.notFound:
        return;
      case FileSystemEntityType.directory:
        await stage.delete(recursive: true);
      case FileSystemEntityType.link:
        await Link(stage.path).delete();
      default:
        await File(stage.path).delete();
    }
  }

  Future<void> _download(
    HarnessInstallPlan plan,
    String archive,
    void Function(double? progress) onProgress,
    bool Function() isCancelled,
  ) async {
    final fetcher = _fetcher();
    // A connection that went quiet would not notice by itself.
    final watch = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (isCancelled()) fetcher.cancelActive();
    });
    try {
      var last = 0.0;
      DateTime? lastAt;
      onProgress(0);
      final result = await fetcher.download(
        plan.source,
        archive,
        expectedBytes: plan.bytes,
        expectedSha256: plan.sha256,
        isCancelled: isCancelled,
        onProgress: (received, _) {
          final next = received / plan.bytes;
          final now = DateTime.now();
          if (shouldNotifyApkProgress(
            previous: last,
            next: next,
            lastNotifiedAt: lastAt,
            now: now,
          )) {
            last = next;
            lastAt = now;
            onProgress(next);
          }
        },
      );
      if (result.bytes != plan.bytes || result.sha256 != plan.sha256) {
        _fail(HarnessInstallFailure.integrity);
      }
    } on Object {
      // However the connection ended, it was given up.
      if (isCancelled()) _fail(HarnessInstallFailure.cancelled);
      rethrow;
    } finally {
      watch.cancel();
      fetcher.close();
    }
  }

  static Future<void> _extract(String archive, String program) => Isolate.run(
    () => extractSingleFile(
      archive,
      program,
      name: _program,
      maxBytes: _maxProgram,
    ),
  );

  /// The program must run here and be the version that was agreed to. It gets
  /// a home of its own and none of the user's variables: even this makes it
  /// create its folders.
  static Future<void> _prove(
    LocalHostConnection host,
    String stage,
    String program,
    String version,
  ) async {
    final result = await host.run(
      shellCommand(
        r'chmod 755 "$2" && mkdir "$1/home" && cd "$1/home" || exit 74; '
        r'exec env -i HOME="$1/home" TMPDIR="$1/home" PATH=/usr/bin:/bin "$2" --version',
        [stage, program],
      ),
      timeout: const Duration(seconds: 60),
    );
    if (result.exitCode == 74) _fail(HarnessInstallFailure.storage);
    if (result.exitCode != 0) _fail(HarnessInstallFailure.unsupported);
    final said = utf8.decode(result.stdout, allowMalformed: true).trim();
    if (said != 'opencode v$version' && said != version) {
      _fail(HarnessInstallFailure.integrity);
    }
  }

  /// A hard link, unlike a rename, never takes the place of a file.
  static Future<void> _publish(
    LocalHostConnection host,
    String program,
    String destination,
  ) async {
    int? code;
    try {
      final result = await host.run(
        shellCommand(r'exec ln -T -- "$1" "$2"', [program, destination]),
        timeout: const Duration(seconds: 15),
      );
      code = result.exitCode;
    } on Object {
      // It may have been put in place all the same.
    }
    if (code == 0) return;
    if (FileSystemEntity.typeSync(destination, followLinks: false) ==
        FileSystemEntityType.notFound) {
      _fail(HarnessInstallFailure.storage);
    }
    if (code != null || !FileSystemEntity.identicalSync(program, destination)) {
      _fail(HarnessInstallFailure.notFresh);
    }
  }

  /// CodeWalk looks in this folder by itself; a terminal may not.
  static Future<String?> _pathCommand(
    LocalHostConnection host,
    HarnessInstallPlan plan,
  ) async {
    try {
      final result = await host.run(
        'command -v $_program',
        timeout: const Duration(seconds: 15),
      );
      if (utf8.decode(result.stdout, allowMalformed: true).trim() ==
          plan.destination) {
        return null;
      }
    } on Object {
      // It is installed all the same.
    }
    return r'export PATH="$HOME/.opencode/bin:$PATH"';
  }

  static Never _fail(HarnessInstallFailure failure) =>
      throw HarnessInstallException(failure);

  static Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on HarnessInstallException {
      rethrow;
    } on ApkDownloadException catch (error) {
      _fail(switch (error.failure) {
        ApkUpdateFailure.cancelled => HarnessInstallFailure.cancelled,
        ApkUpdateFailure.storage => HarnessInstallFailure.storage,
        ApkUpdateFailure.tooLarge => HarnessInstallFailure.integrity,
        _ => HarnessInstallFailure.network,
      });
    } on FormatException {
      _fail(HarnessInstallFailure.integrity);
    } on FileSystemException {
      _fail(HarnessInstallFailure.storage);
    } on Object {
      // A command that did not start or did not end.
      _fail(HarnessInstallFailure.unsupported);
    }
  }
}
