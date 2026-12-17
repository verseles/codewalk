import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../../packages/harness_codex/test/support/real_codex.dart';

/// What the shared scenarios need from a Codex app-server, real or fake.
abstract interface class CodexUnderTest {
  bool get isFake;
  String get project;
  Future<CodexLine> dial();

  /// Drops the newest connection, as a phone losing its link would.
  void dropLastConnection();

  /// A prompt whose command needs the user's approval.
  String escalated(String command);

  /// Seconds between reconnection attempts.
  List<int> get backoff;

  /// The clock the outbox and the fake share.
  DateTime now();

  /// Moves the fake clock; the real one is untouched.
  void advanceTime(Duration by);

  /// Waits [real] on the real server, and only a moment on the fake.
  Future<void> pause(Duration real);

  Future<void> stop();
}

/// The installed Codex process behind the shared interface.
final class LiveCodex implements CodexUnderTest {
  LiveCodex(this._codex);

  final RealCodex _codex;

  @override
  bool get isFake => false;
  @override
  String get project => _codex.project;
  @override
  Future<CodexLine> dial() => _codex.dial();
  @override
  void dropLastConnection() => _codex.lines.last.destroy();
  @override
  String escalated(String command) => RealCodex.escalated(command);
  @override
  List<int> get backoff => const [1, 2, 4, 8, 15, 30];
  @override
  DateTime now() => DateTime.now();
  @override
  void advanceTime(Duration by) {}
  @override
  Future<void> pause(Duration real) => Future<void>.delayed(real);
  @override
  Future<void> stop() => _codex.stop();
}

/// Endpoint profile, reused by tests of the ports.
EndpointProfile codexProfileWith(String id, {String? endpoint}) =>
    EndpointProfile(
      id: id,
      label: 'Desk',
      endpoint: Uri.parse(endpoint ?? 'ssh://desk:22/'),
      harnessKind: 'codex',
    );
