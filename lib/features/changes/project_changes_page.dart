import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/sessions/session_project_changes.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../files/project_file_notice.dart';
import '../files/project_file_tree.dart';
import 'changed_files_view.dart';
import 'file_diff_view.dart';
import 'project_changes_controller.dart';

/// Opens what changed in a session's project (#694): full screen on a compact
/// window, a large dialog otherwise. When [owner] changes, the screen closes
/// once the app [left] the session, and says so when [current] gives other
/// changes than [changes]; none at all (a reconnect) changes nothing.
Future<void> showProjectChanges(
  BuildContext context,
  ProjectChanges changes, {
  Listenable? owner,
  ProjectChanges? Function()? current,
  bool Function()? left,
  void Function(BuildContext context, String path, int? line)? onOpenFile,
}) {
  final compact = WindowSizeClass.fromWidth(
    MediaQuery.sizeOf(context).width,
  ).isCompact;
  return showDialog<void>(
    context: context,
    builder: (context) {
      final view = ProjectChangesView(
        changes: changes,
        owner: owner,
        current: current,
        left: left,
        onOpenFile: onOpenFile,
      );
      if (compact) return Dialog.fullscreen(child: view);
      return Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 760),
          child: view,
        ),
      );
    },
  );
}

class ProjectChangesView extends StatefulWidget {
  const ProjectChangesView({
    super.key,
    required this.changes,
    this.owner,
    this.current,
    this.left,
    this.onOpenFile,
  });

  final ProjectChanges changes;
  final Listenable? owner;
  final ProjectChanges? Function()? current;
  final bool Function()? left;
  final void Function(BuildContext context, String path, int? line)? onOpenFile;

  @override
  State<ProjectChangesView> createState() => _ProjectChangesViewState();
}

class _ProjectChangesViewState extends State<ProjectChangesView> {
  late final _controller = ProjectChangesController(widget.changes)..start();
  bool _moved = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    widget.owner?.addListener(_ownerChanged);
  }

  void _ownerChanged() {
    if (_moved || _leaving) return;
    if (widget.left?.call() ?? false) {
      _leaving = true;
      _controller.halt();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final route = mounted ? ModalRoute.of(context) : null;
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
      return;
    }
    final next = widget.current?.call();
    if (next == null || identical(next, widget.changes)) return;
    _controller.halt();
    setState(() => _moved = true);
  }

  @override
  void dispose() {
    widget.owner?.removeListener(_ownerChanged);
    _controller.dispose();
    super.dispose();
  }

  String _failureText(ProjectFileFailure failure) =>
      failure == ProjectFileFailure.tooLarge
      ? context.v2L10n.changesTooLarge
      : context.v2L10n.changesReadFailed;

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    return LayoutBuilder(
      builder: (context, constraints) => ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final wide = constraints.maxWidth >= 720;
          final shown = _controller.shown;
          final inFile = !wide && !_moved && shown.chosen != null;
          return PopScope(
            // Esc and the system's Back leave the diff before the screen.
            canPop: !inFile,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _controller.choose(null);
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 4, 4),
                  child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('changes-close'),
                        icon: const Icon(Symbols.close),
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).closeButtonTooltip,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          l.changesTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (!_moved)
                        IconButton(
                          key: const ValueKey('changes-refresh'),
                          icon: const Icon(Symbols.refresh),
                          tooltip: l.filesReload,
                          onPressed: _controller.refresh,
                        ),
                    ],
                  ),
                ),
                if (!_moved && !inFile) _scopes(context),
                const Divider(height: 1),
                if (!_moved && shown.set != null && shown.failure != null)
                  _notRefreshed(context),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _body(context, wide: wide),
                      // Over the earlier answer, which does not move.
                      if (!_moved && _controller.reading && shown.set != null)
                        const Align(
                          alignment: Alignment.topCenter,
                          child: AppIndeterminateBar(
                            key: ValueKey('changes-reading'),
                            minHeight: 2,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _scopes(BuildContext context) {
    final l = context.v2L10n;
    final set = _controller.shown.set;
    final names = [
      if (set?.branch case final branch?) isolated(branch),
      if (set?.base case final base?) l.changesComparedWith(isolated(base)),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Wrap(
        spacing: 16,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<ChangeScope>(
            key: const ValueKey('changes-scope'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: ChangeScope.uncommitted,
                label: Text(l.changesUncommitted),
              ),
              ButtonSegment(
                value: ChangeScope.branch,
                label: Text(l.changesBranch),
              ),
            ],
            selected: {_controller.scope},
            onSelectionChanged: (selection) =>
                _controller.show(selection.single),
          ),
          if (names.isNotEmpty)
            Text(
              names.join(' · '),
              key: const ValueKey('changes-names'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _notRefreshed(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('changes-not-refreshed'),
        color: scheme.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(
          context.v2L10n.changesNotRefreshed,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, {required bool wide}) {
    final l = context.v2L10n;
    final shown = _controller.shown;
    if (_moved) return ProjectFilesNotice(text: l.changesMoved);
    final set = shown.set;
    if (set == null) {
      final failure = shown.failure;
      return failure == null
          ? const Center(child: AppIndeterminateRing())
          : ProjectFileNotice(
              text: _failureText(failure),
              onRetry: _controller.refresh,
            );
    }
    switch (set.gap) {
      case ChangesGap.noVersionControl:
        return ProjectFilesNotice(text: l.changesNoVersionControl);
      case ChangesGap.noBase:
        return ProjectFileNotice(
          text: l.changesNoBase,
          onRetry: _controller.refresh,
        );
      case null:
        break;
    }
    if (set.files.isEmpty && shown.chosen == null) {
      return ProjectFilesNotice(
        text: _controller.scope == ChangeScope.branch
            ? l.changesNoneBranch
            : l.changesNoneUncommitted,
      );
    }
    final patchFailure = shown.patchFailure;
    final onOpenFile = widget.onOpenFile;
    return ChangedFilesView(
      // Each scope keeps its own place in the list.
      key: PageStorageKey<ChangeScope>(_controller.scope),
      files: set.files,
      chosen: shown.chosen,
      onChoose: _controller.choose,
      folds: shown.folds,
      wide: wide,
      pending: set.patches
          ? null
          : patchFailure == null
          ? const Center(child: AppIndeterminateRing())
          : ProjectFileNotice(
              text: _failureText(patchFailure),
              onRetry: _controller.refresh,
            ),
      onOpenFile: onOpenFile == null
          ? null
          : (path, line) => onOpenFile(context, path, line),
    );
  }
}
