import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'project_context_list.dart';
import 'project_contexts_controller.dart';
import 'project_icon_view.dart';
import 'project_picker_controller.dart';
import 'sessions_controller.dart';

/// Picks a context and shows its remembered conversation or workspace home.
/// Navigation or a server change while the picker is open wins.
Future<void> pickWorkspaceProject(
  BuildContext context, {
  required SessionsController catalog,
  required ProjectContextsController contexts,
}) async {
  final profile = catalog.selectedProfile;
  if (profile == null) return;
  final before = contexts.active;
  final router = GoRouter.of(context);
  final routes = router.routeInformationProvider;
  var moved = false;
  void navigated() => moved = true;
  routes.addListener(navigated);
  try {
    await showProjectPicker(context, catalog: catalog, contexts: contexts);
  } finally {
    routes.removeListener(navigated);
  }
  final after = contexts.active;
  final currentProfile = catalog.selectedProfile;
  if (!context.mounted ||
      moved ||
      currentProfile == null ||
      !profile.sameBinding(currentProfile) ||
      after == null ||
      after == before) {
    return;
  }
  final view = contexts.viewOf(after);
  router.go(
    view == null
        ? '/sessions'
        : Uri(pathSegments: ['', 's', profile.id, view.nativeId]).toString(),
  );
}

/// Opens the project picker of the selected server: full screen on a
/// compact window, a centered dialog otherwise. It closes itself once a
/// project opens or the server changes.
Future<void> showProjectPicker(
  BuildContext context, {
  required SessionsController catalog,
  required ProjectContextsController contexts,
}) => _showPicker(
  context,
  ProjectPickerDialog(catalog: catalog, contexts: contexts),
);

Future<void> _showPicker(BuildContext context, ProjectPickerDialog picker) {
  final compact = WindowSizeClass.fromWidth(
    MediaQuery.sizeOf(context).width,
  ).isCompact;
  return showDialog<void>(
    context: context,
    builder: (context) {
      if (compact) return Dialog.fullscreen(child: picker);
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
          child: picker,
        ),
      );
    },
  );
}

/// Asks for a folder of the selected server without opening it (#677). The
/// folder [excluded] cannot be chosen. Null when nothing was chosen.
Future<String?> chooseProjectFolder(
  BuildContext context, {
  required SessionsController catalog,
  required ProjectContextsController contexts,
  String? excluded,
}) async {
  String? chosen;
  await _showPicker(
    context,
    ProjectPickerDialog(
      catalog: catalog,
      contexts: contexts,
      choose: (directory) => chosen = directory,
      excluded: excluded,
    ),
  );
  return chosen;
}

/// The picker's content: one search field over the known projects and the
/// server's folders, a directory browser in the same dialog and one Open
/// folder action, for the folder shown or for a typed absolute path.
class ProjectPickerDialog extends StatefulWidget {
  const ProjectPickerDialog({
    super.key,
    required this.catalog,
    required this.contexts,
    this.choose,
    this.excluded,
  });

  final SessionsController catalog;
  final ProjectContextsController contexts;

  /// Takes the chosen folder instead of opening it; see
  /// [ProjectPickerController.choose].
  final ValueChanged<String>? choose;
  final String? excluded;

  @override
  State<ProjectPickerDialog> createState() => _ProjectPickerDialogState();
}

class _ProjectPickerDialogState extends State<ProjectPickerDialog> {
  late final ProjectPickerController _picker;
  final _field = TextEditingController();
  final _focus = FocusNode(debugLabel: 'project-picker');
  final _highlighted = GlobalKey(debugLabel: 'project-picker-highlight');
  final _scroll = ScrollController();
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _picker = ProjectPickerController(
      catalog: widget.catalog,
      contexts: widget.contexts,
      choose: widget.choose,
      excluded: widget.excluded,
    )..addListener(_changed);
    _picker.start();
  }

  void _changed() {
    if (_picker.dismissed) _close();
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _picker
      ..removeListener(_changed)
      ..dispose();
    _field.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _open(ProjectPickerEntry entry) async {
    if (await _picker.open(entry)) _close();
  }

  Future<void> _openPath(String path, {bool typed = false}) async {
    if (await _picker.openPath(path, typed: typed)) _close();
  }

  /// A new query highlights its first result, so the list shows its top.
  void _queryChanged(String value) {
    _picker.setQuery(value);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Moves the highlight and keeps the highlighted result in view.
  void _move(int delta) {
    final before = _picker.highlight;
    _picker.moveHighlight(delta);
    // A wrap moves the other way than the key: follow the movement.
    final down = _picker.highlight > before;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _highlighted.currentContext;
      if (target == null || !mounted) return;
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: down
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// Opens what is in sight: the folder shown, or the typed path.
  VoidCallback? get _openFolder {
    if (_picker.opening) return null;
    if (_picker.browsing) {
      final shown = _picker.browseDirectory;
      return shown == null ? null : () => unawaited(_openPath(shown));
    }
    return _picker.canOpenPath
        ? () => unawaited(_openPath(_picker.query, typed: true))
        : null;
  }

  /// Enter or the keyboard's Go opens the highlighted result, or the typed
  /// absolute path when nothing matches it, or the folder shown. An unfinished
  /// IME composition never submits.
  void _submit() {
    if (_field.value.composing.isValid) return;
    if (_picker.browsing) return _openFolder?.call();
    final results = _picker.results;
    if (results.isNotEmpty) {
      unawaited(_open(results[_picker.highlight.clamp(0, results.length - 1)]));
    } else if (_picker.canOpenPath) {
      unawaited(_openPath(_picker.query, typed: true));
    }
  }

  /// Tab completes the field to the highlighted result's full path.
  void _complete() {
    final path = _picker.completion();
    if (path == null) return;
    _field.value = TextEditingValue(
      text: path,
      selection: TextSelection.collapsed(offset: path.length),
    );
    _queryChanged(path);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_picker, widget.contexts]),
      builder: (context, _) {
        final failure = switch (_picker.failure) {
          ProjectPickerFailure.none => null,
          ProjectPickerFailure.search ||
          ProjectPickerFailure.browse => l10n.chatFailedToLoadDirectories,
          ProjectPickerFailure.excluded => l10n.sessionMoveSame,
          ProjectPickerFailure.open => switch (_picker.refusal) {
            ProjectContextNotice.capacity => l10n.projectsCapacity,
            ProjectContextNotice.unavailable => l10n.projectsUnavailable,
            _ => l10n.workspaceFailedToOpenProjectContext(_picker.failedPath),
          },
        };
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): _close,
            // Of the results, which the folder browser hides.
            if (!_picker.browsing) ...{
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _move(-1),
              const SingleActivator(
                LogicalKeyboardKey.keyN,
                control: true,
              ): () =>
                  _move(1),
              const SingleActivator(
                LogicalKeyboardKey.keyP,
                control: true,
              ): () =>
                  _move(-1),
              const SingleActivator(LogicalKeyboardKey.tab): _complete,
            },
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.choose == null
                            ? l10n.chatChooseDirectory
                            : l10n.sessionMoveAction,
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('project-picker-close'),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      onPressed: _close,
                      icon: const Icon(Symbols.close),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('project-picker-field'),
                  controller: _field,
                  focusNode: _focus,
                  autofocus: true,
                  textInputAction: TextInputAction.go,
                  onChanged: _queryChanged,
                  // The default completion would commit an unfinished IME
                  // composition before the submit could see it.
                  onEditingComplete: () {},
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    hintText: l10n.workspaceProjectHint,
                    labelText: l10n.workspaceFilterDirs,
                    prefixIcon: const Icon(Symbols.search),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_picker.browsing)
                      TextButton.icon(
                        key: const ValueKey('project-picker-search'),
                        onPressed: _picker.stopBrowsing,
                        icon: const Icon(Symbols.arrow_back),
                        label: Text(l10n.workspaceFilterDirs),
                      )
                    else
                      TextButton.icon(
                        key: const ValueKey('project-picker-browse'),
                        onPressed: _picker.startBrowsing,
                        icon: const Icon(Symbols.folder_open),
                        label: Text(l10n.workspaceBrowseDirs),
                      ),
                    FilledButton.tonal(
                      key: const ValueKey('project-picker-open-folder'),
                      onPressed: _openFolder,
                      child: Text(
                        widget.choose == null
                            ? l10n.workspaceOpenFolder
                            : l10n.sessionMoveChoose,
                      ),
                    ),
                  ],
                ),
                if (_picker.searching ||
                    _picker.opening ||
                    _picker.browseLoading)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: AppIndeterminateBar(),
                  ),
                if (failure != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      failure,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                const SizedBox(height: 8),
                Expanded(
                  child: _picker.browsing ? _browser(context) : _list(context),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _list(BuildContext context) {
    final l10n = context.v2L10n;
    final results = _picker.results;
    if (results.isEmpty) {
      return Center(child: Text(l10n.chatChooseFolderOpen));
    }
    final active = widget.contexts.active;
    // The results are bounded, so every row is built (a lazy list would
    // not build a far row) and the highlighted one can always be revealed.
    return SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, entry) in results.indexed)
            _result(context, entry, index == _picker.highlight, active),
        ],
      ),
    );
  }

  Widget _result(
    BuildContext context,
    ProjectPickerEntry entry,
    bool highlighted,
    String? active,
  ) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    return KeyedSubtree(
      key: highlighted ? _highlighted : null,
      child: AccentedRow(
        selected: highlighted,
        child: ListTile(
          key: ValueKey('project-picker-${entry.directory}'),
          dense: true,
          selected: entry.directory == active,
          leading: ProjectIconView(
            source: entry.icon,
            fallback: switch (entry.source) {
              ProjectPickerSource.open => Symbols.folder_special,
              ProjectPickerSource.closed => Symbols.history,
              ProjectPickerSource.server => Symbols.folder,
              ProjectPickerSource.found => Symbols.search,
            },
          ),
          title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: StartEllipsisPath(
            entry.directory,
            style: theme.textTheme.bodySmall,
          ),
          trailing:
              entry.source == ProjectPickerSource.closed &&
                  widget.choose == null
              ? IconButton(
                  key: ValueKey('project-picker-forget-${entry.directory}'),
                  tooltip: l10n.workspaceRemoveFromHistory(entry.name),
                  onPressed: _picker.opening
                      ? null
                      : () => _picker.forget(entry.directory),
                  icon: const Icon(Symbols.close),
                )
              : null,
          onTap: _picker.opening ? null : () => _open(entry),
        ),
      ),
    );
  }

  Widget _browser(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final directory = _picker.browseDirectory;
    final parent = directory == null ? null : serverPathParent(directory);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (directory != null)
          Text(
            l10n.workspaceCurrentDirectory(directory),
            textDirection: TextDirection.ltr,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
        Expanded(
          child: ListView(
            children: [
              if (parent != null)
                ListTile(
                  key: const ValueKey('project-picker-up'),
                  dense: true,
                  leading: const Icon(Symbols.arrow_upward),
                  title: const Text('..', textDirection: TextDirection.ltr),
                  onTap: _picker.browseUp,
                ),
              for (final folder in _picker.browseEntries)
                ListTile(
                  key: ValueKey('project-picker-folder-$folder'),
                  dense: true,
                  leading: const Icon(Symbols.folder),
                  title: Text(
                    serverPathName(folder),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _picker.browse(folder),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
