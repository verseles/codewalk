/// On-device speech recognition with live words (see README.md). Every call
/// blocks its thread: use it from an isolate of its own.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'src/bindings.dart' as native;

/// The library's version; throws where the app was built without it.
int tinyAsrVersion() => native.version();

final class TinyAsrException implements Exception {
  const TinyAsrException(this.message);
  final String message;

  @override
  String toString() => 'TinyAsrException($message)';
}

/// A loaded recognizer and its voice detector; [free] ends it, after every
/// session of it.
final class TinyAsrModels {
  TinyAsrModels._(this._models);

  /// Loads the uncompressed model files, which the library checks and copies;
  /// throws [TinyAsrException] for one it refuses.
  factory TinyAsrModels.load({
    required String recognizer,
    required String voiceDetector,
    int threads = 1,
  }) => using((arena) {
    final (asr, asrLength) = _read(arena, recognizer);
    final (vad, vadLength) = _read(arena, voiceDetector);
    const errorLength = 256;
    final error = arena<Uint8>(errorLength);
    error[0] = 0;
    final models = native.load(
      asr,
      asrLength,
      vad,
      vadLength,
      error.cast(),
      errorLength,
    );
    if (models == nullptr) {
      throw TinyAsrException(_text(error.cast()));
    }
    native.setThreads(models, threads);
    return TinyAsrModels._(models);
  });

  final Pointer<native.NativeModels> _models;

  /// The languages this model knows, by its own codes.
  List<String> get languages => [
    for (var i = 0; i < native.langCount(_models); i++)
      _text(native.lang(_models, i)),
  ];

  /// A live session in [language], one of [languages]: the library would
  /// recognize an unknown code in every language instead.
  TinyAsrSession session(String language, {bool lowCpu = false}) {
    if (!languages.contains(language)) {
      throw TinyAsrException('the model has no language $language');
    }
    return using((arena) {
      final code = language.toNativeUtf8(allocator: arena);
      final session = native.sessionNew(
        _models,
        code,
        nullptr,
        nullptr,
        0,
        lowCpu ? 1 : 0,
      );
      if (session == nullptr) {
        throw const TinyAsrException('no session');
      }
      return TinyAsrSession._(session);
    });
  }

  void free() => native.free(_models);
}

/// One take. [push] and [finish] answer the events `native/include/tinyasr.h`
/// describes, as decoded JSON.
final class TinyAsrSession {
  TinyAsrSession._(this._session);

  final Pointer<native.NativeSession> _session;

  /// Hears mono 16 kHz [samples] from -1 to 1.
  List<Object?> push(Float32List samples) => using((arena) {
    final buffer = arena<Float>(samples.isEmpty ? 1 : samples.length);
    buffer.asTypedList(samples.length).setAll(0, samples);
    return _events(native.sessionPush(_session, buffer, samples.length));
  });

  List<Object?> finish() => _events(native.sessionFinish(_session));

  void free() => native.sessionFree(_session);

  static List<Object?> _events(Pointer<Utf8> json) =>
      json == nullptr ? const [] : jsonDecode(_text(json)) as List<Object?>;
}

/// Text of the library's, never failing on a cut character.
String _text(Pointer<Utf8> text) => utf8.decode(
  text.cast<Uint8>().asTypedList(text.length),
  allowMalformed: true,
);

/// [path]'s bytes straight into native memory, with no copy on the Dart heap.
(Pointer<Uint8>, int) _read(Arena arena, String path) {
  final file = File(path).openSync();
  try {
    final length = file.lengthSync();
    final buffer = arena<Uint8>(length == 0 ? 1 : length);
    final bytes = buffer.asTypedList(length);
    var read = 0;
    while (read < length) {
      final count = file.readIntoSync(bytes, read);
      if (count == 0) throw TinyAsrException('$path ended early');
      read += count;
    }
    return (buffer, length);
  } finally {
    file.closeSync();
  }
}
