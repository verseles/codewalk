import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../media/attachment_sniff.dart';
import '../sessions/session_project_files.dart';
import 'markdown_image_source.dart';

/// Allowed raster image MIME types sniffed from magic bytes (#561).
/// SVG, HTML, PDF, and arbitrary binaries are rejected.
const allowedMarkdownImageMimes = <String>{
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
};

/// Why a Markdown image could not be loaded or decoded.
enum MarkdownImageFailure {
  unsupported,
  unavailable,
  notFound,
  tooLarge,
  tooManyPixels,
  invalidImage,
  unauthorized,
  rateLimited,
  timeout,
  network,
  cancelled,
  stale,
}

final class MarkdownImageException implements Exception {
  const MarkdownImageException(this.failure, {this.size});
  final MarkdownImageFailure failure;

  /// The size the site told of one too large, when it did.
  final int? size;

  @override
  String toString() => 'MarkdownImageException(${failure.name})';
}

/// Validated raster image bytes ready for bounded in-memory display.
final class MarkdownImageData {
  MarkdownImageData({
    required Uint8List bytes,
    required this.mimeType,
    required this.width,
    required this.height,
  }) : bytes = Uint8List.fromList(bytes);

  final Uint8List bytes;
  final String mimeType;
  final int width;
  final int height;
}

/// The type of [bytes] when their signature is one of a picture shown here;
/// null for anything else, whatever its name (#690).
String? markdownImageMime(Uint8List bytes) {
  final head = bytes.length > 64 ? Uint8List.sublistView(bytes, 0, 64) : bytes;
  final mime = sniffAttachmentMime(head, byteSize: bytes.length);
  return allowedMarkdownImageMimes.contains(mime) ? mime : null;
}

/// Validates [bytes] by magic-byte signature, byte cap, and probed pixel area
/// before any Flutter image decode is attempted (#561).
MarkdownImageData validateMarkdownImageBytes(
  Uint8List bytes, {
  int maxBytes = maxMarkdownImageBytes,
  int maxPixels = maxMarkdownImagePixels,
}) {
  if (bytes.isEmpty) {
    throw const MarkdownImageException(MarkdownImageFailure.invalidImage);
  }
  if (bytes.length > maxBytes) {
    throw const MarkdownImageException(MarkdownImageFailure.tooLarge);
  }
  final mime = markdownImageMime(bytes);
  if (mime == null) {
    throw const MarkdownImageException(MarkdownImageFailure.invalidImage);
  }
  final dims = probeImageDimensions(bytes, mime);
  if (dims == null || dims.width <= 0 || dims.height <= 0) {
    throw const MarkdownImageException(MarkdownImageFailure.invalidImage);
  }
  if (dims.width * dims.height > maxPixels) {
    throw const MarkdownImageException(MarkdownImageFailure.tooManyPixels);
  }
  return MarkdownImageData(
    bytes: bytes,
    mimeType: mime,
    width: dims.width,
    height: dims.height,
  );
}

/// A cancellable image read operation.
abstract interface class MarkdownImageRead<T> {
  Future<T> get result;
  void cancel();
}

/// Fetches external `http`/`https` image bytes through an uncredentialed
/// transport separate from any OpenCode server binding (#561).
abstract interface class ExternalImageFetcher {
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes});
}

/// Bounded in-memory LRU cache, concurrency limiter, and in-flight deduplicator
/// for Markdown timeline images (#561).
///
/// Local keys are scoped to the [ProjectFiles] instance and root so a server
/// binding or project switch never reuses bytes from another host/project.
final class MarkdownImageCache {
  MarkdownImageCache({
    this.maxEntries = 48,
    this.maxTotalBytes = 32 * 1024 * 1024,
    this.maxConcurrentLoads = 4,
  }) : assert(maxEntries > 0 && maxTotalBytes > 0 && maxConcurrentLoads > 0);

  final int maxEntries;
  final int maxTotalBytes;
  final int maxConcurrentLoads;

  final _entries = <Object, MarkdownImageData>{};
  final _inFlight = <Object, _InFlightLoad>{};
  final _queue = Queue<_InFlightLoad>();
  int _activeLoads = 0;
  int _totalBytes = 0;
  bool _disposed = false;

  int get length => _entries.length;
  int get totalBytes => _totalBytes;
  int get activeLoadCount => _activeLoads;
  int get queuedLoadCount => _queue.length;

  Object _localKey(ProjectFiles files, String relativePath) =>
      _LocalImageKey(files, files.root, relativePath);

  Object _externalKey(Uri uri) => _ExternalImageKey(
    (uri.hasFragment ? uri.removeFragment() : uri).toString(),
  );

  /// Returns cached image bytes without starting a load, updating LRU recency.
  MarkdownImageData? peekLocal(ProjectFiles files, String relativePath) =>
      _peek(_localKey(files, relativePath));

  /// Returns cached external image bytes without starting a load.
  MarkdownImageData? peekExternal(Uri uri) => _peek(_externalKey(uri));

  MarkdownImageData? _peek(Object key) {
    if (_disposed) return null;
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value;
    return value;
  }

  /// Loads a project-local image through [files.read], sharing concurrent
  /// reads and caching validated bytes.
  MarkdownImageRead<MarkdownImageData> loadLocal(
    ProjectFiles files,
    String relativePath, {
    bool forceReload = false,
  }) => _load(
    _localKey(files, relativePath),
    forceReload: forceReload,
    start: () {
      final read = files.read(relativePath, maxBytes: maxMarkdownImageBytes);
      return _MappedRead(
        cancel: read.cancel,
        future: read.result.then(
          (file) => validateMarkdownImageBytes(file.bytes),
          onError: (Object error) => throw _mapLocalError(error),
        ),
      );
    },
  );

  /// Loads an external `http`/`https` image through [fetcher], sharing
  /// concurrent reads and caching validated bytes.
  MarkdownImageRead<MarkdownImageData> loadExternal(
    ExternalImageFetcher fetcher,
    Uri uri, {
    bool forceReload = false,
  }) {
    final fetchUri = uri.hasFragment ? uri.removeFragment() : uri;
    return _load(
      _externalKey(fetchUri),
      forceReload: forceReload,
      start: () {
        final read = fetcher.fetch(fetchUri, maxBytes: maxMarkdownImageBytes);
        return _MappedRead(
          cancel: read.cancel,
          future: read.result.then(
            validateMarkdownImageBytes,
            onError: (Object error) => throw _mapExternalError(error),
          ),
        );
      },
    );
  }

  MarkdownImageRead<MarkdownImageData> _load(
    Object key, {
    required bool forceReload,
    required _MappedRead Function() start,
  }) {
    if (_disposed) {
      return const _FailedRead(MarkdownImageFailure.cancelled);
    }
    if (forceReload) {
      _evictKey(key);
    } else {
      final cached = _peek(key);
      if (cached != null) return _ImmediateRead(cached);
    }

    final existing = _inFlight[key];
    if (existing != null) {
      return existing.attach(() => _onAllWaitersCancelled(existing));
    }
    final created = _InFlightLoad(key, start);
    _inFlight[key] = created;
    final waiter = created.attach(() => _onAllWaitersCancelled(created));
    _enqueueOrStart(created);
    return waiter;
  }

  void _enqueueOrStart(_InFlightLoad load) {
    if (_disposed || load.settled) return;
    if (_activeLoads < maxConcurrentLoads) {
      _startLoad(load);
    } else {
      _queue.addLast(load);
    }
  }

  void _startLoad(_InFlightLoad load) {
    if (_disposed || load.settled) return;
    _activeLoads++;
    load.slotHeld = true;
    final _MappedRead raw;
    try {
      raw = load.begin();
    } on Object catch (error) {
      _finishError(load, error);
      return;
    }
    unawaited(
      raw.future.then(
        (data) => _finishSuccess(load, data),
        onError: (Object error) => _finishError(load, error),
      ),
    );
  }

  void _finishSuccess(_InFlightLoad load, MarkdownImageData data) {
    if (identical(_inFlight[load.key], load)) {
      _inFlight.remove(load.key);
    }
    _releaseSlot(load);
    if (!_disposed && !load.cancelled) {
      _put(load.key, data);
    }
    load.complete(data);
  }

  void _finishError(_InFlightLoad load, Object error) {
    if (identical(_inFlight[load.key], load)) {
      _inFlight.remove(load.key);
    }
    _releaseSlot(load);
    load.completeError(
      error is MarkdownImageException
          ? error
          : const MarkdownImageException(MarkdownImageFailure.unavailable),
    );
  }

  void _onAllWaitersCancelled(_InFlightLoad load) {
    if (identical(_inFlight[load.key], load)) {
      _inFlight.remove(load.key);
    }
    _queue.remove(load);
    _releaseSlot(load);
  }

  void _releaseSlot(_InFlightLoad load) {
    if (!load.slotHeld) return;
    load.slotHeld = false;
    _activeLoads--;
    _pumpQueue();
  }

  void _pumpQueue() {
    while (!_disposed &&
        _activeLoads < maxConcurrentLoads &&
        _queue.isNotEmpty) {
      final next = _queue.removeFirst();
      if (next.settled) continue;
      _startLoad(next);
    }
  }

  void _put(Object key, MarkdownImageData data) {
    final size = data.bytes.length;
    if (size > maxTotalBytes) return;
    _evictKey(key);
    _entries[key] = data;
    _totalBytes += size;
    while (_entries.length > maxEntries || _totalBytes > maxTotalBytes) {
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey)!;
      _totalBytes -= removed.bytes.length;
    }
  }

  void _evictKey(Object key) {
    final existing = _entries.remove(key);
    if (existing != null) _totalBytes -= existing.bytes.length;
  }

  void clear() {
    _entries.clear();
    _totalBytes = 0;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _queue.clear();
    for (final load in _inFlight.values.toList()) {
      load.slotHeld = false;
      load.cancelAll();
    }
    _inFlight.clear();
    _activeLoads = 0;
    clear();
  }
}

MarkdownImageException _mapLocalError(Object error) {
  if (error is MarkdownImageException) return error;
  if (error is ProjectFileException) {
    return MarkdownImageException(switch (error.failure) {
      ProjectFileFailure.invalid => MarkdownImageFailure.unsupported,
      ProjectFileFailure.notFound => MarkdownImageFailure.notFound,
      ProjectFileFailure.tooLarge => MarkdownImageFailure.tooLarge,
      ProjectFileFailure.unauthorized => MarkdownImageFailure.unauthorized,
      ProjectFileFailure.rateLimited => MarkdownImageFailure.rateLimited,
      ProjectFileFailure.timeout => MarkdownImageFailure.timeout,
      ProjectFileFailure.cancelled => MarkdownImageFailure.cancelled,
      ProjectFileFailure.stale => MarkdownImageFailure.stale,
      ProjectFileFailure.unavailable ||
      ProjectFileFailure.unknownSize ||
      ProjectFileFailure.incompatible => MarkdownImageFailure.unavailable,
    });
  }
  return const MarkdownImageException(MarkdownImageFailure.unavailable);
}

MarkdownImageException _mapExternalError(Object error) {
  if (error is MarkdownImageException) return error;
  return const MarkdownImageException(MarkdownImageFailure.network);
}

final class _LocalImageKey {
  const _LocalImageKey(this.scope, this.root, this.path);
  final Object scope;
  final String root;
  final String path;

  @override
  bool operator ==(Object other) =>
      other is _LocalImageKey &&
      identical(scope, other.scope) &&
      root == other.root &&
      path == other.path;

  @override
  int get hashCode => Object.hash(identityHashCode(scope), root, path);
}

final class _ExternalImageKey {
  const _ExternalImageKey(this.url);
  final String url;

  @override
  bool operator ==(Object other) =>
      other is _ExternalImageKey && url == other.url;

  @override
  int get hashCode => url.hashCode;
}

final class _MappedRead {
  const _MappedRead({required this.future, required this.cancel});
  final Future<MarkdownImageData> future;
  final void Function() cancel;
}

final class _InFlightLoad {
  _InFlightLoad(this.key, this._start);

  final Object key;
  final _MappedRead Function() _start;
  _MappedRead? _raw;
  final _waiters = <_WaiterRead>[];
  bool _settled = false;
  bool cancelled = false;
  bool slotHeld = false;

  bool get settled => _settled;

  _MappedRead begin() => _raw = _start();

  MarkdownImageRead<MarkdownImageData> attach(void Function() onAllCancelled) {
    final waiter = _WaiterRead(this, onAllCancelled);
    _waiters.add(waiter);
    return waiter;
  }

  void _detach(_WaiterRead waiter, void Function() onAllCancelled) {
    if (!_waiters.remove(waiter)) return;
    if (_waiters.isEmpty && !_settled) {
      cancelled = true;
      _settled = true;
      _raw?.cancel();
      onAllCancelled();
    }
  }

  void complete(MarkdownImageData data) {
    if (_settled) return;
    _settled = true;
    for (final waiter in _waiters.toList()) {
      waiter._resolve(data);
    }
    _waiters.clear();
  }

  void completeError(MarkdownImageException error) {
    if (_settled) return;
    _settled = true;
    for (final waiter in _waiters.toList()) {
      waiter._reject(error);
    }
    _waiters.clear();
  }

  void cancelAll() {
    if (_settled) return;
    cancelled = true;
    _settled = true;
    for (final waiter in _waiters.toList()) {
      waiter._reject(
        const MarkdownImageException(MarkdownImageFailure.cancelled),
      );
    }
    _waiters.clear();
    _raw?.cancel();
  }
}

final class _WaiterRead implements MarkdownImageRead<MarkdownImageData> {
  _WaiterRead(this._owner, this._onAllCancelled);

  final _InFlightLoad _owner;
  final void Function() _onAllCancelled;
  final _completer = Completer<MarkdownImageData>();

  @override
  Future<MarkdownImageData> get result => _completer.future;

  void _resolve(MarkdownImageData data) {
    if (!_completer.isCompleted) _completer.complete(data);
  }

  void _reject(MarkdownImageException error) {
    if (!_completer.isCompleted) _completer.completeError(error);
  }

  @override
  void cancel() {
    if (_completer.isCompleted) return;
    _completer.completeError(
      const MarkdownImageException(MarkdownImageFailure.cancelled),
    );
    _owner._detach(this, _onAllCancelled);
  }
}

final class _ImmediateRead implements MarkdownImageRead<MarkdownImageData> {
  _ImmediateRead(MarkdownImageData data) : result = Future.value(data);

  @override
  final Future<MarkdownImageData> result;

  @override
  void cancel() {}
}

final class _FailedRead implements MarkdownImageRead<MarkdownImageData> {
  const _FailedRead(this._failure);
  final MarkdownImageFailure _failure;

  @override
  Future<MarkdownImageData> get result =>
      Future.error(MarkdownImageException(_failure));

  @override
  void cancel() {}
}
