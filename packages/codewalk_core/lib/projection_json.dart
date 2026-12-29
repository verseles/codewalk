/// Reads a harness's loose JSON for a projection, bounded and redacted.
/// Apart from the main library, whose users have no use for such short names.
library;

import 'src/credential_text.dart';
import 'src/values.dart';

typedef Json = Map<String, Object?>;

Json object(Object? value) => value is Json ? value : const {};
Iterable<Json> objects(Object? value) =>
    value is List ? value.whereType<Json>() : const [];
String? nonempty(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;
int? count(Object? value) => value is int && value >= 0 ? value : null;

String safeText(String text, int limit) {
  var end = text.length.clamp(0, limit);
  if (end > 0 && (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return redactCredentialSlice(text, 0, end);
}

final _sensitive = RegExp(
  r'^(authorization|password|passwd|secret|token|api[_-]?key|access[_-]?token|'
  r'refresh[_-]?token|client[_-]?secret|private[_-]?key|cookie)$',
  caseSensitive: false,
);

CanonicalValue? safeValue(Object? value, {int limit = 16 * 1024}) {
  var remaining = limit;
  var nodes = 1000;
  String text(String s) {
    final result = safeText(s, remaining);
    remaining -= result.length.clamp(0, remaining);
    return result;
  }

  Object? copy(Object? node, int depth) {
    if (--nodes < 0 || remaining == 0 || depth > 12) return null;
    if (node is String) return text(node);
    if (node is Json) {
      final result = <String, Object?>{};
      for (final entry in node.entries) {
        if (remaining == 0 || nodes <= 0) break;
        final key = text(entry.key);
        result[key] = copy(
          _sensitive.hasMatch(entry.key) ? credentialRedaction : entry.value,
          depth + 1,
        );
      }
      return result;
    }
    if (node is List) {
      final result = <Object?>[];
      for (final entry in node) {
        if (remaining == 0 || nodes <= 0) break;
        result.add(copy(entry, depth + 1));
      }
      return result;
    }
    return node is bool || node is num && node.isFinite ? node : null;
  }

  return value == null ? null : CanonicalValue(copy(value, 0));
}
