import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/storage/metadata_store.dart';

/// Whether the first-run assistant (#766) is still owed to this installation.
///
/// Only a mark is kept, never a step, an address or a sign-in: an assistant
/// closed before any server was saved starts over the next time.
class SetupAssistantController extends ChangeNotifier {
  SetupAssistantController(this._store);

  static const key = 'cw2.setup.assistant';
  static const _pending = 'pending';
  static const _skipped = 'skipped';
  static const _done = 'done';

  final V2MetadataStore _store;
  String? _mark;
  bool _offered = false;
  int _shown = 0;
  bool _disposed = false;

  /// A new installation that neither finished nor skipped it.
  bool get pending => _mark == _pending;

  /// Whether it may still open by itself, once in each run.
  bool get offers => pending && !_offered;

  /// Whether it is on the screen, where nothing else asks for attention.
  bool get active => _shown > 0;

  /// Reads the mark, and leaves one where the app never ran before. Whatever
  /// is unclear counts as an installation in use, which is never interrupted.
  Future<void> prepare({
    required Future<bool> existing,
    required bool oldDataWaiting,
  }) async {
    try {
      await _store.ensureSchema();
      final saved = await _store.read(key);
      if (saved != null) {
        _mark = saved is String ? saved : null;
      } else if (_store.createdThisRun && !await existing && !oldDataWaiting) {
        _mark = _pending;
        await _store.write(key, _pending);
      }
    } on Object {
      // A mark that could not be written still serves this run.
    }
    _notify();
  }

  void offered() {
    if (_offered) return;
    _offered = true;
    _notify();
  }

  void skip() => _finish(_skipped);
  void done() => _finish(_done);

  void _finish(String mark) {
    if (!pending) return;
    _mark = mark;
    _notify();
    // At worst it is offered once more.
    unawaited(
      _store.write(key, mark).then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void enter() => _show(1);
  void leave() => _show(-1);

  // Pages come and go while the tree is being built.
  void _show(int change) {
    _shown += change;
    scheduleMicrotask(_notify);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
