import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_paths.dart';

export 'claude_json.dart' show ClaudeJson;

/// One independent record from the CLI's stdout. Stateful message correlation
/// (for partial events without a message ID) happens in ClaudeEvents.
sealed class ClaudeFrame {
  const ClaudeFrame(this.raw, this.type);

  static ClaudeFrame parse(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return Unknown(line);
    }
    if (decoded is! ClaudeJson) return Unknown(decoded);
    final type = nonempty(decoded['type']);
    switch (type) {
      case 'system':
        return switch (nonempty(decoded['subtype'])) {
          'init' => SystemInit._(decoded),
          'status' => SystemStatus._(decoded),
          final subtype? => SystemNotice._(decoded, subtype),
          null => Unknown(decoded, 'system'),
        };
      case 'rate_limit_event':
        return RateLimitEvent._(decoded);
      case 'stream_event':
        final event = object(decoded['event']);
        final kind = nonempty(event['type']);
        if (kind != null) return StreamDelta._(decoded, event, kind);
      case 'assistant':
        final message = object(decoded['message']);
        final id = nonempty(message['id']);
        if (id != null) return AssistantMessage._(decoded, message, id);
      case 'user':
        final id = nonempty(decoded['uuid']);
        if (id != null) return UserMessage._(decoded, id);
      case 'result':
        final subtype = nonempty(decoded['subtype']);
        if (subtype != null) return Result._(decoded, subtype);
      case 'control_request':
        final request = PermissionRequest.fromEnvelope(decoded);
        if (request != null) return request;
      case 'control_cancel_request':
        final id = nonempty(decoded['request_id']);
        if (id != null) return ControlCancel._(decoded, id);
      case 'control_response':
        final envelope = object(decoded['response']);
        final id = nonempty(envelope['request_id']);
        final subtype = envelope['subtype'];
        if (id != null && (subtype == 'success' || subtype == 'error')) {
          return ControlAnswer._(decoded, envelope, id, subtype == 'success');
        }
      case 'command_lifecycle':
        final id = nonempty(decoded['command_uuid']);
        final state = nonempty(decoded['state']);
        if (id != null && state != null) {
          return CommandLifecycle._(decoded, id, state);
        }
    }
    return Unknown(decoded, type ?? 'unknown');
  }

  final Object? raw;
  final String type;
  ClaudeJson get _json => object(raw);
  String? get uuid => nonempty(_json['uuid']);
  String? get sessionId => nonempty(_json['session_id']);
  String? get parentToolUseId => nonempty(_json['parent_tool_use_id']);
  String? get agentId => nonempty(_json['agent_id']);
  DateTime? get writtenAt {
    final iso = nonempty(_json['written_at'] ?? _json['timestamp']);
    return iso == null ? null : DateTime.tryParse(iso);
  }
}

final class SystemInit extends ClaudeFrame {
  const SystemInit._(ClaudeJson raw) : super(raw, 'system');
  String? get cwd => switch (nonempty(_json['cwd'])) {
    final cwd? => claudeShownPath(cwd),
    null => null,
  };
  String? get version => nonempty(_json['claude_code_version']);
  String? get model => nonempty(_json['model']);
  String? get permissionMode => nonempty(_json['permissionMode']);
  List<String> get tools => strings(_json['tools']);
  List<String> get skills => strings(_json['skills']);
  List<String> get capabilities => strings(_json['capabilities']);
}

final class SystemStatus extends ClaudeFrame {
  const SystemStatus._(ClaudeJson raw) : super(raw, 'system');
  String? get status => nonempty(_json['status']);
  String? get permissionMode => nonempty(_json['permissionMode']);
}

/// How much of the plan's limits is used, told when it changes (#726).
final class RateLimitEvent extends ClaudeFrame {
  const RateLimitEvent._(ClaudeJson raw) : super(raw, 'rate_limit_event');

  ClaudeJson get _info => object(_json['rate_limit_info']);

  /// Whether the limit stopped the turn.
  bool get rejected => _info['status'] == 'rejected';

  /// When the limit that matters now renews.
  DateTime? get resetsAt => _epoch(_info['resetsAt']);

  /// The five hours and the week of the whole plan, those the event tells.
  ({ClaudeLimit? session, ClaudeLimit? week}) get limits {
    final windows = object(_info['unifiedWindows']);
    ClaudeLimit? read(String name) {
      final window = object(windows[name]);
      final used = window['utilization'];
      return used is num && used >= 0 && used <= 10
          ? (
              // Two decimals of a fraction, without its binary dust.
              usedPercent: (used * 1000).round() / 10,
              resetsAt: _epoch(window['resetsAt']),
            )
          : null;
    }

    return (session: read('five_hour'), week: read('seven_day'));
  }

  static DateTime? _epoch(Object? seconds) =>
      seconds is int && seconds > 0 && seconds < 100000000000
      ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
      : null;
}

typedef ClaudeLimit = ({num usedPercent, DateTime? resetsAt});

final class SystemNotice extends ClaudeFrame {
  const SystemNotice._(ClaudeJson raw, this.subtype) : super(raw, 'system');
  final String subtype;
  ClaudeJson get data => _json;
}

enum StreamEventKind {
  messageStart,
  blockStart,
  blockDelta,
  blockStop,
  messageDelta,
  messageStop,
  unknown,
}

enum StreamDeltaKind { text, thinking, inputJson, signature, unknown }

final class StreamDelta extends ClaudeFrame {
  const StreamDelta._(ClaudeJson raw, this.event, this.eventType)
    : super(raw, 'stream_event');

  final ClaudeJson event;
  final String eventType;
  StreamEventKind get kind => switch (eventType) {
    'message_start' => StreamEventKind.messageStart,
    'content_block_start' => StreamEventKind.blockStart,
    'content_block_delta' => StreamEventKind.blockDelta,
    'content_block_stop' => StreamEventKind.blockStop,
    'message_delta' => StreamEventKind.messageDelta,
    'message_stop' => StreamEventKind.messageStop,
    _ => StreamEventKind.unknown,
  };
  String? get messageId =>
      nonempty(_json['api_message_id']) ?? nonempty(message['id']);
  ClaudeJson get message => object(event['message']);
  int? get blockIndex => indexOf(event['index']);
  ClaudeBlock? get block {
    final raw = event['content_block'];
    return raw is ClaudeJson ? ClaudeBlock._(raw) : null;
  }

  ClaudeJson get delta => object(event['delta']);
  StreamDeltaKind get deltaKind => switch (delta['type']) {
    'text_delta' => StreamDeltaKind.text,
    'thinking_delta' => StreamDeltaKind.thinking,
    'input_json_delta' => StreamDeltaKind.inputJson,
    'signature_delta' => StreamDeltaKind.signature,
    _ => StreamDeltaKind.unknown,
  };
  String? get fragment {
    final value = switch (deltaKind) {
      StreamDeltaKind.text => delta['text'],
      StreamDeltaKind.thinking => delta['thinking'],
      StreamDeltaKind.inputJson => delta['partial_json'],
      StreamDeltaKind.signature => delta['signature'],
      StreamDeltaKind.unknown => null,
    };
    return value is String ? value : null;
  }
}

enum ClaudeBlockKind { text, thinking, toolUse, toolResult, image, unknown }

final class ClaudeBlock {
  const ClaudeBlock._(this.raw);
  final ClaudeJson raw;
  String get type => nonempty(raw['type']) ?? 'unknown';
  ClaudeBlockKind get kind => switch (type) {
    'text' => ClaudeBlockKind.text,
    'thinking' => ClaudeBlockKind.thinking,
    'tool_use' => ClaudeBlockKind.toolUse,
    'tool_result' => ClaudeBlockKind.toolResult,
    'image' => ClaudeBlockKind.image,
    _ => ClaudeBlockKind.unknown,
  };
  String get text => switch (raw['text'] ?? raw['thinking']) {
    final String text => text,
    _ => '',
  };
  String? get toolUseId => nonempty(raw['id'] ?? raw['tool_use_id']);
  String? get toolName => nonempty(raw['name']);
  ClaudeJson get input => object(raw['input']);
  Object? get content => raw['content'];

  /// The blocks of a tool's result; none when it is plain text.
  List<ClaudeBlock> get parts => _blocks(content);
  bool get isError => raw['is_error'] == true;

  /// The base64 image this block carries, when it is one.
  ClaudeImage? get image {
    if (kind != ClaudeBlockKind.image) return null;
    final source = object(raw['source']);
    if (source['type'] != 'base64') return null;
    final mediaType = nonempty(source['media_type']);
    final data = nonempty(source['data']);
    return mediaType == null || data == null
        ? null
        : ClaudeImage(mediaType: mediaType, base64Data: data);
  }
}

List<ClaudeBlock> _blocks(Object? content) =>
    List.unmodifiable(objects(content).map(ClaudeBlock._));

final class AssistantMessage extends ClaudeFrame {
  const AssistantMessage._(ClaudeJson raw, this.message, this.id)
    : super(raw, 'assistant');
  final ClaudeJson message;
  final String id;
  List<ClaudeBlock> get blocks => _blocks(message['content']);
  String? get model => nonempty(message['model']);
}

final class UserMessage extends ClaudeFrame {
  const UserMessage._(ClaudeJson raw, this.id) : super(raw, 'user');
  final String id;
  Object? get content => object(_json['message'])['content'];
  List<ClaudeBlock> get blocks => _blocks(content);
  String get text => switch (content) {
    final String text => text,
    _ =>
      blocks
          .where((block) => block.kind == ClaudeBlockKind.text)
          .map((block) => block.text)
          .join('\n'),
  };
  Object? get toolUseResult => _json['tool_use_result'];
  bool get replay => _json['isReplay'] == true;
  bool get synthetic => _json['isSynthetic'] == true || _json['isMeta'] == true;
  bool get localCommandOutput {
    if (_json['local_command_run'] != null) return true;
    final value = content;
    // Older CLI versions did not label the synthetic local command stdout.
    return value is String &&
        value.startsWith('<local-command-stdout>') &&
        value.endsWith('</local-command-stdout>');
  }
}

final class Result extends ClaudeFrame {
  const Result._(ClaudeJson raw, this.subtype) : super(raw, 'result');
  final String subtype;
  bool get isError => _json['is_error'] == true;
  String? get stopReason => nonempty(_json['stop_reason']);
  String? get terminalReason => nonempty(_json['terminal_reason']);
  int? get durationMs => indexOf(_json['duration_ms']);
  int? get durationApiMs => indexOf(_json['duration_api_ms']);
  num? get totalCostUsd => count(_json['total_cost_usd']);
  ClaudeJson get usage => object(_json['usage']);
  List<String> get errors => strings(_json['errors']);
  String? get text => nonempty(_json['result']);
}

final class PermissionRequest extends ClaudeFrame {
  const PermissionRequest._(
    ClaudeJson raw,
    this.request,
    this.requestId,
    this.toolName, [
    this.elicitation,
  ]) : super(raw, 'control_request');

  static PermissionRequest? fromEnvelope(ClaudeJson raw) {
    final request = object(raw['request']);
    final id = nonempty(raw['request_id']);
    if (id == null) return null;
    if (request['subtype'] == 'elicitation') {
      final form = switch (request['mode']) {
        'url' => mcpLinkSpec(request['url']),
        'form' || null => mcpFormSpec(
          request['requested_schema'],
          order: request['property_order'],
        ),
        _ => null,
      };
      final server = nonempty(request['mcp_server_name']) ?? 'MCP';
      // One the app cannot show is refused, as any request it does not know.
      return form == null
          ? null
          : PermissionRequest._(raw, request, id, 'mcp__$server', form);
    }
    final tool = nonempty(request['tool_name']);
    return request['subtype'] == 'can_use_tool' && tool != null
        ? PermissionRequest._(raw, request, id, tool)
        : null;
  }

  /// What an MCP server asks the person for; null for a tool's request.
  final FormSpec? elicitation;

  final ClaudeJson request;
  final String requestId;
  final String toolName;
  ClaudeJson get input => object(request['input']);
  String? get toolUseId => nonempty(request['tool_use_id']);

  /// The sub-agent that asks, when it is not the conversation itself.
  @override
  String? get agentId => nonempty(request['agent_id']);
  bool get requiresUserInteraction =>
      request['requires_user_interaction'] == true;
  List<Object?> get permissionSuggestions =>
      array(request['permission_suggestions']);
}

final class ControlCancel extends ClaudeFrame {
  const ControlCancel._(ClaudeJson raw, this.requestId)
    : super(raw, 'control_cancel_request');
  final String requestId;
}

final class ControlAnswer extends ClaudeFrame {
  const ControlAnswer._(
    ClaudeJson raw,
    this.envelope,
    this.requestId,
    this.success,
  ) : super(raw, 'control_response');
  final ClaudeJson envelope;
  final String requestId;
  final bool success;
  ClaudeJson get body => object(envelope['response']);
  String? get error => nonempty(envelope['error']);

  /// Whether it answers a request of the CLI, instead of one of the app's.
  bool get answersRequest =>
      const {'allow', 'deny'}.contains(body['behavior']) ||
      const {'accept', 'decline', 'cancel'}.contains(body['action']);
  String? get errorCode => nonempty(envelope['error_code']);
}

final class CommandLifecycle extends ClaudeFrame {
  const CommandLifecycle._(ClaudeJson raw, this.commandUuid, this.state)
    : super(raw, 'command_lifecycle');
  final String commandUuid;
  final String state;
  bool? get idle => switch (_json['idle']) {
    final bool idle => idle,
    _ => null,
  };
}

final class Unknown extends ClaudeFrame {
  const Unknown(super.raw, [super.type = 'unknown']);

  /// The request of the CLI this is, when it waits for an answer.
  String? get requestId =>
      type == 'control_request' ? nonempty(_json['request_id']) : null;
}

/// Raw base64 bytes encoded as one image block in the user message.
final class ClaudeImage {
  const ClaudeImage({required this.mediaType, required this.base64Data});
  final String mediaType;
  final String base64Data;

  ClaudeJson _toJson() => {
    'type': 'image',
    'source': {'type': 'base64', 'media_type': mediaType, 'data': base64Data},
  };
}

enum ClaudePriority { now, next, later }

String userLine(
  String uuid,
  String text, {
  String? sessionId,
  Iterable<ClaudeImage> images = const [],
  ClaudePriority? priority,
}) => _line({
  'type': 'user',
  'session_id': sessionId ?? '',
  'uuid': uuid,
  'message': {
    'role': 'user',
    'content': images.isEmpty
        ? text
        : [
            if (text.isNotEmpty) {'type': 'text', 'text': text},
            for (final image in images) image._toJson(),
          ],
  },
  'parent_tool_use_id': null,
  if (priority != null) 'priority': priority.name,
});

String controlLine(
  String requestId,
  String subtype, [
  ClaudeJson params = const {},
]) => _line({
  'type': 'control_request',
  'request_id': requestId,
  'request': {...params, 'subtype': subtype},
});

String allowLine(
  String requestId,
  ClaudeJson updatedInput, {
  List<ClaudeJson>? permissions,
}) => _answerLine(requestId, {
  'behavior': 'allow',
  'updatedInput': updatedInput,
  'updatedPermissions': ?permissions,
});

String denyLine(String requestId, String message, {bool? interrupt}) =>
    _answerLine(requestId, {
      'behavior': 'deny',
      'message': message,
      'interrupt': ?interrupt,
    });

String answerQuestionLine(
  String requestId,
  ClaudeJson input,
  ClaudeJson answers,
) => allowLine(requestId, {...input, 'answers': answers});

String elicitationLine(
  String requestId,
  String action, {
  ClaudeJson? content,
}) => _answerLine(requestId, {'action': action, 'content': ?content});

/// Refuses a request the app does not know: without an answer the turn would
/// wait for ever.
String refusalLine(String requestId, String error) => _line({
  'type': 'control_response',
  'response': {'subtype': 'error', 'request_id': requestId, 'error': error},
});

String _answerLine(String requestId, ClaudeJson body) => _line({
  'type': 'control_response',
  'response': {'subtype': 'success', 'request_id': requestId, 'response': body},
});

String _line(ClaudeJson value) {
  final json = jsonEncode(value);
  if (json.contains('\n') || json.contains('\r')) {
    throw StateError('A frame must encode on one line');
  }
  return '$json\n';
}
