import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';

/// Shown for a harness this build has no option for.
const unknownHarnessName = 'the harness';

enum _ProbeMode { add, saved, localSetup }

class HostsController extends ChangeNotifier {
  HostsController({
    required this.repository,
    required this.prober,
    this.verificationProber,
    this.setupProber,
    String Function()? createId,
    DateTime Function()? now,
    DiagnosticsController? diagnostics,
    this.harnesses,
    this.localHarnesses,
    this.installer,
    this.openLocal,
  }) : _createId = createId ?? _id,
       _now = now ?? DateTime.now,
       _diagnostics = diagnostics;
  final DiagnosticsController? _diagnostics;
  final EndpointProfileRepository repository;
  final EndpointProber prober;

  /// Optional fresh-dial prober for manual Add/Edit/Renew verification so a
  /// warm pooled connection never hides a rejected password or changed key.
  final EndpointProber? verificationProber;

  /// Refreshes the local login environment without starting the service.
  final EndpointProber? setupProber;

  /// Finds which harnesses are installed on this computer; null where none can
  /// run on it.
  final Future<Set<String>> Function()? localHarnesses;

  /// Installs harnesses on this computer; null where this build cannot.
  final HarnessInstaller? installer;

  /// Optional hook that starts a local harness's background service when the
  /// user explicitly opens the server (never during restore or health checks).
  final Future<EndpointAssessment?> Function(EndpointProfile profile)?
  openLocal;

  Future<EndpointAssessment?> prepareOpen(EndpointProfile profile) async {
    if (_disposed || !profile.isLocal) return null;
    final open = openLocal;
    if (open == null) return null;
    try {
      final found = await open(profile);
      if (found != null && !_disposed && isCurrentProfile(profile)) {
        _assessments[profile.id] = found;
        _notify();
      }
      return found;
    } on Object {
      return null;
    }
  }

  /// The harnesses the add flow offers. Without it new profiles are saved
  /// without a harness kind.
  final HarnessOptions? harnesses;

  /// The product name of the harness [kind] names, or [unknownHarnessName]
  /// when this build has no option for it.
  String harnessDisplayName(String? kind) =>
      harnesses?.resolve(kind)?.displayName ?? unknownHarnessName;

  /// The product name of the harness a saved [profile] speaks, minding that
  /// an SSH profile without a kind is not the default harness's.
  String harnessDisplayNameOf(EndpointProfile profile) =>
      harnesses?.resolveProfile(profile)?.displayName ?? unknownHarnessName;
  final String Function() _createId;
  List<EndpointProfile> _profiles = const [];
  List<EndpointProfile> get profiles => _profiles;
  final Map<String, EndpointAssessment> _assessments = {};
  Map<String, EndpointAssessment> get assessments =>
      Map.unmodifiable(_assessments);
  final DateTime Function() _now;
  Timer? _retryTimer;
  bool loading = false;
  bool storageError = false;

  /// The saved servers were read at least once, so [profiles] is the list
  /// and not the empty one before the first read.
  bool get loaded => _loaded;

  /// [profiles] is every saved server, so one that is not there was removed.
  /// Without it, some could not be read and may come back.
  bool get complete => _loaded && !loading && !storageError && !_partial;
  bool _partial = false;
  bool _loaded = false;
  bool _disposed = false;
  int _generation = 0;
  EndpointProbeTask? _task;
  Uri? _verifiedEndpoint;
  String? _verifiedSecret;
  EndpointAssessment? _verifiedAssessment;
  int _catalogRevision = 0;
  int get catalogRevision => _catalogRevision;
  String? _pendingBindingChange;
  String? get pendingBindingChange => _pendingBindingChange;
  bool get savingProfile => _adding;
  bool isCurrentProfile(EndpointProfile profile) =>
      _profiles.any((saved) => saved.sameBinding(profile));
  final Map<String, EndpointCredential> _credentials = {};
  final Set<String> _credentialErrors = {};
  bool credentialUnreadable(EndpointProfile profile) =>
      isCurrentProfile(profile) && _credentialErrors.contains(profile.id);

  EndpointCredential? credentialFor(EndpointProfile profile) =>
      isCurrentProfile(profile) ? _credentials[profile.id] : null;

  /// Shares a current background observation without touching the manual
  /// probe, its busy state or the verification used to save a credential.
  void observeAssessment(
    EndpointProfile profile,
    EndpointCredential credential,
    EndpointAssessment assessment,
  ) {
    if (_disposed ||
        loading ||
        storageError ||
        !_loaded ||
        assessment.status == EndpointStatus.cancelled ||
        !credential.matches(_credentials[profile.id]) ||
        !isCurrentProfile(profile) ||
        identical(_assessments[profile.id], assessment)) {
      return;
    }
    _assessments[profile.id] = assessment;
    _notify();
  }

  bool _adding = false;
  String? _checkingProfileId;
  EndpointProfile? _pendingCreation;
  String? _pendingCreationSecret;

  static String _id() {
    final random = Random.secure();
    return 'profile_${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool get _isPartial => switch (repository) {
    final PartialProfileRepository some => some.partial,
    _ => false,
  };

  /// Whether the server [id] is saved, read again without touching
  /// [profiles]: another tab may have added it (#788). Null when unknown.
  Future<bool?> isSaved(String id) async {
    try {
      final saved = await repository.load();
      if (saved.any((profile) => profile.id == id)) return true;
      return _isPartial ? null : false;
    } on Object {
      return null;
    }
  }

  Future<void> load() async {
    if (_disposed || loading || _adding) return;
    loading = true;
    final revision = ++_catalogRevision;
    storageError = false;
    _notify();
    try {
      final loaded = await repository.load();
      if (_disposed || revision != _catalogRevision) return;
      _partial = _isPartial;
      final previous = {for (final profile in _profiles) profile.id: profile};
      final next = {for (final profile in loaded) profile.id: profile};
      _assessments.removeWhere((id, _) {
        final old = previous[id];
        final current = next[id];
        return old == null || current == null || !old.sameBinding(current);
      });
      _profiles = loaded;
      _loaded = true;
      _credentials.clear();
      _credentialErrors.clear();
      _notify();
      final credentials = <String, EndpointCredential>{};
      final errors = <String>{};
      for (final profile in loaded) {
        try {
          final credential = await repository.readCredential(profile);
          if (credential != null) credentials[profile.id] = credential;
        } on Object {
          errors.add(profile.id);
        }
        if (_disposed || revision != _catalogRevision) return;
      }
      if (!_disposed && revision == _catalogRevision) {
        _profiles = loaded;
        _credentials
          ..clear()
          ..addAll(credentials);
        _credentialErrors
          ..clear()
          ..addAll(errors);
        _diagnostics?.record(
          DiagnosticOperation.hostCatalogLoad,
          errors.isEmpty
              ? DiagnosticOutcome.success
              : DiagnosticOutcome.failure,
        );
      }
    } on Object {
      if (!_disposed) {
        storageError = true;
        if (revision == _catalogRevision) {
          _diagnostics?.record(
            DiagnosticOperation.hostCatalogLoad,
            DiagnosticOutcome.failure,
            severity: DiagnosticSeverity.error,
          );
        }
      }
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<bool> updateProfile(
    EndpointProfile expected, {
    required String label,
    required Uri endpoint,
    required int expectedRevision,
  }) async {
    if (_disposed ||
        _adding ||
        loading ||
        storageError ||
        !_loaded ||
        expectedRevision != _catalogRevision ||
        !isCurrentProfile(expected) ||
        !_profiles.any(
          (saved) => saved.id == expected.id && saved.label == expected.label,
        )) {
      return false;
    }
    final Uri validated;
    try {
      validated = EndpointProfile.validateLike(endpoint, expected.endpoint);
      EndpointProfile(
        id: expected.id,
        label: label,
        endpoint: validated,
        harnessKind: expected.harnessKind,
      );
    } on FormatException {
      return false;
    }
    final changedBinding = expected.endpoint != validated;
    _adding = true;
    final revision = ++_catalogRevision;
    if (changedBinding) {
      cancelProbe();
      _pendingBindingChange = expected.id;
      loading = true;
    }
    _notify();
    try {
      final updated = await repository.updateProfile(
        expected,
        label: label,
        endpoint: validated,
      );
      if (_disposed || revision != _catalogRevision) return false;
      if (changedBinding) {
        _assessments.remove(expected.id);
        _credentials.remove(expected.id);
        _credentialErrors.remove(expected.id);
      }
      _profiles = [
        for (final saved in _profiles) saved.id == updated.id ? updated : saved,
      ];
      if (changedBinding) {
        try {
          final credential = await repository.readCredential(updated);
          if (_disposed || revision != _catalogRevision) return false;
          if (credential != null) _credentials[updated.id] = credential;
        } on Object {
          if (_disposed || revision != _catalogRevision) return false;
          _credentialErrors.add(updated.id);
        }
      }
      storageError = false;
      return true;
    } on Object {
      if (!_disposed && revision == _catalogRevision) storageError = true;
      return false;
    } finally {
      _adding = false;
      if (changedBinding) {
        _pendingBindingChange = null;
        loading = false;
      }
      _notify();
    }
  }

  /// What stands for a sign-in on this computer, where there is none. Every
  /// saved server has one, and this is never sent.
  static const localSecret = 'local';

  /// Looks for a harness and nothing else: no service starts, and neither the
  /// saved servers nor what a check may save know of it.
  EndpointProbeTask look(
    Uri endpoint,
    String secret, {
    required String harnessKind,
  }) =>
      (setupProber ?? prober).start(endpoint, secret, harnessKind: harnessKind);

  void cancelProbe() => _cancelProbe(clearChecking: true);

  /// Identifies the latest check; read right after a check returns, it lets
  /// [forgetVerification] tell that check from any later one.
  int get checkGeneration => _generation;

  /// Drops the save authorization, and its password, that the check of
  /// [generation] left, without cancelling a check in flight. A later check
  /// has its own generation and keeps its authorization.
  void forgetVerification(int generation) {
    if (generation != _generation) return;
    _verifiedEndpoint = null;
    _verifiedSecret = null;
    _verifiedAssessment = null;
  }

  void _cancelProbe({required bool clearChecking}) {
    _generation++;
    _task?.cancel();
    _task = null;
    _verifiedEndpoint = null;
    _verifiedSecret = null;
    _verifiedAssessment = null;
    if (clearChecking && _checkingProfileId != null) {
      _checkingProfileId = null;
      _notify();
    }
  }

  Future<EndpointAssessment?> probe(
    Uri endpoint,
    String secret, {
    String? harnessKind,
  }) =>
      _probe(endpoint, secret, harnessKind: harnessKind, mode: _ProbeMode.add);

  /// A local setup check does not create a save authorization or start a
  /// background service. Save still performs its own connection check.
  Future<EndpointAssessment?> probeLocalSetup(
    String secret, {
    String? harnessKind,
  }) => _probe(
    EndpointProfile.localEndpoint,
    secret,
    harnessKind: harnessKind,
    mode: _ProbeMode.localSetup,
  );

  Future<EndpointAssessment?> _probe(
    Uri endpoint,
    String secret, {
    String? harnessKind,
    required _ProbeMode mode,
  }) async {
    _cancelProbe(clearChecking: mode != _ProbeMode.saved);
    final generation = _generation;
    if (_disposed) return null;
    try {
      final validated = EndpointProfile.validateEndpoint(endpoint);
      if (secret.isEmpty) {
        _diagnostics?.record(
          DiagnosticOperation.hostProbe,
          DiagnosticOutcome.failure,
        );
        return const EndpointAssessment(EndpointStatus.authenticationRequired);
      }
      final activeProber = switch (mode) {
        _ProbeMode.localSetup => setupProber ?? prober,
        _ProbeMode.add => verificationProber ?? prober,
        _ProbeMode.saved when validated == EndpointProfile.localEndpoint =>
          verificationProber ?? prober,
        _ProbeMode.saved => prober,
      };
      final task = _task = activeProber.start(
        validated,
        secret,
        harnessKind: harnessKind,
      );
      final result = await task.result;
      if (_disposed || generation != _generation) return null;
      _task = null;
      _diagnostics?.record(
        DiagnosticOperation.hostProbe,
        result.canUse ? DiagnosticOutcome.success : DiagnosticOutcome.failure,
      );
      if (mode == _ProbeMode.add) {
        _verifiedEndpoint = validated;
        _verifiedSecret = secret;
        _verifiedAssessment = result;
      }
      return result;
    } on Object {
      if (!_disposed && generation == _generation) {
        _diagnostics?.record(
          DiagnosticOperation.hostProbe,
          DiagnosticOutcome.failure,
          severity: DiagnosticSeverity.error,
        );
      }
      return _disposed || generation != _generation
          ? null
          : const EndpointAssessment(EndpointStatus.unreachable);
    }
  }

  Future<bool> add(
    Uri endpoint,
    String label,
    String secret,
    EndpointAssessment assessment, {
    String? harnessKind,
    bool acceptFailure = false,
  }) => addCredential(
    endpoint,
    label,
    EndpointCredential(kind: EndpointAuthKind.password, secret: secret),
    assessment,
    harnessKind: harnessKind,
    acceptFailure: acceptFailure,
  );

  /// Whether a completed manual check that failed may still be saved
  /// ("Save anyway", #504): never an OpenCode 1 server, which has its own
  /// upgrade explainer, nor a check that never reached a server. A server
  /// that asked to wait longer than a day keeps that request once saved.
  static bool canSaveDespite(EndpointAssessment assessment) =>
      !assessment.canUse &&
      !{
        EndpointStatus.legacyServer,
        EndpointStatus.unsupportedPlatform,
        EndpointStatus.cancelled,
        EndpointStatus.sshUnsupported,
        // Nothing is saved for a server the user did not recognize, nor with
        // a sign-in that can never work.
        EndpointStatus.identityUnconfirmed,
        EndpointStatus.identityChanged,
        EndpointStatus.credentialUnusable,
      }.contains(assessment.status);

  static bool _identityConfirmed(String secret) {
    try {
      return SshAccess.decode(secret).identity != null;
    } on FormatException {
      return false;
    }
  }

  Future<bool> addCredential(
    Uri endpoint,
    String label,
    EndpointCredential credential,
    EndpointAssessment assessment, {
    String? harnessKind,
    bool acceptFailure = false,
  }) async {
    final secret = credential.secret;
    // Only a build that offers harnesses records one.
    final kind = harnesses == null
        ? null
        : harnessKind ?? harnesses!.defaultKind;
    // A failed check may be saved only on purpose, from that same check.
    final usable =
        assessment.canUse || (acceptFailure && canSaveDespite(assessment));
    if (_disposed || _adding || loading || !usable) return false;
    if (credential.kind == EndpointAuthKind.sshLogin &&
        !_identityConfirmed(secret)) {
      return false;
    }
    if (harnesses != null && !(harnesses!.resolve(kind)?.selectable ?? false)) {
      return false;
    }
    if (_verifiedEndpoint != EndpointProfile.validateEndpoint(endpoint) ||
        _verifiedSecret != secret ||
        !identical(_verifiedAssessment, assessment)) {
      return false;
    }
    storageError = false;
    _adding = true;
    // Never authorize a second identity from an uncertain first commit. The
    // next verification must reconcile this attempt through a read-only load.
    cancelProbe();
    final revision = ++_catalogRevision;
    try {
      final pending = _pendingCreation;
      if (pending != null) {
        final loaded = await repository.load();
        if (_isPartial) {
          throw const FormatException('Servers unread; attempt preserved.');
        }
        final matches = loaded.where((p) => p.id == pending.id);
        if (matches.isNotEmpty) {
          if (matches.single.endpoint != pending.endpoint ||
              matches.single.harnessKind != pending.harnessKind) {
            throw const FormatException(
              'Uncertain profile identity; preserved.',
            );
          }
          final storedSecret = await repository.readSecret(matches.single);
          if (storedSecret != _pendingCreationSecret) {
            throw const FormatException(
              'Uncertain profile credential; preserved.',
            );
          }
          _pendingCreation = null;
          _pendingCreationSecret = null;
          if (pending.endpoint == EndpointProfile.validateEndpoint(endpoint) &&
              pending.harnessKind == kind &&
              storedSecret == secret) {
            if (!_disposed && revision == _catalogRevision) {
              _profiles = loaded;
              _partial = _isPartial;
              _assessments[pending.id] = assessment;
              // The reconciled save holds this verified credential too.
              _credentials[pending.id] = credential;
            }
            _notify();
            if (!_disposed && revision == _catalogRevision) {
              _diagnostics?.record(
                DiagnosticOperation.profileSave,
                DiagnosticOutcome.success,
              );
            }
            return true;
          }
        } else {
          _pendingCreation = null;
          _pendingCreationSecret = null;
        }
      }
      final profile = EndpointProfile(
        id: _createId(),
        label: label.trim().isEmpty ? endpoint.host : label.trim(),
        endpoint: endpoint,
        harnessKind: kind,
      );
      _pendingCreation = profile;
      _pendingCreationSecret = secret;
      if (credential.kind == EndpointAuthKind.password) {
        await repository.save(profile, secret);
      } else {
        await repository.saveCredential(profile, credential);
      }
      _pendingCreation = null;
      _pendingCreationSecret = null;
      // A committed save must not become a second create when refresh fails.
      // The storage-error card offers a read-only catalog retry instead.
      try {
        final loaded = await repository.load();
        if (!_disposed && revision == _catalogRevision) {
          _profiles = loaded;
          _partial = _isPartial;
          _assessments[profile.id] = assessment;
          _credentials[profile.id] = credential;
        }
      } on Object {
        if (!_disposed && revision == _catalogRevision) storageError = true;
      }
      _notify();
      if (!_disposed && revision == _catalogRevision) {
        _diagnostics?.record(
          DiagnosticOperation.profileSave,
          DiagnosticOutcome.success,
        );
      }
      return true;
    } on Object {
      storageError = true;
      if (!_disposed && revision == _catalogRevision) {
        _diagnostics?.record(
          DiagnosticOperation.profileSave,
          DiagnosticOutcome.failure,
          severity: DiagnosticSeverity.error,
        );
      }
      _notify();
      return false;
    } finally {
      _adding = false;
    }
  }

  Future<bool> repair(
    EndpointProfile profile,
    EndpointCredential credential, {
    bool Function()? isCurrent,
  }) async {
    if (_disposed || _adding || loading || !isCurrentProfile(profile)) {
      return false;
    }
    _adding = true;
    final revision = ++_catalogRevision;
    try {
      final previous = await repository.readCredential(profile);
      if (isCurrent?.call() == false) return false;
      final assessment = await probe(
        profile.endpoint,
        credential.secret,
        harnessKind: profile.harnessKind,
      );
      if (assessment?.canUse != true ||
          _disposed ||
          revision != _catalogRevision ||
          isCurrent?.call() == false) {
        return false;
      }
      cancelProbe();
      await repository.replaceCredential(
        profile,
        credential,
        expected: previous,
      );
      if (!_disposed && revision == _catalogRevision) {
        _credentials[profile.id] = credential;
        _credentialErrors.remove(profile.id);
        _assessments[profile.id] = assessment!;
        storageError = false;
        _diagnostics?.record(
          DiagnosticOperation.profileSave,
          DiagnosticOutcome.success,
        );
        _notify();
      }
      return true;
    } on Object {
      storageError = true;
      if (!_disposed && revision == _catalogRevision) {
        _diagnostics?.record(
          DiagnosticOperation.profileSave,
          DiagnosticOutcome.failure,
          severity: DiagnosticSeverity.error,
        );
      }
      _notify();
      return false;
    } finally {
      _adding = false;
    }
  }

  Future<void> check(EndpointProfile profile) async {
    if (_disposed || !canCheck(profile)) return;
    final expectedCredential = credentialFor(profile);
    bool current() =>
        !loading &&
        isCurrentProfile(profile) &&
        (expectedCredential == null
            ? credentialFor(profile) == null
            : expectedCredential.matches(credentialFor(profile)));
    cancelProbe();
    var revision = _generation;
    _checkingProfileId = profile.id;
    _notify();
    try {
      final secret = await repository.readSecret(profile);
      if (_disposed || revision != _generation || !current()) return;
      final pending = secret == null
          ? Future.value(
              const EndpointAssessment(EndpointStatus.authenticationRequired),
            )
          : _probe(
              profile.endpoint,
              secret,
              harnessKind: profile.harnessKind,
              mode: _ProbeMode.saved,
            );
      revision = _generation;
      final result = await pending;
      if (result != null &&
          !_disposed &&
          revision == _generation &&
          current()) {
        _assessments[profile.id] = result;
        _armRetryTimer();
      }
    } on Object {
      if (!_disposed && revision == _generation) storageError = true;
    } finally {
      if (revision == _generation && _checkingProfileId == profile.id) {
        _checkingProfileId = null;
        _notify();
      }
    }
  }

  /// What answers a check the user asked for. On this computer it may start
  /// the harness's service, which no other check does.
  EndpointProber askedProber(EndpointProfile profile) =>
      profile.isLocal ? verificationProber ?? prober : prober;

  /// The saved server of this computer that speaks [kind]; there is only one
  /// of each.
  EndpointProfile? localServer(String? kind) => _profiles
      .where(
        (profile) =>
            profile.isLocal &&
            harnesses?.resolveProfile(profile)?.kind ==
                harnesses?.resolve(kind)?.kind,
      )
      .firstOrNull;

  bool canCheck(EndpointProfile profile) {
    final assessment = _assessments[profile.id];
    return !_disposed &&
        !loading &&
        !_adding &&
        isCurrentProfile(profile) &&
        !isChecking(profile) &&
        assessment?.retryDeferred != true &&
        !(assessment?.retryAt?.isAfter(_now().toUtc()) ?? false);
  }

  bool isChecking(EndpointProfile profile) => _checkingProfileId == profile.id;

  void _armRetryTimer() {
    _retryTimer?.cancel();
    if (_disposed) return;
    DateTime? earliest;
    final now = _now().toUtc();
    for (final assessment in _assessments.values) {
      final at = assessment.retryAt;
      if (at != null &&
          at.isAfter(now) &&
          (earliest == null || at.isBefore(earliest))) {
        earliest = at;
      }
    }
    if (earliest != null) {
      _retryTimer = Timer(earliest.difference(now), () {
        _notify();
        _armRetryTimer();
      });
    }
  }

  Future<void> remove(EndpointProfile profile) async {
    if (_disposed || _adding || loading || !isCurrentProfile(profile)) return;
    _adding = true;
    _pendingBindingChange = profile.id;
    cancelProbe();
    final revision = ++_catalogRevision;
    _notify();
    var committed = false;
    try {
      await repository.remove(profile);
      committed = true;
      if (!_disposed && revision == _catalogRevision) {
        // Gone, with its sign-in, also when the list cannot be read below.
        _profiles = [
          for (final kept in _profiles)
            if (kept.id != profile.id) kept,
        ];
        _assessments.remove(profile.id);
        _credentials.remove(profile.id);
        _diagnostics?.record(
          DiagnosticOperation.profileRemove,
          DiagnosticOutcome.success,
        );
      }
      final loaded = await repository.load();
      if (_disposed) return;
      if (revision == _catalogRevision) {
        _profiles = loaded;
        _diagnostics?.record(
          DiagnosticOperation.hostCatalogLoad,
          DiagnosticOutcome.success,
        );
        _armRetryTimer();
      }
      storageError = false;
    } on Object {
      storageError = true;
      if (!_disposed && revision == _catalogRevision) {
        _diagnostics?.record(
          committed
              ? DiagnosticOperation.hostCatalogLoad
              : DiagnosticOperation.profileRemove,
          DiagnosticOutcome.failure,
          severity: DiagnosticSeverity.error,
        );
      }
    } finally {
      _adding = false;
      _pendingBindingChange = null;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    cancelProbe();
    super.dispose();
  }
}
