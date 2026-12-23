import 'dart:math';

import 'credential_text.dart';

/// Stands where a request's text or arguments were left out for their size.
const approvalCut = '⋯';

/// The most text one part of a request keeps.
const approvalInputLimit = 64 * 1024;

const _depthLimit = 16;
const _nodeCost = 4;
const _keyLimit = 200;

/// [value], a part of what a request asks to run, redacted and bounded for the
/// person who approves it; [cut] says something was left out.
///
/// The limit is shared so that nothing disappears unnoticed: short arguments
/// stay whole, a long string keeps its start and its end around [approvalCut],
/// and every argument keeps its name and place. Only what is nested too deep,
/// or the middle of a list too long to name, gives way to one [approvalCut].
({Object? value, bool cut}) approvalInput(
  Object? value, {
  int limit = approvalInputLimit,
}) {
  final bounds = _Bounds();
  final result = bounds.copy(value, limit, 0);
  return (value: result, cut: bounds.cut);
}

/// [text] as [approvalInput] keeps one string.
({String text, bool cut}) approvalText(
  String text, {
  int limit = approvalInputLimit,
}) {
  final bounds = _Bounds();
  final result = bounds.text(text, limit);
  return (text: result, cut: bounds.cut);
}

final class _Bounds {
  bool cut = false;

  String get _mark {
    cut = true;
    return approvalCut;
  }

  String text(String full, int limit) {
    if (full.length <= max(limit, credentialRedaction.length)) {
      return redactCredentialText(full);
    }
    // The whole source is redacted for each end, so no credential crosses a
    // cut, and neither end is half of a surrogate pair.
    var head = max(0, limit) ~/ 2;
    var tail = full.length - head;
    if (head > 0 && (full.codeUnitAt(head - 1) & 0xFC00) == 0xD800) head--;
    if (tail < full.length && (full.codeUnitAt(tail) & 0xFC00) == 0xDC00) {
      tail++;
    }
    return '${redactCredentialSlice(full, 0, head)}$_mark'
        '${redactCredentialSlice(full, tail, full.length)}';
  }

  Object? copy(Object? value, int budget, int depth) {
    switch (value) {
      case null || bool():
        return value;
      case num():
        return value.isFinite ? value : _mark;
      case String():
        return text(value, budget - _nodeCost);
      case List<Object?>() when value.isEmpty:
        return const <Object?>[];
      case List<Object?>():
        final children = _redactFlagValues(value);
        final plan = _share([
          for (final child in children) _cost(child, depth + 1),
        ], budget);
        if (plan == null || depth >= _depthLimit) return _mark;
        return [
          for (final (index, share) in plan)
            index == null ? _mark : copy(children[index], share, depth + 1),
        ];
      case Map<String, Object?>() when value.isEmpty:
        return const <String, Object?>{};
      case Map<String, Object?>():
        final entries = [
          for (final MapEntry(:key, :value) in value.entries)
            (key, _shownValue(key, value)),
        ];
        final plan = _share([
          for (final (key, child) in entries)
            _keyLength(key) + _cost(child, depth + 1),
        ], budget);
        if (plan == null || depth >= _depthLimit) return _mark;
        final result = <String, Object?>{};
        for (final (index, share) in plan) {
          var name = index == null
              ? _mark
              : text(entries[index].$1, min(_keyLimit, share));
          // Two names may read the same once cut or redacted.
          while (result.containsKey(name)) {
            name = '$name$_mark';
          }
          result[name] = index == null
              ? _mark
              : copy(
                  entries[index].$2,
                  share - _keyLength(entries[index].$1),
                  depth + 1,
                );
        }
        return result;
      default:
        return _mark;
    }
  }
}

int _keyLength(String key) => min(key.length, _keyLimit);

int _cost(Object? value, int depth) => switch (value) {
  final String text => _nodeCost + text.length,
  final List<Object?> list when depth < _depthLimit => _redactFlagValues(
    list,
  ).fold(_nodeCost, (total, child) => total + _cost(child, depth + 1)),
  final Map<String, Object?> map when depth < _depthLimit => map.entries.fold(
    _nodeCost,
    (total, entry) =>
        total +
        _keyLength(entry.key) +
        _cost(_shownValue(entry.key, entry.value), depth + 1),
  ),
  _ => _nodeCost,
};

/// What each entry gets of [budget], in order: the cheap ones what they need,
/// the others an equal part of the rest. When there are more entries than can
/// be named, a null index stands for the middle ones; null when none can.
List<(int?, int)>? _share(List<int> costs, int budget) {
  if (costs.fold(_nodeCost, (total, cost) => total + cost) <= budget) {
    return [for (final (index, cost) in costs.indexed) (index, cost)];
  }
  final fit = budget ~/ (_nodeCost * 2);
  if (fit < 1) return null;
  final kept = [
    for (var i = 0; i < costs.length; i++)
      if (costs.length <= fit ||
          i < (fit + 1) ~/ 2 ||
          i >= costs.length - fit ~/ 2)
        i,
  ];
  final shares = <int, int>{};
  var left = budget - _nodeCost;
  final cheapest = [...kept]..sort((a, b) => costs[a].compareTo(costs[b]));
  for (final (done, index) in cheapest.indexed) {
    final share = min(costs[index], left ~/ (cheapest.length - done));
    shares[index] = share;
    left -= share;
  }
  return [
    for (final (at, index) in kept.indexed) ...[
      if (index != (at == 0 ? 0 : kept[at - 1] + 1)) (null, 0),
      (index, shares[index]!),
    ],
    if (kept.last != costs.length - 1) (null, 0),
  ];
}

/// [value] unless its [key] says it is a credential. A flag or an absent value
/// is shown: it holds none, and it may change what runs.
Object? _shownValue(String key, Object? value) =>
    value != null && value is! bool && _credentialName(key)
    ? credentialRedaction
    : value;

bool _credentialName(String key) {
  final name = key.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  return _credentialNames.any(name.endsWith);
}

const _credentialNames = [
  'password',
  'passwd',
  'secret',
  'token',
  'apikey',
  'authorization',
  'cookie',
  'privatekey',
  'secretaccesskey',
];

final _flag = RegExp(r'^--?[A-Za-z][A-Za-z0-9_-]*$');

/// A command given as a list keeps a flag and its value apart: the value after
/// `--token` goes, as it does in one line of text.
List<Object?> _redactFlagValues(List<Object?> list) => [
  for (final (index, value) in list.indexed)
    if (index > 0 &&
        value is String &&
        !_flag.hasMatch(value) &&
        switch (list[index - 1]) {
          final String flag => _flag.hasMatch(flag) && _credentialName(flag),
          _ => false,
        })
      credentialRedaction
    else
      value,
];
