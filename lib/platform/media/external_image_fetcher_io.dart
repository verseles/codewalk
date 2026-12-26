import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../shared/media/audio_file.dart';
import '../../shared/rendering/markdown_image_loader.dart';

/// Creates the native `dart:io` external image fetcher (#561).
ExternalImageFetcher createExternalImageFetcher() =>
    const IoExternalImageFetcher();

/// Uncredentialed `dart:io` HTTP(S) image fetcher: never borrows any OpenCode
/// endpoint transport, credentials, cookies, or referrer, never follows
/// redirects of a picture, and enforces [maxBytes] on the wire stream. An
/// audio (#732), which only a tap on Play fetches, follows a few.
final class IoExternalImageFetcher
    implements ExternalImageFetcher, ExternalAudioFetcher {
  const IoExternalImageFetcher({
    this.connectionTimeout = const Duration(seconds: 10),
    this.deadline = const Duration(seconds: 20),
    this.audioDeadline = const Duration(minutes: 3),
    this.lookup = InternetAddress.lookup,
  });

  final Duration connectionTimeout;
  final Duration deadline;

  /// How long a whole audio may take; [deadline] is then the longest wait
  /// for more of it.
  final Duration audioDeadline;

  /// Finds a host's addresses, to judge where a redirect leads.
  final Future<List<InternetAddress>> Function(String host) lookup;

  @override
  MarkdownImageRead<Uint8List> fetchAudio(Uri uri, {required int maxBytes}) =>
      _IoImageFetch(
        uri,
        maxBytes: maxBytes,
        connectionTimeout: connectionTimeout,
        deadline: audioDeadline,
        stall: deadline,
        accept: 'audio/*',
        maxRedirects: 5,
        lookup: lookup,
      );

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
    this.stall,
    this.accept = 'image/png, image/jpeg, image/gif, image/webp',
    this.maxRedirects = 0,
    this.lookup = InternetAddress.lookup,
  }) : _maxBytes = maxBytes {
    _client = HttpClient()..connectionTimeout = connectionTimeout;
    _timer = Timer(
      deadline,
      () => _fail(const MarkdownImageException(MarkdownImageFailure.timeout)),
    );
    _progress();
    unawaited(_run());
  }

  final Duration? stall;
  final String accept;
  final int maxRedirects;
  final Future<List<InternetAddress>> Function(String host) lookup;
  Timer? _stalled;

  /// Something arrived: the wait for more starts over.
  void _progress() {
    final stall = this.stall;
    if (stall == null || _settled) return;
    _stalled?.cancel();
    _stalled = Timer(
      stall,
      () => _fail(const MarkdownImageException(MarkdownImageFailure.timeout)),
    );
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

  static bool _allowed(Uri uri) =>
      (uri.isScheme('http') || uri.isScheme('https')) &&
      uri.hasAuthority &&
      uri.host.trim().isNotEmpty &&
      uri.userInfo.isEmpty;

  Future<HttpClientResponse> _get(Uri uri) async {
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, accept);
    return request.close();
  }

  /// Where [response] of [from] redirects to; null for a place a link may not
  /// lead to: another scheme, plain HTTP after HTTPS, or, from a public
  /// address, one of this device or its networks.
  Future<Uri?> _redirect(Uri from, HttpClientResponse response) async {
    final location = response.headers.value(HttpHeaders.locationHeader);
    // Its body is of no use, however long.
    unawaited(response.listen((_) {}, onError: (Object _) {}).cancel());
    final target = Uri.tryParse(location ?? '');
    if (location == null || target == null) return null;
    final next = from.resolveUri(target).removeFragment();
    if (!_allowed(next) || (from.isScheme('https') && next.isScheme('http'))) {
      return null;
    }
    // One private address is enough to refuse the way in, and one public
    // address to distrust the origin: either may be the one connected to.
    final to = await lookup(next.host);
    if (to.isEmpty) return null;
    if (!to.any(isPrivateAddress)) return next;
    final origin = await lookup(from.host);
    return origin.isNotEmpty && origin.every(isPrivateAddress) ? next : null;
  }

  Future<void> _run() async {
    if (_maxBytes <= 0 || !_allowed(_uri)) {
      _fail(const MarkdownImageException(MarkdownImageFailure.unsupported));
      return;
    }
    StreamSubscription<List<int>>? subscription;
    try {
      var target = _uri.hasFragment ? _uri.removeFragment() : _uri;
      var response = await _get(target);
      for (var hops = 0; hops < maxRedirects && response.isRedirect; hops++) {
        if (_settled) return;
        _progress();
        final next = await _redirect(target, response);
        if (_settled) return;
        if (next == null) break;
        target = next;
        response = await _get(target);
      }
      if (_settled) return;
      _progress();
      if (response.statusCode != HttpStatus.ok) {
        // A refused redirect's body was let go already.
        if (!response.isRedirect || maxRedirects == 0) {
          unawaited(response.drain<void>().catchError((Object _) {}));
        }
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
          _progress();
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
    _stalled?.cancel();
    _stalled = null;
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

/// Whether [address] is this device's or of a network that is not the public
/// internet.
bool isPrivateAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return true;
  }
  var raw = address.rawAddress;
  if (raw.length == 16) {
    final mapped =
        raw.take(10).every((byte) => byte == 0) &&
        (raw[10] == raw[11] && (raw[10] == 0 || raw[10] == 0xFF));
    // Unique local addresses, and any IPv4 written as IPv6.
    if (!mapped) return raw[0] & 0xFE == 0xFC;
    raw = raw.sublist(12);
  }
  final [a, b, ...] = raw;
  return a == 0 ||
      a == 10 ||
      a == 127 ||
      (a == 100 && b & 0xC0 == 64) ||
      (a == 169 && b == 254) ||
      (a == 172 && b & 0xF0 == 16) ||
      (a == 192 && b == 168);
}
