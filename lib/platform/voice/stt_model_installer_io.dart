import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';

import '../../shared/voice/stt_model_catalog.dart';

/// Why a model install stopped (#625).
enum SttInstallFailure { network, http, host, digest, extract, cancelled }

final class SttInstallException implements Exception {
  const SttInstallException(this.failure);
  final SttInstallFailure failure;

  @override
  String toString() => 'SttInstallException(${failure.name})';
}

/// Downloads, verifies and unpacks a local speech model (#625, ADR-069).
///
/// The archive streams to `<root>/<id>.download` and resumes from there; its
/// SHA-256 must match the catalog before anything is extracted; extraction
/// runs in an isolate and keeps only the model's four files, by name, so no
/// entry can write outside the target; they are staged in `<id>.partial`
/// and renamed into `<id>` at once.
final class SttModelInstaller {
  SttModelInstaller(this.root, {HttpClient? client, this.maxRedirects = 3})
    : _client = client ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 15);
  }

  final Directory root;
  final HttpClient _client;
  final int maxRedirects;
  HttpClientRequest? _request;
  void Function()? _stopBody;
  bool _cancelled = false;

  static const _headerTimeout = Duration(seconds: 30);

  /// Where [model] lives once installed.
  Directory directory(SttModel model) => Directory(_join(root.path, model.id));

  /// Whether [model]'s files are all there.
  Future<bool> installed(SttModel model) async {
    final dir = directory(model);
    for (final name in model.files) {
      if (!File(_join(dir.path, name)).existsSync()) return false;
    }
    return true;
  }

  /// Installs [model], reporting the bytes received so far.
  Future<void> install(
    SttModel model, {
    void Function(int received, int total)? onProgress,
  }) async {
    _cancelled = false;
    await root.create(recursive: true);
    final archive = File(_join(root.path, '${model.id}.download'));
    await _download(model, archive, onProgress);
    _checkCancelled();
    if (await _digest(archive) != model.sha256) {
      await archive.delete();
      throw const SttInstallException(SttInstallFailure.digest);
    }
    _checkCancelled();
    final staging = Directory(_join(root.path, '${model.id}.partial'));
    try {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
      await staging.create(recursive: true);
      final ok = await Isolate.run(
        () => _extract(archive.path, staging.path, model.files),
      );
      if (!ok) throw const SttInstallException(SttInstallFailure.extract);
      final target = directory(model);
      if (target.existsSync()) target.deleteSync(recursive: true);
      await staging.rename(target.path);
    } on SttInstallException {
      rethrow;
    } on Object {
      // A full disk, most likely; the verified archive stays for a retry.
      throw const SttInstallException(SttInstallFailure.extract);
    } finally {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    }
    await archive.delete();
  }

  /// Stops a running install; what was downloaded stays to resume.
  void cancel() {
    _cancelled = true;
    _request?.abort();
    _stopBody?.call();
  }

  /// Removes [model] and anything it left behind.
  Future<void> remove(SttModel model) async {
    for (final entry in [
      directory(model),
      Directory(_join(root.path, '${model.id}.partial')),
    ]) {
      if (entry.existsSync()) entry.deleteSync(recursive: true);
    }
    final archive = File(_join(root.path, '${model.id}.download'));
    if (archive.existsSync()) archive.deleteSync();
  }

  void close() => _client.close(force: true);

  void _checkCancelled() {
    if (_cancelled) {
      throw const SttInstallException(SttInstallFailure.cancelled);
    }
  }

  Future<void> _download(
    SttModel model,
    File archive,
    void Function(int received, int total)? onProgress,
  ) async {
    var have = archive.existsSync() ? archive.lengthSync() : 0;
    if (have >= model.bytes) {
      onProgress?.call(have, model.bytes);
      return;
    }
    var uri = model.archive;
    for (var hop = 0; ; hop++) {
      _checkCancelled();
      if (uri.scheme != 'https' || !sttDownloadHosts.contains(uri.host)) {
        throw const SttInstallException(SttInstallFailure.host);
      }
      final HttpClientResponse response;
      try {
        final request = _request = await _client
            .getUrl(uri)
            .timeout(_headerTimeout);
        _checkCancelled();
        request.followRedirects = false;
        if (have > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        }
        response = await request.close().timeout(_headerTimeout);
      } on TimeoutException {
        _request?.abort();
        _checkCancelled();
        throw const SttInstallException(SttInstallFailure.network);
      } on IOException {
        _checkCancelled();
        throw const SttInstallException(SttInstallFailure.network);
      }
      if (response.isRedirect) {
        await response.drain<void>().timeout(_headerTimeout, onTimeout: () {});
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || hop >= maxRedirects) {
          throw const SttInstallException(SttInstallFailure.http);
        }
        uri = uri.resolve(location);
        continue;
      }
      // A server that ignores the range sends the whole file again.
      if (response.statusCode == 200) {
        have = 0;
      } else if (response.statusCode != 206) {
        await response.drain<void>().timeout(_headerTimeout, onTimeout: () {});
        throw const SttInstallException(SttInstallFailure.http);
      }
      final sink = archive.openWrite(
        mode: have == 0 ? FileMode.write : FileMode.append,
      );
      // Read by hand, so a cancel ends it at once, even mid-stall.
      final body = Completer<void>();
      var overshot = false;
      final subscription = response
          .timeout(const Duration(seconds: 30))
          .listen(
            null,
            onError: (Object error) {
              if (!body.isCompleted) body.completeError(error);
            },
            onDone: () {
              if (!body.isCompleted) body.complete();
            },
            cancelOnError: true,
          );
      subscription.onData((chunk) {
        have += chunk.length;
        if (have > model.bytes) {
          overshot = true;
          unawaited(subscription.cancel());
          if (!body.isCompleted) {
            body.completeError(
              const SttInstallException(SttInstallFailure.digest),
            );
          }
          return;
        }
        sink.add(chunk);
        onProgress?.call(have, model.bytes);
      });
      _stopBody = () {
        unawaited(subscription.cancel());
        if (!body.isCompleted) {
          body.completeError(
            const SttInstallException(SttInstallFailure.cancelled),
          );
        }
      };
      try {
        await body.future;
      } on SttInstallException {
        rethrow;
      } on TimeoutException {
        throw const SttInstallException(SttInstallFailure.network);
      } on IOException {
        _checkCancelled();
        throw const SttInstallException(SttInstallFailure.network);
      } finally {
        _stopBody = null;
        await sink.close();
        _request = null;
        // Longer than the model: the next try starts over.
        if (overshot && archive.existsSync()) archive.deleteSync();
      }
      return;
    }
  }

  static Future<String> _digest(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();
}

/// Unpacks the `.tar.bz2` at [archivePath] into [target], keeping only the
/// entries whose file names are [keep]; true when all of them were found.
bool _extract(String archivePath, String target, List<String> keep) {
  final tarPath = _join(target, 'model.tar');
  final input = InputFileStream(archivePath);
  try {
    final output = OutputFileStream(tarPath);
    try {
      BZip2Decoder().decodeStream(input, output);
    } finally {
      output.closeSync();
    }
  } on Object {
    return false;
  } finally {
    input.closeSync();
  }
  final tar = InputFileStream(tarPath);
  final found = <String>{};
  try {
    final archive = TarDecoder().decodeStream(tar);
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final name = entry.name.split('/').last;
      if (!keep.contains(name) || found.contains(name)) continue;
      final out = OutputFileStream(_join(target, name));
      try {
        entry.writeContent(out);
      } finally {
        out.closeSync();
      }
      found.add(name);
    }
  } on Object {
    return false;
  } finally {
    tar.closeSync();
    final file = File(tarPath);
    if (file.existsSync()) file.deleteSync();
  }
  return found.length == keep.length;
}

String _join(String a, String b) => '$a${Platform.pathSeparator}$b';
