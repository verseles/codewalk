import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../shared/media/audio_file.dart';
import '../../shared/media/video_file.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/sessions/session_project_files.dart';
import 'pinned_connections.dart';

/// Creates the native `dart:io` external image fetcher (#561).
ExternalImageFetcher createExternalImageFetcher() =>
    const IoExternalImageFetcher();

/// Uncredentialed `dart:io` HTTP(S) image fetcher: never borrows any OpenCode
/// endpoint transport, credentials, cookies, or referrer, never follows
/// redirects of a picture, and enforces [maxBytes] on the wire stream. An
/// audio (#732) or a video (#736), which only a tap on Play fetches, follows
/// a few.
final class IoExternalImageFetcher
    implements
        ExternalImageFetcher,
        ExternalAudioFetcher,
        ExternalVideoFetcher {
  const IoExternalImageFetcher({
    this.connectionTimeout = const Duration(seconds: 10),
    this.deadline = const Duration(seconds: 20),
    this.audioDeadline = const Duration(minutes: 3),
    this.videoDeadline = const Duration(minutes: 15),
    this.lookup = InternetAddress.lookup,
    this.connect = dialAddress,
    this.findProxy = HttpClient.findProxyFromEnvironment,
  });

  final Duration connectionTimeout;
  final Duration deadline;

  /// How long a whole audio may take; [deadline] is then the longest wait
  /// for more of it.
  final Duration audioDeadline;

  /// How long a whole video may take, with the same wait for more of it.
  final Duration videoDeadline;

  /// Finds a host's addresses, to judge where a redirect leads and to connect
  /// to one of them by [connect].
  final HostLookup lookup;
  final AddressConnect connect;

  /// The proxy of an address, as [HttpClient.findProxy].
  final String Function(Uri uri) findProxy;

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
        pinned: PinnedConnections(lookup, connect, findProxy),
      );

  @override
  ProjectFileRead<ProjectFileDownload> fetchVideo(
    Uri uri, {
    required int maxBytes,
  }) => _IoVideoFetch(
    _IoImageFetch(
      uri,
      maxBytes: maxBytes,
      connectionTimeout: connectionTimeout,
      deadline: videoDeadline,
      stall: deadline,
      accept: 'video/*',
      maxRedirects: 5,
      pinned: PinnedConnections(lookup, connect, findProxy),
      inPieces: true,
    ),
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

/// A fetch handed over in pieces as they arrive, none of which is kept.
final class _IoVideoFetch implements ProjectFileRead<ProjectFileDownload> {
  _IoVideoFetch(this._fetch);
  final _IoImageFetch _fetch;

  @override
  late final Future<ProjectFileDownload> result = _fetch.started.future;

  @override
  void cancel() => _fetch.cancel();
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
    this.pinned,
    this.inPieces = false,
  }) : _maxBytes = maxBytes {
    _client = HttpClient()..connectionTimeout = connectionTimeout;
    if (pinned case final pinned?) {
      _client
        ..connectionFactory = pinned.connect
        ..findProxy = pinned.findProxy;
    }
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
  StreamIterator<List<int>>? _body;
  MarkdownImageException? _error;

  /// The body, read as its one listener asks for more: nothing piles up here,
  /// and only the site's own silence counts as a stall. [_fail] ends it at
  /// any point.
  Stream<List<int>> _pieces(StreamIterator<List<int>> body) async* {
    _body = body;
    var received = 0;
    try {
      while (true) {
        _progress();
        var more = false;
        try {
          // False at once when [_fail] ends the body.
          if (_error == null) more = await body.moveNext();
        } on Object {
          _fail(const MarkdownImageException(MarkdownImageFailure.network));
        }
        _stalled?.cancel();
        if (more && (received += body.current.length) > _maxBytes) {
          _fail(const MarkdownImageException(MarkdownImageFailure.tooLarge));
        }
        if (_error case final error?) throw error;
        if (!more) {
          _succeed(Uint8List(0));
          return;
        }
        yield body.current;
      }
    } finally {
      // Its listener may leave before the end.
      cancel();
    }
  }

  final Duration? stall;
  final String accept;
  final int maxRedirects;

  /// Where a fetch that follows redirects connects; the others lead nowhere
  /// that needs judging.
  final PinnedConnections? pinned;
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
    if (_settled) {
      // Ended as it connected: nothing is sent.
      request.abort();
      throw const MarkdownImageException(MarkdownImageFailure.cancelled);
    }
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
    // address to distrust the origin: either may be the one connected to, and
    // no other.
    final pinned = this.pinned!;
    if (!pinned.reaches(next)) return null;
    final to = await pinned.addressesOf(next.host);
    if (to.isEmpty) return null;
    if (!to.any(isPrivateAddress)) return next;
    if (!pinned.reaches(from)) return null;
    final origin = await pinned.addressesOf(from.host);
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
        _fail(
          MarkdownImageException(
            MarkdownImageFailure.tooLarge,
            size: response.contentLength,
          ),
        );
        return;
      }
      if (inPieces) {
        started.complete(
          ProjectFileDownload(
            chunks: _pieces(StreamIterator(response)),
            size: response.contentLength < 0 ? null : response.contentLength,
          ),
        );
        // How long the copy takes to ask for it is no silence of the site.
        _stalled?.cancel();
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
    // Before the body ends, which would read as its proper end.
    _error = error;
    _cleanup();
    if (inPieces) {
      _body?.cancel().ignore();
      if (!started.isCompleted) started.completeError(error);
    } else if (!_completer.isCompleted) {
      _completer.completeError(error);
    }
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
