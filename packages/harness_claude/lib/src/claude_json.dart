import 'package:codewalk_core/codewalk_core.dart';

typedef ClaudeJson = Map<String, Object?>;

ClaudeJson object(Object? value) => value is ClaudeJson ? value : const {};

List<Object?> array(Object? value) => value is List<Object?> ? value : const [];

Iterable<ClaudeJson> objects(Object? value) =>
    array(value).whereType<ClaudeJson>();

List<String> strings(Object? value) =>
    List.unmodifiable(array(value).whereType<String>());

String? nonempty(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

num? count(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value : null;

int? indexOf(Object? value) => value is int && value >= 0 ? value : null;

String safeText(String text, int limit) {
  if (text.length <= limit) return redactCredentialText(text);
  var end = limit;
  if (end > 0 && (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return redactCredentialSlice(text, 0, end);
}

final _secretKey = RegExp(
  r'^(authorization|password|passwd|secret|token|api[_-]?key|access[_-]?token|'
  r'refresh[_-]?token|client[_-]?secret|private[_-]?key|cookie)$',
  caseSensitive: false,
);

CanonicalValue? safeValue(Object? value, {int limit = 16 * 1024}) {
  var left = limit;
  var nodes = 1000;
  Object? copy(Object? value, int depth) {
    if (--nodes < 0 || left <= 0 || depth > 12) return null;
    switch (value) {
      case null || bool():
        return value;
      case num():
        return value.isFinite ? value : null;
      case String():
        final text = safeText(value, left);
        left -= text.length;
        return text;
      case List<Object?>():
        return [
          for (final entry in value)
            if (nodes > 0 && left > 0) copy(entry, depth + 1),
        ];
      case ClaudeJson():
        final result = <String, Object?>{};
        for (final MapEntry(:key, :value) in value.entries) {
          if (nodes <= 0 || left <= 0) break;
          final name = safeText(key, left.clamp(0, 200));
          left -= name.length;
          if (_secretKey.hasMatch(key)) {
            --nodes;
            left -= credentialRedaction.length;
            result[name] = credentialRedaction;
          } else {
            result[name] = copy(value, depth + 1);
          }
        }
        return result;
      default:
        return null;
    }
  }

  return value == null ? null : CanonicalValue(copy(value, 0));
}
