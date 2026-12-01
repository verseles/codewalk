import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../shared/rendering/markdown_image_loader.dart';

/// Creates the native `dart:io` external image fetcher (#561).
ExternalImageFetcher createExternalImageFetcher() =>
    const IoExternalImageFetcher();

/// Uncredentialed `dart:io` HTTP(S) image fetcher: never borrows any OpenCode
/// endpoint transport, credentials, cookies, or referrer, never follows
/// redirects, and enforces [maxBytes] on the wire stream.
final class IoExternalImageFetcher implements ExternalImageFetcher {
  const IoExternalImageFetcher({
    this.connectionTimeout = const Duration(seconds: 10),
    this.deadline = const Duration(seconds: 20),
  });

  final Duration connectionTimeout;
  final Duration deadline;

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      _IoImageFetch(
        uri,
        maxBytes: maxBytes,
        connectionTimeout: connectionTimeout,
        deadline: deadline,
      );
}

final class _IoImageFetch implements MarkdownImageRead<Uint8List> {
  _IoImageFetch(
    this._uri, {
    required int maxBytes,
    required Duration connectionTimeout,
    required Duration deadline,
  }) : _maxBytes = maxBytes {
    _client = HttpClient()..connectionTimeout = connectionTimeout;
    _timer = Timer(
      deadline,
      () => _fail(const MarkdownImageException(MarkdownImageFailure.timeout)),
    );
    unawaited(_run());
  }

  final Uri _uri;
  final int _maxBytes;
  late final HttpClient _client;
  Timer? _timer;
  final _completer = Completer<Uint8List>();
  bool _settled = false;

  @override
  Future<Uint8List> get result => _completer.future;

  @override
  void cancel() {
    _fail(const MarkdownImageException(MarkdownImageFailure.cancelled));
  }

  Future<void> _run() async {
    if (_maxBytes <= 0 ||
        (!_uri.isScheme('http') && !_uri.isScheme('https')) ||
        !_uri.hasAuthority ||
        _uri.host.trim().isEmpty ||
        _uri.userInfo.isNotEmpty) {
      _fail(const MarkdownImageException(MarkdownImageFailure.unsupported));
      return;
    }
    StreamSubscription<List<int>>? subscription;
    try {
      final target = _uri.hasFragment ? _uri.removeFragment() : _uri;
      final request = await _client.getUrl(target);
      if (_settled) return;
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'image/png, image/jpeg, image/gif, image/webp',
      );
      final response = await request.close();
      if (_settled) return;
      if (response.statusCode != HttpStatus.ok) {
        unawaited(response.drain<void>().catchError((Object _) {}));
        _fail(MarkdownImageException(_statusFailure(response.statusCode)));
        return;
      }
      if (response.contentLength > _maxBytes) {
        unawaited(response.drain<void>().catchError((Object _) {}));
        _fail(const MarkdownImageException(MarkdownImageFailure.tooLarge));
        return;
      }
      final builder = BytesBuilder(copy: false);
      final done = Completer<Uint8List>();
      subscription = response.listen(
        (chunk) {
          if (_settled) return;
          if (builder.length + chunk.length > _maxBytes) {
            if (!done.isCompleted) {
              done.completeError(
                const MarkdownImageException(MarkdownImageFailure.tooLarge),
              );
            }
            return;
          }
          builder.add(chunk);
        },
        onError: (Object _) {
          if (!done.isCompleted) {
            done.completeError(
              const MarkdownImageException(MarkdownImageFailure.network),
            );
          }
        },
        onDone: () {
          if (!done.isCompleted) done.complete(builder.takeBytes());
        },
        cancelOnError: true,
      );
      final bytes = await done.future;
      _succeed(bytes);
    } on MarkdownImageException catch (error) {
      _fail(error);
    } on TimeoutException {
      _fail(const MarkdownImageException(MarkdownImageFailure.timeout));
    } on Object {
      _fail(const MarkdownImageException(MarkdownImageFailure.network));
    } finally {
      if (subscription != null) {
        unawaited(subscription.cancel().catchError((Object _) {}));
      }
    }
  }

  void _succeed(Uint8List bytes) {
    if (_settled) return;
    _settled = true;
    _cleanup();
    if (!_completer.isCompleted) _completer.complete(bytes);
  }

  void _fail(MarkdownImageException error) {
    if (_settled) return;
    _settled = true;
    _cleanup();
    if (!_completer.isCompleted) _completer.completeError(error);
  }

  void _cleanup() {
    _timer?.cancel();
    _timer = null;
    _client.close(force: true);
  }
}

MarkdownImageFailure _statusFailure(int statusCode) => switch (statusCode) {
  HttpStatus.unauthorized ||
  HttpStatus.forbidden => MarkdownImageFailure.unauthorized,
  HttpStatus.notFound || HttpStatus.gone => MarkdownImageFailure.notFound,
  HttpStatus.tooManyRequests => MarkdownImageFailure.rateLimited,
  _ => MarkdownImageFailure.unavailable,
};
