import 'dart:convert';

import 'apk_download_policy.dart';
import 'apk_integrity.dart';
import 'update_selector.dart';

({String sha256, int size})? parseDesktopAssetManifest(
  String body,
  String sums, {
  required String tag,
  required String assetName,
}) {
  final architecture = switch (assetName) {
    'codewalk-linux-x64.tar.gz' => 'x64',
    'codewalk-linux-arm64.tar.gz' => 'arm64',
    'codewalk-windows-x64.zip' => 'x64',
    _ => null,
  };
  if (architecture == null || !tag.startsWith('v2.')) return null;
  try {
    final raw = jsonDecode(body);
    if (raw is! Map ||
        raw['schema'] != 1 ||
        raw['tag'] != tag ||
        raw['version'] != tag.substring(1) ||
        raw['assets'] is! Map) {
      return null;
    }
    final asset = (raw['assets'] as Map)[assetName];
    final digest = parseSha256Sums(sums, assetName);
    if (digest == null ||
        asset is! Map ||
        asset['sha256'] != digest ||
        asset['architecture'] != architecture ||
        asset['size'] is! int ||
        (asset['size'] as int) <= 0 ||
        (asset['size'] as int) > maxApkBytes) {
      return null;
    }
    return (sha256: digest, size: asset['size'] as int);
  } on FormatException {
    return null;
  }
}

enum DesktopUpdateStatus {
  idle,
  downloading,
  verifying,
  installing,
  ready,
  failed,
}

enum DesktopUpdateFailure {
  unavailable,
  network,
  http,
  tooLarge,
  integrity,
  storage,
  install,
  restart,

  /// Another CodeWalk window runs from the same installation.
  otherWindow,

  /// The update was not put in place after the app closed (Windows).
  notApplied,
}

final class DesktopUpdateException implements Exception {
  const DesktopUpdateException(this.failure);
  final DesktopUpdateFailure failure;
}

abstract interface class DesktopUpdateInstaller {
  /// Whether [install] only prepares the update, which [restart] puts in place.
  bool get appliesOnRestart;

  /// The release the last restart could not put in place, told once.
  Future<String?> takeFailedTag();

  Future<bool> available();
  Future<void> install(
    UpdateCandidate candidate, {
    required void Function(DesktopUpdateStatus status, double progress)
    onProgress,
  });

  /// True when the app can close. Throws a [DesktopUpdateException] when it
  /// knows why not.
  Future<bool> restart();
  void close();
}
