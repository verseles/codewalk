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

  /// Only the picker catalog belongs in preferences.
  Map<String, Object?> toCatalog() => {
    'models': [
      for (final model in models)
        {
          'value': model.value,
          'displayName': model.displayName,
          'description': model.description,
          'supportsEffort': model.supportsEffort,
          'supportedEffortLevels': model.supportedEffortLevels,
          'supportsAutoMode': model.supportsAutoMode,
          'supportsFastMode': model.supportsFastMode,
        },
    ],
    'commands': _catalogJson(commands),
    'agents': _catalogJson(agents),
    'skills': _catalogJson(skills),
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

List<Map<String, String?>> _catalogJson(List<ClaudeCatalogEntry> entries) => [
  for (final entry in entries)
    {
      'name': entry.name,
      'description': entry.description,
      'argumentHint': entry.argumentHint,
    },
];

final class ClaudeModel {
  ClaudeModel._(ClaudeJson json)
    : value = nonempty(json['value']),
      displayName = nonempty(json['displayName']),
      description = nonempty(json['description']),
      supportsEffort = _boolean(json['supportsEffort']),
      supportedEffortLevels = strings(json['supportedEffortLevels']),
      supportsAutoMode = _boolean(json['supportsAutoMode']),
      supportsFastMode = _boolean(json['supportsFastMode']);

  final String? value;
  final String? displayName;
  final String? description;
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
