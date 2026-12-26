import 'dart:async';
import 'dart:io';

import 'raw_backed_socket.dart';

typedef HostLookup = Future<List<InternetAddress>> Function(String host);

/// A connection being made to an address.
typedef Dialing = ({Future<RawSocket> socket, void Function() cancel});
typedef AddressConnect =
    Future<Dialing> Function(InternetAddress address, int port);

Future<Dialing> dialAddress(InternetAddress address, int port) async {
  final task = await RawSocket.startConnect(address, port);
  return (socket: task.socket, cancel: task.cancel);
}

/// The connections of one fetch, each to an address its host was judged by
/// (#736): a name asked for twice may answer differently the second time, so
/// each host is asked for once. Requests keep the host's name, also for TLS.
final class PinnedConnections {
  PinnedConnections(this._lookup, this._connect, this.findProxy);

  final HostLookup _lookup;
  final AddressConnect _connect;

  /// For [HttpClient.findProxy].
  final String Function(Uri uri) findProxy;

  /// Whether the app itself connects to the site of [uri]: a proxy finds its
  /// address, and nothing can be told of that one.
  bool reaches(Uri uri) => findProxy(uri).trim() == 'DIRECT';
  final _addresses = <String, List<InternetAddress>>{};

  /// How long an address has before the next one is tried beside it, as the
  /// system's own connections by name do.
  static const _headStart = Duration(milliseconds: 250);

  Future<List<InternetAddress>> addressesOf(String host) async =>
      _addresses[host] ??= await _lookup(host);

  /// For [HttpClient.connectionFactory].
  Future<ConnectionTask<Socket>> connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    // The proxy finds the site's address itself.
    if (proxyHost != null) return Socket.startConnect(proxyHost, proxyPort!);
    // At once, so that the client can cancel it from the lookup on.
    final opening = _Opening();
    return ConnectionTask.fromSocket(
      opening.done(_open(uri, opening)),
      opening.cancel,
    );
  }

  /// Over raw sockets: a [Socket] whose TLS is being negotiated cannot be
  /// closed, and a stalled one would stay open.
  Future<Socket> _open(Uri uri, _Opening opening) async {
    final addresses = await addressesOf(uri.host);
    opening.check();
    final race = _Race(addresses, uri.port, _connect, _headStart);
    opening.closes(race.cancel);
    final plain = await race.socket;
    opening.closes(() => plain.close().ignore());
    if (!uri.isScheme('https')) return RawBackedSocket(plain);
    final secure = await RawSecureSocket.secure(plain, host: uri.host);
    opening.closes(() => secure.close().ignore());
    return RawBackedSocket(secure);
  }
}

/// One connection until it is made. Cancelled, it closes what it has so far
/// and never comes to be.
final class _Opening {
  final _cancelled = Completer<Never>();
  void Function() _close = () {};

  /// [socket], or the cancel as soon as it comes.
  Future<Socket> done(Future<Socket> socket) =>
      Future.any([socket, _cancelled.future]);

  void check() {
    if (_cancelled.isCompleted) {
      throw const SocketException('Connection attempt cancelled');
    }
  }

  /// What a cancel closes from now on.
  void closes(void Function() close) {
    if (_cancelled.isCompleted) close();
    check();
    _close = close;
  }

  void cancel() {
    if (_cancelled.isCompleted) return;
    _cancelled.completeError(
      const SocketException('Connection attempt cancelled'),
    );
    _close();
  }
}

/// The first of some addresses to answer.
final class _Race {
  _Race(this._addresses, this._port, this._connect, this._headStart) {
    _next();
  }

  final List<InternetAddress> _addresses;
  final int _port;
  final AddressConnect _connect;
  final Duration _headStart;
  final _first = Completer<RawSocket>();
  final _tasks = <Dialing>[];
  Timer? _timer;
  int _tried = 0;
  int _failed = 0;

  Future<RawSocket> get socket => _first.future;

  void cancel() => _end(const SocketException('Connection attempt cancelled'));

  void _end(Object error) {
    if (_first.isCompleted) return;
    _first.completeError(error);
    _stop();
  }

  void _stop() {
    _timer?.cancel();
    for (final task in _tasks) {
      task.cancel();
    }
  }

  void _next() {
    _timer?.cancel();
    if (_addresses.isEmpty) {
      return _end(const SocketException('The host has no address'));
    }
    if (_first.isCompleted || _tried == _addresses.length) return;
    unawaited(_try(_addresses[_tried++]));
    _timer = Timer(_headStart, _next);
  }

  Future<void> _try(InternetAddress address) async {
    try {
      final task = await _connect(address, _port);
      if (_first.isCompleted) {
        task.socket.ignore();
        return task.cancel();
      }
      _tasks.add(task);
      final socket = await task.socket;
      if (_first.isCompleted) return socket.close().ignore();
      _tasks.remove(task);
      _first.complete(socket);
      _stop();
    } on Object catch (error) {
      if (++_failed == _addresses.length) return _end(error);
      _next();
    }
  }
}
