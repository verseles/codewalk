import 'dart:math';

import 'approval_text.dart';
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
  final result = bounds.copy(_redacted(value, 0), limit, 0);
  return (value: result, cut: bounds.cut);
}

/// [text] as [approvalInput] keeps one string.
({String text, bool cut}) approvalText(
  String text, {
  int limit = approvalInputLimit,
}) {
  final bounds = _Bounds();
  final result = bounds.text(redactApprovalText(text), limit);
  return (text: result, cut: bounds.cut);
}

/// [value] without the credentials in its texts and under their names; names
/// themselves are redacted when they are kept. A credential's own fields stay
/// named, and a flag or an absent value is shown: it holds none, and it may
/// change what runs.
Object? _redacted(Object? value, int depth, {bool secret = false}) {
  if (depth > _depthLimit) return value;
  switch (value) {
    case final String text:
      return secret ? redactCredentialValue(text) : redactApprovalText(text);
    case num() when secret:
      return credentialRedaction;
    case final List<Object?> list:
      return [
        for (final (index, entry) in list.indexed)
          _redacted(
            entry,
            depth + 1,
            secret: secret || index > 0 && _follows(list[index - 1], entry),
          ),
      ];
    case final Map<String, Object?> map:
      return {
        for (final MapEntry(:key, :value) in map.entries)
          key: _redacted(
            value,
            depth + 1,
            secret: secret || isCredentialName(key),
          ),
      };
    default:
      return value;
  }
}

final _flag = RegExp(r'^--?(?!no-)[A-Za-z][A-Za-z0-9_-]*$');

/// Whether [value] belongs to the credential flag [before] it: a command given
/// as a list keeps the two apart.
bool _follows(Object? before, Object? value) =>
    before is String &&
    _flag.hasMatch(before) &&
    isCredentialName(before) &&
    !(value is String && value.startsWith('--'));

final class _Bounds {
  bool cut = false;

  String get _mark {
    cut = true;
    return approvalCut;
  }

  /// The two ends of [redacted], which holds no credential any more.
  String text(String redacted, int limit) {
    if (redacted.length <= max(limit, credentialRedaction.length)) {
      return redacted;
    }
    var head = max(0, limit) ~/ 2;
    var tail = redacted.length - head;
    // Neither end is half of a mark or of a surrogate pair.
    final first = _markAround(redacted, head);
    if (first != null) head = first + credentialRedaction.length;
    final last = _markAround(redacted, tail);
    if (last != null) tail = last;
    if (head >= tail) return redacted;
    if (head > 0 && (redacted.codeUnitAt(head - 1) & 0xFC00) == 0xD800) head--;
    if (tail < redacted.length &&
        (redacted.codeUnitAt(tail) & 0xFC00) == 0xDC00) {
      tail++;
    }
    return '${redacted.substring(0, head)}$_mark${redacted.substring(tail)}';
  }

  static int? _markAround(String text, int at) {
    final from = max(0, at - credentialRedaction.length + 1);
    final start = text.indexOf(credentialRedaction, from);
    return start >= 0 && start < at ? start : null;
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
        final plan = _share([
          for (final child in value) _cost(child, depth + 1),
        ], budget);
        if (plan == null || depth >= _depthLimit) return _mark;
        return [
          for (final (index, share) in plan)
            index == null ? _mark : copy(value[index], share, depth + 1),
        ];
      case Map<String, Object?>() when value.isEmpty:
        return const <String, Object?>{};
      case Map<String, Object?>():
        final entries = value.entries.toList();
        final costs = [
          for (final MapEntry(:key, :value) in entries)
            _keyLength(key) + _cost(value, depth + 1),
        ];
        final plan = _share(costs, budget);
        if (plan == null || depth >= _depthLimit) return _mark;
        final result = <String, Object?>{};
        final repeats = <String, int>{};
        for (final (index, share) in plan) {
          final entry = index == null ? null : entries[index];
          final whole = index != null && share >= costs[index];
          final base = entry == null
              ? _mark
              : text(
                  redactApprovalText(entry.key),
                  min(_keyLimit, whole ? _keyLimit : share ~/ 2),
                );
          // Two names may read the same once cut or redacted.
          var name = base;
          while (result.containsKey(name)) {
            final repeat = (repeats[base] ?? 1) + 1;
            repeats[base] = repeat;
            name = '$base$_mark$repeat';
          }
          result[name] = entry == null
              ? _mark
              : copy(
                  entry.value,
                  share - (whole ? _keyLength(entry.key) : base.length),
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
  final List<Object?> list when depth < _depthLimit => list.fold(
    _nodeCost,
    (total, child) => total + _cost(child, depth + 1),
  ),
  final Map<String, Object?> map when depth < _depthLimit => map.entries.fold(
    _nodeCost,
    (total, entry) =>
        total + _keyLength(entry.key) + _cost(entry.value, depth + 1),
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
