import 'package:codewalk_core/codewalk_core.dart';

/// Reads of untyped app-server JSON: a value of another shape is absent, never
/// an error, since the protocol grows with every release.
typedef Json = Map<String, Object?>;

Json? jsonObject(Object? value) => value is Json ? value : null;

List<Object?> jsonList(Object? value) =>
    value is List<Object?> ? value : const [];

Iterable<Json> jsonObjects(Object? value) => jsonList(value).whereType<Json>();

String? jsonText(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

int? jsonInt(Object? value) =>
    value is num && value.isFinite ? value.toInt() : null;

int? jsonCount(Object? value) => switch (jsonInt(value)) {
  final count? when count >= 0 => count,
  _ => null,
};

const _maxInstantMs = 8640000000000000;

DateTime? jsonMillis(Object? value) => switch (jsonInt(value)) {
  final ms? when ms.abs() <= _maxInstantMs =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
  _ => null,
};

DateTime? jsonSeconds(Object? value) =>
    value is num && value.isFinite && value.abs() <= _maxInstantMs / 1000
    ? jsonMillis(value * 1000)
    : null;

/// [text] without credentials and at most [limit] long. The whole text is
/// redacted before the cut, so no credential crosses it.
String safeText(String text, int limit) {
  if (text.length <= limit) return redactCredentialText(text);
  var end = limit;
  // Never half of a surrogate pair.
  if (end > 0 && (text.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
  return redactCredentialSlice(text, 0, end);
}

/// [value] as bounded, redacted canonical data.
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
        return [for (final entry in value) copy(entry, depth + 1)];
      case Json():
        return {
          for (final MapEntry(:key, :value) in value.entries)
            safeText(key, 200): _secretKey.hasMatch(key)
                ? credentialRedaction
                : copy(value, depth + 1),
        };
      default:
        return null;
    }
  }

  return value == null ? null : CanonicalValue(copy(value, 0));
}

final _secretKey = RegExp(
  r'^(authorization|password|passwd|secret|token|api[_-]?key|access[_-]?token|'
  r'refresh[_-]?token|client[_-]?secret|private[_-]?key|cookie)$',
  caseSensitive: false,
);
