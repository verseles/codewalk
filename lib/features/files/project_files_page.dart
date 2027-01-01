import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/media/audio_playback.dart';
import '../../shared/media/file_export.dart';
import '../../shared/media/video_playback.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'project_file_editor.dart';
import 'project_file_editor_controller.dart';
import 'project_file_editor_pane.dart';
import 'project_file_export.dart';
import 'project_file_tree.dart';
import 'project_files_controller.dart';
import 'project_files_memory.dart';

/// Opens the files of a session's project (#289, #290): full screen on a
/// compact window, a large dialog otherwise. [search] focuses Quick Open.
/// When [owner] changes and [current] gives other files than [files], the
/// session moved to another project and the browser says so instead of
/// showing what it read; none at all (a reconnect) changes nothing. With the
/// server's [profile] it opens where it was left (#786). [mentionFile] gives
/// what adds a file to the conversation's message, while something does.
Future<void> showProjectFiles(
  BuildContext context,
  ProjectFiles files, {
  Listenable? owner,
  ProjectFiles? Function()? current,
  ProjectFileWriter? writer,
  ProjectFileWriter? Function()? currentWriter,
  AppPreferencesController? preferences,
  bool? writesEnabled,
  bool? autosave,
  ValueChanged<bool>? onAutosaveChanged,
  bool Function(String snippet)? onAddToChat,
  EndpointProfile? profile,
  bool Function(String path)? Function()? mentionFile,
  bool search = false,
  String? file,
  int? initialLine,
  int? initialColumn,
}) {
  final compact = WindowSizeClass.fromWidth(
    MediaQuery.sizeOf(context).width,
  ).isCompact;
  final router = GoRouter.maybeOf(context);
  final config = router?.routerDelegate.currentConfiguration;
  final openedAt = config == null
      ? null
      : config.isNotEmpty
      ? router!.state.uri
      : config.isError
      ? config.uri
      : router!.routeInformationProvider.value.uri;
  final remembered = profile == null
      ? null
      : context.read<ProjectFilesMemory?>()?.slot(profile, files.root);
  return showDialog<void>(
    context: context,
    builder: (context) {
      final view = ProjectFilesView(
        files: files,
        owner: owner,
        current: current,
        writer: writer,
        currentWriter: currentWriter,
        preferences: preferences,
        writesEnabled: writesEnabled,
        autosave: autosave,
        onAutosaveChanged: onAutosaveChanged,
        onAddToChat: onAddToChat,
        mentionFile: mentionFile,
        remembered: remembered,
        focusSearch: search,
        initialFile: file,
        initialLine: initialLine,
        initialColumn: initialColumn,
        openedAt: openedAt,
      );
      if (compact) return Dialog.fullscreen(child: view);
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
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
    this.writer,
    this.currentWriter,
    this.preferences,
    this.writesEnabled,
    this.autosave,
    this.onAutosaveChanged,
    this.onAddToChat,
    this.mentionFile,
    this.remembered,
    this.autosaveDelay = const Duration(seconds: 30),
    this.focusSearch = false,
    this.initialFile,
    this.initialLine,
    this.initialColumn,
    this.openedAt,
  });

  final ProjectFiles files;
  final Listenable? owner;
  final ProjectFiles? Function()? current;

  /// Optional guarded writer port (#290, ADR-067). Null keeps the browser
  /// strictly read-only.
  final ProjectFileWriter? writer;
  final ProjectFileWriter? Function()? currentWriter;

  /// Optional preferences controller supplying live [fileWrites] and
  /// [fileAutosave] settings.
  final AppPreferencesController? preferences;

  /// Explicit override for [AppPreferencesController.fileWrites] (mainly for
  /// tests); defaults to `preferences?.fileWrites ?? false` when [writer] is
  /// provided and `false` otherwise.
  final bool? writesEnabled;

  /// Explicit override for [AppPreferencesController.fileAutosave].
  final bool? autosave;
  final ValueChanged<bool>? onAutosaveChanged;
  final bool Function(String snippet)? onAddToChat;
  final bool Function(String path)? Function()? mentionFile;

  /// Where the browser was left, and where it keeps its place on leaving.
  final ProjectFilesSlot? remembered;
  final Duration autosaveDelay;
  final bool focusSearch;

  /// A project-relative file shown at once, as an answer's file link asks.
  final String? initialFile;
  final int? initialLine;
  final int? initialColumn;

  /// Where the app was when the browser was asked for; once it is elsewhere
  /// the browser closes.
  final Uri? openedAt;

  @override
  State<ProjectFilesView> createState() => _ProjectFilesViewState();
}

enum _UnsavedChoice { save, discard, cancel }

class _ProjectFilesViewState extends State<ProjectFilesView>
    with WidgetsBindingObserver {
  late final _place = widget.remembered?.place;
  late final _controller = ProjectFilesController(
    widget.files,
    expanded: _place?.folders ?? const [],
  )..start();
  late final ProjectFileEditorController _editor = () {
    final editor = ProjectFileEditorController(
      files: widget.files,
      writer: _resolvedWriter,
      writesEnabled: _resolvedWritesEnabled,
      autosave: _resolvedAutosave,
      autosaveDelay: widget.autosaveDelay,
      playsAudio: context.read<AudioPlaybackPort?>()?.supported ?? false,
      videos: {
        ...?context.read<VideoPlaybackPort?>()?.extensions,
        ...videosHandedOver(context, widget.files),
      },
    );
    if (_place case final place?) {
      editor.restore(
        place.tabs,
        active: widget.initialFile == null ? place.active : null,
      );
    }
    if (widget.initialFile case final file?) {
      editor.open(file, line: widget.initialLine, column: widget.initialColumn);
    }
    return editor;
  }();

  final _search = TextEditingController();
  final _undoControllers = <String, UndoHistoryController>{};
  final _retiredUndoControllers = <UndoHistoryController>[];
  final _editorKey = GlobalKey<ProjectFileEditorState>();
  bool _wide = true;
  bool _stale = false;
  bool _closing = false;
  bool _discarded = false;
  bool _localAutosave = false;
  bool _localMarkdownSource = false;

  /// The dialog's own messages show inside it, not on the page behind.
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// The pictures of the Markdown files opened here (#689). It ends with the
  /// dialog, so opening Files again shows a picture made anew.
  final _images = MarkdownImageCache();

  // The folder shown from Quick Open, or the file opened from outside the
  // list, scrolled to once its row is built.
  final _revealKey = GlobalKey();
  late final _treeScroll = ProjectTreeScroll(
    _place?.scroll,
    restore: widget.initialFile == null,
    restoring: _place?.folders.isNotEmpty ?? false,
  );
  ScrollController get _tree => _treeScroll.controller;
  bool get _revealPending => _treeScroll.revealPending;
  set _revealPending(bool value) => _treeScroll.revealPending = value;
  int _revealJumps = 0;
  static const _maxRevealJumps = 6;
  (int, int)? _revealRow;

  GoRouter? _goRouter;
  GoRouterDelegate? _routerDelegate;
  Uri? _openedAt;

  ProjectFileWriter? get _resolvedWriter =>
      widget.currentWriter?.call() ?? widget.writer;

  bool get _resolvedWritesEnabled {
    if (widget.writesEnabled case final explicit?) return explicit;
    if (widget.preferences case final prefs?) return prefs.fileWrites;
    return widget.writer != null;
  }

  bool get _resolvedAutosave {
    if (widget.autosave case final explicit?) return explicit;
    if (widget.preferences case final prefs?) return prefs.fileAutosave;
    return _localAutosave;
  }

  bool get _markdownSource =>
      widget.preferences?.markdownSource ?? _localMarkdownSource;

  void _setMarkdownSource(bool value) {
    if (widget.preferences case final prefs?) {
      prefs.setMarkdownSource(value);
    } else {
      setState(() => _localMarkdownSource = value);
    }
  }

  bool get _showWriteChrome =>
      _resolvedWriter != null ||
      widget.writer != null ||
      widget.writesEnabled != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.owner?.addListener(_ownerChanged);
    widget.preferences?.addListener(_syncEditorConfig);
    _editor.addListener(_onEditorChanged);
    // A file opened from outside the list is shown in it as well (#587).
    if (widget.initialFile case final file?) {
      _revealPending = true;
      _controller.reveal(file, file: true);
    } else if (_place?.query case final query?
        when query.isNotEmpty && widget.files.canFind) {
      // Selected for Quick Open, where the next word takes its place.
      _search.value = TextEditingValue(
        text: query,
        selection: widget.focusSearch
            ? TextSelection(baseOffset: 0, extentOffset: query.length)
            : TextSelection.collapsed(offset: query.length),
      );
      _controller.search(query);
    }
  }

  @override
  void deactivate() {
    widget.remembered?.keep(
      ProjectFilesPlace(
        folders: _controller.openFolders,
        scroll: _treeScroll.offset,
        tabs: [for (final tab in _editor.tabs) tab.path],
        active: _editor.activePath,
        query: _controller.query,
      ),
    );
    super.deactivate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_closing) return;
    final goRouter = GoRouter.maybeOf(context);
    final delegate = goRouter?.routerDelegate;
    if (delegate == _routerDelegate) return;
    _routerDelegate?.removeListener(_routeChanged);
    _goRouter = goRouter;
    _routerDelegate = delegate?..addListener(_routeChanged);
    _openedAt ??= widget.openedAt ?? _currentUri(goRouter);
    _routeChanged();
  }

  Uri? _currentUri(GoRouter? router) {
    if (router == null) return null;
    final config = router.routerDelegate.currentConfiguration;
    if (config.isNotEmpty) return router.state.uri;
    if (config.isError) return config.uri;
    return router.routeInformationProvider.value.uri;
  }

  void _routeChanged() {
    final delegate = _routerDelegate;
    final current = _currentUri(_goRouter);
    if (delegate == null || current == _openedAt) return;
    delegate.removeListener(_routeChanged);
    _routerDelegate = null;
    if (!_editor.hasDirtyTabs && !_editor.hasSavingTabs) {
      _controller.halt();
      _editor.halt();
      _removeDialogRoutePostFrame();
      return;
    }
    unawaited(_handleRouteChangeWithDirtyTabs(delegate));
  }

  void _removeDialogRoutePostFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _removeDialogRoute());
  }

  void _removeDialogRoute() {
    final route = mounted ? ModalRoute.of(context) : null;
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _handleRouteChangeWithDirtyTabs(
    GoRouterDelegate delegate,
  ) async {
    if (_closing) return;
    _closing = true;
    try {
      if (_editor.autosave && !_editor.stale) {
        final ok = await _editor.flushAll();
        if (!mounted) return;
        if (ok && !_editor.hasDirtyTabs) {
          _controller.halt();
          _removeDialogRoutePostFrame();
          return;
        }
      }
      // Defer any prompt until after the active navigation frame settles.
      final frame = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!frame.isCompleted) frame.complete();
      });
      await frame.future;
      if (!mounted) return;
      if (!_editor.hasDirtyTabs && !_editor.hasSavingTabs) {
        _controller.halt();
        _removeDialogRoute();
        return;
      }
      final canSaveAll =
          !_editor.autosave &&
          _editor.tabs
              .where((t) => t.isDirty)
              .every(
                (t) => t.canSave(
                  writerAvailable: _editor.writerAvailable,
                  writesEnabled: _editor.writesEnabled,
                ),
              );
      final choice = await _askUnsaved(canSave: canSaveAll);
      if (!mounted) return;
      switch (choice) {
        case _UnsavedChoice.save:
          final ok = await _editor.flushAll();
          if (!mounted) return;
          if (ok && !_editor.hasDirtyTabs) {
            _controller.halt();
            _removeDialogRoute();
            return;
          }
          showAppSnackBar(
            _messenger.currentState,
            context.v2L10n.filesSaveFailed,
          );
        case _UnsavedChoice.discard:
          _discarded = true;
          _controller.halt();
          _editor.halt();
          _removeDialogRoute();
          return;
        case _UnsavedChoice.cancel:
        case null:
          break;
      }
      // User cancelled or save failed: keep editing safely and watch future
      // route changes from the new location.
      _openedAt = _currentUri(_goRouter);
      _routerDelegate = delegate..addListener(_routeChanged);
    } finally {
      _closing = false;
      if (mounted && !_discarded) _showUnsaved();
    }
  }

  @override
  void didUpdateWidget(ProjectFilesView old) {
    super.didUpdateWidget(old);
    if (old.owner != widget.owner) {
      old.owner?.removeListener(_ownerChanged);
      widget.owner?.addListener(_ownerChanged);
    }
    if (old.preferences != widget.preferences) {
      old.preferences?.removeListener(_syncEditorConfig);
      widget.preferences?.addListener(_syncEditorConfig);
    }
    _syncEditorConfig();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_editor.autosave || !_editor.hasDirtyTabs) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_editor.flushAll());
    }
  }

  void _syncEditorConfig() {
    _editor.updateConfig(
      writer: _resolvedWriter,
      writesEnabled: _resolvedWritesEnabled,
      autosave: _resolvedAutosave,
    );
  }

  /// Brings unsaved edits behind the tree to the front: they keep Files open.
  void _showUnsaved() {
    if (_editor.activeTab != null) return;
    final dirty = _editor.tabs.where((tab) => tab.isDirty).firstOrNull;
    if (dirty != null) _editor.activate(dirty.path);
  }

  void _ownerChanged() {
    final next = widget.current?.call();
    if (_stale || next == null) {
      _syncEditorConfig();
      return;
    }
    if (identical(next, widget.files)) {
      _syncEditorConfig();
      return;
    }
    _controller.halt();
    _showUnsaved();
    _editor.markStale();
    setState(() => _stale = true);
  }

  void _onEditorChanged() {
    // Defer disposal of closed tabs' UndoHistoryControllers until after the
    // frame unmounts their TextField / UndoHistoryState.
    final openPaths = {for (final tab in _editor.tabs) tab.path};
    final staleKeys = _undoControllers.keys
        .where((key) => !openPaths.contains(key))
        .toList();
    if (staleKeys.isEmpty) return;
    final toDispose = <UndoHistoryController>[];
    for (final key in staleKeys) {
      if (_undoControllers.remove(key) case final controller?) {
        _retiredUndoControllers.add(controller);
        toDispose.add(controller);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in toDispose) {
        if (_retiredUndoControllers.remove(controller)) {
          controller.dispose();
        }
      }
    });
  }

  UndoHistoryController _undoFor(String path) =>
      _undoControllers.putIfAbsent(path, UndoHistoryController.new);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.owner?.removeListener(_ownerChanged);
    widget.preferences?.removeListener(_syncEditorConfig);
    _routerDelegate?.removeListener(_routeChanged);
    _editor.removeListener(_onEditorChanged);
    if (!_discarded) _editor.flushForDispose();
    for (final undo in [
      ..._undoControllers.values,
      ..._retiredUndoControllers,
    ]) {
      undo.dispose();
    }
    _undoControllers.clear();
    _retiredUndoControllers.clear();
    _editor.dispose();
    _controller.dispose();
    _images.dispose();
    _search.dispose();
    _treeScroll.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    // On a compact window the results take the place of the shown file if no
    // unsaved edit is open in the active tab.
    if (!_wide && value.trim().isNotEmpty) {
      final active = _editor.activeTab;
      if (active != null && !active.isDirty && !active.saving) {
        _editor.showTree();
      }
    }
    _treeScroll.takeOver();
    _controller.search(value);
  }

  void _activate(FileEntry entry) {
    if (entry.kind.known != FileKind.directory) {
      // The mark moves only when another file is opened.
      if (!_controller.revealed(entry.ref.path)) {
        _controller.forgetRevealedFile();
      }
      _editor.open(entry.ref.path);
    } else if (_controller.query.isEmpty) {
      _controller.toggle(entry.ref.path);
    } else {
      _reveal(entry.ref.path);
    }
  }

  /// Shows [path] in the tree, in place of where it was left.
  void _reveal(String path, {bool file = false}) {
    _search.clear();
    _treeScroll.forget();
    _revealPending = true;
    _revealJumps = 0;
    _controller.reveal(path, file: file);
  }

  /// Opens a file a Markdown file links to and shows it in the tree (#689).
  void _openLinked(String path, int? line, int? column) {
    if (_stale) return;
    final from = _editor.activePath;
    _editor.open(
      path,
      line: line,
      column: column,
      from: from == path ? null : from,
    );
    _reveal(path, file: true);
  }

  /// Shows a folder a Markdown file links to in the tree, which on a compact
  /// window takes the place of the open files.
  Future<void> _openLinkedFolder(String path) async {
    if (_stale) return;
    // Unlike a listed folder, a link can name any depth, each level of which
    // the tree would open.
    if ('/'.allMatches(path).length >= ProjectFilesController.maxRevealDepth) {
      showAppSnackBar(
        _messenger.currentState,
        context.v2L10n.chatMessageUnableToOpenLink,
      );
      return;
    }
    if (_editor.activeTab case final active? when !_wide) {
      if (!await _requestCloseTab(active.path, toTree: true)) return;
      if (!mounted) return;
    }
    if (path.isNotEmpty) return _reveal(path);
    _search.clear();
    _controller.search('');
    _treeScroll.toTop();
  }

  Set<FileExportAction> _actionsFor(String path) =>
      _stale ? const {} : projectFileActions(context, widget.files, path);

  void _entryMenu(
    BuildContext context,
    String path,
    Offset at, {
    bool directory = false,
  }) => unawaited(
    showProjectEntryMenu(
      context,
      files: widget.files,
      path: path,
      directory: directory,
      actions: _actionsFor(path),
      at: at,
      mentionFile: _stale ? null : widget.mentionFile?.call(),
      messenger: _messenger.currentState,
      onAction: (action) => unawaited(_export(path, action)),
    ),
  );

  /// A copy is about to open its dialog, which then blocks another one.
  bool _exportStarting = false;

  /// Copies the server's file (#692). Edits not saved yet are saved first
  /// with autosave on; without it the user is told they stay behind.
  Future<void> _export(String path, FileExportAction action) async {
    bool unsaved() {
      final tab = _editor.tabOf(path);
      return tab != null && (tab.isDirty || tab.saving);
    }

    if (!mounted || _stale || _exportStarting) return;
    _exportStarting = true;
    try {
      if (unsaved() && _editor.autosave) await _editor.flushTab(path);
      if (!mounted || _stale) return;
      if (unsaved() && !await askExportUnsaved(context)) return;
      if (!mounted || _stale) return;
    } finally {
      _exportStarting = false;
    }
    await exportProjectFile(
      context,
      files: widget.files,
      path: path,
      action: action,
      messenger: _messenger.currentState,
      owner: _editor,
      gone: () => _editor.stale,
    );
  }

  void _retryFolder(String? path) {
    if (_controller.onRevealPath(path)) {
      _revealPending = true;
      _revealJumps = 0;
    }
    _controller.retry(path);
  }

  /// Beside the tree there is room for a tab a compact window left behind it.
  void _showATab() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_wide || _stale || _editor.activeTab != null) return;
    if (_editor.tabs.lastOrNull case final tab?) _editor.activate(tab.path);
  });

  void _scrollToRevealed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_revealPending) _settleReveal();
      if (_controller.reading) return;
      _treeScroll.restoring = false;
      _treeScroll.settle(ready: _controller.folder(null).entries != null);
    });
  }

  void _reload() {
    _treeScroll.takeOver();
    _controller.refresh();
  }

  void _settleReveal() {
    if (!mounted || !_revealPending) return;
    // Until then a listing may still push the row away.
    final restoring = _treeScroll.restoring && _controller.reading;
    final row = _revealKey.currentContext;
    if (row != null) {
      _revealPending = restoring;
      unawaited(Scrollable.ensureVisible(row, alignment: 0.3));
      return;
    }
    // The tree is not built behind a file on a compact window, nor while
    // Quick Open shows results; the reveal waits until it is shown (#587).
    if (!_tree.hasClients) return;
    final target = _revealRow;
    if (target == null) {
      if (!_controller.reading) _revealPending = false;
      return;
    }
    if (_revealJumps >= _maxRevealJumps) {
      _revealPending = false;
      return;
    }
    final position = _tree.position;
    final average =
        (position.maxScrollExtent + position.viewportDimension) / target.$2;
    if (!restoring) _revealJumps++;
    _tree.jumpTo(
      (target.$1 * average - position.viewportDimension * 0.3).clamp(
        0,
        position.maxScrollExtent,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleReveal());
  }

  Future<bool> _saveTab(String path, {bool forceOverwrite = false}) async {
    final messenger = _messenger.currentState;
    final l = context.v2L10n;
    final ok = await _editor.save(path, forceOverwrite: forceOverwrite);
    if (!mounted) return ok;
    if (ok) {
      showAppSnackBar(messenger, l.filesSaved);
    } else {
      final failure = _editor.tabOf(path)?.saveFailure;
      if (failure != null) {
        showAppSnackBar(messenger, writeFailureText(l, failure));
      }
    }
    return ok;
  }

  void _saveActiveShortcut() {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final active = _editor.activeTab;
    if (active == null) return;
    if (!active.canSave(
      writerAvailable: _editor.writerAvailable,
      writesEnabled: _editor.writesEnabled,
    )) {
      return;
    }
    unawaited(_saveTab(active.path));
  }

  void _setAutosave(bool value) {
    if (widget.onAutosaveChanged case final callback?) {
      callback(value);
    } else if (widget.preferences case final prefs?) {
      prefs.setFileAutosave(value);
    } else {
      setState(() => _localAutosave = value);
    }
    _syncEditorConfig();
  }

  Future<void> _requestReloadTab(String path) async {
    final tab = _editor.tabOf(path);
    if (tab == null || tab.saving) return;
    if (tab.isDirty &&
        tab.saveFailure != ProjectFileWriteFailure.conflict &&
        tab.saveFailure != ProjectFileWriteFailure.stale) {
      final choice = await _askUnsaved(canSave: false);
      if (!mounted || choice != _UnsavedChoice.discard) return;
    }
    _editor.reload(path);
  }

  Future<bool> _flushTabWithFeedback(String path) async {
    final messenger = _messenger.currentState;
    final l = context.v2L10n;
    final ok = await _editor.flushTab(path);
    if (!mounted) return ok;
    if (ok && !(_editor.tabOf(path)?.isDirty ?? false)) {
      showAppSnackBar(messenger, l.filesSaved);
    } else {
      final failure = _editor.tabOf(path)?.saveFailure;
      if (failure != null) {
        showAppSnackBar(messenger, writeFailureText(l, failure));
      }
    }
    return ok;
  }

  /// On a compact window [back] closes the file for the one whose link opened
  /// it or the tree, where the other tabs wait, and [toTree] always for the
  /// tree; a conversation that moved has none to go to.
  Future<bool> _requestCloseTab(
    String path, {
    bool toTree = false,
    bool back = false,
  }) async {
    void close() => _editor.closeTabImmediate(
      path,
      toTree: toTree && !_stale,
      back: back && !_stale,
    );
    final tab = _editor.tabOf(path);
    if (tab == null) return true;
    if (!tab.isDirty && !tab.saving) {
      close();
      return true;
    }
    if (_editor.autosave && !_editor.stale) {
      final ok = await _editor.flushTab(path);
      if (!mounted) return ok;
      if (ok && !(_editor.tabOf(path)?.isDirty ?? false)) {
        close();
        return true;
      }
      final failure = _editor.tabOf(path)?.saveFailure;
      if (failure != null) {
        showAppSnackBar(
          _messenger.currentState,
          writeFailureText(context.v2L10n, failure),
        );
      }
      final choice = await _askUnsaved(canSave: false);
      if (!mounted) return false;
      if (choice == _UnsavedChoice.discard) {
        close();
        return true;
      }
      return false;
    }
    final canSave = tab.canSave(
      writerAvailable: _editor.writerAvailable,
      writesEnabled: _editor.writesEnabled,
    );
    final choice = await _askUnsaved(canSave: canSave);
    if (!mounted) return false;
    switch (choice) {
      case _UnsavedChoice.save:
        final ok = await _flushTabWithFeedback(path);
        if (!mounted || !ok || (_editor.tabOf(path)?.isDirty ?? false)) {
          return false;
        }
        close();
        return true;
      case _UnsavedChoice.discard:
        close();
        return true;
      case _UnsavedChoice.cancel:
      case null:
        return false;
    }
  }

  Future<void> _requestCloseDialog() async {
    if (_closing || ModalRoute.of(context)?.isCurrent != true) return;
    if (_editorKey.currentState?.isDesktopMenuOpen ?? false) {
      _editorKey.currentState?.dismissDesktopMenu();
      return;
    }
    // On compact windows, Escape / system back closes the active file first.
    if (!_wide && !_stale && _editor.activeTab != null) {
      await _requestCloseTab(_editor.activeTab!.path, back: true);
      return;
    }
    if (!_editor.hasDirtyTabs && !_editor.hasSavingTabs) {
      final nav = Navigator.of(context);
      if (nav.canPop()) {
        _closing = true;
        nav.pop();
      }
      return;
    }
    _closing = true;
    try {
      if (_editor.autosave && !_editor.stale) {
        final ok = await _editor.flushAll();
        if (!mounted) return;
        if (ok && !_editor.hasDirtyTabs) {
          Navigator.of(context).pop();
          return;
        }
        showAppSnackBar(
          _messenger.currentState,
          context.v2L10n.filesSaveFailed,
        );
        final choice = await _askUnsaved(canSave: false);
        if (!mounted) return;
        if (choice == _UnsavedChoice.discard) {
          _discarded = true;
          Navigator.of(context).pop();
        }
        return;
      }
      final canSaveAll = _editor.tabs
          .where((t) => t.isDirty)
          .every(
            (t) => t.canSave(
              writerAvailable: _editor.writerAvailable,
              writesEnabled: _editor.writesEnabled,
            ),
          );
      final choice = await _askUnsaved(canSave: canSaveAll);
      if (!mounted) return;
      switch (choice) {
        case _UnsavedChoice.save:
          final ok = await _editor.flushAll();
          if (!mounted) return;
          if (ok && !_editor.hasDirtyTabs) {
            Navigator.of(context).pop();
          } else {
            showAppSnackBar(
              _messenger.currentState,
              context.v2L10n.filesSaveFailed,
            );
          }
        case _UnsavedChoice.discard:
          _discarded = true;
          Navigator.of(context).pop();
        case _UnsavedChoice.cancel:
        case null:
          return;
      }
    } finally {
      _closing = false;
      if (mounted && !_discarded) _showUnsaved();
    }
  }

  Future<_UnsavedChoice?> _askUnsaved({required bool canSave}) {
    final l = context.v2L10n;
    return showDialog<_UnsavedChoice>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('files-unsaved-dialog'),
        title: Text(l.filesUnsavedTitle),
        content: Text(l.filesUnsavedBody),
        actions: [
          TextButton(
            key: const ValueKey('files-unsaved-cancel'),
            onPressed: () => Navigator.of(context).pop(_UnsavedChoice.cancel),
            child: Text(l.commonCancel),
          ),
          TextButton(
            key: const ValueKey('files-unsaved-discard'),
            onPressed: () => Navigator.of(context).pop(_UnsavedChoice.discard),
            child: Text(l.filesUnsavedDiscard),
          ),
          if (canSave)
            FilledButton(
              key: const ValueKey('files-unsaved-save'),
              onPressed: () => Navigator.of(context).pop(_UnsavedChoice.save),
              child: Text(l.filesSave),
            ),
        ],
      ),
    );
  }

  /// The dialog's content over its own messages, laid out for its own size.
  Widget _withMessages({required LayoutWidgetBuilder builder}) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      return Theme(
        data: AppTheme.withResponsiveSnackBars(
          Theme.of(context),
          media.copyWith(size: constraints.biggest),
          textDirection: Directionality.of(context),
        ),
        child: ScaffoldMessenger(
          key: _messenger,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: false,
            body: MediaQuery(
              data: media,
              child: Builder(
                builder: (context) => builder(context, constraints),
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.escape,
          includeRepeats: false,
        ): () =>
            unawaited(_requestCloseDialog()),
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          control: true,
          includeRepeats: false,
        ): _saveActiveShortcut,
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          meta: true,
          includeRepeats: false,
        ): _saveActiveShortcut,
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _controller,
          _editor,
          widget.preferences,
        ]),
        builder: (context, _) => _withMessages(
          builder: (context, constraints) {
            final wide = _wide = constraints.maxWidth >= 720;
            final active = _editor.activeTab;
            final list = ProjectFileTree(
              controller: _controller,
              activePath: active?.path,
              onActivate: _activate,
              revealKey: _revealKey,
              scroll: _treeScroll,
              onRows: (reveal, count) =>
                  _revealRow = reveal == null ? null : (reveal, count),
              onRetry: _retryFolder,
              onMenu: (context, entry, at) => _entryMenu(
                context,
                entry.ref.path,
                at,
                directory: entry.kind.known == FileKind.directory,
              ),
            );
            if (wide && active == null) _showATab();
            _scrollToRevealed();
            Widget? pane;
            if (active != null) {
              pane = ProjectFileEditorPane(
                key: ValueKey('files-pane-${active.path}'),
                editor: _editor,
                tab: active,
                wide: wide,
                undoController: _undoFor(active.path),
                editorKey: _editorKey,
                showWriteChrome: _showWriteChrome,
                onBack: wide
                    ? null
                    : () =>
                          unawaited(_requestCloseTab(active.path, back: true)),
                onActivateTab: _editor.activate,
                onCloseTab: (path) => unawaited(_requestCloseTab(path)),
                onRetryRead: _editor.reload,
                onSave: () => unawaited(_saveTab(active.path)),
                onForceSave: () =>
                    unawaited(_saveTab(active.path, forceOverwrite: true)),
                onReload: () => unawaited(_requestReloadTab(active.path)),
                onAutosaveChanged: _setAutosave,
                images: _images,
                markdownSource: _markdownSource,
                onMarkdownSource: _setMarkdownSource,
                onOpenFile: _openLinked,
                onOpenFolder: (path) => unawaited(_openLinkedFolder(path)),
                actions: _actionsFor(active.path),
                onAction: (action) => unawaited(_export(active.path, action)),
                onFileMenu: _stale ? null : _entryMenu,
                onAddToChat: widget.onAddToChat,
              );
            }
            final staleOnlyNotice = _stale && !_editor.hasDirtyTabs;
            final Widget body;
            if (staleOnlyNotice) {
              body = ProjectFilesNotice(text: l.filesStale);
            } else if (_stale && pane != null) {
              body = pane;
            } else if (wide) {
              body = Row(
                children: [
                  SizedBox(width: 340, child: list),
                  const VerticalDivider(width: 1),
                  Expanded(child: pane ?? const SizedBox.shrink()),
                ],
              );
            } else {
              body = pane ?? list;
            }
            final canPopDirectly =
                staleOnlyNotice ||
                ((wide || active == null) &&
                    !_editor.hasDirtyTabs &&
                    !_editor.hasSavingTabs);
            return PopScope(
              canPop: canPopDirectly,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) unawaited(_requestCloseDialog());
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
                          onPressed: () {
                            if (staleOnlyNotice ||
                                (!_editor.hasDirtyTabs &&
                                    !_editor.hasSavingTabs)) {
                              Navigator.of(context).pop();
                            } else {
                              unawaited(_requestCloseDialog());
                            }
                          },
                        ),
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          // Large text leaves room for the search.
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.35,
                          ),
                          child: Text(
                            l.filesTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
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
                        // Where the tree is not on screen it would do nothing
                        // that shows.
                        if (!_stale && (wide || active == null))
                          IconButton(
                            key: const ValueKey('files-reload'),
                            tooltip: l.filesReload,
                            icon: const Icon(Symbols.refresh, size: 20),
                            onPressed: _reload,
                          ),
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
