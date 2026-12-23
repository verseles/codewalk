import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'agent_color.dart';
import 'composer_catalog_projection.dart';
import 'attachment_projection.dart';
import 'execution_projection.dart';
import 'history_cursor.dart';
import 'history_projection.dart';
import 'inbox_projection.dart';
import 'json_reads.dart';
import 'interaction_projection.dart';
import 'media_client.dart';
import 'model_catalog.dart';
import 'plan_projection.dart';
import 'revert_projection.dart';
import 'session_projection.dart';
import 'session_read_failure.dart';
import 'session_rules.dart';
import 'session_search.dart';
import 'shell_client.dart';
import 'usage_series.dart';
import 'version_policy.dart';

export 'model_catalog.dart'
    show
        OpenCodePromptAbsent,
        OpenCodePromptIncomplete,
        OpenCodePromptLocation,
        OpenCodePromptOccupied,
        OpenCodePromptPending,
        OpenCodePromptPromoted;
export 'session_read_failure.dart';

/// Read-only metadata and flat history; borrows an authenticated transport.
/// Continuation tokens belong to this reader and are not durable credentials.
const _hydrationListLimit = 4096;

final _activePath = Uri(pathSegments: ['api', 'session', 'active']).toString();

/// The ids of the active map: every entry is a running drain.
/// The owners of one location's pending permission requests or forms. The
/// answer names its location, which must be the one asked for. A form may be
/// owned by the endpoint's `global` sentinel, which is not a session.
Set<String> _pendingOwners(
  Object? value,
  String directory, {
  bool form = false,
}) {
  if (value is! Map<String, Object?> ||
      value['location'] is! Map<String, Object?> ||
      value['data'] is! List) {
    throw const FormatException('Malformed pending list.');
  }
  final location = value['location']! as Map<String, Object?>;
  if (location['directory'] != directory) {
    throw const FormatException('Pending list of another location.');
  }
  final rows = value['data']! as List;
  if (rows.length > _hydrationListLimit) {
    throw const FormatException('List limit.');
  }
  final owners = <String>{};
  for (final row in rows) {
    if (row is! Map<String, Object?>) {
      throw const FormatException('Malformed pending row.');
    }
    final session = row['sessionID'];
    if (form && session == 'global') continue;
    owners.add(openCodeSessionId(session));
  }
  return owners;
}

const _defaultMaxBodyBytes = 1024 * 1024;
// 20 MiB inline attachment base64-encodes to ~26.7 MiB plus JSON overhead.
const _defaultMaxMediaBodyBytes = 32 * 1024 * 1024;

final class OpenCodeSessionReader {
  OpenCodeSessionReader(
    this.transport, {
    required this.harness,
    this.deadline = const Duration(seconds: 20),
    this.maxBodyBytes = _defaultMaxBodyBytes,
    int? maxMediaBodyBytes,
    this.maxPageItems = 200,
    this.maxHistoryItems = 2000,
    this.maxCatalogBytes = 8 * 1024 * 1024,
    this.onInlineMedia,
    this.onTailPage,
  }) : maxMediaBodyBytes =
           maxMediaBodyBytes ??
           (maxBodyBytes == _defaultMaxBodyBytes
               ? _defaultMaxMediaBodyBytes
               : maxBodyBytes),
       _endpoint = transport.endpoint,
       _cursorScope = List.generate(
         4,
         // 2^32 as a literal: a shift by 32 is 0 in a browser.
         (_) => Random.secure().nextInt(0x100000000),
       ).join('-') {
    if (deadline <= Duration.zero ||
        maxBodyBytes <= 0 ||
        this.maxMediaBodyBytes <= 0 ||
        maxPageItems <= 0 ||
        maxHistoryItems <= 0 ||
        maxCatalogBytes <= 0 ||
        harness.host.value.isEmpty ||
        harness.harness.value.isEmpty) {
      throw ArgumentError('Session read limits must be positive.');
    }
  }

  final EndpointHttpTransport transport;
  final HarnessRef harness;
  final Duration deadline;
  final int maxBodyBytes;
  final int maxMediaBodyBytes;
  final int maxPageItems;
  final int maxHistoryItems;
  final OpenCodeInlineMediaSink? onInlineMedia;

  /// Gets the newest history page of each hydration as the endpoint answered
  /// it, without its inline media, once it was projected (#452).
  final void Function(SessionRef ref, Object? page)? onTailPage;
  bool _mediaUriRefused = false;

  /// A location's model list carries every model of every configured
  /// provider: an observed 2.0.22 list of 185 models took 178 KB, so the
  /// catalogs have their own bound.
  final int maxCatalogBytes;
  final Uri _endpoint;
  final String _cursorScope;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  bool _disposed = false;

  /// The rows of a kept [page] of [query] (see [listSessions]), with no way
  /// to continue it: its cursor belonged to another run.
  Page<SessionSummary> keptSessions(SessionQuery query, Object? page) =>
      Page(items: _sessionRows(page, query));

  List<SessionSummary> _sessionRows(Object? value, SessionQuery query) {
    final directory = query.project?.canonicalDirectory;
    final parent = query.parent;
    if (value is! Map<String, Object?> ||
        value['data'] is! List ||
        value['cursor'] is! Map<String, Object?>) {
      throw const FormatException('Malformed OpenCode session page.');
    }
    final rows = value['data'] as List;
    if (rows.length > query.limit || rows.length > maxPageItems) {
      throw const FormatException('Session page exceeds its item limit.');
    }
    final items = rows
        .map((row) => projectOpenCodeSession(row, harness))
        .toList();
    if (items.map((row) => row.info.ref).toSet().length != items.length) {
      throw const FormatException('Duplicate session in one page.');
    }
    if (directory != null &&
        items.any((row) => row.info.project?.canonicalDirectory != directory)) {
      throw const FormatException('Session of another directory.');
    }
    if (parent != null &&
        items.any(
          (row) => row.info.lineage.parent != parent || row.info.ref == parent,
        )) {
      throw const FormatException('Child row names another parent.');
    }
    return items;
  }

  Future<Page<SessionSummary>> listSessions(
    SessionQuery query, {
    RequestCancellation? cancellation,
    void Function(Object? page)? onPage,
  }) async {
    _checkOpen();
    if (query.activeOnly || query.limit > maxPageItems) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.unsupportedQuery,
      );
    }
    // A project scopes the list to the sessions of exactly its directory,
    // the directory the endpoint records for each session.
    final directory = query.project?.canonicalDirectory;
    // A parent scopes the list to its direct children across its whole
    // family, whatever their directory. A search is deliberately unscoped:
    // the official API's parentID=null selects only top-level conversations.
    final parent = query.parent;
    final search = query.search?.trim();
    if (search != null &&
        (query.project != null ||
            parent != null ||
            search.isEmpty ||
            utf8.encode(search).length > 512)) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    if ((query.project != null && query.project!.host != harness.host) ||
        (parent != null &&
            (parent.harnessRef != harness || query.project != null))) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    if (parent != null) {
      try {
        openCodeSessionId(parent.nativeId);
      } on FormatException {
        throw const OpenCodeSessionReadException(
          OpenCodeSessionReadFailure.invalidRequest,
        );
      }
    }
    final scope = search != null
        ? 'search:$search'
        : parent == null
        ? directory
        : 'parent:${parent.nativeId}';
    if (directory != null &&
        (directory.isEmpty || utf8.encode(directory).length > 4096)) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final cursor = query.cursor == null
        ? null
        : decodeOpenCodeListCursor(
            query.cursor!,
            scope: _cursorScope,
            directory: scope,
          );
    // The native cursor carries its original filters, so a continuation
    // sends the cursor and the page size only, never the order or directory.
    final path = Uri(
      path: 'api/session',
      queryParameters: {
        'limit': '${query.limit}',
        if (cursor != null)
          'cursor': cursor
        else ...{
          'order': 'desc',
          // Since 2.1.0; an older server ignores it. A parent's children are
          // all of them.
          if (parent == null) 'archived': 'false',
          if (search != null) ...{
            'search': search,
            'parentID': 'null',
          } else ...{
            'directory': ?directory,
            'parentID': ?parent?.nativeId,
          },
        },
      },
    ).toString();
    return _read(path, (value) {
      final items = _sessionRows(value, query);
      onPage?.call(value);
      final cursors = (value as Map<String, Object?>)['cursor']! as Map;
      // Never trust a search response to enforce the destination contract.
      // Older or incompatible servers may ignore one of the query filters.
      final visible = search == null
          ? items
          : filterOpenCodeSessionSearch(items, search);
      _nativeCursor(cursors['previous']);
      final next = _nativeCursor(cursors['next']);
      if (next != null && next == cursor) {
        throw const FormatException('Session cursor did not advance.');
      }
      return Page(
        items: visible,
        nextCursor: next == null
            ? null
            : encodeOpenCodeListCursor(
                next,
                scope: _cursorScope,
                directory: scope,
              ),
      );
    }, cancellation);
  }

  Future<SessionSummary> readSession(
    SessionRef ref, {
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (ref.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    try {
      openCodeSessionId(ref.nativeId);
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final path = Uri(pathSegments: ['api', 'session', ref.nativeId]).toString();
    return _read(path, (value) {
      if (value is! Map<String, Object?>) {
        throw const FormatException('Malformed OpenCode session response.');
      }
      final result = projectOpenCodeSession(value['data'], harness);
      if (result.info.ref != ref) {
        throw const FormatException('Session response has another identity.');
      }
      return result;
    }, cancellation);
  }

  /// The session's current model and agent, as its record carries them.
  Future<Selection> readSelection(
    SessionRef ref, {
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (ref.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    try {
      openCodeSessionId(ref.nativeId);
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final path = Uri(pathSegments: ['api', 'session', ref.nativeId]).toString();
    return _read(path, (value) {
      if (value is! Map<String, Object?>) {
        throw const FormatException('Malformed OpenCode session response.');
      }
      if (projectOpenCodeSession(value['data'], harness).info.ref != ref) {
        throw const FormatException('Session response has another identity.');
      }
      return projectOpenCodeSelection(value['data']);
    }, cancellation);
  }

  /// The models one location offers: enabled ones only, each with its
  /// variant ids and input modalities. Nothing else of a variant is copied,
  /// because its settings may carry provider credentials.
  Future<List<ModelEntry>> readModels(
    String directory, {
    RequestCancellation? cancellation,
  }) => _readCatalog(
    directory,
    'model',
    projectOpenCodeModelRow,
    (model) => '${model.providerId}/${model.id}',
    cancellation,
  );

  /// The agents a user may pick at one location: primary ones, not hidden.
  /// The others stay out of the list rather than being offered.
  Future<List<CatalogEntry>> readAgents(
    String directory, {
    RequestCancellation? cancellation,
  }) async =>
      (await readAgentCatalog(directory, cancellation: cancellation)).agents;

  /// The agents of [readAgents], with the model each one names for itself
  /// and its optional variant, by agent id, from the same read. A reference
  /// that cannot be read names no model rather than hiding the agent.
  Future<
    ({
      List<CatalogEntry> agents,
      Map<String, ({String providerId, String id, String? variant})> models,
    })
  >
  readAgentCatalog(
    String directory, {
    RequestCancellation? cancellation,
  }) async {
    final rows = await _readCatalog(
      directory,
      'agent',
      (row) {
        final agent = openCodeCatalogObject(row);
        final mode = agent['mode'];
        final hidden = agent['hidden'];
        final description = agent['description'];
        if (mode is! String || hidden is! bool) {
          throw const FormatException('Malformed agent.');
        }
        // An agent that is not offered is not projected either.
        if (hidden || (mode != 'primary' && mode != 'all')) return null;
        final model = agent['model'];
        final id = model is Map ? model['id'] : null;
        final provider = model is Map ? model['providerID'] : null;
        final variant = model is Map ? model['variant'] : null;
        return (
          CatalogEntry(
            id: openCodeCatalogText(agent['id']),
            kind: const OpenValue.known(CatalogKind.agent),
            label: openCodeCatalogText(agent['name'], empty: true),
            description: description == null
                ? null
                : openCodeCatalogText(description, empty: true),
            color: openCodeAgentColor(agent['color']),
          ),
          id is String &&
                  id.isNotEmpty &&
                  provider is String &&
                  provider.isNotEmpty
              ? (
                  providerId: provider,
                  id: id,
                  variant: variant is String && variant.isNotEmpty
                      ? variant
                      : null,
                )
              : null,
        );
      },
      (row) => row.$1.id,
      cancellation,
    );
    return (
      agents: List<CatalogEntry>.unmodifiable([for (final row in rows) row.$1]),
      models:
          Map<
            String,
            ({String providerId, String id, String? variant})
          >.unmodifiable({for (final (agent, model) in rows) agent.id: ?model}),
    );
  }

  /// Subagents a user may mention with `@` at one location (`subagent`/`all`).
  Future<List<CatalogEntry>> readMentionAgents(
    String directory, {
    RequestCancellation? cancellation,
  }) => _readCatalog(
    directory,
    'agent',
    projectOpenCodeMentionAgentRow,
    (entry) => entry.id,
    cancellation,
  );

  /// Slash commands registered at one location (`GET /api/command`, #292).
  Future<List<CatalogEntry>> readCommands(
    String directory, {
    RequestCancellation? cancellation,
  }) => _readCatalog(
    directory,
    'command',
    projectOpenCodeCommandRow,
    (entry) => entry.id,
    cancellation,
  );

  /// Skills registered at one location (`GET /api/skill`, #292).
  Future<List<CatalogEntry>> readSkills(
    String directory, {
    RequestCancellation? cancellation,
  }) => _readCatalog(
    directory,
    'skill',
    projectOpenCodeSkillRow,
    (entry) => entry.id,
    cancellation,
  );

  /// One location's catalog list. The answer names its location, which must
  /// be the one asked for; a row the [project] function skips is not offered.
  Future<List<T>> _readCatalog<T>(
    String directory,
    String route,
    T? Function(Object? row) project,
    String Function(T entry) key,
    RequestCancellation? cancellation,
  ) async {
    _checkOpen();
    if (directory.isEmpty || utf8.encode(directory).length > 4096) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final path = Uri(
      path: 'api/$route',
      queryParameters: {'location[directory]': directory},
    ).toString();
    return _read(
      path,
      (value) {
        if (value is! Map<String, Object?> ||
            value['location'] is! Map<String, Object?> ||
            value['data'] is! List) {
          throw const FormatException('Malformed catalog.');
        }
        final location = value['location']! as Map<String, Object?>;
        if (location['directory'] != directory) {
          throw const FormatException('Catalog of another location.');
        }
        final rows = value['data']! as List;
        if (rows.length > _hydrationListLimit) {
          throw const FormatException('List limit.');
        }
        final entries = <T>[];
        final ids = <String>{};
        for (final row in rows) {
          final entry = project(row);
          if (entry == null) continue;
          if (!ids.add(key(entry))) {
            throw const FormatException('Duplicate catalog entry.');
          }
          entries.add(entry);
        }
        return List<T>.unmodifiable(entries);
      },
      cancellation,
      maxBytes: maxCatalogBytes,
    );
  }

  /// The sessions the endpoint runs now: the foreground drains its process
  /// owns. A session absent from the answer is not running.
  Future<Set<String>> readActiveSessions({RequestCancellation? cancellation}) {
    _checkOpen();
    return _read(_activePath, openCodeActiveSessions, cancellation);
  }

  /// The sessions that wait for the user at one location: the owners of its
  /// pending permission requests and forms. Both lists must answer for that
  /// same location. A form the endpoint owns itself names no session.
  Future<Set<String>> readPendingSessions(
    String directory, {
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (directory.isEmpty || utf8.encode(directory).length > 4096) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final query = {'location[directory]': directory};
    final permissions = await _read(
      Uri(path: 'api/permission/request', queryParameters: query).toString(),
      (value) => _pendingOwners(value, directory),
      cancellation,
    );
    final forms = await _read(
      Uri(path: 'api/form', queryParameters: query).toString(),
      (value) => _pendingOwners(value, directory, form: true),
      cancellation,
    );
    return {...permissions, ...forms};
  }

  /// Direct children of [parent] (sub-agent sessions), newest first page only.
  /// Upstream matches `parentID` exactly, so grandchildren never appear.
  Future<List<SessionRef>> listChildSessions(
    SessionRef parent, {
    int limit = maxChildSessions,
    RequestCancellation? cancellation,
  }) async => [
    for (final child in await listChildSummaries(
      parent,
      limit: limit,
      cancellation: cancellation,
    ))
      child.info.ref,
  ];

  /// Keeps titles and the child's own terminal outcome for the recent roster.
  Future<List<SessionSummary>> listChildSummaries(
    SessionRef parent, {
    int limit = maxChildSessions,
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (parent.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    try {
      openCodeSessionId(parent.nativeId);
      if (limit < 1 || limit > min(maxChildSessions, maxPageItems)) {
        throw const FormatException();
      }
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final path = Uri(
      path: 'api/session',
      queryParameters: {'parentID': parent.nativeId, 'limit': '$limit'},
    ).toString();
    return _read(path, (value) {
      if (value is! Map<String, Object?> || value['data'] is! List) {
        throw const FormatException('Malformed OpenCode session page.');
      }
      final rows = value['data'] as List;
      if (rows.length > limit) {
        throw const FormatException('Child page exceeds its item limit.');
      }
      final children = <SessionSummary>[];
      final seen = <SessionRef>{};
      for (final row in rows) {
        final summary = projectOpenCodeSession(row, harness);
        final info = summary.info;
        if (info.lineage.parent != parent || info.ref == parent) {
          throw const FormatException('Child row names another parent.');
        }
        if (!seen.add(info.ref)) {
          throw const FormatException('Duplicate child session.');
        }
        children.add(summary);
      }
      return children;
    }, cancellation);
  }

  /// One page of children, like the official web app's session family read.
  static const maxChildSessions = 50;

  /// Reads the session's own permission rules from its info record. The
  /// identity is checked like [readSession]; an unexpected rules shape is
  /// returned as unrecognized instead of failing the read.
  Future<OpenCodeSessionRules> readSessionRules(
    SessionRef ref, {
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (ref.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    try {
      openCodeSessionId(ref.nativeId);
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final path = Uri(pathSegments: ['api', 'session', ref.nativeId]).toString();
    return _read(path, (value) {
      if (value is! Map<String, Object?>) {
        throw const FormatException('Malformed OpenCode session response.');
      }
      final data = value['data'];
      final result = projectOpenCodeSession(data, harness);
      if (result.info.ref != ref) {
        throw const FormatException('Session response has another identity.');
      }
      return OpenCodeSessionRules.parse((data as Map)['permissions']);
    }, cancellation);
  }

  /// Reads one ascending history page without assigning causal read barriers.
  /// [sourceVersion] must be observed for this endpoint by the caller; native
  /// message count and projected-item count have independent bounds.
  Future<Page<TimelineItem>> readHistory(
    SessionRef ref, {
    required String sourceVersion,
    int limit = 50,
    String? cursor,
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (ref.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    try {
      openCodeSessionId(ref.nativeId);
      if (limit < 1 ||
          limit > min(200, maxPageItems) ||
          OpenCodeCompatibility.parse(sourceVersion) == null ||
          !OpenCodeCompatibility.assess(sourceVersion).canUse) {
        throw const FormatException();
      }
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final continuation = cursor == null
        ? null
        : _decodeHistoryCursor(cursor, ref, limit, sourceVersion);
    return _readHistoryAdaptive(
      ref,
      limit: limit,
      order: continuation?.order ?? 'asc',
      native: continuation?.native,
      sourceVersion: sourceVersion,
      cancellation: cancellation,
    );
  }

  /// Finds one prompt by its native id: the inbox first, then history newest
  /// first, the order hydration uses, so an input promoted between the two
  /// reads is found in history. Only a complete scan proves absence; a scan
  /// that reaches [maxHistoryPages] full pages is [OpenCodePromptIncomplete].
  ///
  /// History is in promotion order, not id order, so no id or time cutoff
  /// stops the scan early. A 2.0.22 page keeps a `next` cursor even at the
  /// end, so the end is a page shorter than its limit. Any failed read throws
  /// [OpenCodeSessionReadException]; it never reads as absence.
  Future<OpenCodePromptLocation> locatePrompt(
    SessionRef ref,
    String messageId, {
    required String sourceVersion,
    int maxHistoryPages = 5,
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (ref.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    final limit = min(200, maxPageItems);
    try {
      openCodeSessionId(ref.nativeId);
      if (!messageId.startsWith('msg_') ||
          maxHistoryPages < 1 ||
          !OpenCodeCompatibility.supportsV2(sourceVersion)) {
        throw const FormatException();
      }
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    List<Map<String, Object?>> rows(Object? value, int max) {
      if (value is! Map<String, Object?> || value['data'] is! List) {
        throw const FormatException('Malformed list response.');
      }
      final data = value['data']! as List;
      if (data.length > max) throw const FormatException('List limit.');
      final ids = <String>{};
      return [
        for (final row in data)
          if (row is Map<String, Object?> &&
              row['id'] is String &&
              ids.add(row['id']! as String))
            row
          else
            throw const FormatException('Malformed or duplicate row.'),
      ];
    }

    // Identity only: a row of another type under this id is not ours.
    final inbox = await _readMediaAware(
      Uri(pathSegments: ['api', 'session', ref.nativeId, 'inbox']).toString(),
      (value) => rows(value, _hydrationListLimit),
      cancellation,
    );
    for (final row in inbox) {
      if (row['id'] != messageId) continue;
      final payload = row['payload'];
      final text = payload is Map<String, Object?> ? payload['text'] : null;
      final delivery = row['delivery'];
      if (row['type'] != 'user' ||
          row['sessionID'] != ref.nativeId ||
          text is! String ||
          delivery is! String) {
        return const OpenCodePromptOccupied();
      }
      return OpenCodePromptPending(text: text, delivery: delivery);
    }
    String? native;
    for (var page = 0; page < maxHistoryPages; page++) {
      final (found, next, length) = await _readMediaAware(
        _historyPath(ref, limit, 'desc', native),
        (value) {
          final data = rows(value, limit);
          final cursors = value is Map<String, Object?>
              ? value['cursor']
              : null;
          if (cursors is! Map<String, Object?>) {
            throw const FormatException('Malformed history page.');
          }
          final next = _nativeCursor(cursors['next']);
          if (next != null && next == native) {
            throw const FormatException('History cursor did not advance.');
          }
          final match = data.where((row) => row['id'] == messageId);
          return (match.firstOrNull, next, data.length);
        },
        cancellation,
      );
      if (found != null) {
        return found['type'] == 'user'
            ? const OpenCodePromptPromoted()
            : const OpenCodePromptOccupied();
      }
      if (next == null || length < limit) {
        // Only 2.0.22 has evidence that this scan proves absence. Newer
        // histories may omit compacted turns, so retain uncertainty.
        return OpenCodeCompatibility.parse(sourceVersion)?.toString() ==
                '2.0.22'
            ? const OpenCodePromptAbsent()
            : const OpenCodePromptIncomplete();
      }
      native = next;
    }
    return const OpenCodePromptIncomplete();
  }

  /// Reads the authoritative state of one open session for a hydration cycle
  /// and returns it as one [SessionSnapshot]; nothing is applied.
  ///
  /// [readStart] is the caller's stream position captured before this call;
  /// every collection keeps it with its own read times. The reads run in
  /// order — active map, session, inbox, newest history page (descending),
  /// pending permissions, pending forms — so an input promoted between the
  /// inbox and history reads is found in history. Any failure fails the whole
  /// snapshot; a successful empty list is an authoritative empty collection.
  ///
  /// A session absent from the active map is idle, with the last outcome of
  /// the history page; each of [children] the map shows running becomes a
  /// running child record of the work. Inbox rows, permissions and forms map exactly like the
  /// live producers; an inbox entry whose message is already in the history
  /// page is settled there and is neither pending nor admitted again. The
  /// timeline is complete only when the page has no older continuation.
  Future<SessionSnapshot> hydrateSession(
    SessionRef ref, {
    required String hydrationGeneration,
    required StreamPosition readStart,
    required String sourceVersion,
    int historyLimit = 50,
    DateTime Function()? now,
    RequestCancellation? cancellation,
    Iterable<SessionRef> children = const [],
    Iterable<SessionSummary>? childSummaries,
    Iterable<InteractionRequest> residentInteractions = const [],
    bool observeShells = false,
    Iterable<ShellWork> residentShells = const [],
    Map<String, String> knownShellLocations = const {},
    void Function(Map<String, String>)? onShellLocations,
  }) async {
    _checkOpen();
    final childRefs = children.toList();
    if (childRefs.length > maxChildSessions * 2 ||
        childRefs.any((c) => c.harnessRef != harness || c == ref)) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    if (ref.harnessRef != harness) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
    try {
      openCodeSessionId(ref.nativeId);
      if (hydrationGeneration.isEmpty ||
          historyLimit < 1 ||
          historyLimit > min(200, maxPageItems) ||
          !OpenCodeCompatibility.supportsV2(sourceVersion)) {
        throw const FormatException();
      }
    } on FormatException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidRequest,
      );
    }
    final clock = now ?? DateTime.now;
    String sessionPath(String child) =>
        Uri(pathSegments: ['api', 'session', ref.nativeId, child]).toString();
    SnapshotBoundary boundary(
      String operation,
      DateTime started,
      DateTime completed,
    ) => SnapshotBoundary(
      owner: SessionOwner(ref),
      hydrationGeneration: hydrationGeneration,
      readStart: readStart,
      readStartedAt: started,
      readCompletedAt: completed,
      source: SourceProvenance(
        harness: harness,
        version: sourceVersion,
        nativeType: operation,
      ),
      authority: const OpenValue.known(SnapshotAuthority.authoritative),
    );
    Future<(T, DateTime, DateTime)> timed<T>(
      String path,
      T Function(Object?) project, {
      bool mediaAware = false,
    }) async {
      final started = clock();
      final value = mediaAware
          ? await _readMediaAware(path, project, cancellation)
          : await _read(path, project, cancellation);
      final completed = clock();
      if (completed.isBefore(started)) {
        throw const OpenCodeSessionReadException(
          OpenCodeSessionReadFailure.incompatibleResponse,
        );
      }
      return (value, started, completed);
    }

    // The child budget bounds memory; four workers also bound network pressure
    // without serializing up to 128 reads behind the parent's generation gate.
    Future<void> forChildren(
      Iterable<SessionRef> refs,
      Future<void> Function(SessionRef) read,
    ) async {
      final iterator = refs.iterator;
      Future<void> worker() async {
        while (iterator.moveNext()) {
          final child = iterator.current;
          await read(child);
        }
      }

      await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    }

    List<Object?> list(Object? value) {
      if (value is! Map<String, Object?> || value['data'] is! List) {
        throw const FormatException('Malformed list response.');
      }
      final rows = value['data']! as List;
      if (rows.length > _hydrationListLimit) {
        throw const FormatException('List limit.');
      }
      return rows.cast<Object?>();
    }

    final (active, activeStart, activeEnd) = await timed(
      _activePath,
      openCodeActiveSessions,
    );
    final running = active.contains(ref.nativeId);
    final (record, infoStart, infoEnd) = await timed(
      Uri(pathSegments: ['api', 'session', ref.nativeId]).toString(),
      (value) => projectOpenCodeSessionEnvelope(value, harness, ref),
    );
    final summary = record.summary;
    final revert = record.revert;
    final selection = record.selection;
    final childRecords = {
      for (final child in childSummaries ?? const <SessionSummary>[])
        if (child.info.lineage.parent == ref &&
            child.info.ref.harnessRef == harness)
          child.info.ref: child,
    };
    final missingChildren = <SessionRef>{};
    if (childSummaries != null) {
      // A bounded newest page can omit a child already followed. Refresh that
      // child's own record instead of deleting it or guessing its last outcome.
      await forChildren(childRefs.where((c) => !childRecords.containsKey(c)), (
        child,
      ) async {
        try {
          final item = await readSession(child, cancellation: cancellation);
          if (item.info.lineage.parent == ref) {
            childRecords[child] = item;
          } else {
            missingChildren.add(child);
          }
        } on OpenCodeSessionReadException catch (error) {
          if (error.failure == OpenCodeSessionReadFailure.cancelled) rethrow;
          if (error.failure == OpenCodeSessionReadFailure.notFound) {
            missingChildren.add(child);
          }
        }
      });
    }
    final generation = jsonEncode([
      'hydration',
      ref.storageKey,
      hydrationGeneration,
    ]);
    final (inbox, inboxStart, inboxEnd) = await timed(
      sessionPath('inbox'),
      (value) => _projected(() {
        final ids = <Object?>{};
        return [
          for (final row in list(value))
            if (ids.add(row is Map ? row['id'] : null))
              openCodeInboxRow(
                row,
                ref,
                sourceVersion: sourceVersion,
                generation: generation,
                onInlineMedia: onInlineMedia,
              )
            else
              throw const FormatException('Duplicate inbox row.'),
        ];
      }),
      mediaAware: true,
    );
    final historyStart = clock();
    final page = await _readHistoryAdaptive(
      ref,
      limit: historyLimit,
      order: 'desc',
      native: null,
      sourceVersion: sourceVersion,
      cancellation: cancellation,
      keep: onTailPage,
    );
    final historyEnd = clock();
    if (historyEnd.isBefore(historyStart)) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.incompatibleResponse,
      );
    }
    final (permissions, permissionStart, permissionEnd) = await timed(
      sessionPath('permission'),
      (value) => _projected(
        () => [
          for (final row in list(value))
            openCodePendingPermission(row, ref, timeline: page.items),
        ],
      ),
    );
    final (forms, formStart, formEnd) = await timed(
      sessionPath('form'),
      (value) => _projected(
        () => [for (final row in list(value)) openCodePendingForm(row, ref)],
      ),
    );
    // Children's pending requests join the parent's authoritative collection,
    // owned by the child with the parent as origin, so a re-hydration never
    // drops them and a request raised before connecting is still shown.
    final childRequests = <SessionRef, List<InteractionRequest>>{};
    final failedReads = <(SessionRef, InteractionKind)>{};
    var childEnd = formEnd;
    await forChildren(childRefs.where((c) => !missingChildren.contains(c)), (
      child,
    ) async {
      final requests = childRequests[child] = <InteractionRequest>[];
      try {
        final (rows, _, end) = await timed(
          Uri(
            pathSegments: ['api', 'session', child.nativeId, 'permission'],
          ).toString(),
          (value) => _projected(
            () => [
              for (final row in list(value))
                openCodePendingPermission(row, child, origin: ref),
            ],
          ),
        );
        requests.addAll(rows);
        if (end.isAfter(childEnd)) childEnd = end;
      } on OpenCodeSessionReadException catch (error) {
        // Explicit cancellation halts the entire hydration. Any read failure
        // on a child (deleted, 500, timeout, malformed) is skipped so a child
        // issue never degrades or sets aside the parent session.
        if (error.failure == OpenCodeSessionReadFailure.cancelled) rethrow;
        if (error.failure != OpenCodeSessionReadFailure.notFound) {
          failedReads.add((child, InteractionKind.permission));
        }
      }
      try {
        final (rows, _, end) = await timed(
          Uri(
            pathSegments: ['api', 'session', child.nativeId, 'form'],
          ).toString(),
          (value) => _projected(
            () => [
              for (final row in list(value))
                openCodePendingForm(row, child, origin: ref),
            ],
          ),
        );
        requests.addAll(rows);
        if (end.isAfter(childEnd)) childEnd = end;
      } on OpenCodeSessionReadException catch (error) {
        if (error.failure == OpenCodeSessionReadFailure.cancelled) rethrow;
        if (error.failure != OpenCodeSessionReadFailure.notFound) {
          failedReads.add((child, InteractionKind.form));
        }
      }
    });

    String? messageOf(ItemId id) {
      try {
        final decoded = jsonDecode(id.value);
        return decoded is List && decoded.length == 4 && decoded[1] is String
            ? decoded[1] as String
            : null;
      } on FormatException {
        return null;
      }
    }

    final promoted = {for (final item in page.items) messageOf(item.id)};
    final admissions = <TimelineItem>[];
    final pending = <PendingInput>[];
    for (final row in inbox) {
      // A synthetic row holds a notice and no pending input.
      final id = row.pending?.id ?? row.items.firstOrNull?.id;
      if (id == null || promoted.contains(messageOf(id))) continue;
      if (row.pending case final entry?) pending.add(entry);
      admissions.addAll(row.items);
    }
    // A failed child endpoint cannot keep settled parent/sibling cards alive.
    // Only that endpoint's resident requests remain unconfirmed; Core's
    // read-start and per-request removal fences still protect newer events.
    final interactions = [
      ...permissions,
      ...forms,
      for (final child in childRefs) ...?childRequests[child],
      for (final request in residentInteractions)
        if (request.owner case SessionOwner(:final session, :final origin))
          if (origin == ref &&
              failedReads.contains((session, request.kind.known)))
            request,
    ];
    final identities = {
      for (final request in interactions) request.identityKey,
    };
    if (identities.length != interactions.length) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.incompatibleResponse,
      );
    }
    ExecutionOutcome? lastOutcome;
    for (final item in page.items.reversed) {
      if (item is TurnOutcome) {
        lastOutcome = ExecutionOutcome(
          OpenValue.known(switch (item.kind.known) {
            OutcomeKind.succeeded => ExecutionOutcomeKind.succeeded,
            OutcomeKind.failed => ExecutionOutcomeKind.failed,
            OutcomeKind.interrupted => ExecutionOutcomeKind.interrupted,
            null => ExecutionOutcomeKind.unknown,
          }),
        );
        break;
      }
    }
    final RevertState revertState;
    try {
      revertState = revert == null
          ? const RevertState(kind: OpenValue.known(RevertKind.none))
          : openCodeStagedRevert(revert, ref, page.items);
    } on OpenCodeRevertProjectionException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.incompatibleResponse,
      );
    }
    SnapshotCollection<ShellWork>? shellsSnapshot;
    if (observeShells) {
      final shellsStart = clock();
      try {
        final reconciled =
            await OpenCodeShellClient(
              transport,
              harness: harness,
              connectedVersion: sourceVersion,
              deadline: deadline,
            ).reconcileHydration(
              session: ref,
              directory: summary.info.project?.canonicalDirectory,
              residentShells: residentShells,
              knownLocations: knownShellLocations,
              cancellation: cancellation,
            );
        onShellLocations?.call(reconciled.locations);
        final shellsEnd = clock();
        if (!shellsEnd.isBefore(shellsStart)) {
          shellsSnapshot = SnapshotCollection(
            values: reconciled.shells,
            boundary: boundary('shell.list', shellsStart, shellsEnd),
            complete: true,
          );
        }
      } on OpenCodeSessionReadException catch (error) {
        if (error.failure == OpenCodeSessionReadFailure.cancelled) rethrow;
      }
    }
    final more = page.nextCursor;
    return SessionSnapshot(
      ref: ref,
      hydrationGeneration: hydrationGeneration,
      info: SnapshotValue(
        value: summary.info,
        boundary: boundary('session.get', infoStart, infoEnd),
      ),
      // The record is the selection's authority; an absent field is the
      // server's default, not an unknown.
      selection: SnapshotValue(
        value: selection,
        boundary: boundary('session.get', infoStart, infoEnd),
      ),
      execution: SnapshotValue(
        value: ExecutionState(
          kind: OpenValue.known(
            running ? ExecutionKind.running : ExecutionKind.idle,
          ),
          lastOutcome: lastOutcome,
        ),
        boundary: boundary('session.active', activeStart, activeEnd),
      ),
      // Active membership overrides an older outcome. Absence alone never
      // proves completion; unknown records remain available without a badge.
      work: SnapshotCollection(
        values: [
          for (final child in childRefs)
            if (!missingChildren.contains(child))
              openCodeChildWork(
                child,
                ref,
                active.contains(child.nativeId)
                    ? WorkStatus.running
                    : switch (childRecords[child]?.outcome) {
                        SessionOutcome.succeeded => WorkStatus.completed,
                        SessionOutcome.failed => WorkStatus.failed,
                        SessionOutcome.interrupted => WorkStatus.cancelled,
                        null => WorkStatus.unknown,
                      },
                title: childRecords[child]?.info.title,
                startedAt: childRecords[child]?.createdAt,
                // The record's idle mark is when its last run ended; kept
                // only for a finished child.
                completedAt: childRecords[child]?.view?.idleAt,
              ),
        ],
        boundary: boundary('session.active', activeStart, activeEnd),
        complete: true,
      ),
      shells: shellsSnapshot,
      plan: openCodeHydratedPlan(
        page.items,
        ref: ref,
        sourceVersion: sourceVersion,
        boundary: boundary('session.message.list', historyStart, historyEnd),
        hasMoreHistory: more != null,
        revert: revertState,
      ),
      timeline: SnapshotCollection(
        values: [...page.items, ...admissions],
        boundary: boundary('session.message.list', historyStart, historyEnd),
        complete: more == null,
      ),
      pending: SnapshotCollection(
        values: pending,
        boundary: boundary('session.inbox.list', inboxStart, inboxEnd),
      ),
      // One Core slot holds both reads: the earlier start and the later end.
      interactions: SnapshotCollection(
        values: interactions,
        boundary: boundary(
          'session.permission.list+session.form.list',
          formStart.isBefore(permissionStart) ? formStart : permissionStart,
          childEnd.isAfter(permissionEnd) ? childEnd : permissionEnd,
        ),
      ),
      // The session record carries the staged revert; absent means none.
      revert: SnapshotValue(
        value: revertState,
        boundary: boundary('session.get', infoStart, infoEnd),
      ),
      usage: SnapshotCollection(
        values: [
          ?openCodeHydratedSessionTotal(
            record: record.data,
            session: ref,
            timeline: page.items,
            sourceVersion: sourceVersion,
            fallbackObservedAt: infoEnd,
          ),
        ],
        boundary: boundary('session.get', infoStart, infoEnd),
        complete: true,
      ),
      nextHistoryCursor: more == null ? null : HistoryCursor(more),
      hasMoreHistory: more != null,
    );
  }

  /// Producer failures carry finite categories; for a read they are an
  /// incompatible response, never a transport failure.
  T _projected<T>(T Function() project) {
    try {
      return project();
    } on OpenCodeInboxProjectionException {
      throw const FormatException('Inbox row rejected.');
    } on OpenCodeInteractionProjectionException {
      throw const FormatException('Interaction row rejected.');
    }
  }

  String _historyPath(
    SessionRef ref,
    int limit,
    String order,
    String? native,
  ) => Uri(
    pathSegments: ['api', 'session', ref.nativeId, 'message'],
    // The native API rejects an order next to a continuation cursor; the
    // cursor already encodes its direction.
    queryParameters: {
      'limit': '$limit',
      if (native == null) 'order': order else 'cursor': native,
    },
  ).toString();

  Future<Page<TimelineItem>> _readHistoryAdaptive(
    SessionRef ref, {
    required int limit,
    required String order,
    required String? native,
    required String sourceVersion,
    required RequestCancellation? cancellation,
    void Function(SessionRef ref, Object? page)? keep,
  }) async {
    var effective = limit;
    while (true) {
      try {
        return await _readMediaAware(
          _historyPath(ref, effective, order, native),
          (v) {
            final page = _historyPage(
              v,
              ref,
              effective,
              sourceVersion,
              order,
              native,
              cursorLimit: limit,
            );
            keep?.call(ref, v);
            return page;
          },
          cancellation,
        );
      } on OpenCodeSessionReadException catch (error) {
        final shrinkable =
            error.failure == OpenCodeSessionReadFailure.bodyTooLarge ||
            error.failure == OpenCodeSessionReadFailure.projectionBudget;
        if (!shrinkable || effective <= 1) {
          rethrow;
        }
        effective = effective ~/ 2;
      }
    }
  }

  /// One page in chronological order. A descending page is reversed by native
  /// message, before projection, so one message's items stay contiguous.
  Page<TimelineItem> _historyPage(
    Object? value,
    SessionRef ref,
    int limit,
    String sourceVersion,
    String order,
    String? native, {
    int? cursorLimit,
  }) {
    if (value is! Map<String, Object?> ||
        value['data'] is! List ||
        value['cursor'] is! Map<String, Object?>) {
      throw const FormatException('Malformed history page.');
    }
    final rows = value['data'] as List;
    if (rows.length > limit) {
      throw const FormatException('History row limit.');
    }
    final cursors = value['cursor'] as Map<String, Object?>;
    _nativeCursor(cursors['previous']);
    final next = _nativeCursor(cursors['next']);
    if (next != null && next == native) {
      throw const FormatException('History cursor did not advance.');
    }
    final List<TimelineItem> items;
    try {
      items = projectOpenCodeHistory(
        order == 'desc' ? rows.reversed.toList() : rows.cast<Object?>(),
        ref,
        sourceVersion: sourceVersion,
        maxItems: maxHistoryItems,
        onInlineMedia: onInlineMedia,
      );
    } on OpenCodeHistoryBudgetException {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.projectionBudget,
      );
    }
    return Page<TimelineItem>(
      items: items,
      nextCursor: next == null
          ? null
          : encodeOpenCodeHistoryCursor(
              next,
              scope: _cursorScope,
              ref: ref,
              limit: cursorLimit ?? limit,
              sourceVersion: sourceVersion,
              order: order,
            ),
    );
  }

  ({String native, String order}) _decodeHistoryCursor(
    String value,
    SessionRef ref,
    int limit,
    String sourceVersion,
  ) => decodeOpenCodeHistoryCursor(
    value,
    scope: _cursorScope,
    ref: ref,
    limit: limit,
    sourceVersion: sourceVersion,
  );

  /// Disposes owned reads, never the borrowed transport or caller signal.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  void _checkOpen() {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
    if (transport.endpoint != _endpoint) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.invalidScope,
      );
    }
  }

  Future<T> _read<T>(
    String path,
    T Function(Object?) project,
    RequestCancellation? parent, {
    int? maxBytes,
    Map<String, String> headers = const {},
  }) =>
      _reads.read(path, project, parent, maxBytes: maxBytes, headers: headers);

  /// History and inbox read that negotiates `experimental-media-uri` (retrying
  /// once without the header on HTTP 400) and extracts any inline base64 media
  /// into [onInlineMedia] before the bounded string projector runs.
  Future<T> _readMediaAware<T>(
    String path,
    T Function(Object?) project,
    RequestCancellation? parent,
  ) async {
    T run(Object? value) =>
        project(extractOpenCodeInlineMedia(value, onMedia: onInlineMedia));
    if (_mediaUriRefused) {
      return _read(path, run, parent, maxBytes: maxMediaBodyBytes);
    }
    try {
      return await _read(
        path,
        run,
        parent,
        maxBytes: maxMediaBodyBytes,
        headers: const {openCodeCapabilitiesHeader: openCodeMediaUriCapability},
      );
    } on OpenCodeSessionReadException catch (error) {
      if (error.failure != OpenCodeSessionReadFailure.invalidRequest) rethrow;
      final result = await _read(
        path,
        run,
        parent,
        maxBytes: maxMediaBodyBytes,
      );
      // Latch refusal only when the headerless retry actually succeeded so an
      // unrelated HTTP 400 (e.g. stale cursor) cannot downgrade negotiation.
      _mediaUriRefused = true;
      return result;
    }
  }

  String? _nativeCursor(Object? value) => parseOpenCodeNativeCursor(value);
}
