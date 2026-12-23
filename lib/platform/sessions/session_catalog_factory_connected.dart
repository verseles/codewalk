import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import '../../shared/sessions/session_activity.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../endpoints/endpoint_transport.dart';
import 'opencode_command_lane.dart';
import 'session_snapshot_store.dart';

SessionCatalogSource createSessionCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential, {
  SessionSnapshotStore? snapshots,
}) => _NativeSource(profile, credential, snapshots);

final class _NativeSource
    implements
        SessionCatalogSource,
        SessionComposerCatalogSource,
        SessionListCapabilitySource,
        SessionCatalogSnapshotSource {
  _NativeSource(
    EndpointProfile profile,
    EndpointCredential credential,
    this._snapshots,
  ) : _profile = profile,
      harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id)) {
    _transport = createEndpointTransport(
      endpoint: profile.endpoint,
      headers: basicEndpointHeaders(
        endpoint: profile.endpoint,
        username: 'opencode',
        secret: () => credential.secret,
      ),
    );
    _reader = OpenCodeSessionReader(_transport, harness: harness);
    _locations = OpenCodeLocationReader(_transport, harness: harness);
    _composerCatalog = OpenCodeComposerCatalog(
      reader: _reader,
      locations: _locations,
      connectedVersion: () => null,
    );
  }
  final EndpointProfile _profile;
  final SessionSnapshotStore? _snapshots;
  @override
  final HarnessRef harness;

  /// The pinned OpenCode v2 contract filters root sessions by `search` and
  /// `parentID=null`; the adapter also rechecks title/project, root and archive.
  @override
  Map<String, Capability> get listCapabilities => {
    SessionListCapabilities.search: Capability(
      support: const OpenValue.known(Support.native),
      verified: true,
      semantics:
          'GET /api/session search + parentID=null; one bounded page with '
          'client title/project, root and archive revalidation',
    ),
  };

  late final EndpointHttpTransport _transport;
  late final OpenCodeSessionReader _reader;
  late final OpenCodeLocationReader _locations;
  late final OpenCodeComposerCatalog _composerCatalog;
  bool _closed = false;

  @override
  SessionComposerCatalog? get composerCatalog =>
      _closed ? null : _composerCatalog;
  @override
  SessionCatalogTask list(SessionQuery query) => _NativeTask(
    _reader,
    query,
    onPage: switch (_snapshots) {
      final snapshots? when _keeps(query) => (page) => unawaited(
        snapshots.save(
          _profile,
          'list',
          query.project?.canonicalDirectory ?? '',
          version: '',
          answer: page,
        ),
      ),
      _ => null,
    },
  );

  /// Only the head of a list the app shows: the server's or a project's.
  static bool _keeps(SessionQuery query) =>
      query.cursor == null && query.search == null && query.parent == null;

  @override
  Future<List<SessionSummary>?> keptHead(SessionQuery query) async {
    if (!_keeps(query)) return null;
    final kept = await _snapshots?.load(
      _profile,
      'list',
      query.project?.canonicalDirectory ?? '',
    );
    if (kept == null || _closed) return null;
    try {
      return _reader.keptSessions(query, kept.answer).items;
    } on Object {
      // Written by a version that read it otherwise.
      return null;
    }
  }

  @override
  SessionReadTask read(SessionRef ref) => _NativeRead(_reader, ref);

  /// How many locations read their pending lists at once.
  static const _pendingReads = 4;

  /// The active map, and the pending lists of each of [directories], started
  /// in their order. A part or a location whose read fails is left unknown;
  /// the others still count.
  @override
  Future<SessionActivity> activity({Set<String> directories = const {}}) async {
    Set<SessionRef> refs(Set<String> ids) => {
      for (final id in ids) SessionRef(harness.host, harness.harness, id),
    };
    Set<SessionRef>? running;
    if (!_closed) {
      try {
        running = refs(await _reader.readActiveSessions());
      } on Object {
        running = null;
      }
    }
    final waiting = <SessionRef>{};
    final read = <String>{};
    final queue = directories.iterator;
    Future<void> readQueue() async {
      while (!_closed && queue.moveNext()) {
        final directory = queue.current;
        try {
          waiting.addAll(refs(await _reader.readPendingSessions(directory)));
          read.add(directory);
        } on Object {
          // Only this location stays unknown.
        }
      }
    }

    await Future.wait([for (var i = 0; i < _pendingReads; i++) readQueue()]);
    return SessionActivity(
      running: running,
      directories: read,
      waiting: read.isEmpty ? null : waiting,
    );
  }

  /// Each part is read on its own: a failed read leaves that part null.
  @override
  Future<DraftDefaults> draftDefaults({required String directory}) async {
    if (_closed) return const DraftDefaults();
    Future<T?> part<T>(Future<T?> Function() read) async {
      try {
        return await read();
      } on Object {
        return null;
      }
    }

    final details = await part(
      () => _locations.readAgentDetails(directory: directory),
    );
    final agent = details?.defaultAgent;
    final models = await part(() => _reader.readModels(directory));
    final global = await part(
      () => _locations.readDefaultModelDetails(directory: directory),
    );
    final providers = await part(
      () => _locations.readProviderNames(directory: directory),
    );
    ModelEntry? offered(String? provider, String? id) => models
        ?.where((model) => model.providerId == provider && model.id == id)
        .firstOrNull;
    final fallback = offered(global?.providerId, global?.id);

    /// What [agent] runs with: its own offered model, with its variant when
    /// that model lists it, else the location's default model.
    Selection runsWith(OpenCodeAgentDetails agent) {
      final own = offered(agent.providerId, agent.modelId);
      final model = own ?? fallback;
      return Selection(
        agentId: agent.id,
        modelId: model?.id,
        modelProviderId: model?.providerId,
        modelVariant:
            own != null &&
                agent.variant != null &&
                own.variants.contains(agent.variant)
            ? agent.variant
            : null,
      );
    }

    final selection = agent == null ? null : runsWith(agent);
    final model = offered(selection?.modelProviderId, selection?.modelId);
    return DraftDefaults(
      agent: agent?.name,
      model: model?.label.isNotEmpty == true ? model!.label : model?.id,
      selection: selection ?? const Selection(),
      agents: [
        for (final entry in details?.agents ?? const <OpenCodeAgentDetails>[])
          CatalogEntry(
            id: entry.id,
            kind: const OpenValue.known(CatalogKind.agent),
            label: entry.name,
            description: entry.description,
            color: entry.color,
          ),
      ],
      models: models ?? const [],
      providers: providers ?? const {},
      agentModels: {
        for (final entry in details?.agents ?? const <OpenCodeAgentDetails>[])
          entry.id: runsWith(entry),
      },
    );
  }

  @override
  SessionCatalogRead<List<ProjectInfo>> projects() => _NativeRequest(
    (cancellation) => _locations.listProjects(cancellation: cancellation),
  );
  @override
  SessionCatalogRead<ProjectRef> location({String? directory}) =>
      _NativeRequest(
        (cancellation) => _locations.readLocation(
          directory: directory,
          cancellation: cancellation,
        ),
      );
  @override
  SessionCatalogRead<List<FileEntry>> listDirectory(
    String directory, {
    String? path,
  }) => _NativeRequest(
    (cancellation) => _locations.listDirectory(
      directory: directory,
      path: path,
      cancellation: cancellation,
    ),
  );
  @override
  SessionCatalogRead<List<FileEntry>> findDirectories(
    String directory,
    String query,
  ) => _NativeRequest(
    (cancellation) => _locations.findDirectories(
      directory: directory,
      query: query,
      cancellation: cancellation,
    ),
  );

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _reader.dispose();
    _locations.dispose();
    _transport.close();
  }
}

/// A location or directory read; a missing directory is not found.
final class _NativeRequest<T> implements SessionCatalogRead<T> {
  _NativeRequest(Future<T> Function(RequestCancellation) read) {
    result = _read(read);
  }
  final _cancellation = RequestCancellation();
  @override
  late final Future<T> result;
  Future<T> _read(Future<T> Function(RequestCancellation) read) async {
    try {
      return await read(_cancellation);
    } on OpenCodeSessionReadException catch (error) {
      throw SessionCatalogException(_failure(error.failure, read: true));
    } on Object {
      throw const SessionCatalogException(SessionCatalogFailure.connection);
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}

final class _NativeTask implements SessionCatalogTask {
  _NativeTask(
    OpenCodeSessionReader reader,
    SessionQuery query, {
    void Function(Object? page)? onPage,
  }) {
    result = _read(reader, query, onPage);
  }
  final _cancellation = RequestCancellation();
  @override
  late final Future<Page<SessionSummary>> result;
  Future<Page<SessionSummary>> _read(
    OpenCodeSessionReader reader,
    SessionQuery query,
    void Function(Object? page)? onPage,
  ) async {
    try {
      return await reader.listSessions(
        query,
        cancellation: _cancellation,
        onPage: onPage,
      );
    } on OpenCodeSessionReadException catch (error) {
      throw SessionCatalogException(_failure(error.failure));
    } on Object {
      throw const SessionCatalogException(SessionCatalogFailure.connection);
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}

final class _NativeRead implements SessionReadTask {
  _NativeRead(OpenCodeSessionReader reader, SessionRef ref) {
    result = _read(reader, ref);
  }
  final _cancellation = RequestCancellation();
  @override
  late final Future<SessionSummary> result;
  Future<SessionSummary> _read(
    OpenCodeSessionReader reader,
    SessionRef ref,
  ) async {
    try {
      return await reader.readSession(ref, cancellation: _cancellation);
    } on OpenCodeSessionReadException catch (error) {
      throw SessionCatalogException(_failure(error.failure, read: true));
    } on Object {
      throw const SessionCatalogException(SessionCatalogFailure.connection);
    }
  }

  @override
  void cancel() => _cancellation.cancel();
}

SessionCatalogFailure _failure(
  OpenCodeSessionReadFailure failure, {
  bool read = false,
}) => switch (failure) {
  OpenCodeSessionReadFailure.authenticationRequired =>
    SessionCatalogFailure.authenticationRequired,
  OpenCodeSessionReadFailure.rateLimited => SessionCatalogFailure.rateLimited,
  OpenCodeSessionReadFailure.timeout => SessionCatalogFailure.timeout,
  OpenCodeSessionReadFailure.invalidCursor =>
    SessionCatalogFailure.invalidCursor,
  OpenCodeSessionReadFailure.cancelled ||
  OpenCodeSessionReadFailure.closed => SessionCatalogFailure.cancelled,
  // A list has no single session to miss; a read names one.
  OpenCodeSessionReadFailure.notFound =>
    read ? SessionCatalogFailure.notFound : SessionCatalogFailure.unavailable,
  OpenCodeSessionReadFailure.unavailable => SessionCatalogFailure.unavailable,
  OpenCodeSessionReadFailure.unsupportedQuery ||
  OpenCodeSessionReadFailure.invalidScope ||
  OpenCodeSessionReadFailure.invalidRequest ||
  OpenCodeSessionReadFailure.incompatibleResponse ||
  OpenCodeSessionReadFailure.bodyTooLarge ||
  OpenCodeSessionReadFailure.projectionBudget =>
    SessionCatalogFailure.incompatibleResponse,
  OpenCodeSessionReadFailure.connection => SessionCatalogFailure.connection,
};
