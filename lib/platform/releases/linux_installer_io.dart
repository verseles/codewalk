import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../shared/releases/apk_update.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/releases/update_selector.dart';
import 'apk_fetcher_io.dart';
import 'desktop_archive_io.dart';
import 'linux_update_cache_io.dart';

final class LinuxInstallerIo implements DesktopUpdateInstaller {
  LinuxInstallerIo({ApkAssetFetcher? fetcher})
    : _fetcher = fetcher ?? HttpClientApkFetcher();
  final ApkAssetFetcher _fetcher;
  Process? _process;
  bool _closed = false;
  String? _installedTag;

  String get _home => Platform.environment['HOME'] ?? '';
  String get _root =>
      '${Platform.environment['XDG_DATA_HOME'] ?? '$_home/.local/share'}/codewalk-app';
  String get _script => '$_root/updater/install.sh';

  @override
  bool get appliesOnRestart => false;

  @override
  Future<String?> takeFailedTag() async => null;

  @override
  Future<bool> available() async {
    if (!Platform.isLinux || _home.isEmpty || _closed) return false;
    try {
      final executable = await File(
        Platform.resolvedExecutable,
      ).resolveSymbolicLinks();
      final root = await Directory(_root).resolveSymbolicLinks();
      final version = (await File(
        '$root/.installed-version',
      ).readAsString()).trim();
      return executable == '$root/codewalk' &&
          version.startsWith('v2.') &&
          File(_script).existsSync() &&
          File('/usr/bin/setsid').existsSync();
    } on Object {
      return false;
    }
  }

  @override
  Future<void> install(
    UpdateCandidate candidate, {
    required void Function(DesktopUpdateStatus, double) onProgress,
  }) async {
    if (!await available() || _process != null) {
      throw const DesktopUpdateException(DesktopUpdateFailure.unavailable);
    }
    try {
      late final Directory root;
      final fetched = await fetchDesktopArchive(
        _fetcher,
        candidate,
        expectedName: switch (Abi.current()) {
          Abi.linuxX64 => 'codewalk-linux-x64.tar.gz',
          Abi.linuxArm64 => 'codewalk-linux-arm64.tar.gz',
          _ => '',
        },
        archivePath: () async {
          final cache = await getApplicationCacheDirectory();
          root = await prepareLinuxUpdateCache(
            Directory('${cache.path}/cw2-updates'),
          );
          return linuxUpdatePartPath(
            root,
            candidate.tag,
            candidate.assetUrl.pathSegments.last,
          );
        },
        isClosed: () => _closed,
        onProgress: onProgress,
      );
      if (fetched == null) return;
      final (path: archive, sha256: digest) = fetched;
      onProgress(DesktopUpdateStatus.installing, 1);
      final environment = linuxInstallerEnvironment(
        Platform.environment,
        temporary: root.path,
      );
      environment.addAll({
        'CODEWALK_UPDATE_CONTRACT': '1',
        'CODEWALK_CHANNEL': candidate.version.isPrerelease ? 'beta' : 'stable',
        'CODEWALK_VERSION': candidate.tag,
        'CODEWALK_MIGRATION': 'none',
        'CODEWALK_LOCAL_ARCHIVE': archive,
        'CODEWALK_LOCAL_SHA256': digest,
      });
      final process = _process = await Process.start(
        '/usr/bin/setsid',
        ['/bin/sh', _script],
        environment: environment,
        includeParentEnvironment: false,
      );
      final output = process.stdout.drain<void>();
      final errors = process.stderr.drain<void>();
      if (_closed) {
        await _stop(process);
        return;
      }
      int code;
      try {
        final completed = await Future.wait<Object?>([
          process.exitCode,
          output,
          errors,
        ]).timeout(const Duration(minutes: 5));
        code = completed.first as int;
      } on TimeoutException {
        await _stop(process);
        throw const DesktopUpdateException(DesktopUpdateFailure.install);
      } finally {
        _process = null;
      }
      if (_closed) return;
      if (code != 0 ||
          (await File('$_root/.installed-version').readAsString()).trim() !=
              candidate.tag) {
        throw const DesktopUpdateException(DesktopUpdateFailure.install);
      }
      _installedTag = candidate.tag;
      await deleteDesktopArchive(archive);
    } on ApkDownloadException catch (error) {
      throw DesktopUpdateException(desktopDownloadFailure(error.failure));
    } on FileSystemException {
      throw const DesktopUpdateException(DesktopUpdateFailure.storage);
    } on FormatException {
      throw const DesktopUpdateException(DesktopUpdateFailure.integrity);
    }
  }

  Future<void> _stop(Process process) async {
    await Process.run('/bin/kill', ['-TERM', '--', '-${process.pid}']);
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      await Process.run('/bin/kill', ['-KILL', '--', '-${process.pid}']);
      await process.exitCode;
    }
  }

  @override
  Future<bool> restart() async {
    if (_closed || _installedTag == null) return false;
    try {
      if ((await File('$_root/.installed-version').readAsString()).trim() !=
          _installedTag) {
        return false;
      }
      final launcher = File('$_home/.local/bin/codewalk');
      if (await launcher.resolveSymbolicLinks() !=
          await File('$_root/codewalk').resolveSymbolicLinks()) {
        return false;
      }
      await launchUpdatedLinuxApp(launcher.path, workingDirectory: _home);
      return true;
    } on Object {
      return false;
    }
  }

  @override
  void close() {
    _closed = true;
    _fetcher.close();
    final process = _process;
    if (process != null) {
      unawaited(
        _stop(process).catchError((Object _) {
          // Shutdown cannot report through a disposed app graph.
        }),
      );
    }
  }
}

Map<String, String> linuxInstallerEnvironment(
  Map<String, String> parent, {
  required String temporary,
}) => {
  for (final key in [
    'HOME',
    'PATH',
    'XDG_DATA_HOME',
    'XDG_CONFIG_HOME',
    'XDG_CACHE_HOME',
    'XDG_RUNTIME_DIR',
    'DISPLAY',
    'WAYLAND_DISPLAY',
    'DBUS_SESSION_BUS_ADDRESS',
  ])
    key: ?parent[key],
  'TMPDIR': temporary,
};

/// Relaunch inherits the desktop session, unlike the scrubbed installer process.
Future<void> launchUpdatedLinuxApp(
  String executable, {
  required String workingDirectory,
}) async {
  await Process.start(
    executable,
    const [],
    workingDirectory: workingDirectory,
    mode: ProcessStartMode.detached,
  );
}
