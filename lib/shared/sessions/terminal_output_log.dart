import 'dart:async';
import 'dart:collection';

import 'session_terminal.dart';

/// The output of one terminal, kept for the views that come after the first.
///
/// Every harness uses it: whether a chunk was [SessionTerminalOutput.seen]
/// decides whether the queries inside it are answered again (#772).
final class TerminalOutputLog {
  /// What the servers keep as well.
  static const limit = 2 * 1024 * 1024;

  final _live = StreamController<SessionTerminalOutput>.broadcast();
  final _kept = ListQueue<SessionTerminalOutput>();
  int _length = 0;

  bool get isClosed => _live.isClosed;

  /// The output so far, then what comes.
  late final Stream<SessionTerminalOutput> stream = Stream.multi((listener) {
    final kept = [..._kept];
    _kept.clear();
    for (final chunk in kept) {
      listener.add(chunk);
      _kept.add(SessionTerminalOutput(chunk.text, seen: true));
    }
    final subscription = _live.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  }, isBroadcast: true);

  /// Adds [text]; [seen] when the server repeats what a view already had, and
  /// without [keep] only the views open now get it.
  void add(String text, {bool seen = false, bool keep = true}) {
    if (text.isEmpty || _live.isClosed) return;
    _live.add(SessionTerminalOutput(text, seen: seen));
    if (!keep) return;
    final tail = text.length > limit
        ? text.substring(text.length - limit)
        : text;
    _kept.add(SessionTerminalOutput(tail, seen: seen || _live.hasListener));
    _length += tail.length;
    while (_length > limit) {
      _length -= _kept.removeFirst().text.length;
    }
  }

  void clear() {
    _kept.clear();
    _length = 0;
  }

  Future<void> close() => _live.close();
}
