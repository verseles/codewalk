import 'dart:convert';
import 'dart:ui' show Rect;

/// Over this, a copy on a mobile network asks first.
const mobileExportBytes = 10 * 1024 * 1024;

/// What the device can do with a file copied from the server (#692).
enum FileExportAction { save, share, open }

enum FileExportOutcome {
  saved,

  /// Given to a share target or another app, which may still read it.
  handed,
  cancelled,

  /// No app of the device opens it.
  noApp,
  failed,
}

/// A copy kept by the app until it is delivered.
abstract interface class ReceivedFile {
  /// Removes the copy; safe to call again.
  Future<void> discard();
}

/// The device's side of a file copy: where it is kept, and the system
/// dialogs, sheets and apps it is handed to.
abstract interface class FileExportPort {
  /// The most bytes this platform takes for [action].
  int maxBytesFor(FileExportAction action);

  /// What can be done here with a file of this [name].
  Set<FileExportAction> actionsFor(String name);

  /// Whether the device is on a mobile network now; false when unknown.
  Future<bool> onMobileNetwork();

  /// Writes [chunks] to a new copy; when they fail, or the device cannot keep
  /// them, nothing is left behind and the error goes on.
  Future<ReceivedFile> receive(
    Stream<List<int>> chunks, {
    required String name,
    required FileExportAction action,
    void Function(int total)? onReceived,
  });

  /// [confirmReplace] asks whether the file of that name may be replaced,
  /// where the system's own save dialog does not: false goes back to the
  /// dialog, null (nobody to ask) cancels.
  Future<FileExportOutcome> deliver(
    ReceivedFile file,
    FileExportAction action, {
    Rect? origin,
    Future<bool?> Function(String name)? confirmReplace,
  });

  /// Removes the copies earlier runs left, once an app had a day to read
  /// them.
  Future<void> sweep();
}

/// The types a desktop may open: documents, pictures, sound, video, plain
/// text and archives. A desktop runs a program or a script it is asked to
/// open, so what is not here is only saved or shared; the web formats and
/// Office files with macros are left out for the same reason.
const _openable = {
  ...{'pdf', 'txt', 'md', 'log', 'csv', 'tsv', 'json', 'yaml', 'yml', 'toml'},
  ...{'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'},
  ...{'mp3', 'm4a', 'wav', 'ogg', 'opus', 'flac', 'aac'},
  ...{'mp4', 'm4v', 'mov', 'webm', 'mkv'},
  ...{'zip', 'tar', 'gz', 'tgz', '7z'},
  ...{'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'epub'},
};

/// Whether a desktop may open a file kept as [name], its final name.
bool desktopMayOpen(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 && _openable.contains(name.substring(dot + 1).toLowerCase());
}

final _androidPackage = RegExp(
  r'\.(?:apk|apks|xapk|apkm)[. ]*$',
  caseSensitive: false,
);

/// Whether a file of this [name] or [mimeType] installs an Android app, which
/// the Google Play build may not start (#737).
bool isAndroidPackage(String name, {String? mimeType}) =>
    _androidPackage.hasMatch(name) ||
    mimeType?.split(';').first.trim().toLowerCase() ==
        'application/vnd.android.package-archive';

const _maxNameBytes = 200;
const _maxExtensionBytes = 20;
final _separators = RegExp(r'[/\\]');

/// Control and format characters, those that reorder text included, and what
/// a file system refuses.
final _refused = RegExp(
  '[\\u0000-\\u001f\\u007f-\\u009f<>:"|?*'
  '\\u00ad\\u061c\\u200b-\\u200f\\u2028-\\u202e\\u2060-\\u206f\\ufeff]',
);
final _loneSurrogate = RegExp(
  '[\\ud800-\\udbff](?![\\udc00-\\udfff])|(?<![\\ud800-\\udbff])[\\udc00-\\udfff]',
);
final _device = RegExp(
  r'^(?:con|prn|aux|nul|conin\$|conout\$|com[0-9\u00b9\u00b2\u00b3]|lpt[0-9\u00b9\u00b2\u00b3]) *(?:\.|$)',
  caseSensitive: false,
);

/// [name], a server's word for a file, as one name every platform takes: its
/// last segment, with nothing that leaves a folder, hides or reorders its
/// end, or names a device. A long one is cut before its extension.
String exportFileName(String name) {
  var safe = name
      .split(_separators)
      .last
      .replaceAll(_loneSurrogate, '')
      .replaceAll(_refused, '_')
      .replaceFirst(RegExp(r'[. ]+$'), '')
      .trimLeft();
  if (safe.isEmpty) return 'file';
  if (_device.hasMatch(safe)) safe = '_$safe';
  if (utf8.encode(safe).length <= _maxNameBytes) return safe;
  final dot = safe.lastIndexOf('.');
  final extension = dot > 0 ? safe.substring(dot) : '';
  if (extension.isNotEmpty &&
      utf8.encode(extension).length <= _maxExtensionBytes) {
    final room = _maxNameBytes - utf8.encode(extension).length;
    return '${_cut(safe.substring(0, dot), room)}$extension';
  }
  // Cut without its real end, no dot may make up another extension.
  return _cut(safe, _maxNameBytes).replaceAll('.', '_');
}

/// [exportFileName] in plain ASCII, for a copy handed to another program.
String openFileName(String name) {
  final plain = exportFileName(name).replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
  return plain.startsWith(RegExp('[.-]')) ? '_$plain' : plain;
}

String _cut(String text, int bytes) {
  final kept = StringBuffer();
  var used = 0;
  for (final rune in text.runes) {
    final character = String.fromCharCode(rune);
    used += utf8.encode(character).length;
    if (used > bytes) break;
    kept.write(character);
  }
  return '$kept';
}
