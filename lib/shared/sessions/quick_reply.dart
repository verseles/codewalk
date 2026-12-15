import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/services.dart';

import 'session_selection.dart';

/// Where a quick reply's text goes in the composer.
enum QuickReplyInsert { cursor, replace }

/// The project a reply belongs to: one directory of one saved server.
typedef QuickReplyProject = ({String server, String directory});

/// The agent, model and variant a reply asks for, in the canonical terms of
/// [Selection]. A null agent or model leaves the session's own; a model
/// without a variant means Auto.
final class QuickReplySelection {
  const QuickReplySelection({
    this.agentId,
    this.providerId,
    this.modelId,
    this.variant,
  });

  final String? agentId;
  final String? providerId;
  final String? modelId;
  final String? variant;

  bool get hasModel => providerId != null && modelId != null;
  bool get isEmpty => agentId == null && !hasModel;

  /// Provider and model come together, and a variant needs its model.
  bool get valid =>
      !isEmpty &&
      (providerId == null) == (modelId == null) &&
      (variant == null || hasModel);

  bool agentMatches(Selection? now) =>
      agentId == null || now?.agentId == agentId;

  bool modelMatches(Selection? now) =>
      !hasModel ||
      (now?.modelProviderId == providerId &&
          now?.modelId == modelId &&
          now?.modelVariant == variant);

  bool matches(Selection? now) => agentMatches(now) && modelMatches(now);

  CatalogEntry? agentIn(SessionSelectionState state) => agentId == null
      ? null
      : state.agents.where((agent) => agent.id == agentId).firstOrNull;

  ModelEntry? modelIn(SessionSelectionState state) => !hasModel
      ? null
      : state.models
            .where((m) => m.providerId == providerId && m.id == modelId)
            .firstOrNull;

  bool agentMissing(SessionSelectionState state) =>
      agentId != null && agentIn(state) == null;

  /// Whether the model is not offered, or no longer lists the variant.
  bool modelMissing(SessionSelectionState state) {
    if (!hasModel) return false;
    final model = modelIn(state);
    return model == null ||
        (variant != null && !model.variants.contains(variant));
  }

  bool missing(SessionSelectionState state) =>
      agentMissing(state) || modelMissing(state);

  /// What is offered here stays; what is not comes from [substitute], the
  /// choice remembered for this server.
  QuickReplySelection filledFrom(
    QuickReplySelection? substitute,
    SessionSelectionState state,
  ) {
    if (substitute == null) return this;
    final agent = agentMissing(state);
    final model = modelMissing(state);
    return QuickReplySelection(
      agentId: agent ? substitute.agentId ?? agentId : agentId,
      providerId: model && substitute.hasModel
          ? substitute.providerId
          : providerId,
      modelId: model && substitute.hasModel ? substitute.modelId : modelId,
      variant: model && substitute.hasModel ? substitute.variant : variant,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is QuickReplySelection &&
      other.agentId == agentId &&
      other.providerId == providerId &&
      other.modelId == modelId &&
      other.variant == variant;

  @override
  int get hashCode => Object.hash(agentId, providerId, modelId, variant);
}

/// A saved text the user puts in the composer with one tap (#620). It stays
/// on this device.
final class QuickReply {
  const QuickReply({
    required this.id,
    required this.text,
    this.name,
    this.insert = QuickReplyInsert.cursor,
    this.project,
    this.sendsItself = false,
    this.selection,
    this.substitutes = const {},
  });

  final String id;
  final String? name;
  final String text;
  final QuickReplyInsert insert;

  /// Null for a reply of every project.
  final QuickReplyProject? project;
  final bool sendsItself;
  final QuickReplySelection? selection;

  /// What the user chose, per server, for a [selection] not offered there.
  final Map<String, QuickReplySelection> substitutes;

  /// One line: the name, else the text.
  String get label {
    final name = this.name?.trim() ?? '';
    return name.isNotEmpty ? name : text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  bool visibleIn(QuickReplyProject? current) =>
      project == null || project == current;

  bool matchesQuery(String query) {
    final wanted = query.trim().toLowerCase();
    return wanted.isEmpty ||
        (name?.toLowerCase().contains(wanted) ?? false) ||
        text.toLowerCase().contains(wanted);
  }

  QuickReply withSubstitutes(Map<String, QuickReplySelection> next) =>
      QuickReply(
        id: id,
        text: text,
        name: name,
        insert: insert,
        project: project,
        sendsItself: sendsItself,
        selection: selection,
        substitutes: Map.unmodifiable(next),
      );
}

/// The field after [reply]: its text replaces everything, or the selected
/// range; without a valid caret it goes at the end. The caret follows it and
/// any composing range ends.
TextEditingValue insertQuickReply(TextEditingValue value, QuickReply reply) {
  final text = reply.text;
  if (reply.insert == QuickReplyInsert.replace) {
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
  final selection = value.selection;
  final valid = selection.isValid && selection.end <= value.text.length;
  final start = valid ? selection.start : value.text.length;
  final end = valid ? selection.end : value.text.length;
  return TextEditingValue(
    text: value.text.replaceRange(start, end, text),
    selection: TextSelection.collapsed(offset: start + text.length),
  );
}
