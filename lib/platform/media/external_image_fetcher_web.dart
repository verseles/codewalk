import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../shared/rendering/markdown_image_loader.dart';

/// Creates the browser Fetch external image fetcher (#561).
ExternalImageFetcher createExternalImageFetcher() =>
    const WebExternalImageFetcher();

/// Uncredentialed browser Fetch image fetcher: CORS mode, no cookies, no
/// referrer, no followed redirects, and stream-enforced [maxBytes].
final class WebExternalImageFetcher implements ExternalImageFetcher {
  const WebExternalImageFetcher({this.deadline = const Duration(seconds: 20)});

  final Duration deadline;

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      _WebImageFetch(uri, maxBytes: maxBytes, deadline: deadline);
}

final class _WebImageFetch implements MarkdownImageRead<Uint8List> {
  _WebImageFetch(this._uri, {required int maxBytes, required Duration deadline})
    : _maxBytes = maxBytes {
    _timer = Timer(
      deadline,
      () => _fail(const MarkdownImageException(MarkdownImageFailure.timeout)),
    );
    unawaited(_run());
  }

  final Uri _uri;
  final int _maxBytes;
  final _abort = web.AbortController();
  final _completer = Completer<Uint8List>();
  Timer? _timer;
  web.ReadableStreamDefaultReader? _reader;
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
    try {
      final target = _uri.hasFragment ? _uri.removeFragment() : _uri;
      final headers = web.Headers();
      headers.set('Accept', 'image/png, image/jpeg, image/gif, image/webp');
      final init = web.RequestInit(
        method: 'GET',
        headers: headers,
        mode: 'cors',
        credentials: 'omit',
        redirect: 'manual',
        cache: 'no-store',
        referrerPolicy: 'no-referrer',
        signal: _abort.signal,
      );
      final response = await web.window
          .fetch(target.toString().toJS, init)
          .toDart;
      if (_settled) return;
      if (response.type == 'opaqueredirect' || response.type == 'opaque') {
        _fail(const MarkdownImageException(MarkdownImageFailure.unavailable));
        return;
      }
      if (response.status != 200) {
        _fail(MarkdownImageException(_statusFailure(response.status)));
        return;
      }
      final declared = int.tryParse(
        response.headers.get('content-length') ?? '',
      );
      if (declared != null && declared > _maxBytes) {
        _fail(const MarkdownImageException(MarkdownImageFailure.tooLarge));
        return;
      }
      final body = response.body;
      if (body == null) {
        _fail(const MarkdownImageException(MarkdownImageFailure.invalidImage));
        return;
      }
      final reader = _reader =
          body.getReader() as web.ReadableStreamDefaultReader;
      final builder = BytesBuilder(copy: false);
      while (!_settled) {
        final chunk = await reader.read().toDart;
        if (_settled) return;
        if (chunk.done) break;
        final value = chunk.value;
        if (value == null) continue;
        final bytes = (value as JSUint8Array).toDart;
        if (builder.length + bytes.length > _maxBytes) {
          _fail(const MarkdownImageException(MarkdownImageFailure.tooLarge));
          return;
        }
        builder.add(bytes);
      }
      _succeed(builder.takeBytes());
    } on MarkdownImageException catch (error) {
      _fail(error);
    } on Object {
      // Browser hides CORS/network details; surface as network error so the UI
      // can offer "Open in browser".
      _fail(const MarkdownImageException(MarkdownImageFailure.network));
    }
  }

  void _succeed(Uint8List bytes) {
    if (_settled) return;
    _settled = true;
    _cleanup(abortRequest: false);
    if (!_completer.isCompleted) _completer.complete(bytes);
  }

  void _fail(MarkdownImageException error) {
    if (_settled) return;
    _settled = true;
    _cleanup(abortRequest: true);
    if (!_completer.isCompleted) _completer.completeError(error);
  }

  void _cleanup({required bool abortRequest}) {
    _timer?.cancel();
    _timer = null;
    final reader = _reader;
    _reader = null;
    if (reader != null && abortRequest) {
      unawaited(reader.cancel().toDart.catchError((Object _) => null));
    }
    if (abortRequest) {
      try {
        _abort.abort();
      } on Object {
        // Already aborted.
      }
    }
  }
}

MarkdownImageFailure _statusFailure(int statusCode) => switch (statusCode) {
  401 || 403 => MarkdownImageFailure.unauthorized,
  404 || 410 => MarkdownImageFailure.notFound,
  429 => MarkdownImageFailure.rateLimited,
  _ => MarkdownImageFailure.unavailable,
};
