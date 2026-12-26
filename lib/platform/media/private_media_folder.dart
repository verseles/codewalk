import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The temporary folder of this run's copies of audio or video, made by the
/// system for this user alone.
final class PrivateMediaFolder {
  PrivateMediaFolder(
    this.prefix, {
    this.keep = const Duration(days: 1),
    Future<Directory> Function()? base,
  }) : _base = base ?? getTemporaryDirectory;

  /// How the names of these folders start, in every run.
  final String prefix;

  /// How old the folder of another run must be to go: another window of the
  /// app may still use it.
  final Duration keep;
  final Future<Directory> Function() _base;
  Future<Directory>? _folder;
  String? _own;

  /// One folder per run, even for starts that overlap; made again if the
  /// system removed it meanwhile.
  Future<Directory> open() async {
    final creating = _folder ??= _create();
    final folder = await _await(creating);
    if (folder.existsSync()) return folder;
    // Starts that find it gone together share one new folder.
    if (identical(_folder, creating)) _folder = _create();
    return _await(_folder ??= _create());
  }

  /// [creating]'s folder; a creation that fails is tried again next time.
  Future<Directory> _await(Future<Directory> creating) async {
    try {
      return await creating;
    } on Object {
      if (identical(_folder, creating)) _folder = null;
      rethrow;
    }
  }

  Future<Directory> _create() async {
    await sweep();
    final folder = await (await _base()).createTemp(prefix);
    _own = _name(folder);
    return folder;
  }

  /// Removes the folders of runs that ended abruptly.
  Future<void> sweep() async {
    try {
      final now = DateTime.now();
      await for (final entry in (await _base()).list(followLinks: false)) {
        final name = _name(entry);
        if (entry is! Directory || !name.startsWith(prefix) || name == _own) {
          continue;
        }
        try {
          if (now.difference(entry.statSync().modified) >= keep) {
            await entry.delete(recursive: true);
          }
        } on FileSystemException {
          // Another user's, or in use: left alone.
        }
      }
    } on Object {
      // Swept another time.
    }
  }

  static String _name(FileSystemEntity entry) =>
      entry.uri.pathSegments.where((segment) => segment.isNotEmpty).last;

  Future<void> remove() async {
    try {
      await (await _folder)?.delete(recursive: true);
    } on Object {
      // Never made, or swept by a later run.
    }
  }
}
