import 'dart:io';

import '../../shared/releases/apk_download_policy.dart';
import '../../shared/releases/apk_update.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/releases/update_selector.dart';

/// Downloads exactly [candidate], checked against the manifest and the
/// checksums of its own release. [archivePath] says where, once those are
/// known to be good. Null when [isClosed] ended it.
Future<({String path, String sha256})?> fetchDesktopArchive(
  ApkAssetFetcher fetcher,
  UpdateCandidate candidate, {
  required String expectedName,
  required Future<String> Function() archivePath,
  required bool Function() isClosed,
  required void Function(DesktopUpdateStatus status, double progress)
  onProgress,
}) async {
  final name = candidate.assetUrl.pathSegments.last;
  if (name != expectedName ||
      !isExactReleaseAssetUri(
        candidate.assetUrl,
        tag: candidate.tag,
        name: name,
      )) {
    throw const DesktopUpdateException(DesktopUpdateFailure.integrity);
  }
  final sums = await fetcher.fetchText(
    releaseAssetUri(candidate.tag, releaseChecksumsAssetName),
  );
  final body = await fetcher.fetchText(
    releaseAssetUri(candidate.tag, releaseManifestAssetName),
  );
  final asset = parseDesktopAssetManifest(
    body,
    sums,
    tag: candidate.tag,
    assetName: name,
  );
  if (asset == null) {
    throw const DesktopUpdateException(DesktopUpdateFailure.integrity);
  }
  if (isClosed()) return null;
  final path = await archivePath();
  onProgress(DesktopUpdateStatus.downloading, 0);
  var lastProgress = 0.0;
  DateTime? lastProgressAt;
  final result = await fetcher.download(
    candidate.assetUrl,
    path,
    expectedBytes: asset.size,
    expectedSha256: asset.sha256,
    isCancelled: isClosed,
    onProgress: (received, total) {
      final next = total == null || total == 0 ? 0.0 : received / total;
      final now = DateTime.now();
      if (shouldNotifyApkProgress(
        previous: lastProgress,
        next: next,
        lastNotifiedAt: lastProgressAt,
        now: now,
      )) {
        lastProgress = next;
        lastProgressAt = now;
        onProgress(DesktopUpdateStatus.downloading, next);
      }
    },
  );
  if (isClosed()) return null;
  onProgress(DesktopUpdateStatus.verifying, 1);
  if (result.bytes != asset.size || result.sha256 != asset.sha256) {
    await File(path).delete();
    throw const DesktopUpdateException(DesktopUpdateFailure.integrity);
  }
  return (path: path, sha256: asset.sha256);
}

/// Deletes the archive and what the download kept beside it.
Future<void> deleteDesktopArchive(String path) async {
  await File(path).delete();
  final sidecar = File('$path.json');
  if (sidecar.existsSync()) await sidecar.delete();
}

DesktopUpdateFailure desktopDownloadFailure(ApkUpdateFailure failure) =>
    switch (failure) {
      ApkUpdateFailure.storage => DesktopUpdateFailure.storage,
      ApkUpdateFailure.http => DesktopUpdateFailure.http,
      ApkUpdateFailure.tooLarge => DesktopUpdateFailure.tooLarge,
      _ => DesktopUpdateFailure.network,
    };
