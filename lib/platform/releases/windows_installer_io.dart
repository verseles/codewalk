import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';

import '../../shared/releases/apk_update.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/releases/update_selector.dart';
import 'apk_fetcher_io.dart';
import 'desktop_archive_io.dart';

/// Updates the CodeWalk that `install.ps1` installed (#770).
///
/// [install] only prepares: it unpacks the checked release beside the
/// installation, in the folders that the script uses too. [restart] starts a
/// copy of the updater that came with this version
/// (windows/updater/updater.cpp), which swaps the folders after the app
/// closed. No script runs.
final class WindowsInstallerIo implements DesktopUpdateInstaller {
  WindowsInstallerIo({
    ApkAssetFetcher? fetcher,
    String? root,
    String? executable,
    bool? supported,
    this.answerTimeout = const Duration(seconds: 60),
  }) : _fetcher = fetcher ?? HttpClientApkFetcher(),
       _root = root ?? Platform.environment['LOCALAPPDATA'] ?? '',
       _executable = executable ?? Platform.resolvedExecutable,
       _supported = supported ?? Abi.current() == Abi.windowsX64;

  final ApkAssetFetcher _fetcher;
  final String _root;
  final String _executable;
  final bool _supported;
  final Duration answerTimeout;
  bool _closed = false;
  bool _installing = false;
  String? _preparedTag;

  static const _updater = 'codewalk_updater.exe';

  String _at(String path) =>
      '$_root/$path'.replaceAll('/', Platform.pathSeparator);
  String get _install => _at('CodeWalk');
  String get _update => _at('CodeWalk.update');
  String get _payload => _at('CodeWalk.update/payload');
  File get _pending => File(_at('CodeWalk.update/.pending-version'));

  @override
  bool get appliesOnRestart => true;

  @override
  Future<bool> available() async {
    if (!_supported || _root.isEmpty || _closed) return false;
    try {
      if (_executable.toLowerCase() !=
              _at('CodeWalk/codewalk.exe').toLowerCase() ||
          FileSystemEntity.isLinkSync(_install) ||
          !File(_at('CodeWalk/updater/$_updater')).existsSync() ||
          !(await File(
            _at('CodeWalk/.installed-version'),
          ).readAsString()).trim().startsWith('v2.')) {
        return false;
      }
      // The folder is renamed: what matters is writing beside it.
      final probe = await Directory(_root).createTemp('CodeWalk.probe-');
      await probe.delete();
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> install(
    UpdateCandidate candidate, {
    required void Function(DesktopUpdateStatus, double) onProgress,
  }) async {
    if (_installing || !await available()) {
      throw const DesktopUpdateException(DesktopUpdateFailure.unavailable);
    }
    _installing = true;
    RandomAccessFile? lock;
    try {
      lock = await _lock();
      _preparedTag = null;
      final fetched = await fetchDesktopArchive(
        _fetcher,
        candidate,
        expectedName: UpdateTarget.windowsX64.assetName,
        archivePath: () => _prepare(candidate.tag),
        isClosed: () => _closed,
        onProgress: onProgress,
      );
      if (fetched == null) return;
      onProgress(DesktopUpdateStatus.installing, 1);
      final payload = _payload;
      final archive = fetched.path;
      await _unpack(archive, payload);
      if (_closed) return;
      await File(
        '$payload${Platform.pathSeparator}.installed-version',
      ).writeAsString(candidate.tag, flush: true);
      await File(
        '$payload${Platform.pathSeparator}.installed-channel',
      ).writeAsString(
        candidate.version.isPrerelease ? 'beta' : 'stable',
        flush: true,
      );
      // Last: it says that the rest is whole.
      await _pending.writeAsString(candidate.tag, flush: true);
      _preparedTag = candidate.tag;
      try {
        await deleteDesktopArchive(archive);
      } on FileSystemException {
        // Held by an antivirus: the next update clears it.
      }
    } on ApkDownloadException catch (error) {
      throw DesktopUpdateException(desktopDownloadFailure(error.failure));
    } on FileSystemException {
      throw const DesktopUpdateException(DesktopUpdateFailure.storage);
    } on FormatException {
      throw const DesktopUpdateException(DesktopUpdateFailure.integrity);
    } finally {
      _installing = false;
      await lock?.close();
    }
  }

  /// Apart from [install], whose closures hold this object: the open
  /// connections of its fetcher cannot go to another isolate.
  static Future<void> _unpack(String archive, String folder) =>
      Isolate.run(() => unpackWindowsBundle(archive, folder));

  /// The lock of the script and the updater, which open it for themselves
  /// alone: an open handle here keeps them out, and the range lock keeps out
  /// another window.
  Future<RandomAccessFile> _lock() async {
    try {
      final file = await File(
        _at('CodeWalk.update.lock'),
      ).open(mode: FileMode.append);
      try {
        return await file.lock(FileLock.exclusive);
      } on FileSystemException {
        await file.close();
        rethrow;
      }
    } on FileSystemException {
      throw const DesktopUpdateException(DesktopUpdateFailure.otherWindow);
    }
  }

  /// Clears what an earlier update left, but not a download of [tag] that can
  /// go on, and returns where the package goes.
  Future<String> _prepare(String tag) async {
    final update = Directory(_update);
    if (FileSystemEntity.isLinkSync(_update)) {
      throw FileSystemException('Update folder must not be a link', _update);
    }
    await update.create();
    final part = _at('CodeWalk.update/$tag.zip.part');
    // Before the payload that it speaks of.
    if (_pending.existsSync()) await _pending.delete();
    await for (final entity in update.list(followLinks: false)) {
      if (entity.path != part && entity.path != '$part.json') {
        await entity.delete(recursive: true);
      }
    }
    return part;
  }

  @override
  Future<bool> restart() async {
    final tag = _preparedTag;
    if (_closed || tag == null) return false;
    try {
      final sep = Platform.pathSeparator;
      final staged = File('$_payload$sep.installed-version');
      if (!_pending.existsSync() ||
          (await _pending.readAsString()).trim() != tag ||
          !staged.existsSync() ||
          (await staged.readAsString()).trim() != tag) {
        // Another window or the script replaced it: it is prepared again.
        _preparedTag = null;
        throw const DesktopUpdateException(DesktopUpdateFailure.notApplied);
      }
      final answer = File(_at('CodeWalk.update/answer'));
      if (answer.existsSync()) await answer.delete();
      // A copy: the installation it came with is about to be renamed.
      final updater = await File(
        _at('CodeWalk/updater/$_updater'),
      ).copy(_at('CodeWalk.update/$_updater'));
      await Process.start(
        updater.path,
        ['--apply', '$pid', tag],
        workingDirectory: _root,
        mode: ProcessStartMode.detached,
      );
      final deadline = DateTime.now().add(answerTimeout);
      while (!answer.existsSync()) {
        if (DateTime.now().isAfter(deadline)) return false;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return switch ((await answer.readAsString()).trim()) {
        'ready' => true,
        'busy' => throw const DesktopUpdateException(
          DesktopUpdateFailure.otherWindow,
        ),
        _ => false,
      };
    } on IOException {
      return false;
    }
  }

  @override
  Future<String?> takeFailedTag() async {
    if (!_supported || _root.isEmpty) return null;
    try {
      final failed = File(_at('CodeWalk.update/failed'));
      if (!failed.existsSync()) return null;
      final tag = (await failed.readAsString()).trim();
      await failed.delete();
      return tag;
    } on IOException {
      return null;
    }
  }

  @override
  void close() {
    _closed = true;
    _fetcher.close();
  }
}

/// No CodeWalk bundle comes near this size.
const maxWindowsBundleBytes = 1024 * 1024 * 1024;

/// Unpacks the package at [archivePath] to [folder], which must not exist.
/// Throws a [FormatException] when an entry would land outside it or a file
/// CodeWalk needs is missing.
Future<void> unpackWindowsBundle(String archivePath, String folder) async {
  final input = InputFileStream(archivePath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final seen = <String>{};
    var total = 0;
    for (final entry in archive) {
      // Windows PowerShell packs with backslashes.
      final name = entry.name.replaceAll(r'\', '/');
      if (!entry.isFile && name.endsWith('/')) continue;
      final parts = name.split('/');
      if (entry.isSymbolicLink ||
          name.contains(RegExp(r'[<>:"|?*\x00-\x1f]')) ||
          parts.any(
            (part) =>
                part.isEmpty ||
                // Covers `.` and `..`, and names Windows would change.
                part.endsWith('.') ||
                part.endsWith(' '),
          ) ||
          !seen.add(name.toLowerCase())) {
        throw FormatException('Unsafe entry in the package', entry.name);
      }
      total += entry.size;
      if (total > maxWindowsBundleBytes) {
        throw const FormatException('The package is too large');
      }
      if (!entry.isFile) continue;
      final path = [folder, ...parts].join(Platform.pathSeparator);
      await File(path).parent.create(recursive: true);
      final output = OutputFileStream(path);
      try {
        entry.writeContent(output);
      } finally {
        await output.close();
      }
    }
    for (final needed in const [
      'codewalk.exe',
      'flutter_windows.dll',
      'data/app.so',
      'data/icudtl.dat',
      'updater/codewalk_updater.exe',
    ]) {
      if (!seen.contains(needed)) {
        throw FormatException('Missing from the package', needed);
      }
    }
  } finally {
    await input.close();
  }
}
