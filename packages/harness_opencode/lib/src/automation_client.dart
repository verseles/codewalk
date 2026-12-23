import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'error_projection.dart' show openCodeZonedInstant;
import 'goal_projection.dart' show openCodeInstant;
import 'json_reads.dart';
import 'json_writes.dart';
import 'manage_capabilities.dart';
import 'saved_permission_client.dart' show openCodeSharedProjectId;
import 'session_reader.dart';

/// What the automations of one project share. Unrelated folders without a
/// repository have the same project id, so each is a group of its own.
String openCodeAutomationGroup(String? projectId, String directory) =>
    projectId == null || projectId == openCodeSharedProjectId
    ? 'folder $directory'
    : 'project $projectId';

/// The automations of a server (`experimental/automation`, #697), of every
/// project whose configuration does not turn them off. The transport is
/// borrowed; it must let a request wait as long as [runDeadline].
final class OpenCodeAutomationClient {
  OpenCodeAutomationClient(
    this.transport, {
    required this.harness,
    required this.connectedVersion,
    this.deadline = const Duration(seconds: 20),
    this.runDeadline = const Duration(hours: 6),
    this.maxBodyBytes = 8 * 1024 * 1024,
    this.maxEntries = 1000,
  });

  final EndpointHttpTransport transport;
  final HarnessRef harness;
  final String connectedVersion;
  final Duration deadline;

  /// How long a requested run may hold its answer. A program answers when it
  /// ends, and the server stops it when the request goes away, so a short
  /// deadline would end it halfway.
  final Duration runDeadline;
  final int maxBodyBytes;
  final int maxEntries;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  late final _writes = OpenCodeJsonWrites(transport);
  bool _disposed = false;

  static const _root = ['api', 'experimental', 'automation'];

  void _checkOpen() {
    if (_disposed || transport.isClosed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  /// Every automation of the server, oldest first. The server leaves out, in
  /// silence, the projects that turn them off, so an empty list is asked once
  /// more for [directory] alone, which then fails with the status 403.
  Future<List<Automation>> list({required String directory}) async {
    final all = await _list(const {});
    return all.isEmpty ? _list({'directory': directory}) : all;
  }

  Future<List<Automation>> _list(Map<String, String> query) async {
    _checkOpen();
    return _reads.read(
      Uri(
        pathSegments: _root,
        queryParameters: query.isEmpty ? null : query,
      ).toString(),
      (value) {
        final rows = value is Map ? value['data'] : null;
        if (rows is! List || rows.length > maxEntries) {
          throw const FormatException('Malformed automation list.');
        }
        return [for (final row in rows) _project(row)];
      },
      null,
    );
  }

  Future<OpenCodeWriteAnswer> pause(String id) => _post(id, 'pause');

  Future<OpenCodeWriteAnswer> resume(String id) => _post(id, 'resume');

  /// Starts one run now. An accepted answer only says that the server took
  /// the request: the run may have been skipped or have paused the automation.
  Future<OpenCodeWriteAnswer> run(String id) =>
      _post(id, 'run', deadline: runDeadline);

  /// Deletes one, which also stops a run its schedule started.
  Future<OpenCodeWriteAnswer> remove(String id) => _writes.send(
    method: 'DELETE',
    path: [..._root, id],
    expected: 204,
    deadline: deadline,
  );

  Future<OpenCodeWriteAnswer> _post(
    String id,
    String action, {
    Duration? deadline,
  }) async {
    final answer = await _writes.send(
      method: 'POST',
      path: [..._root, id, action],
      expected: 200,
      deadline: deadline ?? this.deadline,
    );
    return switch (answer) {
      OpenCodeWriteAnswer(
        state: OpenCodeWriteState.accepted,
        json: {'data': {'id': final Object? answered}},
      )
          when answered == id =>
        answer,
      OpenCodeWriteAnswer(state: OpenCodeWriteState.accepted, :final status) =>
        OpenCodeWriteAnswer(OpenCodeWriteState.uncertain, status: status),
      _ => answer,
    };
  }

  /// Only the id is required: the routes are experimental, and what one row
  /// lacks must not hide the others. Neither the arguments nor the state of a
  /// program leave this method.
  Automation _project(Object? value) {
    if (value is! Map<String, Object?>) throw _malformed;
    final id = value['id'];
    if (id is! String || id.isEmpty) throw _malformed;
    final directory = _string(value['directory']) ?? '';
    final project = _string(value['projectID']);
    final trigger = _trigger(value['trigger']);
    final status = _open(value['status'], const {
      'active': AutomationStatus.active,
      'paused': AutomationStatus.paused,
      'done': AutomationStatus.done,
    });
    final action = switch (value['action']) {
      final Map<String, Object?> action => action,
      _ => const <String, Object?>{},
    };
    final type = action['type'];
    final kind = _open(type, const {
      'prompt': AutomationKind.prompt,
      'code': AutomationKind.program,
      'shell': AutomationKind.command,
    });
    final work = _string(switch (type) {
      'prompt' => action['prompt'],
      'code' => action['code'],
      'shell' => action['command'],
      _ => null,
    });
    final running = value['running'] == true;
    final runs = value['runCount'];
    var output = _string(value['lastOutput']);
    String? delivered;
    // A handed off message is told by a line of its own before the output.
    if (output != null && type != 'shell') {
      if (_delivery.firstMatch(output) case final line?) {
        delivered = line[1];
        output = output.substring(line.end);
      }
    }
    final to = action['to'];
    final conversation =
        delivered ??
        _session(to is Map ? to['session'] : null) ??
        _session(value['sessionID']);
    return Automation(
      id: id,
      name: redactApprovalText(_string(value['name']) ?? ''),
      groupKey: openCodeAutomationGroup(project, directory),
      directory: directory,
      trigger: trigger,
      timeZone: _string(value['tz']),
      kind: kind,
      work: redactApprovalText(work ?? ''),
      status: status,
      running: running,
      nextRunAt: openCodeInstant(value['nextDueAt']),
      runCount: runs is int ? runs : 0,
      lastRunAt: openCodeInstant(value['lastRunAt']),
      lastOutcome: value['lastOutcome'] == null
          ? null
          : _open(value['lastOutcome'], const {
              'fired': AutomationOutcome.ran,
              'late': AutomationOutcome.late,
              'skipped': AutomationOutcome.skipped,
              'disabled': AutomationOutcome.turnedOff,
              'failed': AutomationOutcome.failed,
              'expired': AutomationOutcome.expired,
            }),
      lastOutput: output == null || output.trim().isEmpty
          ? null
          : redactCredentialText(output),
      conversation: conversation == null
          ? null
          : SessionRef(harness.host, harness.harness, conversation),
      canRunNow:
          !running &&
          status.known == AutomationStatus.active &&
          trigger is! AutomationOnEvent &&
          trigger is! AutomationOther &&
          openCodeRunsAutomationsNow(connectedVersion),
      runHeld: type == 'code',
    );
  }

  static const _malformed = FormatException('Malformed automation.');
  static final _delivery = RegExp(
    r'^(?:Prompted|Started subagent) (ses_\S+)[ \t]*(?:\r?\n|$)',
  );

  static String? _string(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  static String? _session(Object? value) =>
      value is String && value.startsWith('ses_') ? value : null;

  static OpenValue<E> _open<E extends Enum>(
    Object? value,
    Map<String, E> known,
  ) => switch (known[value]) {
    final known? => OpenValue.known(known),
    null => OpenValue.unknown(_string(value) ?? '?'),
  };

  static AutomationTrigger _trigger(Object? value) {
    if (value is! Map) return const AutomationOther('?');
    return switch (value) {
      {'type': 'at', 'at': final String at} => AutomationAt(
        at,
        at: openCodeZonedInstant(at),
      ),
      {'type': 'every', 'every': final String every} => AutomationEvery(
        every,
        interval: _interval(every),
      ),
      {'type': 'cron', 'cron': final String cron} => AutomationCron(cron),
      {
        'type': 'event',
        'server': final String server,
        'event': final String event,
      } =>
        AutomationOnEvent(
          server: redactApprovalText(server),
          event: redactApprovalText(event),
        ),
      _ => AutomationOther(_string(value['type']) ?? '?'),
    };
  }

  static final _amount = RegExp(
    r'^\s*(\d{1,9})\s*(second|minute|hour|day|week)s?\s*$',
  );

  static Duration? _interval(String text) {
    final match = _amount.firstMatch(text);
    if (match == null) return null;
    final count = int.parse(match[1]!);
    return switch (match[2]) {
      'second' => Duration(seconds: count),
      'minute' => Duration(minutes: count),
      'hour' => Duration(hours: count),
      'day' => Duration(days: count),
      _ => Duration(days: 7 * count),
    };
  }
}
