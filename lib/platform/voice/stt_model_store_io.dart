import 'dart:io';

import 'package:path_provider/path_provider.dart';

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
  Future<String?> recorder() async {
    if (!Platform.isLinux) return Platform.isWindows ? 'wasapi' : null;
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
