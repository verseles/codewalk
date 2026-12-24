import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'session_title_mark.dart';

/// The HTTP metadata subset is not an execution or hydration snapshot.
SessionSummary projectOpenCodeSession(Object? value, HarnessRef harness) {
  final data = _object(value);
  final id = openCodeSessionId(data['id']);
  final title = data['title'];
  if (title != null && title is! String) _malformed();
  final time = _object(data['time']);
  final updated = _instant(time['updated']);
  // The creation time and the outcome only order and annotate a row, so an
  // absent or unknown value leaves them out instead of failing the page.
  final created = _optionalEpoch(time['created']);
  final outcome = switch (data['outcome']) {
    'succeeded' => SessionOutcome.succeeded,
    'failed' => SessionOutcome.failed,
    'interrupted' => SessionOutcome.interrupted,
    _ => null,
  };
  final parent = data['parentID'];
  final metadata = <String, Object?>{};
  // The upstream project id is an annotation: several directories can share
  // one, and an unborn Git directory resolves to the literal "global".
  String? upstreamProjectId;
  final project = data['projectID'];
  if (project != null) {
    upstreamProjectId = _text(project);
    metadata['nativeProjectId'] = upstreamProjectId;
  }
  // The canonical directory is the project identity (ADR-023: key projects by
  // host plus canonical directory).
  String? directory;
  final location = data['location'];
  if (location != null) {
    directory = _text(_object(location)['directory']);
    metadata['nativeDirectory'] = directory;
  }
  // The unread marker: the endpoint's idle and viewed epochs. They are
  // optional fields of the record, so an absent or unusable value leaves the
  // marker out instead of failing the page.
  SessionViewMarker? view;
  final idle = _optionalEpoch(time['idle']);
  if (idle != null) {
    final viewed = _optionalEpoch(time['viewed']);
    view = SessionViewMarker(idleAt: idle, viewedAt: viewed);
  }

  ForkLineage? fork;
  if (data['fork'] != null) {
    final native = _object(data['fork']);
    final source = openCodeSessionId(native['sessionID']);
    final boundary = _object(native['boundary']);
    final kind = _text(boundary['type']);
    final message = _text(boundary['messageID']);
    if (!message.startsWith('msg_')) _malformed();
    fork = ForkLineage(SessionRef(harness.host, harness.harness, source));
    // Native boundaries address a whole message, not a canonical timeline item.
    metadata['nativeForkBoundary'] = {'type': kind, 'messageId': message};
  }

  return SessionSummary(
    view: view,
    info: SessionInfo(
      ref: SessionRef(harness.host, harness.harness, id),
      title: openCodeTitle(title as String? ?? ''),
      ownership: const OwnershipInfo.unknown(
        reason: 'nativeSessionMetadataHasNoOwnershipProof',
      ),
      project: directory == null
          ? null
          : ProjectRef(
              harness.host,
              directory,
              upstreamProjectId: upstreamProjectId,
            ),
      lineage: SessionLineage(
        parent: parent == null
            ? null
            : SessionRef(
                harness.host,
                harness.harness,
                openCodeSessionId(parent),
              ),
        fork: fork,
      ),
      metadata: metadata.isEmpty ? null : CanonicalValue(metadata),
      titleMark: openCodeTitleMark(
        data['metadata'],
        id,
        root: parent == null && fork == null,
      ),
    ),
    updatedAt: updated,
    createdAt: created,
    outcome: outcome,
    archivedAt: _optionalEpoch(time['archived']),
    cost: switch (data['cost']) {
      final num amount when amount.isFinite && amount >= 0 => Cost(
        amount: amount,
        currency: 'USD',
        cumulative: true,
      ),
      _ => null,
    },
  );
}

/// The selection a session record carries: its model reference and agent.
///
/// An absent field stays null, which leaves the server's default in force.
/// A variant is any string, as the native reference allows; the model and
/// provider ids must be present.
Selection projectOpenCodeSelection(Object? value) {
  final data = _object(value);
  final model = data['model'];
  final ref = model == null ? null : _object(model);
  final variant = ref?['variant'];
  final agent = data['agent'];
  return Selection(
    modelId: ref == null ? null : _text(ref['id']),
    modelProviderId: ref == null ? null : _text(ref['providerID']),
    modelVariant: variant == null ? null : _text(variant, empty: true),
    agentId: agent == null ? null : _text(agent),
  );
}

String openCodeSessionId(Object? value) {
  final id = _text(value);
  if (!id.startsWith('ses')) _malformed();
  return id;
}

String _text(Object? value, {bool empty = false}) {
  if (value is! String ||
      (value.isEmpty && !empty) ||
      utf8.encode(value).length > 4096 ||
      utf8.decode(utf8.encode(value)) != value) {
    _malformed();
  }
  return value;
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, Object?>) _malformed();
  return value;
}

DateTime _instant(Object? value) {
  if (value is! num || !value.isFinite || value.abs() > 8640000000000000) {
    _malformed();
  }
  return DateTime.fromMicrosecondsSinceEpoch(
    (value * 1000).round(),
    isUtc: true,
  );
}

/// An optional epoch in milliseconds, or null when the value is absent or not
/// a usable instant.
DateTime? _optionalEpoch(Object? value) {
  if (value is! num || !value.isFinite) return null;
  final millis = value.round();
  if (millis.abs() > 8640000000000000) return null;
  try {
    return DateTime.fromMicrosecondsSinceEpoch(millis * 1000, isUtc: true);
  } on ArgumentError {
    // The marker is optional: an unusable epoch leaves it out instead of
    // failing the read.
    return null;
  }
}

Never _malformed() =>
    throw const FormatException('Malformed OpenCode session metadata.');

/// Parses the `GET /api/session/active` map into running native session IDs.
Set<String> openCodeActiveSessions(Object? value) {
  if (value is! Map<String, Object?> ||
      value['data'] is! Map<String, Object?>) {
    throw const FormatException('Malformed active map.');
  }
  final active = value['data']! as Map<String, Object?>;
  for (final MapEntry(:key, :value) in active.entries) {
    if (!key.startsWith('ses') ||
        value is! Map<String, Object?> ||
        value['type'] != 'running') {
      throw const FormatException('Malformed active entry.');
    }
  }
  return active.keys.toSet();
}
