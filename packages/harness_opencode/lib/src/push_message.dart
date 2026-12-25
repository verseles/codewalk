import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

/// What the decrypted [text] of a push tells (`specs/v2/push.md`), or null for
/// one CodeWalk does not show: another version, a plugin's own message, an
/// unknown type or one without the ids it needs. [endpoint] names the server
/// that the box was sealed by.
AttentionPush? openCodePushMessage(
  String text, {
  required SessionRef Function(String nativeId) endpoint,
}) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (json is! Map<String, Object?> || json['v'] != 1) return null;
  final millis = json['time'];
  if (millis is! int || millis < 0 || millis > 8640000000000000) return null;
  final time = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  if (json['type'] == 'clear') {
    final ids = [
      if (json['ids'] case final List<Object?> list)
        for (final id in list)
          if (id is String && id.isNotEmpty) id,
    ];
    return ids.isEmpty ? null : AttentionPushClear(time: time, ids: ids);
  }
  if (json case {
    'id': final String id,
    'sessionID': final String session,
    'data': final Map<String, Object?> data,
  } when id.isNotEmpty && session.startsWith('ses_')) {
    final kind = switch ((json['type'], data['outcome'])) {
      ('permission', _) => AttentionPushKind.approval,
      ('form', _) => AttentionPushKind.question,
      ('turn', 'failed') => AttentionPushKind.failed,
      ('turn', 'succeeded') => AttentionPushKind.finished,
      _ => null,
    };
    if (kind == null) return null;
    final request = switch (kind) {
      AttentionPushKind.approval => _text(data['requestID']),
      AttentionPushKind.question => _text(data['formID']),
      _ => null,
    };
    final asks =
        kind == AttentionPushKind.approval ||
        kind == AttentionPushKind.question;
    if (asks && request == null) return null;
    final asker = asks ? _text(data['replySessionID']) ?? session : session;
    if (!asker.startsWith('ses_')) return null;
    return AttentionPushNotice(
      time: time,
      id: id,
      kind: kind,
      session: endpoint(session),
      asker: endpoint(asker),
      request: request,
      title: _text(json['title']) ?? '',
      detail: switch (kind) {
        AttentionPushKind.approval => _permission(data),
        AttentionPushKind.question => _question(data) ?? _text(json['body']),
        AttentionPushKind.failed => switch (data['error']) {
          {'message': final String message} => _text(message),
          _ => null,
        },
        AttentionPushKind.finished => _text(data['text']),
      },
    );
  }
  return null;
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

String? _permission(Map<String, Object?> data) {
  final action = _text(data['action']);
  if (action == null) return null;
  final resources = [
    if (data['resources'] case final List<Object?> list)
      for (final resource in list)
        if (_text(resource) case final text? when text != '*') text,
  ].join(', ');
  return [
    resources.isEmpty ? action : '$action: $resources',
    ?_text(data['message']),
  ].join(' · ');
}

String? _question(Map<String, Object?> data) => switch (data['fields']) {
  [final Map<String, Object?> field, ...] =>
    _text(field['description']) ?? _text(field['title']),
  _ => null,
};
