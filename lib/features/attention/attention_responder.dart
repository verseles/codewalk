import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../platform/notifications/attention_answer_store.dart';
import '../../shared/attention/attention.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_permission_reply.dart';
import '../hosts/hosts_controller.dart';
import 'attention_actions.dart';
import 'attention_detail.dart';

/// How a button of a notification ended (#691).
enum AttentionAnswer {
  /// The server took it.
  sent,

  /// Nothing was sent: the request no longer waits.
  settled,

  /// Nothing was sent: it asks something else than what was shown.
  changed,

  /// Nothing was sent.
  failed,

  /// It was sent once and its answer was lost.
  unconfirmed,

  /// The same press, delivered again.
  repeated,
}

/// Sends what a notification's button says, once, after the request was read
/// again through a lease of its own. It never retries.
final class AttentionResponder {
  AttentionResponder({
    required this.hosts,
    required this.directory,
    required this.spent,
    required this.locked,
    required this.commandIds,
    this.hostsWait = const Duration(seconds: 10),
    this.liveWait = const Duration(seconds: 20),
    this.askWait = const Duration(seconds: 2),
  });

  final HostsController hosts;
  final SessionLiveDirectory directory;
  final AttentionAnswerStore spent;
  final Future<bool> Function() locked;
  final CommandId Function() commandIds;

  /// How long the saved servers and the live state are waited for.
  final Duration hostsWait;
  final Duration liveWait;

  /// How long a request missing from the live state may still be asked again.
  final Duration askWait;

  /// A system call that never answers counts as [otherwise].
  Future<T> _bounded<T>(Future<T> call, T otherwise) =>
      call.timeout(hostsWait, onTimeout: () => otherwise);

  Future<AttentionAnswer> respond(AttentionResponse response) async {
    final ask = response.ask;
    final action = response.action;
    if (ask == null || action == null) return AttentionAnswer.failed;
    // Spent first: whatever happens next, this press sends at most once.
    switch (await _bounded(spent.spend(ask.nonce), null)) {
      case false:
        return AttentionAnswer.repeated;
      case null:
        return AttentionAnswer.failed;
      case true:
    }
    final refuses = action == AttentionActionKind.refuse.name;
    if (!refuses && await _bounded(locked(), true)) {
      return AttentionAnswer.failed;
    }
    final access = await _access(ask.asker.host.value);
    if (access == null) return AttentionAnswer.failed;
    final (profile, credential) = access;
    SessionLiveHandle? handle;
    var gaveUp = false;
    try {
      final opening = directory.open(
        profile: profile,
        credential: credential,
        session: ask.asker,
        watching: false,
      );
      // One that opens too late is let go.
      unawaited(
        opening.then<void>((late) {
          if (gaveUp) late.close();
        }, onError: (_) {}),
      );
      handle = await opening.timeout(
        liveWait,
        onTimeout: () {
          gaveUp = true;
          throw TimeoutException(null, liveWait);
        },
      );
      await _live(handle, ask.request);
      // It may have been locked during the waits.
      if (!refuses && await _bounded(locked(), true)) {
        return AttentionAnswer.failed;
      }
      final view = handle.current;
      final state = view.state;
      if (!_isLive(view) || state == null) return AttentionAnswer.failed;
      return await _answer(handle, state, response, ask, refuses);
    } on Object {
      return AttentionAnswer.failed;
    } finally {
      handle?.close();
    }
  }

  static bool _isLive(SessionLiveView view) =>
      view.phase == SessionLivePhase.live && !view.stale && view.state != null;

  /// Waits until [handle]'s session is current and has [request], or stayed
  /// without it for [askWait]: some harnesses ask again only after that.
  Future<void> _live(SessionLiveHandle handle, String request) async {
    final ready = Completer<void>();
    void done() {
      if (!ready.isCompleted) ready.complete();
    }

    Timer? without;
    final updates = handle.updates.listen((view) {
      if (!_isLive(view)) {
        // A new connection may ask again later than the old one.
        without?.cancel();
        without = null;
        return;
      }
      if (view.state!.interactions.any((r) => r.id.value == request)) {
        done();
      } else {
        without ??= Timer(askWait, done);
      }
    });
    try {
      await ready.future.timeout(liveWait);
    } finally {
      without?.cancel();
      unawaited(updates.cancel());
    }
  }

  Future<(EndpointProfile, EndpointCredential)?> _access(String id) async {
    (EndpointProfile, EndpointCredential)? read() {
      if (hosts.loading || hosts.pendingBindingChange == id) return null;
      final profile = hosts.profiles.where((p) => p.id == id).firstOrNull;
      final credential = profile == null ? null : hosts.credentialFor(profile);
      return credential == null ? null : (profile!, credential);
    }

    if (read() case final now?) return now;
    final ready = Completer<void>();
    void changed() {
      if (read() != null && !ready.isCompleted) ready.complete();
    }

    hosts.addListener(changed);
    try {
      await ready.future.timeout(hostsWait, onTimeout: () {});
      return read();
    } finally {
      hosts.removeListener(changed);
    }
  }

  Future<AttentionAnswer> _answer(
    SessionLiveHandle handle,
    SessionState state,
    AttentionResponse response,
    AttentionAskRef ask,
    bool refuses,
  ) async {
    final waiting = [
      for (final request in state.interactions)
        if (request.owner case SessionOwner(
          :final session,
        ) when session == ask.asker)
          request,
    ];
    final request = waiting
        .where((request) => request.id.value == ask.request)
        .firstOrNull;
    if (request == null) {
      // A restarted harness may name the same request anew.
      return waiting.isEmpty
          ? AttentionAnswer.settled
          : AttentionAnswer.changed;
    }
    // A refusal allows nothing, so it needs no second look.
    if (!refuses && attentionDigest(request) != ask.digest) {
      return AttentionAnswer.changed;
    }
    final phase = handle.replyState(request.id).phase;
    if (phase == SessionPermissionReplyPhase.requesting ||
        phase == SessionPermissionReplyPhase.requested) {
      return AttentionAnswer.settled;
    }
    // Answered in the app with its result lost: never sent again.
    if (phase == SessionPermissionReplyPhase.unconfirmed) {
      return AttentionAnswer.unconfirmed;
    }
    final reply = attentionReply(request, response);
    try {
      switch (reply) {
        case ApprovalResponse() when handle.canReply(request):
          await handle
              .reply(request: request, response: reply, id: commandIds())
              .timeout(liveWait);
        case FormResponse() when handle.canReplyForm(request):
          await handle
              .replyForm(request: request, response: reply, id: commandIds())
              .timeout(liveWait);
        default:
          return AttentionAnswer.failed;
      }
    } on Object {
      // It may have left.
      return AttentionAnswer.unconfirmed;
    }
    final waits =
        handle.current.state?.interactions.any((r) => r.id == request.id) ??
        true;
    return switch (handle.replyState(request.id).phase) {
      SessionPermissionReplyPhase.requested => AttentionAnswer.sent,
      SessionPermissionReplyPhase.idle => AttentionAnswer.settled,
      // Refused because somebody else answered first.
      SessionPermissionReplyPhase.refused
          when !waits || handle.replyState(request.id).answeredElsewhere =>
        AttentionAnswer.settled,
      SessionPermissionReplyPhase.refused => AttentionAnswer.failed,
      // Its record leaves with the request, once that settled.
      SessionPermissionReplyPhase.ready =>
        waits ? AttentionAnswer.unconfirmed : AttentionAnswer.sent,
      SessionPermissionReplyPhase.requesting ||
      SessionPermissionReplyPhase.unconfirmed => AttentionAnswer.unconfirmed,
    };
  }
}
