import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';

import '../../shared/media/attachment_picker.dart';
import '../../shared/media/incoming_files.dart';
import 'private_media_folder.dart';

IncomingFilesPort? createIncomingFilesPort() =>
    defaultTargetPlatform == TargetPlatform.iOS ? null : ChannelIncomingFiles();

/// The runners' bridges: `IncomingFilesBridge.kt`, `linux/runner` and
/// `windows/runner/incoming_files`, and `MainFlutterWindow.swift`.
///
/// They tell `over`, `left`, `dropped` (at once) and `files` (what the drop
/// held, once it is known) and answer `accept`, `read` (Android) and
/// `release`. What a drop holds (permissions, streams, copies and their
/// folder) is the runner's, which lets it go at `release` and nowhere else:
/// each drop gets one, also when its files never come.
///
/// A desktop file comes as a path of this computer, which stays here: only its
/// name and bytes go on.
final class ChannelIncomingFiles extends IncomingFilesBase {
  static const _channel = MethodChannel(
    'com.verseles.codewalk/v2-incoming-files',
  );

  /// How the runners name the folders of the copies they make, for files that
  /// exist nowhere else; those an abrupt end left behind go at a later start.
  /// Keep in step with them.
  static const temporaryPrefix = 'cw2_incoming_';

  /// How long another app may take to hand its files over, and to give each
  /// piece of one; a composer never waits forever. The runners give up on a
  /// single slow file sooner, and tell of the others.
  static const _filesWithin = Duration(minutes: 2);
  static const _pieceWithin = Duration(minutes: 1);

  /// How long a desktop path may take to say what it is, as on a network drive
  /// that is gone.
  static const _lookWithin = Duration(seconds: 20);

  final _coming = <int, Completer<IncomingBatch>>{};
  bool _started = false;

  @override
  void listening() {
    _channel.setMethodCallHandler(_told);
    if (_started) return;
    _started = true;
    if (const {
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }.contains(defaultTargetPlatform)) {
      unawaited(
        PrivateMediaFolder(
          temporaryPrefix,
          base: () async => Directory.systemTemp,
        ).sweep(),
      );
    }
  }

  @override
  void acceptedChanged() => _ask('accept', accepted);

  void _ask(String method, Object? arguments) => unawaited(
    _channel.invokeMethod<void>(method, arguments).catchError((_) {}),
  );

  Future<void> _told(MethodCall call) async {
    final data = call.arguments;
    switch (call.method) {
      case 'over':
        final map = data as Map;
        tell(IncomingDragOver(_position(map), mayBeText: map['text'] == true));
      case 'left':
        tell(const IncomingDragLeft());
      case 'dropped':
        final map = data as Map;
        final id = map['id'] as int;
        final coming = _coming[id] = Completer<IncomingBatch>();
        final limit = Timer(_filesWithin, () {
          _coming.remove(id);
          _ask('release', id);
          coming.complete(
            IncomingBatch(refused: const {IncomingRefusal.unreadable}),
          );
        });
        unawaited(coming.future.whenComplete(limit.cancel));
        tell(IncomingDropped(_position(map), coming.future));
      case 'files':
        final map = data as Map;
        final batch = await batchOf(map);
        final coming = _coming.remove(map['id'] as int);
        // Too late: nobody waits for it any more.
        coming == null ? await batch.release() : coming.complete(batch);
    }
  }

  static String _nameOf(String path) => Uri.file(path).pathSegments.last;

  static Offset _position(Map<Object?, Object?> data) => Offset(
    (data['x'] as num?)?.toDouble() ?? 0,
    (data['y'] as num?)?.toDouble() ?? 0,
  );

  @visibleForTesting
  Future<IncomingBatch> batchOf(Map<Object?, Object?> data) async {
    final id = data['id'] as int;
    final refused = {
      for (final reason in (data['refused'] as List?) ?? const [])
        IncomingRefusal.values.asNameMap()[reason] ??
            IncomingRefusal.unreadable,
    };
    // Each on its own, so that one that never answers keeps out no other.
    final looked = await Future.wait([
      for (final (index, entry)
          in ((data['files'] as List?) ?? const []).cast<Map>().indexed)
        _look(id, index, entry).timeout(
          _lookWithin,
          onTimeout: () => (null, IncomingRefusal.unreadable),
        ),
    ]);
    return IncomingBatch(
      files: [for (final (file, _) in looked) ?file],
      refused: {...refused, for (final (_, refusal) in looked) ?refusal},
      release: () async => _ask('release', id),
    );
  }

  /// The file [entry] tells of, or why it is none.
  Future<(PickedAttachmentFile?, IncomingRefusal?)> _look(
    int id,
    int index,
    Map<Object?, Object?> entry,
  ) async {
    final path = entry['path'] as String?;
    final name = entry['name'] as String?;
    if (path == null) {
      return (
        PickedAttachmentFile(
          name: name ?? '',
          byteSize: entry['size'] as int?,
          mimeHint: entry['mime'] as String?,
          openRead: () => _pieces(id, index),
        ),
        null,
      );
    }
    try {
      // A device or a pipe has no end, so only a regular file is opened.
      // Not in one go: it may be on a slow network drive.
      // ignore: avoid_slow_async_io
      return switch (await FileSystemEntity.type(path)) {
        FileSystemEntityType.file => (
          PickedAttachmentFile(
            name: name ?? _nameOf(path),
            byteSize: await File(path).length(),
            openRead: File(path).openRead,
          ),
          null,
        ),
        FileSystemEntityType.directory => (null, IncomingRefusal.folder),
        FileSystemEntityType.notFound => (null, IncomingRefusal.unreadable),
        _ => (null, IncomingRefusal.notAFile),
      };
    } on FileSystemException {
      return (null, IncomingRefusal.unreadable);
    }
  }

  Stream<List<int>> _pieces(int id, int index) async* {
    while (true) {
      final piece = await _channel
          .invokeMethod<Uint8List>('read', {'id': id, 'index': index})
          .timeout(_pieceWithin);
      if (piece == null || piece.isEmpty) return;
      yield piece;
    }
  }
}
