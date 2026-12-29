import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../hosts/hosts_controller.dart';

/// Looks for the agents of one computer (#766). It starts no service and saves
/// nothing; an answer that comes after [cancel] or a newer search is dropped.
class AgentSearch extends ChangeNotifier {
  AgentSearch(this._hosts, {this.timeout = const Duration(seconds: 45)});

  final HostsController _hosts;
  final Duration timeout;

  Uri? _endpoint;
  String? _secret;
  int _generation = 0;
  bool _disposed = false;
  final Map<String, EndpointProbeTask> _tasks = {};
  final Map<String, EndpointAssessment?> _found = {};
  List<HarnessOption> _options = const [];

  Uri? get endpoint => _endpoint;
  String? get secret => _secret;
  bool get local => _endpoint == EndpointProfile.localEndpoint;

  /// What keeps every agent out of reach, such as a refused sign-in.
  EndpointAssessment? get refusal => _refusal;
  EndpointAssessment? _refusal;

  /// The first look at all of them is under way.
  bool get searching => _searching;
  bool _searching = false;

  /// The agents looked for. They keep their places while answers arrive, so
  /// none moves under a finger; those ready come first at the end.
  List<HarnessOption> get options => _options;

  /// What was found of [kind]; null while it is being looked for.
  EndpointAssessment? found(String kind) => _found[kind];

  int get readyCount =>
      _found.values.where((found) => found?.canUse ?? false).length;

  /// The answers that speak of the connection, not of one agent.
  static const _connection = {
    EndpointStatus.unreachable,
    EndpointStatus.authenticationRequired,
    EndpointStatus.credentialUnusable,
    EndpointStatus.identityUnconfirmed,
    EndpointStatus.identityChanged,
    EndpointStatus.sshUnsupported,
  };

  Future<void> start(
    Uri endpoint,
    String secret,
    Iterable<HarnessOption> options,
  ) async {
    _drop();
    final generation = _generation;
    _endpoint = endpoint;
    _secret = secret;
    _options = List.of(options);
    _refusal = null;
    _found
      ..clear()
      ..addEntries([for (final o in _options) MapEntry(o.kind, null)]);
    _searching = true;
    _notify();
    var rest = _options;
    if (!local && rest.isNotEmpty) {
      // One sign-in tells whether the others are worth trying, and asks the
      // identity of the server only once.
      final first = await _look(rest.first.kind, quiet: true);
      if (generation != _generation) return;
      if (first != null && _connection.contains(first.status)) {
        _refusal = first;
        _searching = false;
        _notify();
        return;
      }
      _notify();
      rest = rest.sublist(1);
    }
    await Future.wait([for (final option in rest) _look(option.kind)]);
    if (generation != _generation) return;
    _options = [
      for (final ready in [true, false])
        for (final option in _options)
          if ((_found[option.kind]?.canUse ?? false) == ready) option,
    ];
    _searching = false;
    _notify();
  }

  /// Looks again for one agent, as after a sign-in in a terminal.
  Future<void> again(String kind) async {
    if (_searching || _endpoint == null || !_found.containsKey(kind)) return;
    _found[kind] = null;
    _notify();
    await _look(kind);
  }

  /// Takes what a connection check found of [kind], which knows more.
  void put(String kind, EndpointAssessment assessment) {
    if (!_found.containsKey(kind)) return;
    _found[kind] = assessment;
    _notify();
  }

  Future<EndpointAssessment?> _look(String kind, {bool quiet = false}) async {
    final generation = _generation;
    EndpointAssessment answer;
    EndpointProbeTask? task;
    try {
      final started = task = _hosts.look(
        _endpoint!,
        _secret!,
        harnessKind: kind,
      );
      _tasks.remove(kind)?.cancel();
      _tasks[kind] = started;
      answer = await started.result.timeout(
        timeout,
        onTimeout: () {
          started.cancel();
          return const EndpointAssessment(EndpointStatus.unreachable);
        },
      );
    } on Object {
      answer = const EndpointAssessment(EndpointStatus.unreachable);
    }
    if (generation != _generation ||
        (task != null && !identical(_tasks[kind], task))) {
      return null;
    }
    _tasks.remove(kind);
    _found[kind] = answer;
    if (!quiet) _notify();
    return answer;
  }

  void _drop() {
    _generation++;
    for (final task in _tasks.values) {
      task.cancel();
    }
    _tasks.clear();
  }

  /// Stops looking. What was already found stays; the rest can be asked again.
  void cancel() {
    _drop();
    _searching = false;
    for (final kind in _found.keys.toList()) {
      _found[kind] ??= const EndpointAssessment(EndpointStatus.cancelled);
    }
    _notify();
  }

  /// Forgets everything, the sign-in too.
  void clear() {
    _drop();
    _searching = false;
    _endpoint = null;
    _secret = null;
    _refusal = null;
    _options = const [];
    _found.clear();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _drop();
    _secret = null;
    super.dispose();
  }
}
