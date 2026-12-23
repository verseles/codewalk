import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/session_project_changes.dart';
import '../../shared/sessions/session_project_files.dart';
import 'file_diff_view.dart';

/// What is known of one scope, and what the reader does in it.
final class ScopeChanges {
  /// The last answer; it stays while another is read, or when that fails.
  ChangeSet? _set;
  ProjectFileFailure? _failure;
  ProjectFileFailure? _patchFailure;
  String? _chosen;

  ChangeSet? get set => _set;

  /// Why the last read failed.
  ProjectFileFailure? get failure => _failure;

  /// Why the diffs could not be read; the list stays. It is kept until the
  /// reader asks again, since each try reads every diff.
  ProjectFileFailure? get patchFailure => _patchFailure;

  /// The path of the open file.
  String? get chosen => _chosen;

  final folds = DiffFolds();

  /// Whether the open file waits for a diff nobody read.
  bool get _wantsPatches =>
      _set != null &&
      !_set!.patches &&
      _patchFailure == null &&
      _set!.files.any((file) => file.path == _chosen && !file.folder);
}

/// Reads the scopes of the Changes screen (#694), one read at a time and only
/// when the reader asks for something not read yet.
final class ProjectChangesController extends ChangeNotifier {
  ProjectChangesController(this._changes);
  final ProjectChanges _changes;
  final _scopes = {
    for (final scope in ChangeScope.values) scope: ScopeChanges(),
  };
  ChangeScope _scope = ChangeScope.uncommitted;
  ProjectFileRead<ChangeSet>? _read;
  bool _readsPatches = false;
  bool _halted = false;

  ChangeScope get scope => _scope;
  ScopeChanges get shown => _scopes[_scope]!;
  bool get reading => _read != null;

  void start() => _readMissing();

  void show(ChangeScope scope) {
    if (_halted || scope == _scope) return;
    _drop();
    _scope = scope;
    _readMissing();
    notifyListeners();
  }

  /// Opens the file at [path], or none.
  void choose(String? path) {
    if (_halted) return;
    shown._chosen = path;
    // The diffs being read hold this file's too.
    if (shown._wantsPatches && !(reading && _readsPatches)) {
      _drop();
      _readMissing();
    }
    notifyListeners();
  }

  /// Reads the shown scope again; the diffs only for an open file.
  void refresh() {
    if (_halted) return;
    _drop();
    shown
      .._failure = null
      .._patchFailure = null;
    unawaited(_load(patches: shown._chosen != null, again: true));
    notifyListeners();
  }

  /// Ends the read in flight and starts no other.
  void halt() {
    _halted = true;
    _drop();
  }

  void _drop() {
    _read?.cancel();
    _read = null;
  }

  void _readMissing() {
    if (_halted || reading) return;
    if (shown._set == null) {
      if (shown._failure == null) unawaited(_load(patches: false));
    } else if (shown._wantsPatches) {
      unawaited(_load(patches: true));
    }
  }

  Future<void> _load({required bool patches, bool again = false}) async {
    final target = shown;
    final read = _read = _changes.read(_scope, patches: patches);
    _readsPatches = patches || _scope == ChangeScope.branch;
    ChangeSet? set;
    var failure = ProjectFileFailure.unavailable;
    try {
      set = await read.result;
    } on ProjectFileException catch (error) {
      failure = error.failure;
    } on Object {
      // An unexpected failure is told as any other.
    }
    if (!identical(_read, read)) return;
    _read = null;
    if (set != null) {
      target
        .._set = set
        .._failure = null;
      _readMissing();
    } else if (patches &&
        _scope == ChangeScope.uncommitted &&
        target._set != null &&
        (!target._set!.patches || failure == ProjectFileFailure.tooLarge)) {
      target._patchFailure = failure;
      // The list can still be brought up to date without them.
      if (again && failure == ProjectFileFailure.tooLarge) {
        unawaited(_load(patches: false));
      }
    } else {
      target._failure = failure;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    halt();
    super.dispose();
  }
}
