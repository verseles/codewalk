import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/l10n/l10n_bridge.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_title.dart';
import '../endpoints/connect_options.dart';
import '../endpoints/ssh_harness.dart';
import 'antigravity/antigravity_entry.dart';
import 'claude/claude_entry.dart';
import 'codex/codex_entry.dart';
import 'omp/omp_entry.dart';
import 'session_action_source_connected.dart' as platform;

SessionActionSource createSessionActionSource(
  EndpointProfile profile,
  EndpointCredential credential,
  EndpointProber prober, {
  void Function(SessionRef session)? onDeleted,
  SessionCreationPort? creation,
  L10nBridge? localizations,
}) {
  final source = profile.isLocal && !isLocalHarnessAllowed(profile.harnessKind)
      ? _NoSshActions(profile)
      : runsOnHost(profile)
      ? switch (sshHarnessOf(profile.harnessKind)) {
              SshHarness.claude => claudeActionSource(
                profile,
                credential,
                onDeleted: onDeleted,
                localizations: localizations,
              ),
              SshHarness.antigravity => antigravityActionSource(
                profile,
                credential,
                onDeleted: onDeleted,
                localizations: localizations,
              ),
              SshHarness.omp => ompActionSource(
                profile,
                credential,
                onDeleted: onDeleted,
                localizations: localizations,
              ),
              SshHarness.codex => codexActionSource(
                profile,
                credential,
                onDeleted: onDeleted,
              ),
              null => null,
            } ??
            _NoSshActions(profile)
      : platform.createSessionActionSource(
          profile,
          credential,
          prober,
          onDeleted: onDeleted,
        );
  return creation == null ? source : _CreationActions(source, creation);
}

final class _CreationActions implements SessionActionSource {
  _CreationActions(this._source, this._creation);
  final SessionActionSource _source;
  final SessionCreationPort _creation;
  bool _closed = false;

  @override
  HarnessRef get harness => _source.harness;

  @override
  Map<String, Capability> get actionCapabilities => _source.actionCapabilities;

  @override
  Future<SessionActionSupport> support() async => SessionActionSupport(
    (await _source.support()).reason,
    createReason: await _creation.createReason(),
  );

  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) => _closed
      ? Future.value(
          const SessionCreateResult(SessionActionOutcome.unavailable),
        )
      : _creation.create(
          directory: directory,
          title: title,
          initialSelection: initialSelection,
        );

  @override
  SessionViewState viewState(SessionSummary row) => _source.viewState(row);
  @override
  Future<int?> childCount(SessionSummary row) => _source.childCount(row);
  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) =>
      _source.rename(row, title);
  @override
  Future<SessionActionOutcome> delete(SessionSummary row) =>
      _source.delete(row);
  @override
  Future<SessionCreateResult> fork(SessionSummary row, {ItemId? before}) =>
      _source.fork(row, before: before);
  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) =>
      _source.markViewed(row);
  @override
  SessionTitleSource? get titleSource => _source.titleSource;

  @override
  SessionMoveSource? get moveSource => _source.moveSource;
  @override
  void close() {
    _closed = true;
    _source.close();
  }
}

/// Where SSH cannot be opened, a server of that kind offers nothing.
final class _NoSshActions implements SessionActionSource {
  _NoSshActions(EndpointProfile profile)
    : harness = HarnessRef(HostId(profile.id), HarnessInstanceId(profile.id));

  static const _none = SessionActionOutcome.unavailable;

  @override
  final HarnessRef harness;
  @override
  Map<String, Capability> get actionCapabilities => const {};
  @override
  Future<SessionActionSupport> support() async =>
      const SessionActionSupport(SessionActionReason.unsupportedPlatform);
  @override
  SessionViewState viewState(SessionSummary row) => SessionViewState.unknown;
  @override
  Future<int?> childCount(SessionSummary row) async => null;
  @override
  Future<SessionCreateResult> create({
    required String directory,
    String? title,
    Selection? initialSelection,
  }) async => const SessionCreateResult(_none);
  @override
  Future<SessionActionOutcome> rename(SessionSummary row, String title) async =>
      _none;
  @override
  Future<SessionActionOutcome> delete(SessionSummary row) async => _none;
  @override
  Future<SessionCreateResult> fork(
    SessionSummary row, {
    ItemId? before,
  }) async => const SessionCreateResult(_none);
  @override
  Future<SessionActionOutcome> markViewed(SessionSummary row) async => _none;
  @override
  SessionTitleSource? get titleSource => null;

  @override
  SessionMoveSource? get moveSource => null;
  @override
  void close() {}
}
