import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../storage/metadata_store.dart';
import '../storage/storage_support.dart';

/// The met goals whose check the user has seen, on this device only (#641):
/// one mark per conversation, the newest [maxMarks].
///
/// A mark that cannot be saved still holds for this run.
final class GoalSeenStore extends ChangeNotifier {
  GoalSeenStore({required V2MetadataStore store}) : _store = store;

  /// `{"version": 1, "marks": [[session, mark], ...]}`, oldest first.
  static const key = 'cw2.sessions.goalsSeen';
  static const maxMarks = 300;

  final V2MetadataStore _store;
  final _executor = KeySerialExecutor();
  final _marks = <String, String>{};
  bool _loaded = false;
  bool _disposed = false;

  /// Until the marks are read no check shows, so a seen one never flashes.
  bool get loaded => _loaded;

  bool seen(String session, String mark) => _marks[session] == mark;

  Future<void> initialize() => _executor.run(key, () async {
    if (_loaded) return;
    try {
      final value = await _store.read(key);
      final record = value is String ? jsonDecode(value) : null;
      if (record case {'version': 1, 'marks': final List<Object?> marks}) {
        for (final entry in marks) {
          if (entry case [final String session, final String mark]) {
            _marks.putIfAbsent(session, () => mark);
          }
        }
      }
    } on Object {
      // Marks are a convenience: without them a check shows once more.
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  });

  Future<void> mark(String session, String mark) async {
    if (seen(session, mark)) return;
    _marks
      ..remove(session)
      ..[session] = mark;
    while (_marks.length > maxMarks) {
      _marks.remove(_marks.keys.first);
    }
    if (!_disposed) notifyListeners();
    await _executor.run(key, () async {
      try {
        await _store.write(
          key,
          jsonEncode({
            'version': 1,
            'marks': [
              for (final MapEntry(:key, :value) in _marks.entries) [key, value],
            ],
          }),
        );
      } on Object {
        // It holds for this run.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
