import 'package:codewalk_core/codewalk_core.dart';

import 'codex_json.dart';
import 'codex_media.dart';

/// Every item of one thread keeps one generation: an id means the same item
/// live, in history and after a reconnect.
const codexGeneration = 'codex';

const _textLimit = 512 * 1024;
const _outputLimit = 64 * 1024;
const _commandLimit = 16 * 1024;
const _diffLimit = 64 * 1024;

/// The turn an item belongs to, as far as it is known.
final class CodexTurn {
  const CodexTurn(this.id, {this.startedAt, this.completedAt, this.model});

  factory CodexTurn.of(Json turn, {String? model}) => CodexTurn(
    jsonText(turn['id']) ?? 'unknown',
    startedAt: jsonSeconds(turn['startedAt']),
    completedAt: _completed(turn),
    model: model,
  );

  /// The times are whole seconds; the duration says the rest.
  static DateTime? _completed(Json turn) {
    final end = jsonSeconds(turn['completedAt']);
    final start = jsonSeconds(turn['startedAt']);
    final took = jsonInt(turn['durationMs']);
    return end == null || start == null || took == null || took < 0
        ? end
        : start.add(Duration(milliseconds: took));
  }

  final String id;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String? model;

  MessageRef get message => MessageRef(id);
  MessageAnchor get anchor => MessageAnchor(message: message, orderKey: '$id|');

  MessageContext get context => MessageContext(
    message: message,
    created: startedAt,
    completed: completedAt,
    modelId: model,
  );
}

/// A message of the user: its native item, and the id CodeWalk sent it under.
ItemId codexUserItemId(String nativeId, String? clientId) =>
    ItemId('user|${clientId ?? ''}|$nativeId');

/// The id a message was sent under, when this or another client gave it one.
String? codexClientIdOf(ItemId id) {
  final parts = id.value.split('|');
  return parts.length >= 3 && parts.first == 'user' && parts[1].isNotEmpty
      ? parts[1]
      : null;
}

ItemId codexItemId(String nativeId) => ItemId('item|$nativeId');
ItemId codexOutcomeId(String turnId) => ItemId('outcome|$turnId');

/// The turn a canonical item came from.
String? codexTurnOf(TimelineItem item) => item.turnId?.value;

/// Projects Codex thread items; stateless, so history and live agree.
final class CodexItems {
  CodexItems({required this.session, required this.version, this.media});

  final SessionRef session;
  final String version;
  final CodexMedia? media;

  SourceProvenance source(String type, {String? id, bool durable = true}) =>
      SourceProvenance(
        harness: session.harnessRef,
        version: version,
        nativeType: type,
        nativeEventId: id,
        durability: OpenValue.known(
          durable ? Durability.durable : Durability.ephemeral,
        ),
      );

  /// The rows of a whole [turn] as history returns it, with how it ended.
  List<TimelineItem> turnItems(Json turn, {String? model}) {
    final info = CodexTurn.of(turn, model: model);
    return [
      for (final item in jsonObjects(turn['items']))
        ?this.item(item, info, settled: _itemSettled(turn, item)),
      ?outcome(turn),
    ];
  }

  static bool _itemSettled(Json turn, Json item) =>
      turn['status'] != 'inProgress' || item['completedAtMs'] != null;

  /// How [turn] ended; null while it runs.
  TurnOutcome? outcome(Json turn) {
    final info = CodexTurn.of(turn);
    final kind = switch (turn['status']) {
      'completed' => OutcomeKind.succeeded,
      'failed' => OutcomeKind.failed,
      'interrupted' => OutcomeKind.interrupted,
      _ => null,
    };
    if (kind == null) return null;
    return TurnOutcome(
      meta: ItemMeta(
        id: codexOutcomeId(info.id),
        turnId: TurnId(info.id),
        generation: codexGeneration,
        status: const OpenValue.known(ItemStatus.completed),
        source: source('turn', id: info.id),
        message: info.context,
        anchor: info.anchor,
      ),
      kind: OpenValue.known(kind),
      error: codexError(jsonObject(turn['error'])),
    );
  }

  /// [item] of [turn]; null for what the app shows nowhere. An unsettled one
  /// is still being written.
  TimelineItem? item(Json item, CodexTurn turn, {required bool settled}) {
    final id = jsonText(item['id']);
    final type = jsonText(item['type']);
    if (id == null || type == null) return null;
    final started = jsonMillis(item['startedAtMs']);
    final completed = jsonMillis(item['completedAtMs']);
    ItemMeta meta([ItemStatus? status]) => ItemMeta(
      id: codexItemId(id),
      turnId: TurnId(turn.id),
      generation: codexGeneration,
      status: OpenValue.known(
        status ?? (settled ? ItemStatus.completed : ItemStatus.streaming),
      ),
      source: source(type, id: id, durable: settled),
      message: turn.context,
      anchor: turn.anchor,
      writtenAt: completed ?? started,
    );

    String text(Object? value) =>
        safeText(value is String ? value : '', _textLimit);
    Notice notice(NoticeKind kind, String text) =>
        Notice(meta: meta(), kind: OpenValue.known(kind), text: text);

    switch (type) {
      case 'userMessage':
        return _user(item, id, turn, started);
      case 'agentMessage':
        return AssistantText(
          meta: meta(),
          text: text(item['text']),
          complete: settled,
        );
      // What Plan mode proposes: it is the turn's answer.
      case 'plan':
        return AssistantText(
          meta: meta(),
          text: text(item['text']),
          complete: settled,
        );
      case 'exitedReviewMode':
        return AssistantText(
          meta: meta(),
          text: text(item['review']),
          complete: settled,
        );
      case 'enteredReviewMode':
        return notice(NoticeKind.system, text(item['review']));
      case 'reasoning':
        final summary = jsonList(item['summary']).whereType<String>();
        final raw = jsonList(item['content']).whereType<String>();
        return Reasoning(
          meta: meta(),
          text: text((summary.isEmpty ? raw : summary).join('\n\n')),
          complete: settled,
          started: started,
          completed: completed,
        );
      case 'commandExecution':
        return _command(item, meta, started, completed);
      case 'fileChange':
        return _fileChange(item, meta);
      case 'mcpToolCall' || 'dynamicToolCall':
        return _toolCall(item, type, id, meta);
      case 'webSearch':
        return ToolCall(
          meta: meta(),
          kind: const OpenValue.known(ToolKind.webSearch),
          rawName: 'web_search',
          input: safeValue({'query': ?_searchTarget(item)}),
        );
      case 'imageView':
        return ToolCall(
          meta: meta(),
          kind: const OpenValue.known(ToolKind.read),
          rawName: 'view_image',
          input: safeValue({'path': item['path']}),
        );
      case 'imageGeneration':
        return _imageGeneration(item, id, meta);
      // The end of delegated work is a report, not another start of it.
      case 'subAgentActivity'
          when item['kind'] == 'completed' || item['kind'] == 'interrupted':
        final child = jsonText(item['agentThreadId']);
        final name = jsonText(item['agentPath'])?.split('/').last;
        return Notice(
          meta: meta(),
          kind: const OpenValue.known(NoticeKind.workCompletion),
          text: '',
          relatedSession: child == null
              ? null
              : SessionRef(session.host, session.harness, child),
          report: SubagentReport(
            agent: name == null ? null : safeText(name, 200),
            outcome: item['kind'] == 'completed'
                ? OutcomeKind.succeeded
                : OutcomeKind.interrupted,
          ),
        );
      case 'subAgentActivity' || 'collabAgentToolCall':
        return _subagent(item, type, meta);
      case 'contextCompaction':
        return settled ? notice(NoticeKind.compaction, '') : null;
      case 'hookPrompt':
        return notice(
          NoticeKind.system,
          text(
            jsonObjects(
              item['fragments'],
            ).map((f) => f['text']).whereType<String>().join('\n'),
          ),
        );
      // The call they answer says it all.
      case 'functionCallOutput' || 'sleep':
        return null;
      default:
        return UnknownItem(
          meta: meta(),
          rawType: safeText(type, 200),
          raw: CanonicalValue({'type': safeText(type, 200)}),
        );
    }
  }

  UserInput _user(Json item, String id, CodexTurn turn, DateTime? created) {
    final content = jsonObjects(item['content']).toList();
    final message = MessageRef(id);
    return UserInput(
      meta: ItemMeta(
        id: codexUserItemId(id, jsonText(item['clientId'])),
        turnId: TurnId(turn.id),
        generation: codexGeneration,
        status: const OpenValue.known(ItemStatus.completed),
        source: source('userMessage', id: id),
        message: MessageContext(message: message, created: created),
        anchor: MessageAnchor(message: message, orderKey: '${turn.id}|$id'),
      ),
      text: safeText(codexInputText(content), _textLimit),
      attachments: codexAttachments(id, content, media: media),
      delivery: const OpenValue.known(DeliveryState.delivered),
      confirmed: true,
      createdAt: created,
    );
  }

  TimelineItem _command(
    Json item,
    ItemMeta Function([ItemStatus?]) meta,
    DateTime? started,
    DateTime? completed,
  ) {
    final command = safeText(codexCommand(item), _commandLimit);
    final exit = jsonInt(item['exitCode']);
    final output = jsonText(item['aggregatedOutput']);
    final text = output == null ? null : safeText(output, _outputLimit);
    final status = item['status'];
    final running = status == 'inProgress';
    final shellStatus = running
        ? ShellStatus.running
        : exit == null || exit < 0
        ? (status == 'completed' ? ShellStatus.exited : ShellStatus.killed)
        : ShellStatus.exited;
    final itemStatus = switch (status) {
      'inProgress' => ItemStatus.streaming,
      'failed' || 'declined' => ItemStatus.failed,
      _ => ItemStatus.completed,
    };
    final process = jsonText(item['processId']);
    if (item['source'] == 'userShell') {
      return ShellRun(
        meta: meta(itemStatus),
        command: command,
        exitCode: exit,
        shellStatus: OpenValue.known(shellStatus),
        outputText: text,
        shellId: process,
        startedAt: started,
        completedAt: completed,
      );
    }
    return ToolCall(
      meta: meta(itemStatus),
      kind: const OpenValue.known(ToolKind.shell),
      rawName: 'shell',
      input: CanonicalValue({'command': command}),
      output: text == null ? null : CanonicalValue(text),
      error: status == 'declined' ? _declined : null,
      runFacts: status == 'declined'
          ? null
          : ToolRunFacts(
              exitCode: exit,
              shellStatus: OpenValue.known(shellStatus),
              shellId: process,
            ),
    );
  }

  static final _declined = ErrorInfo(
    kind: const OpenValue.known(ErrorKind.permissionRejected),
    rawType: 'declined',
    rawMessage: '',
  );

  ToolCall _fileChange(Json item, ItemMeta Function([ItemStatus?]) meta) {
    final changes = jsonObjects(item['changes']).toList();
    String name(Json change) =>
        (jsonText(change['path']) ?? '').split(RegExp(r'[/\\]')).last;
    final adds =
        changes.isNotEmpty &&
        changes.every((c) => jsonObject(c['kind'])?['type'] == 'add');
    final diff = changes
        .map((change) {
          final path = jsonText(change['path']) ?? '';
          final kind = jsonObject(change['kind']);
          final moved = jsonText(kind?['move_path']);
          final body = change['diff'] is String
              ? change['diff']! as String
              : '';
          return [
            '--- ${kind?['type'] == 'add' ? '/dev/null' : path}',
            '+++ ${kind?['type'] == 'delete' ? '/dev/null' : moved ?? path}',
            body,
          ].join('\n');
        })
        .join('\n');
    return ToolCall(
      meta: meta(switch (item['status']) {
        'inProgress' => ItemStatus.streaming,
        'failed' || 'declined' => ItemStatus.failed,
        _ => ItemStatus.completed,
      }),
      kind: OpenValue.known(adds ? ToolKind.write : ToolKind.edit),
      rawName: 'apply_patch',
      label: changes.length > 1
          ? safeText(changes.map(name).join(', '), 400)
          : null,
      input: safeValue({
        if (changes.length == 1) 'path': changes.single['path'],
        if (changes.length > 1)
          'paths': [for (final change in changes) change['path']],
      }),
      output: diff.isEmpty ? null : CanonicalValue(safeText(diff, _diffLimit)),
      error: item['status'] == 'declined' ? _declined : null,
    );
  }

  /// The picture itself, or its file on the server; one that only has a
  /// `fileId` is nowhere this client can read, and stays a plain row.
  ToolCall _imageGeneration(
    Json item,
    String id,
    ItemMeta Function([ItemStatus?]) meta,
  ) {
    final failure = item['failure'];
    final failed = failure != null || item['status'] == 'failed';
    final images = failed
        ? const <AttachmentRef>[]
        : codexToolImages(id, [
            // The first that can be shown, never both.
            (data: jsonText(item['result']), path: null),
            (data: null, path: jsonText(item['savedPath'])),
          ], media: media).take(1).toList();
    final message =
        jsonText(failure) ?? jsonText(jsonObject(failure)?['message']);
    return ToolCall(
      meta: failed ? meta(ItemStatus.failed) : meta(),
      kind: const OpenValue.known(ToolKind.other),
      rawName: 'image_generation',
      media: images,
      generatedMedia: images.isNotEmpty,
      error: message == null
          ? null
          : ErrorInfo(
              kind: const OpenValue.known(ErrorKind.toolFailure),
              rawType: 'imageGeneration',
              rawMessage: safeText(message, 8 * 1024),
            ),
    );
  }

  ToolCall _toolCall(
    Json item,
    String type,
    String id,
    ItemMeta Function([ItemStatus?]) meta,
  ) {
    final mcp = type == 'mcpToolCall';
    final result = jsonObject(item['result']);
    final error = jsonText(jsonObject(item['error'])?['message']);
    final parts = jsonObjects(
      mcp ? (result?['content']) : item['contentItems'],
    ).toList();
    final output = parts
        .map((part) => part['text'])
        .whereType<String>()
        .join('\n');
    final failed = item['status'] == 'failed' || item['success'] == false;
    final server = jsonText(item[mcp ? 'server' : 'namespace']);
    final tool = jsonText(item['tool']) ?? 'tool';
    return ToolCall(
      meta: meta(
        item['status'] == 'inProgress'
            ? ItemStatus.streaming
            : failed
            ? ItemStatus.failed
            : ItemStatus.completed,
      ),
      kind: OpenValue.known(mcp ? ToolKind.mcp : ToolKind.other),
      rawName: safeText(server == null ? tool : '$server.$tool', 200),
      input: safeValue(item['arguments']),
      output: output.isEmpty
          ? null
          : CanonicalValue(safeText(output, _outputLimit)),
      media: codexToolImages(id, [
        for (final part in parts)
          if (part['type'] == 'image')
            (data: jsonText(part['data']), path: null)
          else if (part['type'] == 'inputImage')
            (data: _dataAddress(part['imageUrl']), path: null),
      ], media: media),
      error: error == null
          ? null
          : ErrorInfo(
              kind: const OpenValue.known(ErrorKind.toolFailure),
              rawType: 'toolError',
              rawMessage: safeText(error, 8 * 1024),
            ),
    );
  }

  static String? _dataAddress(Object? value) =>
      value is String && value.startsWith('data:') ? value : null;

  ToolCall _subagent(
    Json item,
    String type,
    ItemMeta Function([ItemStatus?]) meta,
  ) {
    final activity = type == 'subAgentActivity';
    final child = activity
        ? jsonText(item['agentThreadId'])
        : jsonList(
            item['receiverThreadIds'],
          ).whereType<String>().where((id) => id.isNotEmpty).firstOrNull;
    final path = jsonText(item['agentPath'])?.split('/').last;
    final prompt = jsonText(item['prompt']);
    final own = child == null || child == session.nativeId
        ? null
        : SessionRef(session.host, session.harness, child);
    return ToolCall(
      meta: meta(switch (item['status']) {
        'inProgress' => ItemStatus.streaming,
        'failed' => ItemStatus.failed,
        _ => null,
      }),
      kind: const OpenValue.known(ToolKind.subagent),
      rawName: safeText(
        jsonText(item[activity ? 'kind' : 'tool']) ?? 'subagent',
        200,
      ),
      label: path == null ? null : safeText(path, 200),
      input: safeValue({'description': ?path, 'prompt': ?prompt}),
      child: own,
      childEvidence: own == null
          ? null
          : ToolChildEvidence(
              kind: ToolChildEvidenceKind.observed,
              origin: source(type, id: jsonText(item['id'])),
              generation: codexGeneration,
            ),
    );
  }

  static String? _searchTarget(Json item) {
    final action = jsonObject(item['action']);
    return jsonText(item['query']) ??
        jsonText(action?['query']) ??
        jsonText(action?['url']) ??
        jsonText(action?['pattern']);
  }
}

/// The command as the agent wrote it. Codex runs it through a login shell, and
/// reports both the wrapped line and what it understood of it.
String codexCommand(Json item) {
  final actions = jsonObjects(item['commandActions']).toList();
  if (actions.length == 1) {
    if (jsonText(actions.single['command']) case final command?) return command;
  }
  final line = jsonText(item['command']) ?? '';
  final wrapped = RegExp(
    r"^(?:\S*/)?(?:ba|z|da|k)?sh -l?c '([\s\S]*)'$",
  ).firstMatch(line);
  return wrapped == null ? line : wrapped.group(1)!.replaceAll(r"'\''", "'");
}

/// The whole command line [item] asks to run, for the person who approves it;
/// null when Codex sent none. What it understood of a line ([codexCommand])
/// leaves out a leading `cd` and output filters. The wrapper goes only when it
/// is one of the system's shells and the rest of the line is one word, quoted
/// in any way: any other program or word is part of what runs.
String? codexWholeCommand(Json item) {
  final line = jsonText(item['command']);
  if (line == null) return null;
  final wrapped = _systemShell.firstMatch(line);
  if (wrapped == null) return line;
  final word = StringBuffer();
  var end = wrapped.end;
  for (final chunk in _chunk.allMatches(line, wrapped.end)) {
    if (chunk.start != end) return line;
    end = chunk.end;
    word.write(
      chunk[1] ??
          chunk[2]?.replaceAllMapped(_escape, (match) => match[1]!) ??
          chunk[3] ??
          chunk[4],
    );
  }
  return end == line.length && word.isNotEmpty ? '$word' : line;
}

final _systemShell = RegExp(
  '^(?:(?:/usr(?:/local)?|/opt/homebrew)?/bin/)?(?:ba|z|da|k)?sh -l?c ',
);

/// A piece of a shell word: single-quoted, double-quoted without expansions,
/// escaped, or bare.
final _chunk = RegExp(
  r''''([^']*)'|"((?:[^"\\$`]|\\[\s\S])*)"|\\([^\n])|([\w@%+=:,./-]+)''',
);
final _escape = RegExp(r'''\\(["\\$`])''');

/// A failed turn's error, with the provider's own words when Codex passes on
/// its JSON body.
ErrorInfo? codexError(Json? error) {
  if (error == null) return null;
  final info = error['codexErrorInfo'];
  final type = switch (info) {
    final String name => name,
    final Json body when body.isNotEmpty => body.keys.first,
    _ => 'other',
  };
  final status = info is Json && info.isNotEmpty
      ? jsonInt(jsonObject(info.values.first)?['httpStatusCode'])
      : null;
  var message = jsonText(error['message']) ?? '';
  final inner = RegExp(
    r'"message"\s*:\s*"((?:[^"\\]|\\.)*)"',
  ).firstMatch(message.trimLeft().startsWith('{') ? message : '');
  if (inner != null) {
    message = inner.group(1)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n');
  }
  final kind = switch (type) {
    'unauthorized' => ErrorKind.auth,
    'usageLimitExceeded' ||
    'sessionBudgetExceeded' ||
    'apiKeySpendLimitExceeded' ||
    'projectSpendLimitExceeded' ||
    'organizationSpendLimitExceeded' => ErrorKind.quota,
    'rateLimitExceeded' || 'serverOverloaded' => ErrorKind.rateLimit,
    'contextWindowExceeded' => ErrorKind.contextOverflow,
    'httpConnectionFailed' ||
    'responseStreamConnectionFailed' ||
    'responseStreamDisconnected' ||
    'responseTooManyFailedAttempts' =>
      status == 401 || status == 403 ? ErrorKind.auth : ErrorKind.network,
    'cyberPolicy' ||
    'bioPolicy' ||
    'misalignmentPolicyViolation' => ErrorKind.contentFilter,
    _ => ErrorKind.provider,
  };
  return ErrorInfo(
    kind: OpenValue.known(kind),
    rawType: safeText(type, 200),
    rawMessage: safeText(message, 8 * 1024),
  );
}
