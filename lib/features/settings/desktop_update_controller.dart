import 'package:flutter/foundation.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/releases/update_selector.dart';
import 'update_check_controller.dart';

final class DesktopUpdateController extends ChangeNotifier {
  DesktopUpdateController(
    this._installer, {
    UpdateCheckController? checks,
    DiagnosticsController? diagnostics,
    Future<void> Function()? beforeRestart,
    Future<void> Function()? afterRestart,
  }) : _checks = checks,
       _diagnostics = diagnostics,
       _lastChannel = checks?.channel,
       _beforeRestart = beforeRestart,
       _afterRestart = afterRestart {
    _checks?.addListener(_onCheckChanged);
  }
  final DesktopUpdateInstaller _installer;
  final UpdateCheckController? _checks;
  final DiagnosticsController? _diagnostics;
  UpdateChannel? _lastChannel;
  final Future<void> Function()? _beforeRestart;
  final Future<void> Function()? _afterRestart;
  DesktopUpdateStatus _status = DesktopUpdateStatus.idle;
  DesktopUpdateFailure? _failure;
  UpdateCandidate? _candidate;
  double _progress = 0;
  bool _disposed = false;
  bool _restarting = false;

  /// The failure is the last restart's, told by this start.
  bool _fromLastRun = false;

  DesktopUpdateStatus get status => _status;
  DesktopUpdateFailure? get failure => _failure;
  UpdateCandidate? get candidate => _candidate;
  double get progress => _progress;
  bool get appliesOnRestart => _installer.appliesOnRestart;
  bool get busy => const {
    DesktopUpdateStatus.downloading,
    DesktopUpdateStatus.verifying,
    DesktopUpdateStatus.installing,
  }.contains(_status);

  /// App Logs tell why an update failed, as the card does.
  void _record(DesktopUpdateFailure? failure) => _diagnostics?.record(
    DiagnosticOperation.appUpdate,
    failure == null ? DiagnosticOutcome.success : DiagnosticOutcome.failure,
    severity: failure == null
        ? DiagnosticSeverity.info
        : DiagnosticSeverity.error,
    detail: switch (failure) {
      null => null,
      DesktopUpdateFailure.unavailable => DiagnosticDetail.updateUnavailable,
      DesktopUpdateFailure.network => DiagnosticDetail.updateNetwork,
      DesktopUpdateFailure.http => DiagnosticDetail.updateHttp,
      DesktopUpdateFailure.tooLarge => DiagnosticDetail.updateTooLarge,
      DesktopUpdateFailure.integrity => DiagnosticDetail.updateIntegrity,
      DesktopUpdateFailure.storage => DiagnosticDetail.updateStorage,
      DesktopUpdateFailure.install => DiagnosticDetail.updateInstall,
      DesktopUpdateFailure.restart => DiagnosticDetail.updateRestart,
      DesktopUpdateFailure.otherWindow => DiagnosticDetail.updateOtherWindow,
      DesktopUpdateFailure.notApplied => DiagnosticDetail.updateNotApplied,
    },
  );

  void _onCheckChanged() {
    final checks = _checks;
    if (_disposed || checks == null) return;
    final changed = checks.channel != _lastChannel;
    _lastChannel = checks.channel;
    if (_status == DesktopUpdateStatus.failed &&
        (changed ||
            (checks.status != UpdateCheckStatus.checking &&
                // Nothing was checked yet when it is told at startup.
                !(_fromLastRun && checks.candidate == null) &&
                checks.candidate?.tag != _candidate?.tag))) {
      _candidate = null;
      _failure = null;
      _progress = 0;
      _status = DesktopUpdateStatus.idle;
      notifyListeners();
    }
  }

  /// Tells an update that the restart before this start could not put in place.
  Future<void> restore() async {
    final target = _checks?.target;
    if (target == null) return;
    // The saved channel, read now, must not look like a change of channel.
    await _checks?.restore();
    if (_disposed) return;
    _lastChannel = _checks?.channel;
    final tag = await _installer.takeFailedTag();
    if (_disposed || tag == null || _status != DesktopUpdateStatus.idle) return;
    final candidate = updateCandidateFor(tag, target);
    if (candidate == null) return;
    _candidate = candidate;
    _failure = DesktopUpdateFailure.notApplied;
    _status = DesktopUpdateStatus.failed;
    _fromLastRun = true;
    _record(_failure);
    notifyListeners();
  }

  Future<void> install(UpdateCandidate candidate) async {
    if (_disposed || busy || _status == DesktopUpdateStatus.ready) return;
    _candidate = candidate;
    _failure = null;
    _fromLastRun = false;
    _status = DesktopUpdateStatus.verifying;
    notifyListeners();
    try {
      if (!await _installer.available()) {
        throw const DesktopUpdateException(DesktopUpdateFailure.unavailable);
      }
      if (_disposed) return;
      await _installer.install(
        candidate,
        onProgress: (status, progress) {
          if (_disposed) return;
          _status = status;
          _progress = progress;
          notifyListeners();
        },
      );
      if (_disposed) return;
      _status = DesktopUpdateStatus.ready;
    } on DesktopUpdateException catch (error) {
      if (_disposed) return;
      _failure = error.failure;
      _status = DesktopUpdateStatus.failed;
    } on Object {
      if (_disposed) return;
      _failure = DesktopUpdateFailure.install;
      _status = DesktopUpdateStatus.failed;
    }
    // One that was only prepared is not installed yet.
    if (_failure != null || !appliesOnRestart) _record(_failure);
    notifyListeners();
  }

  Future<bool> restart() async {
    if (_disposed || _status != DesktopUpdateStatus.ready || _restarting) {
      return false;
    }
    _restarting = true;
    var success = false;
    var failure = DesktopUpdateFailure.restart;
    try {
      await _beforeRestart?.call();
      success = await _installer.restart();
      if (success) await _afterRestart?.call();
    } on DesktopUpdateException catch (error) {
      failure = error.failure;
    } on Object {
      /* Keep the running app available. */
    }
    if (!_disposed) {
      _restarting = false;
      _failure = success ? null : failure;
      if (!success) _record(failure);
      // What was prepared is gone: Install is offered again.
      if (_failure == DesktopUpdateFailure.notApplied) {
        _status = DesktopUpdateStatus.failed;
      }
      notifyListeners();
    }
    return success;
  }

  @override
  void dispose() {
    _disposed = true;
    _checks?.removeListener(_onCheckChanged);
    _installer.close();
    super.dispose();
  }
}
