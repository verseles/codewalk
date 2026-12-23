import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/media/file_export.dart';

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
      await file.parent.delete(recursive: true);
    } on FileSystemException {
      // Gone already, or swept with the old ones.
    }
  }
}

/// Copies to a private folder first, then the system's dialog, sheet or app.
final class NativeFileExport implements FileExportPort {
  NativeFileExport({
    String? platform,
    Future<Directory> Function()? base,
    Future<Uri?> Function(String name)? pickTarget,
    Future<bool> Function(Uri uri)? launch,
  }) : _platform = platform ?? Platform.operatingSystem,
       _base = base,
       _pickTarget = pickTarget ?? _saveDialog,
       _launch = launch ?? launchUrl;

  static const _folder = 'codewalk_files';
  static const _keep = Duration(days: 1);
  static const _saveChannel = MethodChannel(
    'com.verseles.codewalk/v2-file-save',
  );

  final String _platform;
  final Future<Directory> Function()? _base;
  final Future<Uri?> Function(String name) _pickTarget;
  final Future<bool> Function(Uri uri) _launch;

  bool get _android => _platform == 'android';

  /// `share_plus` copies a shared file again on Android's main thread, so
  /// phones stop earlier.
  @override
  int get maxBytes => (_android ? 512 : 2048) * 1024 * 1024;

  @override
  Set<FileExportAction> actionsFor(String name) => {
    FileExportAction.save,
    // Linux has no share sheet.
    if (_platform != 'linux') FileExportAction.share,
    // Android asks its own installer about a program; a desktop runs it.
    if (_android || desktopMayOpen(openFileName(name))) FileExportAction.open,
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

  Future<Directory> _copies() async {
    // As for shared pictures: a Windows target may read the file after the
    // call returns, from a folder that outlives the temporary one.
    final base =
        await (_base ??
            (_platform == 'windows'
                ? getApplicationSupportDirectory
                : getTemporaryDirectory))();
    return Directory('${base.path}${Platform.pathSeparator}$_folder');
  }

  @override
  Future<void> sweep() async {
    try {
      final copies = await _copies();
      if (copies.existsSync()) await _prune(copies);
    } on Object {
      // Tried again before the next copy.
    }
  }

  Future<void> _prune(Directory copies) async {
    final now = DateTime.now();
    try {
      await for (final entry in copies.list(followLinks: false)) {
        if (entry is! Directory) continue;
        try {
          final changed = entry.statSync().modified;
          if (now.difference(changed) > _keep) {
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
      final copies = await _copies();
      await copies.create(recursive: true);
      await _prune(copies);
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
  }) async {
    final staged = file as StagedFile;
    try {
      return switch (action) {
        FileExportAction.save => await _save(staged),
        FileExportAction.share => await _share(staged, origin),
        FileExportAction.open => await _open(staged),
      };
    } on Object {
      return FileExportOutcome.failed;
    }
  }

  Future<FileExportOutcome> _save(StagedFile staged) async {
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
    final target = await _pickTarget(staged.name);
    if (target == null) return FileExportOutcome.cancelled;
    final saved = File.fromUri(target);
    try {
      await _write(saved, staged.file.openRead());
    } on Object {
      try {
        await saved.delete();
      } on FileSystemException {
        // Nothing was written there.
      }
      rethrow;
    }
    return FileExportOutcome.saved;
  }

  /// The save dialog, which writes an empty file where the user chose.
  static Future<Uri?> _saveDialog(String name) =>
      FilePicker.saveFile(fileName: name, bytes: Uint8List(0));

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
      final result = await OpenFilex.open(staged.file.path);
      return switch (result.type) {
        ResultType.done => FileExportOutcome.handed,
        ResultType.noAppToOpen => FileExportOutcome.noApp,
        _ => FileExportOutcome.failed,
      };
    }
    // Asked again of the name the system will see.
    if (!desktopMayOpen(staged.name)) return FileExportOutcome.failed;
    return await _launch(Uri.file(staged.file.path))
        ? FileExportOutcome.handed
        : FileExportOutcome.noApp;
  }
}
