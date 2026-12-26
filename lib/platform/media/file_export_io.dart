import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/media/file_export.dart';
import '../../shared/releases/play_build.dart';

FileExportPort? createFileExportPort() => switch (Platform.operatingSystem) {
  'android' || 'linux' || 'macos' || 'windows' => NativeFileExport(),
  _ => null,
};

/// A copy in a folder of its own, so its name is free and nobody else's.
final class StagedFile implements ReceivedFile {
  StagedFile(this.file);
  final File file;

  String get name => file.uri.pathSegments.last;

  @override
  Future<void> discard() async {
    try {
      await _dropPart(file.parent);
      await file.parent.delete(recursive: true);
    } on FileSystemException {
      // Gone already, or swept with the old ones.
    }
  }
}

/// Beside a copy, the path of the part a save is writing in the person's own
/// folder. No copy has this name: [exportFileName] leaves no leading space.
const _partNote = ' part';
final _partName = RegExp(r'^\.codewalk-[0-9a-f]{8}\.part$');

/// Removes the part a save of the copy in [folder] left where it was writing,
/// when the app ended before it did.
Future<void> _dropPart(Directory folder) async {
  final note = File('${folder.path}${Platform.pathSeparator}$_partNote');
  if (!note.existsSync()) return;
  final part = File(await note.readAsString());
  if (_partName.hasMatch(part.uri.pathSegments.last) &&
      FileSystemEntity.typeSync(part.path, followLinks: false) ==
          FileSystemEntityType.file) {
    await part.delete();
  }
}

/// Copies to a private folder first, then the system's dialog, sheet or app.
final class NativeFileExport implements FileExportPort {
  NativeFileExport({
    String? platform,
    Future<Directory> Function()? base,
    Future<String?> Function(String name)? pickTarget,
    Future<bool> Function(Uri uri)? launch,
    Future<void> Function(File file, int mode)? setMode,
    this.playBuild = kPlayBuild,
  }) : _platform = platform ?? Platform.operatingSystem,
       _base = base,
       _pickTarget = pickTarget ?? _saveDialog,
       _launch = launch ?? launchUrl,
       _setMode = setMode ?? _chmod;

  static const _folder = 'codewalk_files';
  static const _keep = Duration(days: 1);
  static const _saveChannel = MethodChannel(
    'com.verseles.codewalk/v2-file-save',
  );

  final String _platform;
  final Future<Directory> Function()? _base;
  final Future<String?> Function(String name) _pickTarget;
  final Future<bool> Function(Uri uri) _launch;
  final Future<void> Function(File file, int mode) _setMode;

  /// Google Play's build opens no Android package.
  final bool playBuild;

  bool get _android => _platform == 'android';

  /// `share_plus` copies a shared file again on Android's main thread, so a
  /// share stops earlier there.
  @override
  int maxBytesFor(FileExportAction action) =>
      (!_android
          ? 2048
          : action == FileExportAction.share
          ? 128
          : 512) *
      1024 *
      1024;

  @override
  Set<FileExportAction> actionsFor(String name) => {
    FileExportAction.save,
    // Linux has no share sheet.
    if (_platform != 'linux') FileExportAction.share,
    // Android asks its own installer about a program; a desktop runs it.
    if (_android
        ? !(playBuild && isAndroidPackage(openFileName(name)))
        : desktopMayOpen(openFileName(name)))
      FileExportAction.open,
  };

  @override
  Future<bool> onMobileNetwork() async {
    if (!_android) return false;
    try {
      final routes = await Connectivity().checkConnectivity();
      return routes.contains(ConnectivityResult.mobile) &&
          !routes.contains(ConnectivityResult.wifi) &&
          !routes.contains(ConnectivityResult.ethernet);
    } on Object {
      return false;
    }
  }

  /// Where copies wait: a place of this user alone. Linux's temporary folder
  /// is everybody's, and a Windows target may read the file after the call
  /// returns, from a folder that must outlive the temporary one.
  Future<String> _home() async =>
      (await (_base ??
              switch (_platform) {
                'windows' => getApplicationSupportDirectory,
                'linux' => getApplicationCacheDirectory,
                _ => getTemporaryDirectory,
              })())
          .path;

  @override
  Future<void> sweep() async {
    try {
      final home = await _home();
      await _prune(Directory('$home${Platform.pathSeparator}$_folder'));
      // What `share_plus` copied for a target stays until the next share.
      if (_android) await _prune(Directory('$home/share_plus'));
    } on Object {
      // Tried again before the next copy.
    }
  }

  static bool _isLink(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.link;

  Future<void> _prune(Directory folder) async {
    // A link in its place is not ours: nothing behind it is touched.
    if (_isLink(folder.path) || !folder.existsSync()) return;
    final now = DateTime.now();
    try {
      await for (final entry in folder.list(followLinks: false)) {
        try {
          final changed = entry.statSync().modified;
          if (now.difference(changed) > _keep) {
            if (entry is Directory) await _dropPart(entry);
            await entry.delete(recursive: true);
          }
        } on FileSystemException {
          // Held by another process: left for the next time.
        }
      }
    } on FileSystemException {
      // Listed again the next time.
    }
  }

  @override
  Future<ReceivedFile> receive(
    Stream<List<int>> chunks, {
    required String name,
    required FileExportAction action,
    void Function(int total)? onReceived,
  }) async {
    StagedFile? staged;
    try {
      await sweep();
      final copies = Directory(
        '${await _home()}${Platform.pathSeparator}$_folder',
      );
      if (_isLink(copies.path)) {
        throw FileSystemException('Not a folder of this app', copies.path);
      }
      await copies.create(recursive: true);
      final folder = await copies.createTemp('copy-');
      final file = staged = StagedFile(
        File(
          '${folder.path}${Platform.pathSeparator}'
          '${action == FileExportAction.open ? openFileName(name) : exportFileName(name)}',
        ),
      );
      await _write(file.file, chunks, onReceived);
      return file;
    } on Object {
      // The bytes have one listener: a copy that never started ends them.
      if (staged == null) chunks.listen(null).cancel().ignore();
      await staged?.discard();
      rethrow;
    }
  }

  static Future<void> _write(
    File target,
    Stream<List<int>> chunks, [
    void Function(int total)? onReceived,
  ]) async {
    final sink = target.openWrite();
    var total = 0;
    try {
      await sink.addStream(
        chunks.map((chunk) {
          onReceived?.call(total += chunk.length);
          return chunk;
        }),
      );
    } on Object {
      try {
        await sink.close();
      } on Object {
        // Closed by the failure itself, which is the one to tell.
      }
      rethrow;
    }
    await sink.close();
  }

  @override
  Future<FileExportOutcome> deliver(
    ReceivedFile file,
    FileExportAction action, {
    Rect? origin,
    Future<bool?> Function(String name)? confirmReplace,
  }) async {
    final staged = file as StagedFile;
    try {
      return switch (action) {
        FileExportAction.save => await _save(staged, confirmReplace),
        FileExportAction.share => await _share(staged, origin),
        FileExportAction.open => await _open(staged),
      };
    } on Object {
      return FileExportOutcome.failed;
    }
  }

  Future<FileExportOutcome> _save(
    StagedFile staged,
    Future<bool?> Function(String name)? confirmReplace,
  ) async {
    if (_android) {
      // The picker would take the whole file in memory; the bridge copies it.
      return switch (await _saveChannel.invokeMethod<String>('save', {
        'path': staged.file.path,
        'name': staged.name,
      })) {
        'saved' => FileExportOutcome.saved,
        'cancelled' => FileExportOutcome.cancelled,
        _ => FileExportOutcome.failed,
      };
    }
    while (true) {
      final target = await _pickTarget(staged.name);
      if (target == null) return FileExportOutcome.cancelled;
      final file = File(target);
      // Only GTK's dialog replaces without asking; a no opens it again.
      if (_platform == 'linux' && file.existsSync()) {
        final replace = await confirmReplace?.call(file.uri.pathSegments.last);
        if (replace == null) return FileExportOutcome.cancelled;
        if (!replace) continue;
      }
      await _place(staged.file, file);
      return FileExportOutcome.saved;
    }
  }

  /// Copies [source] over [chosen], whose present content stays until the
  /// copy is whole: it goes to a file beside it, which then takes its name
  /// and its permissions.
  Future<void> _place(File source, File chosen) async {
    // Through a link the file it names is the one replaced.
    final target = _isLink(chosen.path)
        ? File(await chosen.resolveSymbolicLinks())
        : chosen;
    final mode = _platform != 'windows' && target.existsSync()
        ? target.statSync().mode & 0x1FF
        : null;
    final tag = Random.secure()
        .nextInt(1 << 32)
        .toRadixString(16)
        .padLeft(8, '0');
    final part = File(
      '${target.parent.path}${Platform.pathSeparator}.codewalk-$tag.part',
    );
    await File(
      '${source.parent.path}${Platform.pathSeparator}$_partNote',
    ).writeAsString(part.path, flush: true);
    try {
      await part.create(exclusive: true);
    } on PathAccessException {
      // macOS's sandbox grants the chosen path alone; elsewhere a folder that
      // takes no new file takes no save.
      if (_platform != 'macos') rethrow;
      return _overwrite(source, target);
    }
    try {
      // Private while it grows, whatever the file it replaces allows.
      if (mode != null) await _setMode(part, 0x180);
      await _write(part, source.openRead());
      final written = await part.open(mode: FileMode.append);
      try {
        await written.flush();
      } finally {
        await written.close();
      }
      if (mode != null) await _setMode(part, mode);
      await part.rename(target.path);
    } on Object {
      await _remove(part);
      rethrow;
    }
  }

  /// Copies [source] into [target] itself, which is never deleted when it
  /// was there before.
  static Future<void> _overwrite(File source, File target) async {
    final had = target.existsSync();
    final input = StreamIterator(source.openRead());
    try {
      // Read before the target is opened, which empties it.
      final any = await input.moveNext();
      Stream<List<int>> bytes() async* {
        if (!any) return;
        do {
          yield input.current;
        } while (await input.moveNext());
      }

      try {
        await _write(target, bytes());
      } on Object {
        if (!had) await _remove(target);
        rethrow;
      }
    } finally {
      await input.cancel();
    }
  }

  /// Dart sets no permissions of its own.
  static Future<void> _chmod(File file, int mode) async {
    final done = await Process.run('/bin/chmod', [
      mode.toRadixString(8).padLeft(3, '0'),
      file.path,
    ]);
    if (done.exitCode != 0) {
      throw FileSystemException('Permissions not set', file.path);
    }
  }

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Never made, or held by another process.
    }
  }

  /// The system's save dialog, which only names a place and writes nothing.
  static Future<String?> _saveDialog(String name) async =>
      (await FileSelectorPlatform.instance.getSaveLocation(
        options: SaveDialogOptions(suggestedName: name),
      ))?.path;

  Future<FileExportOutcome> _share(StagedFile staged, Rect? origin) async {
    // The file alone, as a shared picture: no text a target could take
    // instead. Windows still needs a title for its sheet.
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(staged.file.path, name: staged.name)],
        title: _platform == 'windows' ? staged.name : null,
        sharePositionOrigin: origin,
      ),
    );
    // Android's targets read a copy of its own.
    if (_android) await staged.discard();
    return result.status == ShareResultStatus.dismissed
        ? FileExportOutcome.cancelled
        : FileExportOutcome.handed;
  }

  Future<FileExportOutcome> _open(StagedFile staged) async {
    if (_android) {
      if (playBuild && isAndroidPackage(staged.name)) {
        return FileExportOutcome.noApp;
      }
      final result = await OpenFilex.open(staged.file.path);
      return switch (result.type) {
        ResultType.done => FileExportOutcome.handed,
        ResultType.noAppToOpen => FileExportOutcome.noApp,
        _ => FileExportOutcome.failed,
      };
    }
    // Asked again of the name the system will see.
    if (!desktopMayOpen(staged.name)) return FileExportOutcome.failed;
    try {
      return await _launch(Uri.file(staged.file.path))
          ? FileExportOutcome.handed
          : FileExportOutcome.noApp;
    } on PlatformException {
      // How Linux says that no app takes this type.
      if (_platform == 'linux') return FileExportOutcome.noApp;
      rethrow;
    }
  }
}
