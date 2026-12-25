import 'claude_json.dart';
import 'claude_protocol.dart' show ControlAnswer, PermissionRequest;

final class ClaudeInitialize {
  ClaudeInitialize._(ClaudeJson body, ClaudeJson envelope)
    : models = List.unmodifiable(objects(body['models']).map(ClaudeModel._)),
      commands = List.unmodifiable(
        objects(body['commands']).map(ClaudeCatalogEntry._),
      ),
      agents = _catalog(body['agents']),
      skills = _catalog(body['skills']),
      currentPermissionMode = nonempty(body['current_permission_mode']),
      sessionState = nonempty(body['session_state']),
      workInFlight = Map.unmodifiable(object(body['work_in_flight'])),
      capabilities = strings(body['capabilities']),
      version = nonempty(body['claude_code_version']),
      account = _account(object(body['account'])),
      pendingPermissions = _pending(envelope['pending_permission_requests']),
      pendingUserDialogs = _pending(envelope['pending_user_dialog_requests']);

  static ClaudeInitialize? fromAnswer(ControlAnswer answer) {
    if (!answer.success ||
        !(answer.body['models'] is List<Object?> ||
            answer.body['claude_code_version'] is String ||
            answer.envelope.containsKey('pending_permission_requests'))) {
      return null;
    }
    return ClaudeInitialize._(answer.body, answer.envelope);
  }

  /// Reconstitutes a catalog without restoring transient session state.
  static ClaudeInitialize? fromCatalog(Object? value) {
    final json = object(value);
    if (json['models'] is! List<Object?>) return null;
    return ClaudeInitialize._(json, const {});
  }

  /// Only what the draft model and mode pickers need belongs in preferences:
  /// never commands, agents, skills or their free-form text.
  Map<String, Object?> toCatalog() => {
    'models': [
      for (final model in models)
        {
          'value': model.value,
          'resolvedModel': ?model.resolvedModel,
          'displayName': model.displayName,
          'versionName': ?model.versionName,
          'supportsEffort': model.supportsEffort,
          'supportedEffortLevels': model.supportedEffortLevels,
          'supportsAutoMode': model.supportsAutoMode,
        },
    ],
  };

  final List<ClaudeModel> models;
  final List<ClaudeCatalogEntry> commands;
  final List<ClaudeCatalogEntry> agents;
  final List<ClaudeCatalogEntry> skills;
  final String? currentPermissionMode;
  final String? sessionState;
  final ClaudeJson workInFlight;
  final List<String> capabilities;
  final String? version;
  final Map<String, String> account;
  final List<PermissionRequest> pendingPermissions;
  final List<PermissionRequest> pendingUserDialogs;
}

final class ClaudeModel {
  ClaudeModel._(ClaudeJson json)
    : value = nonempty(json['value']),
      resolvedModel = nonempty(json['resolvedModel']),
      displayName = nonempty(json['displayName']),
      description = nonempty(json['description']),
      versionName =
          nonempty(json['versionName']) ??
          _versionName(
            nonempty(json['displayName']),
            nonempty(json['description']),
          ),
      supportsEffort = _boolean(json['supportsEffort']),
      supportedEffortLevels = _efforts(strings(json['supportedEffortLevels'])),
      supportsAutoMode = _boolean(json['supportsAutoMode']),
      supportsFastMode = _boolean(json['supportsFastMode']);

  final String? value;

  /// The full id [value] stands for now, the one a run reports.
  final String? resolvedModel;
  final String? displayName;
  final String? description;

  /// The model's name with its version, as its description tells it.
  final String? versionName;
  final bool? supportsEffort;
  final List<String> supportedEffortLevels;
  final bool? supportsAutoMode;
  final bool? supportsFastMode;
}

final class ClaudeCatalogEntry {
  ClaudeCatalogEntry._(ClaudeJson json)
    : name = nonempty(json['name']),
      description = nonempty(json['description']),
      argumentHint = nonempty(json['argumentHint']);

  final String? name;
  final String? description;
  final String? argumentHint;
}

final _currently = RegExp(r'\bcurrently ([^()\n]{1,80})\)');

String? _versionName(String? name, String? description) {
  if (description == null) return null;
  final now = _currently.firstMatch(description)?[1]?.trim();
  if (now != null) return now;
  final full = description.split(' · ').first.trim();
  return name != null && full.startsWith(name) && full.length <= 80
      ? full
      : null;
}

/// Claude Code takes `ultracode` where a model has `xhigh`, but never lists it
/// (#727).
List<String> _efforts(List<String> levels) =>
    levels.contains('xhigh') && !levels.contains('ultracode')
    ? List.unmodifiable([...levels, 'ultracode'])
    : levels;

bool? _boolean(Object? value) => value is bool ? value : null;

List<ClaudeCatalogEntry> _catalog(Object? value) => List.unmodifiable(
  array(value)
      .map((entry) {
        return ClaudeCatalogEntry._(
          entry is String ? {'name': entry} : object(entry),
        );
      })
      .where((entry) => entry.name != null),
);

Map<String, String> _account(ClaudeJson account) => Map.unmodifiable({
  for (final key in ['apiKeySource', 'tokenSource', 'apiProvider'])
    key: ?nonempty(account[key]),
});

List<PermissionRequest> _pending(Object? value) => List.unmodifiable(
  objects(
    value,
  ).map(PermissionRequest.fromEnvelope).whereType<PermissionRequest>(),
);
