part of 'antigravity_sessions.dart';

final class _Watch {
  _Watch(this.ref, this.directory, this.title);
  final SessionRef ref;
  String? directory, title;
  int holds = 1;
  bool owned = false, scheduled = false, ticking = false, resumed = false;
  AntigravityWatchPhase phase = AntigravityWatchPhase.reading;
  DateTime? syncedAt;
  Selection selection = const Selection();
  AntigravityModels? catalog;
  AntigravityFeatures? features;
  List<CatalogEntry> commands = const [];
  AntigravityRun? run;
  AntigravityEvents? events;
  AntigravityAttachment? attachment;
  AntigravityJournal? journal;
  int historyLength = 0;
  Future<void> queue = Future.value();
  final controls = <Object, AcpRequest>{};

  /// Keep a delayed tail notification from overtaking a local send, and
  /// finish one model/thinking/mode transaction before starting the next.
  Future<T> serial<T>(Future<T> Function() body) {
    final result = queue.then((_) => body());
    queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> detach() async {
    final a = attachment;
    attachment = null;
    await a?.close();
  }
}

extension _Engine on AntigravitySessions {
  bool _current(_Watch w) => !_closed && identical(_watches[w.ref], w);
  void _check(_Watch w) {
    if (!_current(w)) throw const _Unavailable('notWatched');
  }

  void _mark(_Watch w) {
    if (_current(w)) _changed.add(w.ref);
  }

  StreamPosition _next() =>
      StreamPosition(id: 'antigravity', epoch: 'acp', seq: BigInt.from(++_seq));
  EventMeta _meta(_Watch w, String type) => EventMeta(
    owner: SessionOwner(w.ref),
    position: _next(),
    receivedAt: _now(),
    source: SourceProvenance(
      harness: harness,
      version: version,
      nativeType: type,
    ),
  );
  void _choose(_Watch w, Selection selection) {
    _check(w);
    w.catalog?.reapply(w.ref.nativeId, selection);
    w.selection = selection;
    store.apply(
      w.ref,
      SelectionChanged(meta: _meta(w, 'selection'), selection: selection),
    );
    _mark(w);
  }

  SessionInfo _info(_Watch w) {
    final directory = w.directory ?? _directories[w.ref.nativeId];
    return SessionInfo(
      ref: w.ref,
      title: w.title ?? 'Antigravity',
      project: directory == null ? null : ProjectRef(harness.host, directory),
      ownership: antigravityOwnership(w.owned, w.run?.runId, _now()),
    );
  }

  Future<void> _hydrate(_Watch w, {AntigravityHistoryPage? page}) async {
    if (!_current(w)) return;
    w.phase = AntigravityWatchPhase.reading;
    _mark(w);
    final ref = w.ref;
    final start = _next();
    final boundary = SnapshotBoundary(
      owner: SessionOwner(ref),
      hydrationGeneration: '${start.seq}',
      readStart: start,
      readStartedAt: _now(),
      authority: const OpenValue.known(SnapshotAuthority.authoritative),
    );
    try {
      await w.detach();
      w.run = null;
      w.events = null;
      w.journal = null;
      w.controls.clear();
      w.resumed = false;
      w.owned = (await runs.owned(ref.nativeId)).contains(ref.nativeId);
      final cwd = (await runs.directories())[ref.nativeId] ?? w.directory;
      if (cwd == null) throw const _Unavailable('projectDirectoryUnavailable');
      w.directory = _directories[ref.nativeId] = cwd;
      final loaded = page ?? await history.newest(ref.nativeId, directory: cwd);
      _check(w);
      w.title = loaded.title ?? w.title;
      w.features = loaded.features;
      w.commands = loaded.commands;
      w.catalog = loaded.catalog;
      if (w.syncedAt == null) {
        w.selection = w.catalog?.selection ?? const Selection();
      }
      w.historyLength = loaded.items.length;
      AntigravityJournal? journal;
      if (w.owned) {
        final live = (await runs.listRuns(
          ref.nativeId,
        )).where((r) => r.alive && r.sessionId == ref.nativeId).firstOrNull;
        if (live != null) {
          final run = await runs.open(
            sessionId: ref.nativeId,
            runId: live.runId,
          );
          try {
            journal = await run.journal();
            w.run = run;
          } on AntigravityRunException catch (e) {
            if (e.exitCode != 5) rethrow;
            // Missing log: show history, but never admit a second writer.
          } on FormatException {
            // A truncated log cannot prove a prompt or permission is open.
          }
        }
      }
      _check(w);
      // A load coalesces text and omits images. Its stable prefix ends at
      // the ordinal recorded before resume. Replace only the run's suffix.
      final length = journal == null || journal.outSize == 0
          ? loaded.items.length
          : journal.historyLength.clamp(0, loaded.items.length);
      store.open(ref);
      store.startHydration(
        ref,
        generation: boundary.hydrationGeneration,
        readStart: start,
      );
      store.applySnapshot(
        ref,
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: boundary.hydrationGeneration,
          info: SnapshotValue(value: _info(w), boundary: boundary),
          selection: SnapshotValue(value: w.selection, boundary: boundary),
          timeline: SnapshotCollection(
            values: loaded.items.take(length),
            boundary: boundary,
          ),
          execution: SnapshotValue(
            value: ExecutionState(
              kind: const OpenValue.known(ExecutionKind.idle),
            ),
            boundary: boundary,
          ),
          interactions: SnapshotCollection(
            values: const <InteractionRequest>[],
            boundary: boundary,
          ),
        ),
      );
      if (loaded.usage case final usage?) {
        store.apply(
          ref,
          UsageObserved(meta: _meta(w, 'usage_update'), observation: usage),
        );
      }
      if (w.run != null && journal != null) {
        _projector(w, length);
        await _consume(w, journal);
        await _follow(w);
      }
      _check(w);
      w.syncedAt = _now();
      w.phase = AntigravityWatchPhase.live;
    } on Object {
      w.phase = AntigravityWatchPhase.failed;
      w.run = null;
      w.events = null;
      w.journal = null;
      w.resumed = false;
      await w.detach();
    } finally {
      _mark(w);
    }
  }

  void _projector(_Watch w, int first) {
    w.events = AntigravityEvents(
      session: w.ref,
      runId: w.run!.runId,
      version: version,
      info: _info(w),
      firstOrdinal: first,
    );
    w.journal = null;
    w.controls.clear();
    w.resumed = false;
  }

  Future<void> _ensureRun(_Watch w) async {
    _check(w);
    if (w.run != null) {
      AntigravityRunState? state;
      try {
        state = await w.run!.state();
      } on AntigravityRunException catch (error) {
        if (error.exitCode != 4) rethrow;
      }
      if (state == null ||
          !state.alive ||
          state.outSize < (w.journal?.outSize ?? 0)) {
        await _hydrate(w);
      }
    }
    _check(w);
    if (!w.owned || w.phase != AntigravityWatchPhase.live) {
      throw const _Unavailable('ownershipUnavailable');
    }
    if (w.run != null) {
      if (!w.resumed || w.attachment == null) {
        throw const _Unavailable('runNotReady');
      }
      return;
    }
    if (w.features?.resume != true) {
      throw const _Unavailable('resumeUnavailable');
    }
    final cwd = await _resolve(w.directory);
    _check(w);
    final chosen = w.selection;
    final run = await runs.launch(
      agyPath: agyPath,
      sessionId: w.ref.nativeId,
      projectDir: cwd,
      historyLength: w.historyLength,
    );
    if (!run.launched) {
      await _hydrate(w);
      if (!w.resumed || w.attachment == null) {
        throw const _Unavailable('runNotReady');
      }
      return;
    }
    try {
      _check(w);
      w.run = run;
      _projector(w, w.historyLength);
      await _control(w, AcpRequest.initialize(_ids.next()));
      if (w.features?.resume != true) {
        throw const _Unavailable('resumeUnavailable');
      }
      await _control(
        w,
        AcpRequest(_ids.next(), AcpMethod.resume, {
          'sessionId': w.ref.nativeId,
          'cwd': cwd,
          'mcpServers': [],
        }),
      );
      final calls = w.catalog?.reapply(w.ref.nativeId, chosen) ?? [];
      for (final call in calls) {
        await _control(w, AcpRequest(_ids.next(), call.method, call.params));
      }
      _choose(w, _merge(w.selection, chosen));
      await _follow(w);
      _check(w);
      store.apply(
        w.ref,
        SessionInfoChanged(meta: _meta(w, 'launch'), info: _info(w)),
      );
      _lists.add(AntigravityListChange.runs);
      _mark(w);
    } on Object {
      w.selection = chosen;
      w.run = null;
      await w.detach();
      try {
        await run.stop();
      } on Object {
        // The run may already be gone; keep the original failure.
      }
      rethrow;
    }
  }

  Future<void> _control(_Watch w, AcpRequest call) async {
    _check(w);
    final run = w.run!;
    final outcome = await run.sendLine(call.encode());
    if (outcome != AntigravitySendOutcome.written) throw outcome;
    final clock = Stopwatch()..start();
    while (clock.elapsed < controlAnswerTimeout) {
      _check(w);
      final journal = await run.journal(w.journal);
      await _consume(w, journal);
      for (final entry in journal.entries) {
        final msg = entry.message;
        if (!entry.sent && msg is AcpResponse && msg.id == call.id) {
          if (msg.error != null) {
            throw AntigravityRunException(call.method, msg.error!.code);
          }
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw TimeoutException('ACP control timeout');
  }

  Future<CommandReceipt> _send(_Watch w, CommandId id, AcpMessage msg) async {
    _check(w);
    final run = w.run;
    if (run == null || w.attachment == null) {
      throw const _Unavailable('notAttached');
    }
    final outcome = msg is AcpResponse
        ? await run.sendAnswer(msg.id, msg.encode())
        : await run.sendLine(msg.encode());
    if (outcome == AntigravitySendOutcome.dead) {
      await _hydrate(w);
      throw const _Unavailable('runDead');
    }
    if (_current(w)) await _sync(w);
    if (outcome != AntigravitySendOutcome.written) throw outcome;
    return _accepted(w.ref, id, msg is AcpRequest ? '${msg.id}' : null);
  }

  Future<void> _consume(_Watch w, AntigravityJournal journal) async {
    _check(w);
    final events = w.events!;
    final unknown = <AcpRequest>[];
    for (final entry in journal.entries) {
      final m = entry.message;
      if (entry.sent && m is AcpRequest && m.method != AcpMethod.prompt) {
        w.controls[m.id] = m;
      }
      Selection? acknowledged;
      if (!entry.sent && m is AcpResponse) {
        final call = w.controls.remove(m.id);
        if (call?.method == AcpMethod.initialize) {
          if (!m.isProtocolV1) {
            throw const FormatException('Unsupported protocol');
          }
          w.features = AntigravityFeatures(object(m.result));
        }
        if (call?.method == AcpMethod.resume) w.resumed = m.error == null;
        // Some replies only acknowledge the change, without a fresh catalog.
        if (call != null &&
            call.method == AcpMethod.setConfigOption &&
            m.error == null &&
            !object(m.result).containsKey('configOptions')) {
          final value = nonempty(call.params['value']);
          acknowledged = switch (call.params['configId']) {
            'model' => Selection(modelId: value),
            'thought_level' => Selection(effort: value),
            'mode' when value != 'auto' => Selection(modeId: value),
            _ => null,
          };
        }
      }
      final batch = events.project(
        m.raw,
        sent: entry.sent,
        next: _next,
        receivedAt: _now(),
      );
      for (final event in batch) {
        store.apply(w.ref, event);
        if (event is SessionInfoChanged) {
          w.title = event.info.title;
          _lists.add(AntigravityListChange.sessions);
        }
        if (event is SelectionChanged) w.selection = event.selection;
        if (event is ExecutionChanged) {
          _lists.add(AntigravityListChange.activity);
        }
      }
      if (acknowledged != null) {
        w.selection = _merge(w.selection, acknowledged);
        store.apply(
          w.ref,
          SelectionChanged(meta: _meta(w, 'config'), selection: w.selection),
        );
      }
      if (!entry.sent && m is AcpRequest && !events.pending.containsKey(m.id)) {
        unknown.add(m);
      }
      if (entry.sent && m is AcpResponse) {
        unknown.removeWhere((r) => r.id == m.id);
      }
    }
    w.journal = journal.position;
    w.catalog = events.catalog ?? w.catalog;
    if (events.commands.isNotEmpty) w.commands = events.commands;
    if (journal.entries.isNotEmpty) _mark(w);
    for (final request in unknown) {
      _check(w);
      await w.run!.sendAnswer(request.id, request.unsupported().encode());
    }
  }

  Future<void> _sync(_Watch w) async {
    if (!_current(w) || w.run == null) return;
    try {
      await _consume(w, await w.run!.journal(w.journal));
    } on Object {
      await _hydrate(w);
    }
  }

  Future<void> _follow(_Watch w) async {
    _check(w);
    final run = w.run!;
    final a = await run.attach(
      cursor: AntigravityCursor(runId: run.runId, offset: w.journal!.outSize),
    );
    if (!_current(w)) {
      await a.close();
      return;
    }
    w.attachment = a;
    void dropped() {
      if (!_current(w) || w.attachment != a) return;
      w.attachment = null;
      _mark(w);
      unawaited(
        w.serial(() async {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (_current(w) && w.attachment == null) await _hydrate(w);
        }),
      );
    }

    // Tail wakes the reader; the indexed journal supplies both directions,
    // including another client's steering and winning CAS answer.
    a.events.listen(
      (event) {
        if (w.attachment != a || !_current(w)) return;
        if (event is AntigravityResyncRequired) {
          dropped();
          return;
        }
        if (w.scheduled || a.cursor.offset <= (w.journal?.outSize ?? 0)) return;
        w.scheduled = true;
        unawaited(
          w.serial(() async {
            w.scheduled = false;
            if (w.attachment == a) await _sync(w);
          }),
        );
      },
      onDone: dropped,
      onError: (Object _) => dropped(),
    );
  }

  void _tick() {
    for (final w in _watches.values) {
      if (w.ticking) continue;
      w.ticking = true;
      unawaited(
        w.serial(() async {
          try {
            if (!_current(w)) return;
            final states = await runs.listRuns(w.ref.nativeId);
            final live = states.where((r) => r.alive).firstOrNull;
            if (live?.runId != w.run?.runId ||
                w.phase == AntigravityWatchPhase.failed) {
              await _hydrate(w);
            } else if (live != null &&
                (live.inSize != w.journal?.inSize ||
                    live.outSize != w.journal?.outSize)) {
              await _sync(w);
            }
          } on Object {
            // Preserve the follower on a transient status failure.
          } finally {
            w.ticking = false;
          }
        }),
      );
    }
  }
}
