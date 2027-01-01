import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// The busybox-w32 that the Windows build carries (`third_party/busybox-w32`).
const bundledShellVersion = 'FRP-6354-g5f09fb446';
const bundledShellSha256 =
    '36b266923fc5765b42f5f981319f39568498fba60b53ccf26e8fc1e575e2a9a9';

const _name = 'busybox64u.exe';

/// Where the build puts it, beside the app.
String get bundledShellFolder =>
    _in(File(Platform.resolvedExecutable).parent.absolute.path, 'busybox');

final _ready = <String, Future<String>>{};

/// The absolute path of the POSIX shell that comes with the app on Windows.
///
/// It never runs from the app's own folder. Windows would still rename that one
/// for an update, but not delete it after, and the `CodeWalk.old` left behind
/// stops the next update while an agent works. The first use copies it to
/// `CodeWalk.tools` beside that folder; each start of the app checks the copy
/// once. Start it from a folder outside the app's: the working folder of a
/// process cannot even be renamed. Throws an [IOException] or a [StateError] when there is no good copy,
/// and the next call tries again.
///
/// Tests give [source], the folder with the program, [destination], the one
/// for the copies, and the [digest] of what stands for it.
Future<String> bundledShell({
  String? source,
  String? destination,
  String digest = bundledShellSha256,
}) async {
  final from = _in(source ?? bundledShellFolder, _name);
  final tools = Directory(destination ?? _tools()).absolute.path;
  final path = _in(_in(tools, digest.substring(0, 8)), _name);
  final known = _ready[path];
  // An antivirus may have taken it away since.
  if (known != null && await File(await known).exists()) return path;
  final copy = _ready[path] = _copy(from, tools, path, digest);
  try {
    return await copy;
  } on Object {
    if (_ready[path] == copy) _ready.remove(path)?.ignore();
    rethrow;
  }
}

Future<String> _copy(
  String from,
  String tools,
  String path,
  String digest,
) async {
  if (!await _matches(path, digest)) await _place(from, path, digest);
  await _clean(tools, File(path).parent.path);
  return path;
}

/// Written beside and renamed, so that [path] is whole or not there. Another
/// start of the app may do the same at once: the good copy of either serves.
Future<void> _place(String from, String path, String digest) async {
  final mark = Random.secure().nextInt(1 << 32).toRadixString(16);
  final part = File('$path.$mark.part');
  await part.parent.create(recursive: true);
  try {
    await part.writeAsBytes(await File(from).readAsBytes(), flush: true);
    if (!await _matches(part.path, digest)) {
      throw StateError('$from is not the program this version came with');
    }
    for (var tries = 1; ; tries++) {
      try {
        await part.rename(path);
        return;
      } on FileSystemException {
        if (await _matches(path, digest)) return;
        // An antivirus or the search index may hold a new file for a moment.
        if (tries == 10) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  } finally {
    await _delete(part);
  }
}

Future<bool> _matches(String path, String digest) async {
  try {
    return '${sha256.convert(await File(path).readAsBytes())}' == digest;
  } on FileSystemException {
    return false;
  }
}

/// Removes the copies of other versions, and what an interrupted start left.
/// Windows keeps a program that runs; a later start removes it.
Future<void> _clean(String tools, String current) async {
  try {
    await for (final entry in Directory(tools).list(followLinks: false)) {
      final name = entry.path.split(Platform.pathSeparator).last;
      if (entry is Directory &&
          entry.path != current &&
          RegExp(r'^[0-9a-f]{8}$').hasMatch(name)) {
        await _delete(entry);
      }
    }
    final old = DateTime.now().subtract(const Duration(hours: 1));
    await for (final entry in Directory(current).list(followLinks: false)) {
      // A newer one may belong to another start, still writing.
      if (entry.path.endsWith('.part') &&
          (await entry.stat()).modified.isBefore(old)) {
        await _delete(entry);
      }
    }
  } on FileSystemException {
    // The copy in use is good all the same.
  }
}

Future<void> _delete(FileSystemEntity entry) async {
  try {
    await entry.delete(recursive: entry is Directory);
  } on FileSystemException {
    // Renamed already, or in use.
  }
}

String _tools() {
  final local = Platform.environment['LOCALAPPDATA'];
  if (local == null || local.isEmpty) {
    throw StateError('Windows does not tell where programs keep their files');
  }
  // `uninstall.ps1` removes this folder too.
  return _in(local, 'CodeWalk.tools');
}

String _in(String folder, String name) =>
    '$folder${Platform.pathSeparator}$name';
