import 'package:codewalk_core/codewalk_core.dart';

import 'agent_color.dart';
import 'model_catalog.dart';

/// Projects one `GET /api/agent` row for `@` subagent mentions (#292).
///
/// Returns null for hidden or primary-only agents.
CatalogEntry? projectOpenCodeMentionAgentRow(Object? row) {
  final agent = openCodeCatalogObject(row);
  final mode = agent['mode'];
  final hidden = agent['hidden'];
  final description = agent['description'];
  if (mode is! String || hidden is! bool) {
    throw const FormatException('Malformed agent.');
  }
  if (hidden || (mode != 'subagent' && mode != 'all')) return null;
  return CatalogEntry(
    id: openCodeCatalogText(agent['id']),
    kind: const OpenValue.known(CatalogKind.agent),
    label: openCodeCatalogText(agent['name'], empty: true),
    description: description == null
        ? null
        : openCodeCatalogText(description, empty: true),
    color: openCodeAgentColor(agent['color']),
  );
}

/// Projects one `GET /api/command` row into a canonical command entry (#292).
CatalogEntry projectOpenCodeCommandRow(Object? row) {
  final command = openCodeCatalogObject(row);
  final name = openCodeCatalogText(command['name']);
  final description = command['description'];
  return CatalogEntry(
    id: name,
    kind: const OpenValue.known(CatalogKind.command),
    label: name,
    description: description == null
        ? null
        : openCodeCatalogText(description, empty: true),
  );
}

/// Projects one `GET /api/skill` row into a canonical skill entry (#292).
///
/// Only id, name, and description cross the adapter seam; server paths and
/// full skill bodies are never retained.
CatalogEntry projectOpenCodeSkillRow(Object? row) {
  final skill = openCodeCatalogObject(row);
  final id = openCodeCatalogText(skill['id']);
  final name = openCodeCatalogText(skill['name']);
  final description = skill['description'];
  return CatalogEntry(
    id: id,
    kind: const OpenValue.known(CatalogKind.skill),
    label: name,
    description: description == null
        ? null
        : openCodeCatalogText(description, empty: true),
  );
}
