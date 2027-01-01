import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../features/files/project_file_editor_controller.dart';
import '../features/files/project_file_export.dart';
import '../features/files/project_file_tree.dart';
import '../features/files/project_files_controller.dart';
import '../features/files/project_files_memory.dart';
import '../features/files/project_files_page.dart';
import '../features/sessions/session_live_controller.dart';
import '../shared/l10n/l10n_context.dart';
import '../shared/sessions/session_project_files.dart';
import 'app_preferences_controller.dart';
import 'pane_resize_handle.dart';
import 'resizable_session_pane.dart';
import 'workspace_chrome_controller.dart';

/// The project files sidebar of a wide workspace (#588), on the start side of
/// the [chat]: shown when the workspace [enabled] it (see [fits]), the shown
/// conversation's harness reads its project's files and the user did not
/// hide it. Its handle resizes it at once within 160–500 (280 by default),
/// saves the width when the drag ends and restores the default on a double
/// tap; the chat keeps at least 320 by narrowing the shown sidebar, never the
/// saved width. Otherwise the [chat] has the whole width, in the same place
/// of the tree, so showing or hiding the sidebar keeps the conversation.
class ProjectFilesSidebarFrame extends StatefulWidget {
  const ProjectFilesSidebarFrame({
    super.key,
    required this.enabled,
    required this.chat,
  });

  final bool enabled;
  final Widget chat;

  /// The narrowest workspace with the sidebar, as in v1: by width, never by
  /// platform, so a wide tablet or desktop mode has it as well.
  static const minWorkspaceWidth = 1100.0;

  static bool fits(double workspaceWidth) =>
      workspaceWidth >= minWorkspaceWidth;

  @override
  State<ProjectFilesSidebarFrame> createState() =>
      _ProjectFilesSidebarFrameState();
}

class _ProjectFilesSidebarFrameState extends State<ProjectFilesSidebarFrame> {
  /// The width while a drag is in progress, before it is saved.
  double? _dragging;

  @override
  void didUpdateWidget(ProjectFilesSidebarFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A workspace narrowed below the sidebar mid-drag drops the unsaved width.
    if (!widget.enabled) _dragging = null;
  }

  double _saved(AppPreferencesController? preferences) =>
      preferences?.filePaneWidth ?? AppPreferencesController.filePaneDefault;

  void _drag(double delta, double saved, double limit) {
    // Start at the visible edge, even when the saved width no longer fits.
    final current = min(_dragging ?? saved, limit);
    final next = (current + delta).clamp(
      AppPreferencesController.filePaneMin,
      limit,
    );
    if (next != current) setState(() => _dragging = next);
  }

  void _end(AppPreferencesController? preferences) {
    final width = _dragging;
    if (width == null) return;
    preferences?.setFilePaneWidth(width);
    setState(() => _dragging = null);
  }

  void _reset(AppPreferencesController? preferences) {
    setState(() => _dragging = null);
    preferences?.setFilePaneWidth(null);
  }

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferencesController?>();
    // Only the shown conversation matters here: the chrome controller also
    // notifies on every event of every warm conversation.
    final live = context
        .select<WorkspaceChromeController?, SessionLiveController?>(
          (chrome) => chrome?.activeLive,
        );
    return _LiveProjectFiles(
      live: live,
      builder: (context, files) {
        final shown =
            widget.enabled &&
            live != null &&
            files != null &&
            !(preferences?.filePaneHidden ?? false);
        // A handle that left mid-drag never reports its end.
        if (!shown) _dragging = null;
        return LayoutBuilder(
          builder: (context, box) {
            final saved = _saved(preferences);
            final room =
                box.maxWidth -
                ResizableSessionPane.chatMin -
                PaneResizeHandle.thickness;
            final limit = room.clamp(
              AppPreferencesController.filePaneMin,
              AppPreferencesController.filePaneMax,
            );
            final width = min(_dragging ?? saved, limit);
            return Row(
              children: [
                if (shown) ...[
                  SizedBox(
                    key: const ValueKey('workspace-files-sidebar'),
                    width: width,
                    child: ProjectFilesSidebar(
                      key: ObjectKey(files),
                      files: files,
                      live: live,
                      preferences: preferences,
                    ),
                  ),
                  PaneResizeHandle(
                    key: const ValueKey('workspace-files-sidebar-handle'),
                    label: context.v2L10n.filesTitle,
                    shown: width,
                    saved: width,
                    min: AppPreferencesController.filePaneMin,
                    max: limit,
                    dragging: _dragging != null,
                    onDrag: (delta) => _drag(delta, saved, limit),
                    onEnd: () => _end(preferences),
                    onReset: () => _reset(preferences),
                    onStep: (delta) {
                      final next = min(width + delta, limit);
                      if (next != width) preferences?.setFilePaneWidth(next);
                    },
                  ),
                ],
                Expanded(
                  key: const ValueKey('workspace-files-sidebar-chat'),
                  child: widget.chat,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// The toolbar's toggle that shows or hides the files sidebar; nothing when
/// the shown conversation reads no project files.
class ProjectFilesSidebarToggle extends StatelessWidget {
  const ProjectFilesSidebarToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferencesController?>();
    // Only the shown conversation matters here: the chrome controller also
    // notifies on every event of every warm conversation.
    final live = context
        .select<WorkspaceChromeController?, SessionLiveController?>(
          (chrome) => chrome?.activeLive,
        );
    return _LiveProjectFiles(
      live: live,
      builder: (context, files) {
        if (files == null || preferences == null) {
          return const SizedBox.shrink();
        }
        final hidden = preferences.filePaneHidden;
        final l = context.v2L10n;
        return IconButton(
          key: const ValueKey('workspace-files-sidebar-toggle'),
          tooltip: hidden ? l.filesSidebarShow : l.filesSidebarHide,
          isSelected: !hidden,
          icon: Icon(
            hidden ? Symbols.left_panel_open : Symbols.left_panel_close,
          ),
          onPressed: () => preferences.setFilePaneHidden(!hidden),
        );
      },
    );
  }
}

/// The project tree of the shown conversation, read one folder at a time. A
/// folder opens or closes in place; a file opens in the Files dialog, already
/// revealed in its tree (#587), and stays marked here.
class ProjectFilesSidebar extends StatefulWidget {
  const ProjectFilesSidebar({
    super.key,
    required this.files,
    required this.live,
    this.preferences,
  });

  final ProjectFiles files;
  final SessionLiveController live;
  final AppPreferencesController? preferences;

  @override
  State<ProjectFilesSidebar> createState() => _ProjectFilesSidebarState();
}

class _ProjectFilesSidebarState extends State<ProjectFilesSidebar> {
  late final _slot = context.read<ProjectFilesMemory?>()?.slot(
    widget.live.profile,
    widget.files.root,
    sidebar: true,
  );
  late final ProjectFilesController _controller;
  late final ProjectTreeScroll _scroll;
  String? _opened;

  @override
  void initState() {
    super.initState();
    final place = _slot?.place;
    _opened = place?.active;
    _scroll = ProjectTreeScroll(place?.scroll);
    _controller = ProjectFilesController(
      widget.files,
      expanded: place?.folders ?? const [],
    )..start();
  }

  // Another conversation's sidebar may start before this one is disposed.
  @override
  void deactivate() {
    _slot?.keep(
      ProjectFilesPlace(
        folders: _controller.openFolders,
        scroll: _scroll.offset,
        active: _opened,
      ),
    );
    super.deactivate();
  }

  void _restoreScroll() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _scroll.settle(
      ready: !_controller.reading && _controller.folder(null).entries != null,
    );
  });

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _activate(FileEntry entry) {
    if (entry.kind.known == FileKind.directory) {
      _controller.toggle(entry.ref.path);
      return;
    }
    setState(() => _opened = entry.ref.path);
    _open(file: entry.ref.path);
  }

  void _entryMenu(BuildContext context, FileEntry entry, Offset at) {
    final path = entry.ref.path;
    unawaited(
      showProjectEntryMenu(
        context,
        files: widget.files,
        path: path,
        directory: entry.kind.known == FileKind.directory,
        mentionFile: widget.live.draft.mentionFile,
        actions: projectFileActions(context, widget.files, path),
        at: at,
        onAction: (action) {
          if (!mounted) return;
          unawaited(
            exportProjectFile(
              this.context,
              files: widget.files,
              path: path,
              action: action,
            ),
          );
        },
      ),
    );
  }

  void _open({String? file, bool search = false}) {
    final live = widget.live;
    unawaited(
      showProjectFiles(
        context,
        widget.files,
        owner: live,
        current: () => live.projectFiles,
        writer: live.keptProjectFileWriter,
        currentWriter: () => live.keptProjectFileWriter,
        preferences: widget.preferences,
        profile: live.profile,
        mentionFile: () => live.draft.mentionFile,
        onAddToChat: (snippet) =>
            insertProjectFileSnippetIntoDraft(live.draft, snippet),
        search: search,
        file: file,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l.filesTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                key: const ValueKey('files-sidebar-reload'),
                tooltip: l.filesReload,
                icon: const Icon(Symbols.refresh, size: 20),
                onPressed: () {
                  _scroll.takeOver();
                  _controller.refresh();
                },
              ),
              if (widget.files.canFind)
                IconButton(
                  key: const ValueKey('files-sidebar-search'),
                  tooltip: l.filesSearchHint,
                  icon: const Icon(Symbols.search, size: 20),
                  onPressed: () => _open(search: true),
                ),
              if (widget.preferences case final preferences?)
                IconButton(
                  key: const ValueKey('files-sidebar-hide'),
                  tooltip: l.filesSidebarHide,
                  icon: const Icon(Symbols.left_panel_close, size: 20),
                  onPressed: () => preferences.setFilePaneHidden(true),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => ListenableBuilder(
              listenable: _controller,
              builder: (context, _) {
                _restoreScroll();
                return ProjectFileTree(
                  controller: _controller,
                  activePath: _opened,
                  onActivate: _activate,
                  scroll: _scroll,
                  onRetry: _controller.retry,
                  entryKeyPrefix: 'files-sidebar-entry-',
                  onMenu: _entryMenu,
                  // A narrow pane keeps about 100 px for the icon and name,
                  // beside the row's button.
                  maxIndentDepth: ((box.maxWidth - 148) / 16).floor().clamp(
                    1,
                    8,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// Builds with the project files the [live] conversation keeps (see
/// [SessionLiveController.keptProjectFiles], so a reconnect does not make
/// the sidebar flicker), rebuilding only when they change, not on each event
/// of the conversation.
class _LiveProjectFiles extends StatefulWidget {
  const _LiveProjectFiles({required this.live, required this.builder});

  final SessionLiveController? live;
  final Widget Function(BuildContext context, ProjectFiles? files) builder;

  @override
  State<_LiveProjectFiles> createState() => _LiveProjectFilesState();
}

class _LiveProjectFilesState extends State<_LiveProjectFiles> {
  ProjectFiles? _files;

  @override
  void initState() {
    super.initState();
    widget.live?.addListener(_changed);
    _files = widget.live?.keptProjectFiles;
  }

  @override
  void didUpdateWidget(_LiveProjectFiles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.live, widget.live)) return;
    oldWidget.live?.removeListener(_changed);
    widget.live?.addListener(_changed);
    _files = widget.live?.keptProjectFiles;
  }

  @override
  void dispose() {
    widget.live?.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final live = widget.live;
    final next = live == null || live.disposed ? null : live.keptProjectFiles;
    if (!identical(next, _files)) setState(() => _files = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _files);
}
