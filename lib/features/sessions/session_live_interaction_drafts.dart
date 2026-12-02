import 'package:codewalk_core/codewalk_core.dart';

/// Local drafts for pending permission rejection notes and typed form fields,
/// keyed by interaction ID (and owning child session when delegated).
///
/// Extracted from `SessionLiveController` so that file stays comfortably under
/// the 1,500-line architecture guard while preserving identical semantics.
final class SessionInteractionDrafts {
  final _notes = <String, String>{};
  final _formDrafts = <String, Map<String, dynamic>>{};

  String _key(InteractionId id, SessionRef? owner) =>
      owner != null ? '${owner.nativeId}/${id.value}' : id.value;

  Map<String, dynamic> formDraft(InteractionId id, {SessionRef? owner}) =>
      _formDrafts[_key(id, owner)] ?? const <String, dynamic>{};

  void setFormField(
    InteractionId id,
    String fieldKey,
    dynamic value, {
    SessionRef? owner,
  }) {
    final key = _key(id, owner);
    final current = Map<String, dynamic>.from(_formDrafts[key] ?? const {});
    if (value == null) {
      current.remove(fieldKey);
    } else {
      current[fieldKey] = value;
    }
    if (current.isEmpty) {
      _formDrafts.remove(key);
    } else {
      _formDrafts[key] = current;
    }
  }

  void clearFormDraft(InteractionId id, {SessionRef? owner}) {
    _formDrafts.remove(_key(id, owner));
  }

  String permissionNote(InteractionId id, {SessionRef? owner}) =>
      _notes[_key(id, owner)] ?? '';

  void setPermissionNote(InteractionId id, String value, {SessionRef? owner}) {
    final key = _key(id, owner);
    if (value.isEmpty) {
      _notes.remove(key);
    } else {
      _notes[key] = value;
    }
  }

  void prune(
    SessionState? state,
    SessionRef? Function(InteractionRequest) childOwner,
  ) {
    if (state == null || (_notes.isEmpty && _formDrafts.isEmpty)) return;
    final resident = {
      for (final r in state.interactions) _key(r.id, childOwner(r)),
    };
    _formDrafts.removeWhere((key, _) => !resident.contains(key));
    _notes.removeWhere((key, _) => !resident.contains(key));
  }
}
