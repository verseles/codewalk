import 'dart:async';
import 'dart:isolate';

/// What a worker starts with: where to answer, and the model's files.
///
/// It answers once with its own [SendPort], or a failure's text. It then
/// takes `(request, reply)` pairs one at a time, answering each with a
/// result or `(false, why)`, until a null asks it to free the model and end.
typedef SttWorkerSetup = (SendPort, List<String>);

/// A local model loaded once in an isolate of its own, so recognizing never
/// holds the interface (#625, ADR-069).
final class SttWorker {
  SttWorker(this._entry, this._files, {Future<bool>? after}) : _release = after;

  final void Function(SttWorkerSetup setup) _entry;
  final List<String> _files;

  /// The longest a load may take, and one short request, before it counts
  /// as failed.
  static const limit = Duration(minutes: 2);

  /// The requests asked for and not answered yet, and the last release: a
  /// release waits for the requests before it, and a load for the release
  /// before it (another worker's too, given as `after`), so two models never
  /// overlap.
  final _asked = <Future<void>>{};
  Future<bool>? _release;

  Future<SendPort>? _worker;
  Isolate? _isolate;
  Completer<void>? _exited;

  /// The current worker's requests; each worker fails only its own.
  Set<Completer<Object?>> _pending = {};

  /// A worker was killed with the model still loaded: its memory, and on
  /// Windows the lock on its files, last until the app quits.
  bool _leaked = false;

  /// The worker was asked to free the model and end.
  bool _stopping = false;

  /// The worker's answer to [request].
  Future<Object?> ask(Object request, {Duration limit = SttWorker.limit}) {
    final answer = _ask(request, limit, [..._asked], _release);
    late final Future<void> settled;
    settled = answer
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _asked.remove(settled));
    _asked.add(settled);
    return answer;
  }

  Future<Object?> _ask(
    Object request,
    Duration limit,
    List<Future<void>> before,
    Future<bool>? release,
  ) async {
    // The worker takes one at a time: the limit counts from its own turn.
    await Future.wait(before);
    // Only the release asked before it: a later one waits for this request.
    final worker = await _load(release);
    final reply = ReceivePort();
    final done = Completer<Object?>();
    final pending = _pending..add(done);
    reply.listen((message) {
      if (!done.isCompleted) done.complete(message);
    });
    try {
      worker.send((request, reply.sendPort));
      final Object? result;
      try {
        result = await done.future.timeout(limit);
      } on TimeoutException {
        // A stuck worker would hold every later request: the next one starts
        // a fresh isolate.
        _kill();
        rethrow;
      }
      if (result case (false, final why)) throw StateError('$why');
      return result;
    } finally {
      pending.remove(done);
      reply.close();
    }
  }

  /// Whether a worker holds the model, or is loading it.
  bool get loaded => _worker != null;

  /// Loads the model ahead of the first request.
  Future<void> warmUp() async => _load(_release);

  Future<SendPort> _load(Future<bool>? release) async {
    await release;
    return await (_worker ??= _spawn());
  }

  /// Frees the model and ends its isolate, after the requests asked so far; a
  /// later one loads it again. True when the worker freed it itself (Windows
  /// keeps a loaded model file locked).
  Future<bool> dispose() {
    final before = [..._asked];
    final previous = _release;
    return _release = () async {
      await previous;
      // Each ends within its own limit.
      await Future.wait(before);
      return _free();
    }();
  }

  Future<bool> _free() async {
    final worker = _worker;
    if (worker == null) return !_leaked;
    var freed = false;
    try {
      final port = await worker;
      _stopping = true;
      port.send(null);
      await _exited?.future.timeout(const Duration(seconds: 3));
      freed = true;
    } on Object {
      // A worker that failed to start, or will not stop, is killed below.
    }
    _kill(freed: freed);
    // A load that failed left nothing behind.
    return !_leaked;
  }

  void _kill({bool freed = false}) {
    final isolate = _isolate;
    if (isolate != null && !freed) _leaked = true;
    _worker = null;
    _isolate = null;
    _pending = {};
    isolate?.kill(priority: Isolate.immediate);
  }

  Future<SendPort> _spawn() async {
    final ready = ReceivePort();
    final exit = ReceivePort();
    final exited = _exited = Completer<void>();
    final pending = _pending = {};
    var loaded = false;
    _stopping = false;
    // An isolate that dies fails what it was asked, and the next request
    // starts another.
    exit.listen((_) {
      exit.close();
      if (!exited.isCompleted) exited.complete();
      for (final request in [...pending]) {
        if (!request.isCompleted) {
          request.complete((false, 'the recognizer stopped'));
        }
      }
      if (identical(_exited, exited)) {
        // It ended by itself, with the model still loaded.
        if (loaded && !_stopping) _leaked = true;
        _worker = null;
        _isolate = null;
      }
    });
    try {
      _isolate = await Isolate.spawn(
        _entry,
        (ready.sendPort, _files),
        debugName: 'local speech',
        onExit: exit.sendPort,
        onError: exit.sendPort,
      );
      // A worker that dies while it loads never answers, so its exit ends
      // the wait too.
      final first = await Future.any<Object?>([
        ready.first,
        exited.future.then((_) => 'the recognizer stopped while loading'),
      ]).timeout(limit);
      if (first is SendPort) {
        loaded = true;
        return first;
      }
      throw StateError('$first');
    } catch (error) {
      // Still loading when killed, it may hold the files until the app quits.
      if (error is TimeoutException) _leaked = true;
      _worker = null;
      _isolate?.kill(priority: Isolate.immediate);
      _isolate = null;
      rethrow;
    } finally {
      ready.close();
    }
  }
}

/// A worker's request loop: answers each with [handle]'s result, or why it
/// failed, and ends with [free].
void serveStt(
  SendPort ready,
  Object? Function(Object request) handle,
  void Function() free,
) {
  final requests = ReceivePort();
  ready.send(requests.sendPort);
  requests.listen((message) {
    if (message == null) {
      free();
      requests.close();
      return;
    }
    final (request, reply) = message as (Object, SendPort);
    try {
      reply.send(handle(request));
    } on Object catch (error) {
      reply.send((false, '$error'));
    }
  });
}
