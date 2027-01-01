import 'claude_json.dart';

/// The reduced answer of the `probe` script. Only `loggedIn`, `authMethod`
/// and `apiProvider` survive from `claude auth status`.
final class ClaudeProbe {
  ClaudeProbe._(
    this.os,
    this.arch,
    this.shell,
    this.claudePath,
    this.version,
    this.auth,
    this.helpers,
    this.killUserProcesses,
    this.linger,
    this.stateRoot,
    this.configRoot,
    this.local,
  );

  factory ClaudeProbe.fromJson(ClaudeJson json) => ClaudeProbe._(
    nonempty(json['os']),
    nonempty(json['arch']),
    _text(json['shell']),
    nonempty(json['claude']),
    nonempty(json['version']),
    ClaudeAuthStatus._(object(json['auth'])),
    Map.unmodifiable({
      for (final entry in object(json['helpers']).entries)
        if (entry.value is bool) entry.key: entry.value! as bool,
    }),
    _bool(json['killUserProcesses']),
    _bool(json['linger']),
    nonempty(json['stateRoot']) ?? '',
    nonempty(json['configRoot']) ?? '',
    json['local'] == true,
  );

  final String? os;
  final String? arch;
  final String? shell;
  final String? claudePath;
  final String? version;
  final ClaudeAuthStatus auth;

  /// Presence of `setsid`, `perl`, `systemd-run`, `tail` and `mkfifo`.
  final Map<String, bool> helpers;
  final bool? killUserProcesses;
  final bool? linger;
  final String stateRoot;

  /// The directory Claude Code keeps transcripts under:
  /// `$CLAUDE_CONFIG_DIR` or `$HOME/.claude`.
  final String configRoot;

  /// Whether this is the computer the app is on, where a run leaves the app's
  /// control group by itself and needs no lingering.
  final bool local;

  bool get hasSetsid => helpers['setsid'] == true;
  bool get hasPerl => helpers['perl'] == true;
  bool get hasSystemdRun => helpers['systemd-run'] == true;
  bool get hasTail => helpers['tail'] == true;
  bool get hasMkfifo => helpers['mkfifo'] == true;

  /// Windows, where no run ends with the app that started it. Only the one of
  /// this computer: its shell is the one the app carries.
  bool get isLocalWindows => local && os?.toLowerCase() == 'windows_nt';

  /// Whether a run can outlive the SSH channel, or the app, on this machine.
  bool get canDetach {
    if (isLocalWindows) return true;
    if (local) return hasSetsid || hasPerl;
    if (killUserProcesses == true) return linger == true && hasSystemdRun;
    if (killUserProcesses == null) {
      return hasSetsid || hasPerl || (linger == true && hasSystemdRun);
    }
    return hasSetsid || hasPerl;
  }
}

final class ClaudeAuthStatus {
  ClaudeAuthStatus._(ClaudeJson json)
    : loggedIn = json['loggedIn'] == true,
      authMethod = nonempty(json['authMethod']),
      apiProvider = nonempty(json['apiProvider']);

  final bool loggedIn;
  final String? authMethod;
  final String? apiProvider;

  ClaudeJson toJson() => {
    'loggedIn': loggedIn,
    'authMethod': ?authMethod,
    'apiProvider': ?apiProvider,
  };
}

String? _text(Object? value) => value is String ? value : null;

bool? _bool(Object? value) => value is bool ? value : null;
