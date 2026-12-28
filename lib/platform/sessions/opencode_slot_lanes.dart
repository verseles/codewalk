import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../../shared/sessions/session_goal.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_side_question.dart';
import '../../shared/sessions/session_terminal.dart';
import '../endpoints/endpoint_transport.dart';
import '../endpoints/opencode_transport.dart';
import '../storage/payload_store.dart';
import 'opencode_attachment_lane.dart';
import 'opencode_command_lane.dart';
import 'opencode_goal_lane.dart';
import 'opencode_shell_lane.dart';
import 'opencode_side_question_lane.dart';
import 'opencode_steer_background.dart';
import 'opencode_terminal_lane.dart';

/// Groups attachment, shell-observation, interactive PTY terminal, and composer
/// `!` shell-run lanes for one `OpenCodeProfileSlot` so the slot stays below
/// the 1,500-line architecture guard (#291).
final class OpenCodeSlotRuntimeLanes {
  factory OpenCodeSlotRuntimeLanes({
    required EndpointProfile profile,
    required EndpointHttpTransport http,
    required HarnessRef harness,
    required String connectedVersion,
    required AttachmentBlobRepository blobs,
    required String? temporaryPath,
    required Map<String, bool?> Function(SessionRef) modelInputModalities,
    required CommandId Function() commandIds,
    required OpenCodeMessageIds messageIds,
    required SessionLiveView Function(SessionRef) view,
    required void Function(SessionRef) publish,
    required Future<void> Function(SessionRef) refreshShells,
    required Future<void> Function(SessionRef) refreshGoal,
    required void Function(SessionRef, String) dropLocalShell,
    required String? Function(String) shellDirectory,
    required bool Function() currentBinding,
    required PayloadStore? payloads,
  }) {
    final socket = createSocket(endpoint: profile.endpoint);
    return OpenCodeSlotRuntimeLanes._(
      // The saved server and its address, without any credentials: the
      // same across reconnections, another for a repointed server (#617).
      scope: (profile.id, profile.endpoint.replace(userInfo: '').toString()),
      http: http,
      webSocket: socket,
      ptySupported: socket != null,
      profileId: profile.id,
      harness: harness,
      connectedVersion: connectedVersion,
      blobs: blobs,
      temporaryPath: temporaryPath,
      modelInputModalities: modelInputModalities,
      commandIds: commandIds,
      messageIds: messageIds,
      view: view,
      publish: publish,
      refreshShells: refreshShells,
      refreshGoal: refreshGoal,
      dropLocalShell: dropLocalShell,
      shellDirectory: shellDirectory,
      currentBinding: currentBinding,
      payloads: payloads,
    );
  }

  OpenCodeSlotRuntimeLanes._({
    required Object scope,
    required EndpointHttpTransport http,
    required EndpointWebSocketTransport? webSocket,
    required bool ptySupported,
    required String profileId,
    required HarnessRef harness,
    required String connectedVersion,
    required AttachmentBlobRepository blobs,
    required String? temporaryPath,
    required Map<String, bool?> Function(SessionRef) modelInputModalities,
    required CommandId Function() commandIds,
    required OpenCodeMessageIds messageIds,
    required SessionLiveView Function(SessionRef) view,
    required void Function(SessionRef) publish,
    required Future<void> Function(SessionRef) refreshShells,
    required Future<void> Function(SessionRef) refreshGoal,
    required void Function(SessionRef, String) dropLocalShell,
    required String? Function(String) shellDirectory,
    required bool Function() currentBinding,
    required PayloadStore? payloads,
  }) : _scope = scope,
       _webSocket = webSocket,
       _messageIds = messageIds,
       _currentBinding = currentBinding,
       attachments = OpenCodeAttachmentLane(
         transport: http,
         harness: harness,
         connectedVersion: connectedVersion,
         blobs: blobs,
         temporaryPath: temporaryPath,
         view: view,
         modelInputModalities: modelInputModalities,
         currentBinding: currentBinding,
       ),
       shells = OpenCodeShellLane(
         client: OpenCodeShellClient(
           http,
           harness: harness,
           connectedVersion: connectedVersion,
         ),
         connectedVersion: connectedVersion,
         commandIds: commandIds,
         view: view,
         publish: publish,
         refreshShells: refreshShells,
         dropLocalShell: dropLocalShell,
         shellDirectory: shellDirectory,
         currentBinding: currentBinding,
       ),
       terminals = OpenCodeTerminalLane(
         profileId: profileId,
         client: OpenCodePtyClient(http, webSocket: webSocket),
         currentBinding: currentBinding,
         ptySupported: ptySupported,
         payloads: payloads,
       ),
       _shellRunClient = OpenCodeSessionShellRunClient(
         http,
         harness: harness,
         connectedVersion: connectedVersion,
       ),
       _commandClient = OpenCodeSessionCommandClient(
         http,
         harness: harness,
         connectedVersion: connectedVersion,
       ),
       _goals = OpenCodeGoalLane(
         client: OpenCodeSessionCommandClient(
           http,
           harness: harness,
           connectedVersion: connectedVersion,
         ),
         view: view,
         refresh: refreshGoal,
         currentBinding: currentBinding,
       ),
       _generateClient = OpenCodeSessionGenerateClient(
         http,
         harness: harness,
         connectedVersion: connectedVersion,
       ),
       _steerBackground =
           (openCodeWorkCapabilities(
                 connectedVersion,
               )[WorkCapabilities.moveToBackground]?.isAvailable ??
               false)
           ? OpenCodeSteerBackground(
               transport: http,
               harness: harness,
               connectedVersion: connectedVersion,
               view: view,
               currentBinding: currentBinding,
             )
           : null;

  final Object _scope;
  final EndpointWebSocketTransport? _webSocket;
  final OpenCodeMessageIds _messageIds;
  final bool Function() _currentBinding;
  final OpenCodeAttachmentLane attachments;
  final OpenCodeShellLane shells;
  final OpenCodeTerminalLane terminals;
  final OpenCodeSessionShellRunClient _shellRunClient;
  final OpenCodeSessionCommandClient _commandClient;
  final OpenCodeGoalLane _goals;
  final OpenCodeSessionGenerateClient _generateClient;
  final OpenCodeSteerBackground? _steerBackground;

  void Function(SessionRef)? get steerAdmitted => _steerBackground?.afterSteer;

  SessionSideQuestionPort sideQuestionPort(
    SessionRef session,
    bool Function() usable,
  ) => OpenCodeSideQuestionPort(
    client: _generateClient,
    session: session,
    usable: usable,
    currentBinding: _currentBinding,
    scope: _scope,
  );

  SessionGoalPort goalPort(SessionRef session, bool Function() usable) =>
      _goals.port(session, usable);

  SessionShellRunPort shellRunPort(
    SessionRef session,
    bool Function() usable,
  ) => OpenCodeSessionShellRunPort(
    client: _shellRunClient,
    session: session,
    usable: usable,
    currentBinding: _currentBinding,
    nextMessageId: _messageIds.mint,
  );

  SessionCommandPort commandPort(
    SessionRef session,
    bool Function() usable,
    String? Function() projectDirectory,
  ) => OpenCodeSessionCommandPort(
    client: _commandClient,
    session: session,
    usable: usable,
    currentBinding: _currentBinding,
    projectDirectory: projectDirectory,
  );

  void close() {
    shells.close();
    terminals.close();
    attachments.dispose();
    _steerBackground?.close();
    _webSocket?.close();
  }

  /// Creates the platform WebSocket transport unless browser mixed-content
  /// reach blocks the endpoint. WebSocket auth uses single-use `?ticket=` so
  /// no static headers are passed (browsers cannot send custom WS headers).
  static EndpointWebSocketTransport? createSocket({required Uri endpoint}) {
    if (endpointBlockedByBrowser(endpoint)) return null;
    return createOpenCodeWebSocketTransport(endpoint);
  }
}
