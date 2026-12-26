import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../shared/media/video_file.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/sessions/session_project_files.dart';

/// Creates the browser Fetch external image fetcher (#561).
ExternalImageFetcher createExternalImageFetcher() =>
    const WebExternalImageFetcher();

/// Uncredentialed browser Fetch image fetcher: CORS mode, no cookies, no
/// referrer, no followed redirects, and stream-enforced [maxBytes]. A video
/// (#736) follows none either: a page cannot see where one leads.
final class WebExternalImageFetcher
    implements ExternalImageFetcher, ExternalVideoFetcher {
  const WebExternalImageFetcher({
    this.deadline = const Duration(seconds: 20),
    this.videoDeadline = const Duration(minutes: 15),
  });

  final Duration deadline;

  /// How long a whole video may take; [deadline] is then the longest wait for
  /// more of it.
  final Duration videoDeadline;

  @override
  ProjectFileRead<ProjectFileDownload> fetchVideo(
    Uri uri, {
    required int maxBytes,
  }) => _WebVideoFetch(
    _WebImageFetch(
      uri,
      maxBytes: maxBytes,
      deadline: videoDeadline,
      stall: deadline,
      accept: 'video/*',
      inPieces: true,
    ),
  );

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      _WebImageFetch(uri, maxBytes: maxBytes, deadline: deadline);
}

/// A fetch handed over in pieces as they arrive, none of which is kept.
final class _WebVideoFetch implements ProjectFileRead<ProjectFileDownload> {
  _WebVideoFetch(this._fetch);
  final _WebImageFetch _fetch;

  @override
  late final Future<ProjectFileDownload> result = _fetch.started.future;

  @override
  void cancel() => _fetch.cancel();
}

final class _WebImageFetch implements MarkdownImageRead<Uint8List> {
  _WebImageFetch(
    this._uri, {
    required int maxBytes,
    required Duration deadline,
    this.accept = 'image/png, image/jpeg, image/gif, image/webp',
    this.stall,
    this.inPieces = false,
  }) : _maxBytes = maxBytes {
    _timer = Timer(
      deadline,
      () => _fail(const MarkdownImageException(MarkdownImageFailure.timeout)),
    );
    _progress();
    unawaited(_run());
  }

  /// Whether the bytes go to [started]'s chunks instead of [result].
  final bool inPieces;
  final started = Completer<ProjectFileDownload>();
  final Duration? stall;
  Timer? _stalled;
  MarkdownImageException? _error;

  /// The wait for more starts over.
  void _progress() {
    final stall = this.stall;
    if (stall == null || _settled) return;
    _stalled?.cancel();
    _stalled = Timer(
      stall,
      () => _fail(const MarkdownImageException(MarkdownImageFailure.timeout)),
    );
  }

  /// The body, read as its one listener asks for more. [_fail] ends it at any
  /// point.
  Stream<List<int>> _pieces(web.ReadableStreamDefaultReader reader) async* {
    var received = 0;
    try {
      while (true) {
        _progress();
        web.ReadableStreamReadResult? chunk;
        try {
          if (_error == null) chunk = await reader.read().toDart;
        } on Object {
          _fail(const MarkdownImageException(MarkdownImageFailure.network));
        }
        _stalled?.cancel();
        final value = chunk?.value;
        final bytes = value == null
            ? Uint8List(0)
            : (value as JSUint8Array).toDart;
        if ((received += bytes.length) > _maxBytes) {
          _fail(const MarkdownImageException(MarkdownImageFailure.tooLarge));
        }
        if (_error case final error?) throw error;
        if (chunk!.done) {
          _succeed(bytes);
          return;
        }
        if (bytes.isNotEmpty) yield bytes;
      }
    } finally {
      // Its listener may leave before the end.
      cancel();
    }
  }

  final Uri _uri;
  final String accept;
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
      headers.set('Accept', accept);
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
        _fail(
          MarkdownImageException(MarkdownImageFailure.tooLarge, size: declared),
        );
        return;
      }
      final body = response.body;
      if (body == null) {
        _fail(const MarkdownImageException(MarkdownImageFailure.invalidImage));
        return;
      }
      final reader = _reader =
          body.getReader() as web.ReadableStreamDefaultReader;
      if (inPieces) {
        started.complete(
          ProjectFileDownload(chunks: _pieces(reader), size: declared),
        );
        // How long the copy takes to ask for it is no silence of the site.
        _stalled?.cancel();
        return;
      }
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
    // Before the body ends, which would read as its proper end.
    _error = error;
    _cleanup(abortRequest: true);
    if (inPieces) {
      if (!started.isCompleted) started.completeError(error);
    } else if (!_completer.isCompleted) {
      _completer.completeError(error);
    }
  }

  void _cleanup({required bool abortRequest}) {
    _timer?.cancel();
    _timer = null;
    _stalled?.cancel();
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
