import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';

import '../../platform/sessions/project_workspace_store.dart';
import '../../platform/sessions/workspace_draft_store.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_worktrees.dart';
import 'worktree_catalog.dart';

/// Whether a draft can start in a new worktree.
enum DraftWorktreeOffer {
  /// The server has no worktrees, or the folder is not the top of a checkout.
  none,

  /// The folder could not be read; it can be asked again.
  unread,
  offered,
}

/// What the draft says of its worktree besides its state.
enum DraftWorktreeNotice {
  none,

  /// The repository has no commit a worktree could start from.
  noCommits,

  /// The branches could not be read.
  branchesUnread,

  /// The server refused it; see [WorkspaceDraftWorktreeFlow.reason].
  refused,

  /// Nothing was asked: the server could not be reached.
  unavailable,

  /// The worktree made for this draft is no longer on the server.
  gone,

  /// The choice could not be saved.
  notSaved,
}

/// What became of a worktree whose request got no clear answer.
enum DraftWorktreeCheck { checking, found, missing, unread }

/// The new worktree a draft's conversation starts in (#699).
///
/// Nothing is made before the first send. The name is saved before the one
/// request, so after a lost answer or a restart the server's list tells
/// whether it exists; the request is never repeated.
final class WorkspaceDraftWorktreeFlow {
  WorkspaceDraftWorktreeFlow({
    required this.store,
    required this.projects,
    required this.source,
    required this.entry,
    required this.changed,
    Random? random,
  }) : _random = random ?? Random.secure();

  final WorkspaceDraftStore store;

  /// Keeps which project a worktree belongs to.
  final ProjectWorkspaceStore? projects;
  final SessionCatalogSource? Function() source;
  final WorkspaceDraftEntry? Function() entry;

  /// The stored draft or this state changed.
  final Future<void> Function(WorkspaceDraftKey key) changed;
  final Random _random;

  WorkspaceDraftKey? _key;
  SessionWorktreeSource? _source;
  int _token = 0;
  Future<void>? _reading;
  bool _disposed = false;
  final _preparing = <WorkspaceDraftKey>{};

  DraftWorktreeOffer offer = DraftWorktreeOffer.none;
  DraftWorktreeNotice notice = DraftWorktreeNotice.none;

  /// The server's own words for a refusal, redacted.
  String? reason;
  DraftWorktreeCheck? check;

  /// Whether turning it on is still reading where it can start.
  bool enabling = false;
  CheckoutInfo? _checkout;
  String? _found;

  /// What to offer. Only an open project can hold a worktree's conversations.
  DraftWorktreeOffer get offered {
    final key = _key;
    return key == null ||
            !(projects
                    ?.workspace(key.profileId)
                    .open
                    .contains(key.canonicalDirectory) ??
                true)
        ? DraftWorktreeOffer.none
        : offer;
  }

  DraftWorktree? get choice => entry()?.worktree;

  /// Whether the worktree of [key] is being made.
  bool preparing(WorkspaceDraftKey? key) => _preparing.contains(key);

  /// A worktree that may exist has to be settled by the user first.
  bool get blocksSend => enabling || (choice?.unsettled ?? false);

  /// The branch checked out in the project's folder, if any.
  String? get currentBranch => _checkout?.branch;

  void bind(WorkspaceDraftKey? key) {
    if (key == _key) return;
    _key = key;
    _reset();
  }

  void _reset() {
    _token++;
    _reading = null;
    offer = DraftWorktreeOffer.none;
    notice = DraftWorktreeNotice.none;
    reason = null;
    check = null;
    enabling = false;
    _checkout = null;
    _found = null;
    _source = null;
    sourceChanged();
  }

  static SessionWorktreeSource? _offered(SessionCatalogSource? source) =>
      WorktreeCatalog.offers(source) ? source! as SessionWorktreeSource : null;

  /// Asks what the draft's folder is once its server can tell.
  void sourceChanged() {
    final next = _key == null ? null : _offered(source());
    if (_disposed || identical(next, _source)) return;
    if (_source != null) {
      // Another connection: what the former one said no longer counts.
      _source = null;
      return _reset();
    }
    _source = next;
    if (next != null) unawaited(read());
  }

  /// The repository of the draft's folder, read again when it is not known.
  Future<String?> _project() async {
    if (_checkout == null) await read();
    return _checkout?.projectId;
  }

  /// Reads whether a worktree can start in the draft's folder.
  Future<void> read() => _reading ??= _read();

  Future<void> _read() async {
    final token = _token;
    // The caller keeps this read before it can end.
    await null;
    if (token != _token) return;
    final source = _source;
    final key = _key;
    if (source == null || key == null) {
      _reading = null;
      return;
    }
    try {
      final checkout = await source.checkout(key.canonicalDirectory);
      if (token != _token) return;
      _checkout = checkout;
      offer = checkout.startsWorktrees
          ? DraftWorktreeOffer.offered
          : DraftWorktreeOffer.none;
    } on Object {
      if (token != _token) return;
      offer = DraftWorktreeOffer.unread;
    }
    _reading = null;
    restored(key);
    await changed(key);
  }

  /// The stored draft of [key] was read: a worktree left unsettled by an
  /// earlier run is looked for.
  void restored(WorkspaceDraftKey key) {
    if (key == _key &&
        check == null &&
        _checkout != null &&
        !preparing(key) &&
        (choice?.unsettled ?? false)) {
      unawaited(checkAgain());
    }
  }

  void _say(DraftWorktreeNotice next, [String? why]) {
    notice = next;
    reason = why;
  }

  /// Has the conversation start in a new worktree, from the suggested branch.
  Future<void> enable() async {
    final source = _source;
    final key = _key;
    if (source == null || key == null || enabling || choice != null) return;
    final token = _token;
    enabling = true;
    _say(DraftWorktreeNotice.none);
    await changed(key);
    DraftWorktree? next;
    try {
      final choices = await source.branches(key.canonicalDirectory);
      if (token != _token) return;
      final current = currentBranch;
      if (choices.base == null && choices.branches.isEmpty && current != null) {
        _say(DraftWorktreeNotice.noCommits);
      } else {
        next = DraftWorktree(branch: choices.base ?? current);
      }
    } on Object {
      if (token != _token) return;
      _say(DraftWorktreeNotice.branchesUnread);
    }
    if (next != null && !await store.setWorktree(key, next)) {
      if (token == _token) _say(DraftWorktreeNotice.notSaved);
    }
    if (token != _token) return;
    enabling = false;
    await changed(key);
  }

  /// The branches that match [search], for the user to pick from.
  Future<List<String>> branches(String search) async {
    final source = _source;
    final key = _key;
    if (source == null || key == null) throw StateError('No server.');
    return (await source.branches(
      key.canonicalDirectory,
      search: search,
    )).branches;
  }

  Future<void> pick(String branch) async {
    final key = _key;
    final tree = choice;
    if (key == null || tree == null || tree.name != null) return;
    await _save(key, DraftWorktree(branch: branch));
  }

  /// Starts in the project's own folder again. A worktree already made stays
  /// on the server.
  Future<void> disable() async {
    if (_key case final key?) await _save(key, null);
  }

  /// The unsettled worktree is not wanted: the next send may make another.
  Future<void> discard() async {
    if (_key case final key?) {
      await _save(key, DraftWorktree(branch: choice?.branch));
    }
  }

  /// Takes the unsettled worktree found on the server.
  Future<void> useFound() async {
    final found = _found;
    final tree = choice;
    final key = _key;
    if (found == null || tree == null || key == null) return;
    final token = _token;
    await _own(key, found);
    // The draft now goes to another server.
    if (token != _token && key == _key) return;
    await _save(
      key,
      DraftWorktree(branch: tree.branch, name: tree.name, directory: found),
    );
  }

  /// Saves [next] for the draft [key], also when another one shows by now.
  Future<void> _save(WorkspaceDraftKey key, DraftWorktree? next) async {
    if (preparing(key)) return;
    final token = _token;
    final saved = await store.setWorktree(key, next);
    if (token != _token || key != _key) return;
    _say(saved ? DraftWorktreeNotice.none : DraftWorktreeNotice.notSaved);
    if (saved) {
      check = null;
      _found = null;
    }
    await changed(key);
  }

  /// Looks on the server for the unsettled worktree.
  Future<void> checkAgain() async {
    final source = _source;
    final key = _key;
    final name = choice?.name;
    if (source == null || key == null || name == null) return;
    if (check == DraftWorktreeCheck.checking) return;
    final token = _token;
    check = DraftWorktreeCheck.checking;
    await changed(key);
    final project = await _project();
    if (token != _token) return;
    final (result, found) = project == null
        ? (DraftWorktreeCheck.unread, null)
        : await _look(source, project, name);
    if (token != _token) return;
    check = result;
    _found = found;
    await changed(key);
  }

  static Future<(DraftWorktreeCheck, String?)> _look(
    SessionWorktreeSource source,
    String project,
    String name,
  ) async {
    try {
      for (final tree in await source.worktrees(project)) {
        if (serverPathName(tree.directory) == name) {
          return (DraftWorktreeCheck.found, tree.directory);
        }
      }
      return (DraftWorktreeCheck.missing, null);
    } on Object {
      return (DraftWorktreeCheck.unread, null);
    }
  }

  /// Runs [step] of the send of [key], which holds only that draft.
  Future<void> hold(WorkspaceDraftKey key, Future<void> Function() step) async {
    _preparing.add(key);
    try {
      await step();
    } finally {
      _preparing.remove(key);
    }
  }

  /// Makes the worktree of [key] and returns its folder, or null when there
  /// is none to use yet. The draft may be left meanwhile: what is learned is
  /// saved all the same.
  /// [bound] tells whether the draft's server still has the address and login
  /// it was asked at.
  Future<String?> prepare(
    WorkspaceDraftKey key,
    DraftWorktree tree, {
    required bool Function() bound,
  }) async {
    final source = _source;
    if (tree.name != null && tree.directory == null) return null;
    void say(DraftWorktreeNotice next, [String? why]) {
      if (_key == key) _say(next, why);
    }

    if (source == null || key != _key) {
      say(DraftWorktreeNotice.unavailable);
      return null;
    }
    final name = _name(tree.branch);
    say(DraftWorktreeNotice.none);
    _preparing.add(key);
    try {
      final token = _token;
      await _project();
      final checkout = token == _token ? _checkout : null;
      if (checkout == null) {
        say(DraftWorktreeNotice.unavailable);
        return null;
      }
      if (tree.directory case final directory?) {
        // It can have been removed since; an unread list proves nothing.
        final (there, _) = await _look(
          source,
          checkout.projectId,
          serverPathName(directory),
        );
        if (there != DraftWorktreeCheck.missing) return directory;
        await store.setWorktree(key, DraftWorktree(branch: tree.branch));
        say(DraftWorktreeNotice.gone);
        return null;
      }
      final asked = DraftWorktree(branch: tree.branch, name: name);
      if (!await store.setWorktree(key, asked)) {
        say(DraftWorktreeNotice.notSaved);
        return null;
      }
      await changed(key);
      WorktreeCreation made;
      try {
        made = await source.createWorktree(
          projectId: checkout.projectId,
          from: key.canonicalDirectory,
          name: name,
          branch: tree.branch,
        );
      } on Object {
        made = const WorktreeCreation(WorktreeOutcome.uncertain);
      }
      if (!bound()) {
        // It is on a server this draft no longer goes to.
        await store.setWorktree(
          key,
          DraftWorktree(branch: tree.branch),
          replacing: name,
        );
        return null;
      }
      if (made.directory case final directory?
          when made.outcome == WorktreeOutcome.done) {
        await _own(key, directory, checkout.projectId);
        final saved = await store.setWorktree(
          key,
          DraftWorktree(branch: tree.branch, name: name, directory: directory),
        );
        if (!saved) say(DraftWorktreeNotice.notSaved);
        return saved ? directory : null;
      }
      // A refusal can still leave the folder behind, its setup half done.
      final (result, found) = made.outcome == WorktreeOutcome.unavailable
          ? (DraftWorktreeCheck.missing, null)
          : await _look(source, checkout.projectId, name);
      if (made.outcome != WorktreeOutcome.uncertain &&
          result == DraftWorktreeCheck.missing) {
        await store.setWorktree(key, DraftWorktree(branch: tree.branch));
        say(
          made.outcome == WorktreeOutcome.refused
              ? DraftWorktreeNotice.refused
              : DraftWorktreeNotice.unavailable,
          made.reason,
        );
        return null;
      }
      if (_key == key) {
        check = result;
        _found = found;
        if (made.outcome == WorktreeOutcome.refused) {
          _say(DraftWorktreeNotice.refused, made.reason);
        }
      }
      return null;
    } finally {
      // Held until the caller goes on: no other send gets in between (#720).
      await changed(key);
      _preparing.remove(key);
    }
  }

  Future<void> _own(
    WorkspaceDraftKey key,
    String directory, [
    String? projectId,
  ]) async {
    final project = projectId ?? _checkout?.projectId;
    if (project == null) return;
    await projects?.addCheckouts(
      key.profileId,
      key.canonicalDirectory,
      project,
      [directory],
    );
  }

  /// Readable, and unlike any other: it is how a lost one is recognized.
  String _name(String? branch) {
    var slug = (branch ?? '')
        .replaceAll(RegExp('[^A-Za-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
    if (slug.length > 24) slug = slug.substring(0, 24);
    if (slug.isEmpty) slug = 'worktree';
    final id = _random.nextInt(1 << 24).toRadixString(16).padLeft(6, '0');
    return '$slug-$id';
  }

  void dispose() {
    _disposed = true;
    _token++;
  }
}
