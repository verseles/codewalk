import 'identity.dart';
import 'values.dart';

/// Whether an automation still runs by itself.
enum AutomationStatus {
  active,
  paused,

  /// It will not run again.
  done,
}

/// How the last run of an automation went.
enum AutomationOutcome {
  ran,
  late,
  skipped,

  /// The server had automations turned off at the time.
  turnedOff,
  failed,
  expired,
}

/// What an automation runs.
enum AutomationKind {
  /// A message to a conversation.
  prompt,

  /// Code that calls tools without a model.
  program,

  /// A shell command.
  command,
}

/// What starts an automation.
sealed class AutomationTrigger {
  const AutomationTrigger();
}

/// Once, at [at] or, when only the server can tell the instant, at what
/// [text] says in the automation's time zone.
final class AutomationAt extends AutomationTrigger {
  const AutomationAt(this.text, {this.at});
  final String text;
  final DateTime? at;
}

/// Every [interval], or as [text] says when it has another form.
final class AutomationEvery extends AutomationTrigger {
  const AutomationEvery(this.text, {this.interval});
  final String text;
  final Duration? interval;
}

/// By a cron [expression] in the automation's time zone.
final class AutomationCron extends AutomationTrigger {
  const AutomationCron(this.expression);
  final String expression;
}

/// When [server] sends [event]; no clock starts it.
final class AutomationOnEvent extends AutomationTrigger {
  const AutomationOnEvent({required this.server, required this.event});
  final String server;
  final String event;
}

/// Of a [type] this version does not know.
final class AutomationOther extends AutomationTrigger {
  const AutomationOther(this.type);
  final String type;
}

/// Work a server starts by itself (#697). Its texts are redacted by the
/// adapter.
final class Automation {
  const Automation({
    required this.id,
    required this.name,
    required this.groupKey,
    required this.directory,
    required this.trigger,
    this.timeZone,
    required this.kind,
    required this.work,
    required this.status,
    this.running = false,
    this.nextRunAt,
    this.runCount = 0,
    this.lastRunAt,
    this.lastOutcome,
    this.lastOutput,
    this.conversation,
    this.canRunNow = false,
    this.runHeld = false,
  });

  final String id;
  final String name;

  /// Equal for the automations of one project, whose folders may differ.
  final String groupKey;

  /// The folder it runs in.
  final String directory;
  final AutomationTrigger trigger;
  final String? timeZone;
  final OpenValue<AutomationKind> kind;

  /// The message, the code or the command.
  final String work;
  final OpenValue<AutomationStatus> status;

  /// Whether a run is in progress, where the server tells.
  final bool running;
  final DateTime? nextRunAt;
  final int runCount;
  final DateTime? lastRunAt;
  final OpenValue<AutomationOutcome>? lastOutcome;
  final String? lastOutput;

  /// The conversation it writes to or, without one, the one that made it.
  final SessionRef? conversation;

  /// Whether the server starts it on request in its present state.
  final bool canRunNow;

  /// Whether a run started on request lasts only while this device stays
  /// connected.
  final bool runHeld;
}
