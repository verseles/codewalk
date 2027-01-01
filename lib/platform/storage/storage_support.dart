import 'dart:async';
import 'dart:convert';

import 'origin_lock.dart';

/// Only the new namespace can be mutated by authored v2 storage.
void requireV2Key(String key) {
  if (!key.startsWith('cw2.') || key.length == 4 || key.contains('\u0000')) {
    throw ArgumentError.value(key, 'key', 'Expected a nonempty cw2.* key');
  }
}

/// Serializes mutations and awaited reads for each key, without poisoning the
/// queue after an error. Different keys do not wait for one another.
final class KeySerialExecutor {
  final Map<String, Future<void>> _tails = {};

  Future<T> run<T>(String key, Future<T> Function() operation) {
    final previous = _tails[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _tails[key] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_tails[key], tail)) _tails.remove(key);
      }),
    );
    return result;
  }

  /// [run] across the tabs of this site too (#788): inside, a change reads
  /// what is stored again, as another tab may have written it, applies only
  /// itself and writes. Never held during a request.
  Future<T> exclusive<T>(String key, Future<T> Function() change) =>
      run(key, () => runExclusive(key, change));

  /// Callers stop staging new mutations before awaiting this lifecycle boundary.
  Future<void> drain() => Future.wait(_tails.values.toList());
}

/// [stored] with only the fields that changed from [before] to [after], for a
/// record of independent choices (#788).
Map<String, Object?> withChangedFields(
  Map<String, Object?> stored,
  Map<String, Object?> before,
  Map<String, Object?> after,
) {
  final next = {...stored};
  for (final field in {...before.keys, ...after.keys}) {
    if (jsonEncode(before[field]) == jsonEncode(after[field])) continue;
    if (after.containsKey(field)) {
      next[field] = after[field];
    } else {
      next.remove(field);
    }
  }
  return next;
}
