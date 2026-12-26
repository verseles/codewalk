import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A [Socket] over a [RawSocket] the app opened itself, for [HttpClient]:
/// `dart:io` makes one only from connections it opens.
final class RawBackedSocket extends StreamView<Uint8List> implements Socket {
  factory RawBackedSocket(RawSocket raw) {
    late final StreamController<Uint8List> incoming;
    final writer = _Writer(raw);
    void end() {
      if (!incoming.isClosed) unawaited(incoming.close());
    }

    incoming = StreamController(
      onPause: () => raw.readEventsEnabled = false,
      onResume: () => raw.readEventsEnabled = true,
      onCancel: () => raw.close().ignore(),
    );
    raw.listen(
      (event) {
        switch (event) {
          case RawSocketEvent.read:
            final bytes = raw.read();
            if (bytes != null && !incoming.isClosed) incoming.add(bytes);
          case RawSocketEvent.write:
            writer.wake();
          case RawSocketEvent.readClosed:
            end();
          case RawSocketEvent.closed:
            writer.end();
            end();
        }
      },
      onError: (Object error, StackTrace trace) {
        writer.end();
        if (incoming.isClosed) return;
        incoming.addError(error, trace);
        end();
      },
      onDone: () {
        writer.end();
        end();
      },
    );
    return RawBackedSocket._(raw, incoming.stream, writer, end);
  }

  RawBackedSocket._(this._raw, super.stream, this._writer, this._end)
    : _sink = IOSink(_writer);

  final RawSocket _raw;
  final _Writer _writer;
  final void Function() _end;
  final IOSink _sink;

  @override
  void destroy() {
    _writer.end();
    _raw.close().ignore();
    _end();
  }

  @override
  Encoding get encoding => _sink.encoding;
  @override
  set encoding(Encoding value) => _sink.encoding = value;
  @override
  void add(List<int> data) => _sink.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _sink.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _sink.addStream(stream);
  @override
  void write(Object? object) => _sink.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _sink.writeln(object);
  @override
  Future<void> flush() => _sink.flush();
  @override
  Future<void> close() => _sink.close();
  @override
  Future<void> get done => _sink.done;
  @override
  int get port => _raw.port;
  @override
  int get remotePort => _raw.remotePort;
  @override
  InternetAddress get address => _raw.address;
  @override
  InternetAddress get remoteAddress => _raw.remoteAddress;
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _raw.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _raw.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _raw.setRawOption(option);
}

/// Writes as the socket has room, until it ends.
final class _Writer implements StreamConsumer<List<int>> {
  _Writer(this._raw);

  final RawSocket _raw;
  Completer<void> _room = Completer();
  bool _ended = false;

  void wake() {
    if (!_room.isCompleted) _room.complete();
  }

  void end() {
    _ended = true;
    wake();
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final bytes in stream) {
      var sent = 0;
      while (sent < bytes.length) {
        if (_ended) throw const SocketException.closed();
        _room = Completer();
        sent += _raw.write(bytes, sent);
        if (sent == bytes.length) break;
        _raw.writeEventsEnabled = true;
        await _room.future;
      }
    }
  }

  @override
  Future<void> close() async {
    if (!_ended) _raw.shutdown(SocketDirection.send);
  }
}
