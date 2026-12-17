import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:tinyasr/tinyasr.dart';

import '../../shared/voice/local_stt.dart';
import '../../shared/voice/stt_model_catalog.dart';
import 'stt_model_installer_io.dart';

/// The model under the app's support folder, in `stt/` (#625).
SttModelStore? createSttModelStore() => _IoSttModelStore();

final class _IoSttModelStore implements SttModelStore {
  SttModelInstaller? _installer;
  Future<SttModelInstaller>? _opening;
  String? _root;

  /// One installer, even for calls that overlap while it is made, so a
  /// cancel always reaches the one installing.
  Future<SttModelInstaller> _open() => _opening ??=
      () async {
        final support = await getApplicationSupportDirectory();
        final root = '${support.path}${Platform.pathSeparator}stt';
        _root = root;
        return _installer = SttModelInstaller(Directory(root));
      }().catchError((Object error) {
        _opening = null;
        throw error;
      });

  /// A build without the tinyasr library cannot run its models.
  static final _tinyasr = () {
    try {
      return tinyAsrVersion() > 0;
    } on Object {
      return false;
    }
  }();

  @override
  bool supports(SttModel model) =>
      model.engine != SttEngineKind.tinyasr || _tinyasr;

  @override
  Future<bool> installed(SttModel model) async =>
      (await _open()).installed(model);

  @override
  Future<void> install(
    SttModel model, {
    void Function(int received, int total)? onProgress,
  }) async => (await _open()).install(model, onProgress: onProgress);

  @override
  void cancel() => _installer?.cancel();

  @override
  Future<void> remove(SttModel model) async => (await _open()).remove(model);

  @override
  String directory(SttModel model) =>
      '${_root ?? ''}${Platform.pathSeparator}${model.id}';

  @override
  Future<bool> fits(SttModel model) async {
    if (!Platform.isAndroid || model.minMemoryKb == 0) return true;
    try {
      return memoryFits(
        await File('/proc/meminfo').readAsString(),
        model.minMemoryKb,
      );
    } on FileSystemException {
      return true;
    }
  }

  @override
  Future<String?> recorder() async {
    if (!Platform.isLinux) return Platform.isWindows ? 'wasapi' : 'app';
    for (final tool in const ['pw-record', 'parecord', 'arecord']) {
      try {
        // The shell's own lookup, as `which` may not be installed.
        final found = await Process.run('sh', ['-c', 'command -v $tool']);
        if (found.exitCode == 0) return tool;
      } on ProcessException {
        return null;
      }
    }
    return null;
  }
}

/// Whether a `/proc/meminfo` text names at least [needed] kB in total; one
/// that does not say does not stand in the way.
bool memoryFits(String meminfo, int needed) {
  final total = RegExp(r'MemTotal:\s*(\d+) kB').firstMatch(meminfo)?.group(1);
  return total == null || int.parse(total) >= needed;
}
