import 'dart:async';

import '../../shared/sessions/session_project_files.dart';

/// Copies one file over an SFTP channel of its own, in pieces (#692). The
/// channel [C] is opened by [open] and closed once, however the copy ends: at
/// its end, on a failure or a cancel, or when it opened too late.
final class SftpFileDownload<C>
    implements ProjectFileRead<ProjectFileDownload> {
  SftpFileDownload({
    required this.maxBytes,
    required this.usable,
    required this.open,
    required this.locate,
    required this.read,
    required this.close,
    required this.failure,
    this.silence = const Duration(seconds: 30),
  }) {
    _done.future.ignore();
    _pieces
      ..onListen = _pump
      ..onPause = () {
        _timer?.cancel();
        _body?.pause();
      }
      ..onResume = () {
        _wait();
        _body?.resume();
      }
      ..onCancel = _end;
    _wait();
    unawaited(_start());
  }

  final int maxBytes;

  /// Whether the lease that asks still holds the project. Asked only until
  /// the copy starts: a reconnect replaces the lease, not the server.
  final bool Function() usable;
  final Future<C> Function() open;

  /// Finds the file, confined to the project.
  final Future<({String path, int? size})> Function(C channel) locate;
  final Stream<List<int>> Function(C channel, String path) read;
  final Future<void> Function(C channel) close;
  final ProjectFileException Function(Object error) failure;

  /// How long the server may stay silent.
  final Duration silence;

  final _done = Completer<ProjectFileDownload>();
  final _pieces = StreamController<List<int>>();
  StreamSubscription<List<int>>? _body;
  Timer? _timer;
  C? _channel;
  String? _path;
  int? _size;
  var _received = 0;
  ProjectFileException? _failed;
  bool _over = false;

  @override
  Future<ProjectFileDownload> get result => _done.future;

  @override
  void cancel() =>
      _end(const ProjectFileException(ProjectFileFailure.cancelled));

  void _check() {
    if (_over) {
      throw _failed ?? const ProjectFileException(ProjectFileFailure.cancelled);
    }
    if (!usable()) throw const ProjectFileException(ProjectFileFailure.stale);
  }

  Future<void> _start() async {
    try {
      _check();
      final channel = await open();
      if (_over) return unawaited(close(channel));
      _channel = channel;
      _check();
      final file = await locate(channel);
      _check();
      final size = _size = file.size;
      if (size != null && size > maxBytes) {
        throw ProjectFileException(ProjectFileFailure.tooLarge, size: size);
      }
      _path = file.path;
      _done.complete(ProjectFileDownload(chunks: _pieces.stream, size: size));
    } on Object catch (error) {
      _end(failure(error));
    }
  }

  void _pump() {
    if (_over) return;
    _wait();
    _body = read(_channel as C, _path!).listen(
      (piece) {
        _received += piece.length;
        if (_received > maxBytes) {
          return _end(const ProjectFileException(ProjectFileFailure.tooLarge));
        }
        _wait();
        _pieces.add(piece);
      },
      onError: (Object error) => _end(failure(error)),
      onDone: () => _end(
        // A file cut while it was read ends early, in silence.
        _received < (_size ?? 0)
            ? const ProjectFileException(ProjectFileFailure.unavailable)
            : null,
      ),
    );
  }

  void _wait() {
    _timer?.cancel();
    if (_over) return;
    _timer = Timer(
      silence,
      () => _end(const ProjectFileException(ProjectFileFailure.timeout)),
    );
  }

  void _end([ProjectFileException? error]) {
    if (_over) return;
    _over = true;
    _failed = error;
    _timer?.cancel();
    // Closing the channel ends the reads still asked for; waiting for them to
    // stop by themselves would hold the cancel.
    _body?.cancel().ignore();
    final channel = _channel;
    _channel = null;
    if (channel != null) close(channel).ignore();
    if (!_done.isCompleted) {
      _done.completeError(
        error ?? const ProjectFileException(ProjectFileFailure.cancelled),
      );
      return;
    }
    if (error != null) _pieces.addError(error);
    unawaited(_pieces.close());
  }
}
