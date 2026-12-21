import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_acp.dart';
import 'antigravity_events.dart';
import 'antigravity_models.dart';
import 'antigravity_projection_json.dart';
import 'antigravity_runs.dart';
import 'antigravity_scripts.dart';

final class AntigravityFeatures {
  AntigravityFeatures(AcpJson result)
    : _caps = object(result['agentCapabilities']);
  final AcpJson _caps;
  bool get load => _caps['loadSession'] == true;
  bool get resume => _session('resume');
  bool get fork => _session('fork');
  bool get list => _session('list');
  bool get close => _session('close');
  bool _session(String key) =>
      object(_caps['sessionCapabilities'])[key] is AcpJson;
  bool get image => object(_caps['promptCapabilities'])['image'] == true;
  bool get embeddedContext =>
      object(_caps['promptCapabilities'])['embeddedContext'] == true;
}

final class AntigravityHistoryPage {
  const AntigravityHistoryPage({
    required this.items,
    required this.features,
    required this.commands,
    this.catalog,
    this.title,
    this.usage,
  });
  final List<TimelineItem> items;
  final AntigravityModels? catalog;
  final List<CatalogEntry> commands;
  final String? title;
  final AntigravityFeatures features;
  final UsageObservation? usage;
  HistoryCursor? get olderCursor => null;
}

typedef AntigravityListing = ({
  SessionSummary summary,
  bool owned,
  AntigravityRunState? run,
});

OwnershipInfo antigravityOwnership(
  bool owned,
  String? run,
  DateTime now, {
  bool held = false,
}) => OwnershipInfo.known(
  run != null
      ? OwnershipKind.liveShared
      : held
      ? OwnershipKind.runningElsewhere
      : owned
      ? OwnershipKind.hostOwned
      : OwnershipKind.savedHistory,
  proof: OwnershipProof(
    source: run != null || owned
        ? 'antigravity-owned'
        : held
        ? 'antigravity-presence'
        : 'antigravity-history',
    observedAt: now,
    reference: run,
  ),
);

/// Foreground ACP reads never launch or adopt a persistent writer.
final class AntigravityHistory {
  AntigravityHistory({
    required this.runs,
    required this.harness,
    required this.agyPath,
    this.version = antigravityMinimumVersion,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final AntigravityRuns runs;
  final HarnessRef harness;
  final String agyPath, version;
  final DateTime Function() _now;
  final _missing = <String>{};

  /// Whether a load reported -32002 for [sessionId]: the CLI does not list it.
  bool isMissing(String sessionId) => _missing.contains(sessionId);

  Future<
    ({AcpJson result, AntigravityFeatures features, List<AcpMessage> messages})
  >
  _call(String method, String cwd, [String? id]) async {
    if (!cwd.startsWith('/') ||
        cwd.contains('\x00') ||
        (id != null && !isAntigravityId(id))) {
      throw ArgumentError('Invalid session or directory');
    }
    final ids = AcpIds(antigravityNewId());
    final init = AcpRequest.initialize(ids.next());
    final call = AcpRequest(ids.next(), method, {
      'cwd': cwd,
      'sessionId': ?id,
      if (method != AcpMethod.list) 'mcpServers': [],
    });
    final output = await antigravityOneshot(runs.shell, agyPath, cwd, [
      init,
      call,
    ], seconds: method == AcpMethod.load ? 60 : 15);
    if (output.exitCode != 0) {
      throw AntigravityRunException(method, output.exitCode);
    }
    final messages = const LineSplitter()
        .convert(output.stdoutText)
        .map(AcpMessage.parse)
        .toList();
    final replies = messages.whereType<AcpResponse>();
    final hello = replies.firstWhere((m) => m.id == init.id);
    if (!hello.isProtocolV1) {
      throw const FormatException('Unsupported protocol');
    }
    final response = replies.firstWhere((m) => m.id == call.id);
    if (response.error case final error?) {
      if (id != null && error.code == AcpError.sessionNotFound) {
        _missing.add(id);
      }
      throw AntigravityRunException(method, error.code);
    }
    if (response.result is! AcpJson) {
      throw const FormatException('Invalid ACP result');
    }
    if (id != null) _missing.remove(id);
    return (
      features: AntigravityFeatures(object(hello.result)),
      messages: messages,
      result: object(response.result),
    );
  }

  Future<({String id, AntigravityHistoryPage page})> create(
    String directory, {
    String? source,
  }) async {
    final response = await _call(
      source == null ? AcpMethod.newSession : AcpMethod.fork,
      directory,
      source,
    );
    final id = nonempty(response.result['sessionId']);
    if (id == null || !isAntigravityId(id) || id == source) {
      throw const FormatException('Invalid new session');
    }
    await runs.own(id, directory);
    return (
      id: id,
      page: AntigravityHistoryPage(
        items: const [],
        commands: const [],
        features: response.features,
        catalog: AntigravityModels.fromResult(response.result),
      ),
    );
  }

  Future<AntigravityHistoryPage> newest(
    String sessionId, {
    String? directory,
  }) async {
    final cwd = directory ?? (await runs.directories())[sessionId];
    if (cwd == null || !cwd.startsWith('/')) {
      throw ArgumentError('Project directory is required for history');
    }
    final response = await _call(AcpMethod.load, cwd, sessionId);
    final ref = SessionRef(harness.host, harness.harness, sessionId);
    final projection = AntigravityEvents(
      session: ref,
      runId: 'history',
      version: version,
    );
    final items = <ItemId, TimelineItem>{};
    String? title;
    UsageObservation? usage;
    var seq = 0;
    for (final message in response.messages) {
      for (final event in projection.project(
        message.raw,
        next: () => StreamPosition(
          id: 'history',
          epoch: 'load',
          seq: BigInt.from(++seq),
        ),
        receivedAt: _now(),
      )) {
        if (event is ItemUpserted) items[event.item.meta.id] = event.item;
        if (event is SessionInfoChanged) title = event.info.title;
        if (event is UsageObserved) usage = event.observation;
      }
    }
    return AntigravityHistoryPage(
      items: List.unmodifiable(items.values),
      title: title,
      usage: usage,
      features: response.features,
      commands: projection.commands,
      catalog: projection.catalog,
    );
  }

  Future<List<AntigravityListing>> list(Iterable<String> directories) async {
    final recorded = await runs.directories();
    final owned = await runs.owned();
    final live = {
      for (final r in await runs.listRuns())
        if (r.alive) r.sessionId: r,
    };
    final entries = <String, (String cwd, String? title, DateTime? updated)>{};
    void add(String id, String cwd, String? title, DateTime? updated) {
      if (!isAntigravityId(id) || _missing.contains(id)) return;
      entries[id] = (cwd, title, updated);
    }

    for (final entry in recorded.entries) {
      if (owned.contains(entry.key)) add(entry.key, entry.value, null, null);
    }
    for (final cwd in {...recorded.values, ...directories}) {
      if (!cwd.startsWith('/')) continue;
      try {
        final result = await _call(AcpMethod.list, cwd);
        for (final row in objects(result.result['sessions'])) {
          final id = nonempty(row['sessionId']);
          if (id == null || row['cwd'] != cwd || (recorded[id] ?? cwd) != cwd) {
            continue;
          }
          add(
            id,
            cwd,
            nonempty(row['title']),
            DateTime.tryParse(nonempty(row['updatedAt']) ?? ''),
          );
        }
      } on AntigravityRunException catch (e) {
        if (e.exitCode != 64 && e.exitCode != AcpError.sessionNotFound) rethrow;
      }
    }
    final held = await runs.held(
      entries.keys.where((id) => !live.containsKey(id)),
    );
    final rows = <String, AntigravityListing>{};
    for (final entry in entries.entries) {
      final id = entry.key;
      final (cwd, title, updated) = entry.value;
      final run = live[id];
      final info = SessionInfo(
        ref: SessionRef(harness.host, harness.harness, id),
        project: ProjectRef(harness.host, cwd),
        title: safeText(title ?? 'Antigravity', 1000),
        ownership: antigravityOwnership(
          owned.contains(id),
          run?.runId,
          _now(),
          held: run == null && held.contains(id),
        ),
      );
      rows[id] = (
        summary: SessionSummary(info: info, updatedAt: updated ?? run?.started),
        owned: owned.contains(id),
        run: run,
      );
    }
    return rows.values.toList()..sort(
      (a, b) => (b.summary.updatedAt?.millisecondsSinceEpoch ?? 0).compareTo(
        a.summary.updatedAt?.millisecondsSinceEpoch ?? 0,
      ),
    );
  }
}
