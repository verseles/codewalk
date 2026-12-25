import 'dart:async';

import 'package:codewalk/shared/sessions/session_worktrees.dart';
import 'package:codewalk_core/codewalk_core.dart';

import 'fakes.dart';

/// A catalog source whose server also manages worktrees.
final class TreeSource extends CatalogSource implements SessionWorktreeSource {
  TreeSource(super.profile);

  /// The checkouts of the one repository, `p1`; null fails the read.
  List<Worktree>? trees = const [];

  /// The checkout each worktree was made from.
  Map<String, String> origins = const {};
  final asked = <String>[];

  @override
  Map<String, Capability> get worktreeCapabilities => {
    WorktreeCapabilities.manage: Capability(
      support: const OpenValue.known(Support.native),
      verified: true,
    ),
  };

  Completer<void>? originGate;
  bool originUnread = false;

  /// What the draft's folder is; null fails the read.
  CheckoutInfo Function(String directory)? info = _checkout;
  static CheckoutInfo _checkout(String directory) => CheckoutInfo(
    directory: directory,
    projectId: 'p1',
    root: directory,
    origin: directory,
    repository: true,
    branch: 'main',
  );

  @override
  Future<CheckoutInfo> checkout(String directory) async {
    asked.add('checkout $directory');
    final told = (info ?? (throw StateError('unread')))(directory);
    return CheckoutInfo(
      directory: told.directory,
      projectId: told.projectId,
      root: told.root,
      origin: origins[directory] ?? told.origin,
      repository: told.repository,
      branch: told.branch,
    );
  }

  @override
  Future<List<Worktree>> worktrees(String projectId) async {
    asked.add('list $projectId');
    return trees ?? (throw StateError('unread'));
  }

  @override
  Future<bool> refreshWorktrees(String projectId) async => true;

  @override
  Future<({String projectId, String origin})?> worktreeOrigin(
    String directory,
  ) async {
    asked.add('origin $directory');
    await originGate?.future;
    if (originUnread) throw StateError('unread');
    return switch (origins[directory]) {
      final origin? => (projectId: 'p1', origin: origin),
      null => null,
    };
  }

  /// The branches; null fails the read.
  BranchChoices? choices = const BranchChoices(
    base: 'dev',
    branches: ['dev', 'main'],
  );

  @override
  Future<BranchChoices> branches(String directory, {String search = ''}) async {
    asked.add('branches $search');
    return choices ?? (throw StateError('unread'));
  }

  /// The worktrees asked for, and how each request ends.
  final made = <({String from, String name, String? branch})>[];
  Future<WorktreeCreation> Function(String name)? make;

  @override
  Future<WorktreeCreation> createWorktree({
    required String projectId,
    required String from,
    required String name,
    String? branch,
  }) async {
    made.add((from: from, name: name, branch: branch));
    return await make?.call(name) ??
        const WorktreeCreation(WorktreeOutcome.unavailable);
  }

  /// What a worktree holds; null fails the read.
  WorktreeUse? use = const WorktreeUse(
    conversations: 2,
    complete: true,
    running: false,
  );

  @override
  Future<WorktreeUse> worktreeUse(String directory) async =>
      use ?? (throw StateError('unread'));

  /// Whether each removal asked for was forced, and how it ends.
  final removals = <bool>[];
  WorktreeRemoval Function(bool force)? remove;

  @override
  Future<WorktreeRemoval> removeWorktree({
    required String projectId,
    required String directory,
    required bool force,
  }) async {
    removals.add(force);
    return remove?.call(force) ??
        const WorktreeRemoval(WorktreeOutcome.unavailable);
  }
}

final class TreeRig extends CatalogRig {
  TreeRig({super.actions, super.liveDebounce}) : super(withFeed: false);

  void Function(TreeSource source)? prepare;

  @override
  CatalogSource create(EndpointProfile profile, EndpointCredential credential) {
    final source = TreeSource(profile)
      ..trees = const [
        Worktree(directory: '/repo', removable: false),
        Worktree(directory: '/t/one', removable: true),
      ]
      ..origins = const {'/t/one': '/repo', '/t/two': '/clone'};
    prepare?.call(source);
    sources.add(source);
    return source;
  }
}
