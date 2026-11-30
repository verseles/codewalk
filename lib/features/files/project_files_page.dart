import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/rendering/message_render_budget.dart';
import '../../shared/rendering/render_code_block.dart';
import '../../shared/rendering/render_highlight_theme.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/theme/opencode_theme_presets.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'project_file_text.dart';
import 'project_files_controller.dart';

/// Opens the read-only files of a session's project (#289): full screen on a
/// compact window, a large dialog otherwise. [search] focuses Quick Open.
/// When [owner] changes and [current] gives other files than [files], the
/// session moved to another project and the browser says so instead of
/// showing what it read; none at all (a reconnect) changes nothing.
Future<void> showProjectFiles(
  BuildContext context,
  ProjectFiles files, {
  Listenable? owner,
  ProjectFiles? Function()? current,
  bool search = false,
  String? file,
}) {
  final compact = WindowSizeClass.fromWidth(
    MediaQuery.sizeOf(context).width,
  ).isCompact;
  final openedAt = GoRouter.maybeOf(
    context,
  )?.routerDelegate.currentConfiguration.uri;
  return showDialog<void>(
    context: context,
    builder: (context) {
      final view = ProjectFilesView(
        files: files,
        owner: owner,
        current: current,
        focusSearch: search,
        initialFile: file,
        openedAt: openedAt,
      );
      if (compact) return Dialog.fullscreen(child: view);
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 760),
          child: view,
        ),
      );
    },
  );
}

class ProjectFilesView extends StatefulWidget {
  const ProjectFilesView({
    super.key,
    required this.files,
    this.owner,
    this.current,
    this.focusSearch = false,
    this.initialFile,
    this.openedAt,
  });

  final ProjectFiles files;
  final Listenable? owner;
  final ProjectFiles? Function()? current;
  final bool focusSearch;

  /// A project-relative file shown at once, as an answer's file link asks.
  final String? initialFile;

  /// Where the app was when the browser was asked for; once it is elsewhere
  /// the browser closes.
  final Uri? openedAt;

  @override
  State<ProjectFilesView> createState() => _ProjectFilesViewState();
}

class _ProjectFilesViewState extends State<ProjectFilesView> {
  late final _controller = () {
    final controller = ProjectFilesController(widget.files)..start();
    if (widget.initialFile case final file?) controller.open(file);
    return controller;
  }();
  final _search = TextEditingController();
  bool _wide = true;
  bool _stale = false;

  // The folder shown from Quick Open, scrolled to once its row is built.
  final _revealKey = GlobalKey();
  final _tree = ScrollController();
  bool _revealPending = false;
  int _revealJumps = 0;

  // Each jump refines the estimate with the rows built near it, so a few
  // reach a row past rows of other heights.
  static const _maxRevealJumps = 6;

  // The revealed folder's row and the tree's row count, from the last build.
  (int, int)? _revealRow;

  // The viewer of the shown file, kept while that file and the layout stay
  // the same so a Quick Open keystroke does not highlight it again.
  (ProjectFileView, bool)? _viewerFor;
  Widget? _viewer;

  @override
  void initState() {
    super.initState();
    widget.owner?.addListener(_ownerChanged);
  }

  // Where the app was when the browser opened; going elsewhere closes it.
  GoRouterDelegate? _router;
  Uri? _openedAt;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context)?.routerDelegate;
    if (router == _router) return;
    _router?.removeListener(_routeChanged);
    _router = router?..addListener(_routeChanged);
    _openedAt ??= widget.openedAt ?? router?.currentConfiguration.uri;
    // The app may have moved before this first build.
    _routeChanged();
  }

  void _routeChanged() {
    final router = _router;
    if (router == null || router.currentConfiguration.uri == _openedAt) return;
    // A link took the app to another place under the dialog: the browser
    // belongs to the conversation that was shown, so it closes.
    router.removeListener(_routeChanged);
    _router = null;
    _controller.halt();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final route = mounted ? ModalRoute.of(context) : null;
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void didUpdateWidget(ProjectFilesView old) {
    super.didUpdateWidget(old);
    if (old.owner != widget.owner) {
      old.owner?.removeListener(_ownerChanged);
      widget.owner?.addListener(_ownerChanged);
    }
  }

  void _ownerChanged() {
    final next = widget.current?.call();
    if (_stale || next == null || identical(next, widget.files)) return;
    _controller.halt();
    setState(() => _stale = true);
  }

  @override
  void dispose() {
    widget.owner?.removeListener(_ownerChanged);
    _router?.removeListener(_routeChanged);
    _controller.dispose();
    _search.dispose();
    _tree.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    // On a compact window the results take the place of the shown file.
    if (!_wide && value.trim().isNotEmpty) _controller.closeFile();
    _controller.search(value);
  }

  void _activate(FileEntry entry) {
    if (entry.kind.known != FileKind.directory) {
      _controller.open(entry.ref.path);
    } else if (_controller.query.isEmpty) {
      _controller.toggle(entry.ref.path);
    } else {
      _search.clear();
      _revealPending = true;
      _revealJumps = 0;
      _controller.reveal(entry.ref.path);
    }
  }

  void _retry(String? path) {
    // A folder read again on the way to a revealed one brings it into view
    // once it can be shown.
    if (_controller.onRevealPath(path)) {
      _revealPending = true;
      _revealJumps = 0;
    }
    _controller.retry(path);
  }

  void _scrollToRevealed() {
    if (!_revealPending) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleReveal());
  }

  /// Brings the revealed folder into view once: at once when its row is
  /// built, after a jump near it when the list has not built it yet.
  void _settleReveal() {
    if (!mounted || !_revealPending) return;
    final row = _revealKey.currentContext;
    if (row != null) {
      _revealPending = false;
      unawaited(Scrollable.ensureVisible(row, alignment: 0.3));
      return;
    }
    final target = _revealRow;
    if (target == null) {
      // A folder above it is still being read: the next build tries again.
      // Nothing left to read means the folder cannot be shown.
      if (!_controller.reading) _revealPending = false;
      return;
    }
    if (!_tree.hasClients || _revealJumps >= _maxRevealJumps) {
      _revealPending = false;
      return;
    }
    final position = _tree.position;
    final average =
        (position.maxScrollExtent + position.viewportDimension) / target.$2;
    _revealJumps++;
    _tree.jumpTo(
      (target.$1 * average - position.viewportDimension * 0.3).clamp(
        0,
        position.maxScrollExtent,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleReveal());
  }

  Widget _viewerOf(ProjectFileView view, {required bool wide}) {
    final cached = _viewerFor;
    if (cached != null && identical(cached.$1, view) && cached.$2 == wide) {
      return _viewer!;
    }
    _viewerFor = (view, wide);
    return _viewer = _FileViewer(
      key: ValueKey('files-viewer-${view.path}'),
      view: view,
      onBack: wide ? null : _controller.closeFile,
      onRetry: () => _controller.open(view.path),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = _wide = constraints.maxWidth >= 720;
            final file = _controller.file;
            final list = _FileList(
              controller: _controller,
              onActivate: _activate,
              revealKey: _revealKey,
              scroll: _tree,
              onRows: (reveal, count) =>
                  _revealRow = reveal == null ? null : (reveal, count),
              onRetry: _retry,
            );
            _scrollToRevealed();
            final Widget body;
            if (_stale) {
              body = _Notice(text: l.filesStale);
            } else if (wide) {
              body = Row(
                children: [
                  SizedBox(width: 340, child: list),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: file == null
                        ? const SizedBox.shrink()
                        : _viewerOf(file, wide: true),
                  ),
                ],
              );
            } else {
              body = file == null ? list : _viewerOf(file, wide: false);
            }
            // System Back and Escape leave a file shown on a compact window
            // before they close the browser.
            return PopScope(
              canPop: wide || file == null || _stale,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) _controller.closeFile();
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 12, 4),
                    child: Row(
                      children: [
                        IconButton(
                          key: const ValueKey('files-close'),
                          icon: const Icon(Symbols.close),
                          tooltip: l.filesClose,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          l.filesTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(width: 16),
                        if (widget.files.canFind && !_stale)
                          Expanded(
                            child: TextField(
                              key: const ValueKey('files-search'),
                              controller: _search,
                              autofocus: widget.focusSearch,
                              onChanged: _onSearch,
                              decoration: InputDecoration(
                                isDense: true,
                                prefixIcon: const Icon(
                                  Symbols.search,
                                  size: 20,
                                ),
                                hintText: l.filesSearchHint,
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: body),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Quick Open results when a name is searched, the folder tree otherwise.
class _FileList extends StatelessWidget {
  const _FileList({
    required this.controller,
    required this.onActivate,
    required this.revealKey,
    required this.scroll,
    required this.onRows,
    required this.onRetry,
  });
  final ProjectFilesController controller;
  final ValueChanged<FileEntry> onActivate;
  final GlobalKey revealKey;
  final ScrollController scroll;

  /// The revealed folder's row index (null when not in the tree) and the
  /// number of rows, after each tree build.
  final void Function(int? reveal, int count) onRows;

  /// Reads a folder again after it failed (the root when null).
  final ValueChanged<String?> onRetry;

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    if (controller.query.isNotEmpty) {
      if (controller.searching) {
        return const Center(child: AppIndeterminateRing());
      }
      if (controller.searchFailure != null) {
        return _Notice(text: l.filesSearchFailed);
      }
      final results = controller.results ?? const <FileEntry>[];
      if (results.isEmpty) return _Notice(text: l.filesNoResults);
      // Each query keeps its own place; a new one starts at the top.
      return ListView(
        key: PageStorageKey<String>('files-results-${controller.query}'),
        children: [
          for (final entry in results)
            _EntryTile(
              entry: entry,
              depth: 0,
              label: entry.ref.path,
              selected: controller.file?.path == entry.ref.path,
              onTap: () => onActivate(entry),
            ),
        ],
      );
    }
    final rows = <Widget>[];
    int? revealIndex;
    void addFolder(String? path, int depth) {
      final folder = controller.folder(path);
      final indent = _EntryTile.indent(depth);
      if (folder.loading) {
        rows.add(
          Center(
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: 8 + indent),
              child: const AppIndeterminateBar(),
            ),
          ),
        );
        return;
      }
      if (folder.failure != null) {
        rows.add(
          ListTile(
            dense: true,
            contentPadding: EdgeInsetsDirectional.only(
              start: 8 + indent,
              end: 8,
            ),
            // One line, like every row: the tree's rows share one height.
            title: Text(
              l.filesFolderFailed,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              icon: const Icon(Symbols.refresh, size: 20),
              tooltip: l.filesRetry,
              onPressed: () => onRetry(path),
            ),
          ),
        );
        return;
      }
      final entries = folder.entries;
      if (entries == null) return;
      if (entries.isEmpty) {
        rows.add(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: 16 + indent, end: 16),
              child: Text(
                l.filesEmptyFolder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        );
        return;
      }
      for (final entry in entries) {
        final directory = entry.kind.known == FileKind.directory;
        final open = directory && controller.expanded(entry.ref.path);
        final revealed = directory && controller.revealed(entry.ref.path);
        final tile = _EntryTile(
          entry: entry,
          depth: depth,
          label: projectFileName(entry.ref.path, windows: controller.windows),
          expanded: open,
          selected: revealed || controller.file?.path == entry.ref.path,
          onTap: () => onActivate(entry),
        );
        if (revealed) revealIndex = rows.length;
        rows.add(revealed ? KeyedSubtree(key: revealKey, child: tile) : tile);
        if (open) addFolder(entry.ref.path, depth + 1);
      }
    }

    addFolder(null, 0);
    onRows(revealIndex, rows.length);
    // Every row is as tall as a name row, so a row's place in the list is
    // its index times that height: a folder revealed far down is reached in
    // one jump, whatever was opened above it.
    return ListView(
      key: const PageStorageKey<String>('files-tree'),
      controller: scroll,
      prototypeItem: const ListTile(
        dense: true,
        leading: Icon(Symbols.folder, size: 20),
        title: Text('x'),
      ),
      children: rows,
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.depth,
    required this.label,
    required this.onTap,
    this.expanded = false,
    this.selected = false,
  });

  final FileEntry entry;
  final int depth;
  final String label;
  final bool expanded;
  final bool selected;
  final VoidCallback onTap;

  /// The start inset of a row [depth] folders down, capped so a deep tree
  /// still leaves its names room in the list.
  static double indent(int depth) => math.min(depth, 8) * 16.0;

  @override
  Widget build(BuildContext context) {
    final directory = entry.kind.known == FileKind.directory;
    return Semantics(
      container: true,
      expanded: directory ? expanded : null,
      child: ListTile(
        key: ValueKey('files-entry-${entry.ref.path}'),
        dense: true,
        selected: selected,
        contentPadding: EdgeInsetsDirectional.only(
          start: 8 + indent(depth),
          end: 8,
        ),
        leading: Icon(
          directory
              ? (expanded ? Symbols.folder_open : Symbols.folder)
              : Symbols.description,
          size: 20,
        ),
        title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
      ),
    );
  }
}

class _FileViewer extends StatefulWidget {
  const _FileViewer({
    super.key,
    required this.view,
    required this.onBack,
    required this.onRetry,
  });
  final ProjectFileView view;
  final VoidCallback? onBack;

  /// Reads the file again, offered when its read failed for a reason that
  /// may pass (a reconnect, a timeout), not when it is gone or too large.
  final VoidCallback onRetry;

  @override
  State<_FileViewer> createState() => _FileViewerState();
}

class _FileViewerState extends State<_FileViewer> {
  // Its own controller: the route's primary one is not attached on desktop.
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final onBack = widget.onBack;
    return Column(
      key: const ValueKey('files-viewer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 12, 4),
          child: Row(
            children: [
              if (onBack != null)
                IconButton(
                  key: const ValueKey('files-back'),
                  icon: const Icon(Symbols.arrow_back),
                  tooltip: l.filesBack,
                  onPressed: onBack,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.view.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _content(context, l)),
      ],
    );
  }

  Widget _content(BuildContext context, V2Localizations l) {
    final view = widget.view;
    if (view.loading) return const Center(child: AppIndeterminateRing());
    if (view.failure case final failure?) {
      final retry = switch (failure) {
        ProjectFileFailure.notFound ||
        ProjectFileFailure.tooLarge ||
        ProjectFileFailure.invalid => false,
        _ => true,
      };
      return _Notice(
        text: _failureText(l, failure),
        action: retry
            ? TextButton(
                key: const ValueKey('files-retry-file'),
                onPressed: widget.onRetry,
                child: Text(l.filesRetry),
              )
            : null,
      );
    }
    final text = view.text!;
    switch (text.kind) {
      case ProjectFileTextKind.empty:
        return _Notice(text: l.filesEmptyFile);
      case ProjectFileTextKind.binary:
        return _Notice(text: l.filesBinary);
      case ProjectFileTextKind.unknownEncoding:
        return _Notice(text: l.filesUnknownEncoding);
      case ProjectFileTextKind.text:
        break;
    }
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall!.copyWith(
      fontFamily: 'monospace',
      height: 1.45,
      // The highlight theme's root takes this; without it the code would sit
      // on a white box in a dark theme.
      backgroundColor: Colors.transparent,
    );
    final tokens =
        theme.extension<OpenCodeThemeTokens>() ??
        classicThemeTokensFrom(theme.colorScheme);
    final language = text.language;
    final Widget code =
        language != null &&
            text.text.length <= MessageRenderBudget.codeHighlightMaxChars
        ? HighlightedCode(
            text.text,
            language: language,
            theme: buildV2HighlightTheme(
              tokens: tokens,
              brightness: theme.brightness,
              baseStyle: style,
            ),
            style: style,
          )
        : Text(text.text, style: style);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (text.truncated)
          Container(
            color: theme.colorScheme.surfaceContainerHigh,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(l.filesTruncated, style: theme.textTheme.bodySmall),
          ),
        Expanded(
          // Source reads left to right in every language.
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SelectionArea(
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  key: const ValueKey('files-text'),
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: code,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _failureText(V2Localizations l, ProjectFileFailure failure) =>
      switch (failure) {
        ProjectFileFailure.tooLarge => l.filesTooLarge,
        ProjectFileFailure.notFound => l.filesNotFound,
        _ => l.filesReadFailed,
      };
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (action case final action?) ...[const SizedBox(height: 8), action],
        ],
      ),
    ),
  );
}
