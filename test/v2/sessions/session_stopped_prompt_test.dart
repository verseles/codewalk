import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/sessions/session_composer.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/features/sessions/session_stopped_prompt.dart';
import 'package:codewalk/platform/sessions/attachment_staging_store.dart';
import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/prompt_outbox.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_stop.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'composer_fakes.dart';
import 'fakes.dart';
import 'live_fakes.dart';
import 'outbox_fakes.dart';

// #682: a prompt stopped before its answer goes back to the field.

const _ref = SessionRef(HostId('a'), HarnessInstanceId('a'), 's1');

ItemMeta _meta(SessionRef ref, String id, {String? turn, String? message}) =>
    ItemMeta(
      id: ItemId(id),
      generation: 'g',
      status: const OpenValue.known(ItemStatus.completed),
      source: SourceProvenance(
        harness: ref.harnessRef,
        version: '1',
        nativeType: 'fake',
      ),
      turnId: turn == null ? null : TurnId(turn),
      anchor: message == null
          ? null
          : MessageAnchor(message: MessageRef(message), orderKey: message),
    );

/// The prompt of the native message [name].
UserInput _prompt(
  String name, {
  SessionRef ref = _ref,
  String? text,
  String? turn,
  bool automatic = false,
  bool confirmed = true,
  List<AttachmentRef> attachments = const [],
}) => UserInput(
  meta: _meta(
    ref,
    jsonEncode([ref.storageKey, name, 'user', 0]),
    turn: turn,
    message: name,
  ),
  text: text ?? 'text of $name',
  delivery: const OpenValue.known(DeliveryState.delivered),
  confirmed: confirmed,
  automatic: automatic,
  attachments: attachments,
);

Reasoning _thought(String id, {SessionRef ref = _ref, String? turn}) =>
    Reasoning(
      meta: _meta(ref, id, turn: turn),
      text: 'hm',
      complete: true,
    );
AssistantText _text(
  String id,
  String text, {
  SessionRef ref = _ref,
  String? turn,
}) => AssistantText(
  meta: _meta(ref, id, turn: turn),
  text: text,
  complete: true,
);
ToolCall _tool(String id, {String? turn}) => ToolCall(
  meta: _meta(_ref, id, turn: turn),
  kind: const OpenValue.known(ToolKind.read),
  rawName: 'read',
);
Notice _note(String id, NoticeKind kind) =>
    Notice(meta: _meta(_ref, id), kind: OpenValue.known(kind), text: '');
UnknownItem _unknown(String id, {String? message}) => UnknownItem(
  meta: _meta(_ref, id, message: message),
  rawType: 'context',
  raw: CanonicalValue({}),
);
TurnOutcome _end(
  String id, {
  SessionRef ref = _ref,
  String? turn,
  OutcomeKind kind = OutcomeKind.interrupted,
}) => TurnOutcome(
  meta: _meta(ref, id, turn: turn),
  kind: OpenValue.known(kind),
);

/// A turn port that takes conversation cuts as OpenCode ([staging]) or as
/// Codex.
final class _CutPort
    implements SessionTurnActionPort, SessionConversationRevert {
  _CutPort({this.staging = true});
  final bool staging;
  @override
  SessionTurnState state = const SessionTurnState();
  final cuts = <ItemId>[];
  final undos = <ItemId>[];
  final drafts = <String?>[];
  Future<String?> Function()? saved;
  Completer<void>? hold;
  bool refuse = false;
  bool fail = false;

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) => null;

  @override
  Future<SessionTurnResult> stageConversation(
    ItemId boundary, {
    required CommandId id,
  }) async {
    cuts.add(boundary);
    drafts.add(await saved?.call());
    await hold?.future;
    if (fail) throw StateError('lost');
    if (refuse) {
      return const SessionTurnResult(unavailable: SessionTurnUnavailable.busy);
    }
    if (staging) {
      state = SessionTurnState(
        revert: RevertState(
          kind: const OpenValue.known(RevertKind.staged),
          boundary: boundary,
          anchor: MessageAnchor(message: MessageRef('z'), orderKey: 'z'),
        ),
      );
    }
    return const SessionTurnResult(applied: true);
  }

  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async {
    undos.add(boundary);
    return const SessionTurnResult(applied: true);
  }

  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) =>
      redoAll(id: id);
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async {
    state = const SessionTurnState();
    return const SessionTurnResult(applied: true, cleared: true);
  }

  @override
  Future<SessionTurnResult> compact({required CommandId id}) async =>
      const SessionTurnResult();
  @override
  Future<void> refresh() async {}
}

/// A port with no conversation cut, as Claude Code's.
final class _FilesPort implements SessionTurnActionPort {
  final undos = <ItemId>[];
  @override
  SessionTurnState get state => const SessionTurnState(filesOnly: true);
  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) => null;
  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async {
    undos.add(boundary);
    return const SessionTurnResult(applied: true);
  }

  static const _none = SessionTurnResult(
    unavailable: SessionTurnUnavailable.noRevert,
  );
  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async => _none;
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async => _none;
  @override
  Future<SessionTurnResult> compact({required CommandId id}) async => _none;
  @override
  Future<void> refresh() async {}
}

final class _Shell implements SessionShellRunPort {
  @override
  bool get canRun => true;
  @override
  Future<SessionShellRunOutcome> run(String command) async =>
      SessionShellRunOutcome.accepted;
}

void main() {
  group('stoppedPrompt', () {
    UserInput? find(
      List<TimelineItem> items, {
      bool ended = true,
      bool hasMore = false,
      List<PendingInput> pending = const [],
    }) => stoppedPrompt(
      liveState(_ref, items: items, hasMore: hasMore, pending: pending),
      ended: ended,
    );

    test('is the last prompt with nothing but thoughts and notes after', () {
      final prompt = _prompt('m2');
      final before = [
        _prompt('m1'),
        _text('a1', 'an answer'),
        _end('e1', kind: OutcomeKind.succeeded),
      ];
      final after = [
        _unknown('manifest', message: 'm2'),
        _thought('r'),
        _text('blank', ' \n'),
        _note('n1', NoticeKind.system),
        _note('n2', NoticeKind.selectionChanged),
        _note('n3', NoticeKind.interruption),
      ];
      expect(find([...before, prompt, ...after], ended: false)?.id, prompt.id);
      expect(find([...before, prompt, ...after, _end('e2')])?.id, prompt.id);
      // How it ended is not there yet, or it ended by itself.
      expect(find([...before, prompt, ...after]), isNull);
      expect(find([prompt, _end('e', kind: OutcomeKind.succeeded)]), isNull);
      expect(find([prompt, _end('e', kind: OutcomeKind.failed)]), isNull);
      // Already ended at the press, as when a resumed run is stopped.
      expect(find([prompt, _end('e')], ended: false), isNull);
    });

    test('anything that may be an answer, or unknown, disqualifies', () {
      for (final item in <TimelineItem>[
        _text('a', 'so'),
        _tool('t'),
        _unknown('x'),
        _note('n', NoticeKind.compaction),
        _note('n', NoticeKind.continuation),
        _note('n', NoticeKind.workCompletion),
        _prompt('m2', automatic: true),
        _prompt('m2', confirmed: false),
      ]) {
        expect(
          find([_prompt('m1'), item, _end('e')]),
          isNull,
          reason: '${item.runtimeType}',
        );
      }
      expect(find([_prompt('m1', automatic: true), _end('e')]), isNull);
      expect(
        find(
          [_prompt('m1'), _end('e')],
          pending: [pendingRow(_ref, 'm9', 'q')],
        ),
        isNull,
      );
    });

    test('nothing comes back from a turn that holds more (Codex)', () {
      final steer = _prompt('m2', turn: 't2');
      expect(
        find([
          _prompt('m1', turn: 't1'),
          _text('a', 'so', turn: 't1'),
          steer,
          _end('e', turn: 't2'),
        ])?.id,
        steer.id,
      );
      for (final first in <TimelineItem>[
        _prompt('m1', turn: 't2'),
        _text('a', 'so', turn: 't2'),
        _tool('t', turn: 't2'),
      ]) {
        expect(find([first, steer, _end('e', turn: 't2')]), isNull);
        expect(find([first, steer], ended: false), isNull);
      }
      expect(
        find([_thought('r', turn: 't2'), steer, _end('e', turn: 't2')])?.id,
        steer.id,
      );
    });

    test('nothing comes back once steered into a run (OpenCode)', () {
      final steer = _prompt('m2');
      for (final first in <TimelineItem>[
        _prompt('m1'),
        _text('a', 'so'),
        _tool('t'),
      ]) {
        expect(
          find([_end('e0'), first, _thought('r'), steer, _end('e')]),
          null,
        );
      }
      expect(find([_tool('t'), _end('e0'), steer, _end('e')])?.id, steer.id);
      // The end of the run before may be among what is not loaded.
      expect(find([steer, _end('e')])?.id, steer.id);
      expect(find([steer, _end('e')], hasMore: true), isNull);
    });
  });

  late CatalogRig rig;
  late SessionLiveController live;
  late SessionRef ref;
  late LiveHandle handle;
  late FakeOutbox outbox;
  late SessionDraftStore drafts;
  late MemoryAttachmentBlobStore blobs;
  late DateTime now;
  late OutboxStore manifests;
  var free = true;

  Future<void> open({
    SessionTurnActionPort? port,
    String? parent,
    bool stored = true,
  }) async {
    now = DateTime.utc(2026, 12, 23);
    free = true;
    rig = CatalogRig();
    addTearDown(rig.dispose);
    await rig.save('a');
    await rig.sessions.initialize();
    final directory = LiveDirectory();
    outbox = FakeOutbox();
    blobs = MemoryAttachmentBlobStore();
    drafts = SessionDraftStore(
      payloads: OutboxStore(),
      index: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: CatalogSource(profile('a')).row('one', parent: parent),
      directory: directory,
      drafts: stored ? drafts : null,
      attachmentStaging: AttachmentStagingStore(
        payloads: manifests = OutboxStore(),
        blobs: blobs,
      ),
      now: () => now,
    );
    addTearDown(live.dispose);
    ref = live.session;
    final opening = live.start();
    handle = directory.grant(ref, outbox: outbox, turnActions: port)
      ..stopAvailable = true;
    await opening;
    await pumpEventQueue();
    if (port is _CutPort) port.saved = () => drafts.read(ref);
  }

  Future<void> emit(
    List<TimelineItem> items, {
    ExecutionKind kind = ExecutionKind.running,
    bool stale = false,
  }) async {
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        stale: stale,
        state: liveState(
          ref,
          items: items,
          execution: ExecutionState(kind: OpenValue.known(kind)),
        ),
      ),
    );
    await pumpEventQueue();
  }

  bool fieldFree() => free && live.composer.fieldFree;

  /// The stop took effect: the harness settles it and says how it ended.
  Future<void> settle(List<TimelineItem> items) async {
    handle.stopState = const SessionStopState();
    await emit(items, kind: ExecutionKind.idle);
    await pumpEventQueue();
  }

  /// Runs [prompt], stops it and lets the stop take effect.
  Future<void> stop(UserInput prompt, {List<TimelineItem>? ends}) async {
    await emit([prompt]);
    await live.stopCurrentTurn(fieldFree: fieldFree);
    await pumpEventQueue();
    await settle([
      prompt,
      ...ends ?? [_end('e', ref: ref)],
    ]);
  }

  test(
    'a staged cut: saved first, files untouched, Redo takes it back',
    () async {
      final port = _CutPort();
      await open(port: port);
      final prompt = _prompt('m1', ref: ref, text: '🎙️ do it');
      await stop(prompt);
      expect(live.draft.text, 'do it');
      expect(live.draft.dictated, isTrue);
      expect(port.cuts, [prompt.id]);
      expect(port.undos, isEmpty);
      // This device had it before the message went.
      expect(port.drafts, ['do it']);
      expect(handle.stops, hasLength(1));
      expect(outbox.calls, isEmpty);
      expect(live.turn.hasUntouchedRestoredText, isTrue);
      expect(live.givingBack, isFalse);
      expect(live.composer.canSend, isTrue);
      await live.turn.redoAll();
      expect(live.draft.text, isEmpty);
      // Once, whatever is told again.
      await settle([prompt, _end('e', ref: ref)]);
      expect(live.draft.text, isEmpty);
      expect(port.cuts, hasLength(1));
    },
  );

  test('Redo leaves an edited text alone', () async {
    final port = _CutPort();
    await open(port: port);
    await stop(_prompt('m1', ref: ref));
    live.draft.text = 'edited';
    await live.turn.redoAll();
    expect(live.draft.text, 'edited');
  });

  test('a cut for good leaves a draft Undo asks about', () async {
    final port = _CutPort(staging: false);
    await open(port: port);
    await stop(_prompt('m1', ref: ref, turn: 't1'));
    expect(port.cuts, hasLength(1));
    expect(live.draft.text, 'text of m1');
    expect(live.turn.hasUntouchedRestoredText, isFalse);
    var asked = 0;
    await live.turn.stageUndo(
      target: _prompt('m0', ref: ref, turn: 't0'),
      confirm: () async {
        asked++;
        return false;
      },
    );
    expect(asked, 1);
    expect(port.undos, isEmpty);
    expect(live.draft.text, 'text of m1');
  });

  test(
    'two prompts in one turn, or a steer after the press, only stop',
    () async {
      final port = _CutPort(staging: false);
      await open(port: port);
      final first = _prompt('m1', ref: ref, turn: 't1');
      final steer = _prompt('m2', ref: ref, turn: 't1');
      await emit([first, steer]);
      await live.stopCurrentTurn(fieldFree: fieldFree);
      await settle([first, steer, _end('e', ref: ref, turn: 't1')]);
      expect(live.draft.text, isEmpty);
      // It arrives while the stop is on its way.
      final third = _prompt('m3', ref: ref, turn: 't2');
      final late = _prompt('m4', ref: ref, turn: 't2');
      final before = [first, steer, _end('e', ref: ref, turn: 't1')];
      await emit([...before, third]);
      await live.stopCurrentTurn(fieldFree: fieldFree);
      await emit([...before, third, late]);
      await settle([...before, third, late, _end('e2', ref: ref, turn: 't2')]);
      expect(live.draft.text, isEmpty);
      expect(port.cuts, isEmpty);
      expect(handle.stops, hasLength(2));
    },
  );

  test('a steer the harness took and shows nowhere yet spares both', () async {
    for (final (after, cuts) in [(true, 0), (false, 1)]) {
      final port = _CutPort(staging: false);
      await open(port: port);
      OutboxEntry entry(String name, int second) => OutboxEntry(
        session: ref,
        commandId: CommandId('c$name'),
        messageId: name,
        text: name,
        delivery: Delivery.steer,
        state: SubmissionKind.admitted,
        createdAt: now.add(Duration(seconds: second)),
        updatedAt: now,
        source: OutboxSource.current,
      );
      outbox.list.addAll([entry('msg_1', 0), entry('msg_2', after ? 1 : -1)]);
      await live.composer.reload();
      await stop(_prompt('msg_1', ref: ref, turn: 't1'));
      expect(port.cuts, hasLength(cuts));
      expect(live.draft.text, after ? isEmpty : 'msg_1');
    }
  });

  test(
    'a view that fell behind while the text was saved cuts nothing',
    () async {
      final port = _CutPort(staging: false);
      await open(port: port);
      final prompt = _prompt('m1', ref: ref, turn: 't1');
      final items = [prompt, _end('e', ref: ref, turn: 't1')];
      await emit([prompt]);
      await live.stopCurrentTurn(fieldFree: fieldFree);
      await pumpEventQueue();
      // The link drops as soon as the text reaches the field.
      var dropped = false;
      live.draft.addListener(() {
        if (dropped || live.draft.text.isEmpty) return;
        dropped = true;
        unawaited(emit(items, kind: ExecutionKind.idle, stale: true));
      });
      await settle(items);
      await pumpEventQueue();
      expect(dropped, isTrue);
      expect(live.draft.text, 'text of m1');
      expect(port.cuts, isEmpty);
    },
  );

  test(
    'a harness that cannot cut keeps the message; its undo never runs',
    () async {
      final port = _FilesPort();
      await open(port: port);
      await stop(_prompt('m1', ref: ref));
      expect(live.draft.text, 'text of m1');
      expect(port.undos, isEmpty);
      expect(live.turn.hasUntouchedRestoredText, isFalse);
    },
  );

  test('a cut refused, lost or already staged leaves the text', () async {
    for (final set in <void Function(_CutPort)>[
      (port) => port.refuse = true,
      (port) => port.fail = true,
      (port) => port.state = SessionTurnState(
        revert: RevertState(
          kind: const OpenValue.known(RevertKind.staged),
          boundary: const ItemId('other'),
          anchor: MessageAnchor(message: MessageRef('z'), orderKey: 'z'),
        ),
      ),
    ]) {
      final port = _CutPort();
      await open(port: port);
      set(port);
      final staged = port.state.staged;
      await stop(_prompt('m1', ref: ref));
      expect(port.cuts, hasLength(staged ? 0 : 1));
      expect(live.draft.text, 'text of m1');
      expect(live.turn.hasUntouchedRestoredText, isFalse);
      expect(live.givingBack, isFalse);
    }
  });

  test('a message this device could not save is never cut', () async {
    final port = _CutPort();
    await open(port: port);
    final long = 'x' * (SessionDraftStore.maxDraftBytes + 1);
    await stop(_prompt('m1', ref: ref, text: long));
    expect(live.draft.text, long);
    expect(port.cuts, isEmpty);

    final other = _CutPort();
    await open(port: other, stored: false);
    await stop(_prompt('m1', ref: ref));
    expect(live.draft.text, 'text of m1');
    expect(other.cuts, isEmpty);
  });

  test('nothing is sent while the message is on its way back', () async {
    final port = _CutPort()..hold = Completer();
    await open(port: port);
    final told = <bool>[];
    live.addListener(() => told.add(live.givingBack));
    await stop(_prompt('m1', ref: ref));
    expect(live.draft.text, 'text of m1');
    expect(live.givingBack, isTrue);
    expect(told.last, isTrue);
    expect(live.composer.canSend, isFalse);
    expect(await live.composer.send('text of m1'), isFalse);
    port.hold!.complete();
    await pumpEventQueue();
    expect(live.composer.canSend, isTrue);
    expect(told.last, isFalse);
    expect(outbox.calls, isEmpty);
  });

  group('only stops', () {
    Future<void> nothing(
      Future<void> Function(_CutPort port, UserInput prompt) run, {
      String draft = '',
      String? parent,
    }) async {
      final port = _CutPort();
      await open(port: port, parent: parent);
      final prompt = _prompt('m1', ref: ref);
      await run(port, prompt);
      await pumpEventQueue();
      expect(live.draft.text, draft);
      expect(port.cuts, isEmpty);
      expect(handle.stops, hasLength(1));
    }

    test('without a composer, or in a sub-conversation', () async {
      await nothing((_, prompt) async {
        await emit([prompt]);
        await live.stopCurrentTurn();
        await settle([prompt, _end('e', ref: ref)]);
      });
      await nothing((_, prompt) => stop(prompt), parent: 'parent');
    });

    test('when the field is taken at the press, or since', () async {
      await nothing((_, prompt) {
        free = false;
        return stop(prompt).whenComplete(() => free = true);
      });
      await nothing((_, prompt) {
        live.draft.text = 'mine';
        return stop(prompt);
      }, draft: 'mine');
      await nothing((_, prompt) async {
        await emit([prompt]);
        await live.stopCurrentTurn(fieldFree: fieldFree);
        live.draft.text = 'mine';
        await settle([prompt, _end('e', ref: ref)]);
      }, draft: 'mine');
      await nothing((_, prompt) async {
        await emit([prompt]);
        await live.stopCurrentTurn(fieldFree: fieldFree);
        await live.attachments.addLocation(GeoPoint(latitude: 1, longitude: 2));
        await settle([prompt, _end('e', ref: ref)]);
      });
    });

    test(
      'when the stop is refused or not confirmed, even if it ends',
      () async {
        for (final phase in [
          SessionStopPhase.refused,
          SessionStopPhase.unconfirmed,
        ]) {
          await nothing((_, prompt) async {
            handle.stopAction = (_) async => SessionStopState(phase: phase);
            await stop(prompt);
          });
        }
      },
    );

    test('when the turn answered or ended by itself meanwhile', () async {
      await nothing(
        (_, prompt) => stop(
          prompt,
          ends: [
            _text('a', 'so', ref: ref),
            _end('e', ref: ref),
          ],
        ),
      );
      await nothing(
        (_, prompt) => stop(
          prompt,
          ends: [_end('e', ref: ref, kind: OutcomeKind.succeeded)],
        ),
      );
    });

    test('when the last prompt had already ended at the press', () async {
      await nothing((_, prompt) async {
        await emit([prompt, _end('e0', ref: ref)]);
        await live.stopCurrentTurn(fieldFree: fieldFree);
        await settle([prompt, _end('e0', ref: ref), _end('e1', ref: ref)]);
      });
    });

    test('when it takes more than 30 seconds, or another run begins', () async {
      await nothing((_, prompt) async {
        await emit([prompt]);
        await live.stopCurrentTurn(fieldFree: fieldFree);
        now = now.add(const Duration(seconds: 31));
        await settle([prompt, _end('e', ref: ref)]);
      });
      await nothing((_, prompt) async {
        await emit([prompt]);
        await live.stopCurrentTurn(fieldFree: fieldFree);
        await settle([prompt]);
        await emit([prompt]);
        await settle([prompt, _end('e', ref: ref)]);
      });
    });
  });

  test('waits for how the turn ended, and for a current view', () async {
    final port = _CutPort();
    await open(port: port);
    final prompt = _prompt('m1', ref: ref);
    await emit([prompt]);
    await live.stopCurrentTurn(fieldFree: fieldFree);
    // Typed and erased again is still free.
    live.draft.text = 'x';
    live.draft.text = '';
    await settle([prompt]);
    expect(live.draft.text, isEmpty);
    await emit(
      [prompt, _end('e', ref: ref)],
      kind: ExecutionKind.idle,
      stale: true,
    );
    expect(live.draft.text, isEmpty);
    await settle([prompt, _end('e', ref: ref)]);
    expect(live.draft.text, 'text of m1');
    expect(port.cuts, hasLength(1));
  });

  group('attachments', () {
    Future<AttachmentRef> file(
      String id,
      String body, {
      bool put = true,
    }) async {
      final stored = await blobs.putBytes(utf8.encode(body));
      return StagedAttachment(
        id: id,
        kind: AttachmentKind.file,
        name: '$id.txt',
        mimeType: 'text/plain',
        byteSize: stored.byteSize,
        sha256: put ? stored.sha256 : '0' * 64,
      ).toAttachmentRef();
    }

    OutboxEntry sent(
      List<AttachmentRef> attachments, {
      List<MentionRef> mentions = const [],
      String text = 'look',
    }) => OutboxEntry(
      session: ref,
      commandId: const CommandId('c1'),
      messageId: 'msg_1',
      text: text,
      attachments: attachments,
      mentions: mentions,
      delivery: Delivery.steer,
      state: SubmissionKind.delivered,
      createdAt: now,
      updatedAt: now,
      source: OutboxSource.current,
    );

    test('come back as this device sent them, and leave with Redo', () async {
      final port = _CutPort();
      await open(port: port);
      final refs = [
        await file('f1', 'one'),
        StagedAttachment.location(
          id: 'pin',
          location: GeoPoint(latitude: 1, longitude: 2),
        ).toAttachmentRef(),
      ];
      outbox.list.add(
        sent(
          refs,
          text: '🎙️ see @a.dart',
          mentions: [
            MentionRef(
              id: 'a.dart',
              kind: const OpenValue.known(MentionKind.file),
              label: 'a.dart',
              target: 'a.dart',
              start: 8,
              end: 15,
            ),
          ],
        ),
      );
      await live.composer.reload();
      await stop(_prompt('msg_1', ref: ref, text: 'see, expanded'));
      expect(live.draft.text, 'see @a.dart');
      expect([for (final a in live.attachments.items) a.id], ['f1', 'pin']);
      final mention = live.composer.takePendingRestoredMentions()!.single;
      expect(live.draft.text.substring(mention.start!, mention.end), '@a.dart');
      expect(port.cuts, hasLength(1));
      await live.turn.redoAll();
      await pumpEventQueue();
      expect(live.draft.text, isEmpty);
      expect(live.attachments.items, isEmpty);
    });

    test('stay when an earlier turn is undone over an edited text', () async {
      final port = _CutPort();
      await open(port: port);
      outbox.list.add(sent([await file('f1', 'one')], text: 'see it'));
      await live.composer.reload();
      await stop(_prompt('msg_1', ref: ref, text: 'see it'));
      expect(live.attachments.items, hasLength(1));
      live.draft.text = 'see it now';
      await live.turn.stageUndo(
        target: _prompt('m0', ref: ref),
        confirm: () async => true,
      );
      await pumpEventQueue();
      expect(live.draft.text, 'text of m0');
      expect(live.attachments.items, hasLength(1));
    });

    test('that this device could not save leave the message', () async {
      final port = _CutPort();
      await open(port: port);
      final refs = [await file('f1', 'one')];
      outbox.list.add(sent(refs));
      await live.composer.reload();
      manifests.failWrite = true;
      await stop(_prompt('msg_1', ref: ref, text: 'look', attachments: refs));
      expect(live.draft.text, 'look');
      expect(live.attachments.items, hasLength(1));
      expect(port.cuts, isEmpty);
    });

    test('that cannot all come back leave the message', () async {
      final port = _CutPort();
      await open(port: port);
      final refs = [
        await file('f1', 'one'),
        await file('f2', 'two', put: false),
      ];
      outbox.list.add(sent(refs));
      await live.composer.reload();
      await stop(_prompt('msg_1', ref: ref, text: 'look', attachments: refs));
      expect(live.draft.text, 'look');
      expect(live.attachments.items, isEmpty);
      expect(port.cuts, isEmpty);
    });

    test('of another client that cannot be read leave the message', () async {
      final port = _CutPort();
      await open(port: port);
      final remote = AttachmentRef(
        id: 'r',
        mimeType: 'image/png',
        kind: const OpenValue.known(AttachmentKind.image),
        content: OutputRef(id: 'media:r', mimeType: 'image/png'),
      );
      await stop(
        _prompt('msg_1', ref: ref, text: 'look', attachments: [remote]),
      );
      expect(live.draft.text, 'look');
      expect(port.cuts, isEmpty);
      // With no text either, nothing comes back.
      await open(port: port);
      await stop(_prompt('msg_1', ref: ref, text: '', attachments: [remote]));
      expect(live.draft.text, isEmpty);
      expect(port.cuts, isEmpty);
    });
  });

  test('a session left meanwhile keeps the text for later', () async {
    final port = _CutPort()..hold = Completer();
    await open(port: port);
    await stop(_prompt('m1', ref: ref));
    live.dispose();
    port.hold!.complete();
    await pumpEventQueue();
    expect(await drafts.read(ref), 'text of m1');
  });

  group('in the composer', () {
    final field = find.byKey(const ValueKey('live-composer-input'));
    final button = find.byKey(const ValueKey('live-stop'));

    Future<UserInput> show(
      WidgetTester tester, {
      SessionTurnActionPort? port,
      SessionShellRunPort? shell,
    }) async {
      await tester.runAsync(() => open(port: port));
      handle.shellRun = shell;
      final prompt = _prompt('m1', ref: ref);
      await tester.runAsync(() => emit([prompt]));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SessionComposer(
                controller: live.composer,
                text: live.draft,
                maxHeight: 600,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return prompt;
    }

    Future<void> ended(WidgetTester tester, UserInput prompt) async {
      await tester.runAsync(() => settle([prompt, _end('e', ref: ref)]));
      await tester.pumpAndSettle();
    }

    String shown(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;

    testWidgets('Stop brings the prompt back, to send again by hand', (
      tester,
    ) async {
      final port = _CutPort();
      final prompt = await show(tester, port: port);
      await tester.tap(button);
      await tester.pump();
      await ended(tester, prompt);
      expect(shown(tester), 'text of m1');
      expect(port.cuts, hasLength(1));
      expect(outbox.calls, isEmpty);
      // Nothing took the focus, nor opened the keyboard.
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('Escape twice does too, and spares a draft', (tester) async {
      final prompt = await show(tester);
      Future<void> escape() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
      }

      await tester.enterText(field, 'mine');
      await escape();
      expect(handle.stops, hasLength(1));
      await ended(tester, prompt);
      expect(shown(tester), 'mine');
      await tester.enterText(field, '');
      final next = _prompt('m2', ref: ref);
      final before = [prompt, _end('e', ref: ref)];
      await tester.runAsync(() => emit([...before, next]));
      await tester.pump();
      await escape();
      expect(handle.stops, hasLength(2));
      await tester.runAsync(
        () => settle([...before, next, _end('e2', ref: ref)]),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), 'text of m2');
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('in shell mode it only stops', (tester) async {
      final prompt = await show(tester, shell: _Shell());
      await tester.enterText(field, '!');
      await tester.pump();
      expect(find.byKey(const ValueKey('live-composer-shell')), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      await ended(tester, prompt);
      expect(handle.stops, hasLength(1));
      expect(shown(tester), isEmpty);
    });

    testWidgets('a tab left meanwhile finds it in its draft', (tester) async {
      final port = _CutPort();
      final prompt = await show(tester, port: port);
      await tester.tap(button);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await ended(tester, prompt);
      expect(live.draft.text, 'text of m1');
      expect(port.cuts, hasLength(1));
    });
  });
}
