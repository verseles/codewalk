import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/layout/window_size_class.dart';
import '../../shared/rendering/file_type_icon.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'project_file_editor.dart';
import 'project_file_editor_controller.dart';
import 'project_file_editor_pane.dart';
import 'project_files_controller.dart';

/// Opens the files of a session's project (#289, #290): full screen on a
/// compact window, a large dialog otherwise. [search] focuses Quick Open.
/// When [owner] changes and [current] gives other files than [files], the
/// session moved to another project and the browser says so instead of
/// showing what it read; none at all (a reconnect) changes nothing.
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
  ValueChanged<String>? onAddToChat,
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
  final ValueChanged<String>? onAddToChat;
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
  late final _controller = ProjectFilesController(widget.files)..start();
  late final ProjectFileEditorController _editor = () {
    final editor = ProjectFileEditorController(
      files: widget.files,
      writer: _resolvedWriter,
      writesEnabled: _resolvedWritesEnabled,
      autosave: _resolvedAutosave,
      autosaveDelay: widget.autosaveDelay,
    );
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

  // The folder shown from Quick Open, or the file opened from outside the
  // list, scrolled to once its row is built.
  final _revealKey = GlobalKey();
  final _tree = ScrollController();
  bool _revealPending = false;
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
    }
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
            ScaffoldMessenger.maybeOf(context),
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
    _search.dispose();
    _tree.dispose();
    super.dispose();
  }

  void _onSearch(String value) {
    // On a compact window the results take the place of the shown file if no
    // unsaved edit is open in the active tab.
    if (!_wide && value.trim().isNotEmpty) {
      final active = _editor.activeTab;
      if (active != null && !active.isDirty && !active.saving) {
        _editor.closeTabImmediate(active.path);
      }
    }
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
      _search.clear();
      _revealPending = true;
      _revealJumps = 0;
      _controller.reveal(entry.ref.path);
    }
  }

  void _retryFolder(String? path) {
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

  void _settleReveal() {
    if (!mounted || !_revealPending) return;
    final row = _revealKey.currentContext;
    if (row != null) {
      _revealPending = false;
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
    _revealJumps++;
    _tree.jumpTo(
      (target.$1 * average - position.viewportDimension * 0.3).clamp(
        0,
        position.maxScrollExtent,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleReveal());
  }

  Future<bool> _saveTab(String path, {bool forceOverwrite = false}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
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
    final messenger = ScaffoldMessenger.maybeOf(context);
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

  Future<bool> _requestCloseTab(String path) async {
    final tab = _editor.tabOf(path);
    if (tab == null) return true;
    if (!tab.isDirty && !tab.saving) {
      _editor.closeTabImmediate(path);
      return true;
    }
    if (_editor.autosave && !_editor.stale) {
      final ok = await _editor.flushTab(path);
      if (!mounted) return ok;
      if (ok && !(_editor.tabOf(path)?.isDirty ?? false)) {
        _editor.closeTabImmediate(path);
        return true;
      }
      final failure = _editor.tabOf(path)?.saveFailure;
      if (failure != null) {
        showAppSnackBar(
          ScaffoldMessenger.maybeOf(context),
          writeFailureText(context.v2L10n, failure),
        );
      }
      final choice = await _askUnsaved(canSave: false);
      if (!mounted) return false;
      if (choice == _UnsavedChoice.discard) {
        _editor.closeTabImmediate(path);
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
        _editor.closeTabImmediate(path);
        return true;
      case _UnsavedChoice.discard:
        _editor.closeTabImmediate(path);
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
      await _requestCloseTab(_editor.activeTab!.path);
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
          ScaffoldMessenger.maybeOf(context),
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
              ScaffoldMessenger.maybeOf(context),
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
        listenable: Listenable.merge([_controller, _editor]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = _wide = constraints.maxWidth >= 720;
            final active = _editor.activeTab;
            final list = _FileList(
              controller: _controller,
              activePath: active?.path,
              onActivate: _activate,
              revealKey: _revealKey,
              scroll: _tree,
              onRows: (reveal, count) =>
                  _revealRow = reveal == null ? null : (reveal, count),
              onRetry: _retryFolder,
            );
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
                    : () => unawaited(_requestCloseTab(active.path)),
                onActivateTab: _editor.activate,
                onCloseTab: (path) => unawaited(_requestCloseTab(path)),
                onRetryRead: _editor.reload,
                onSave: () => unawaited(_saveTab(active.path)),
                onForceSave: () =>
                    unawaited(_saveTab(active.path, forceOverwrite: true)),
                onReload: () => unawaited(_requestReloadTab(active.path)),
                onAutosaveChanged: _setAutosave,
                onAddToChat: widget.onAddToChat,
              );
            }
            final staleOnlyNotice = _stale && !_editor.hasDirtyTabs;
            final Widget body;
            if (staleOnlyNotice) {
              body = _Notice(text: l.filesStale);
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
    required this.activePath,
    required this.onActivate,
    required this.revealKey,
    required this.scroll,
    required this.onRows,
    required this.onRetry,
  });
  final ProjectFilesController controller;
  final String? activePath;
  final ValueChanged<FileEntry> onActivate;
  final GlobalKey revealKey;
  final ScrollController scroll;
  final void Function(int? reveal, int count) onRows;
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
      return ListView(
        key: PageStorageKey<String>('files-results-${controller.query}'),
        children: [
          for (final entry in results)
            _EntryTile(
              entry: entry,
              depth: 0,
              label: entry.ref.path,
              selected: activePath == entry.ref.path,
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
        // A folder now standing where the linked file was is not that file.
        final revealed =
            controller.revealed(entry.ref.path) &&
            directory != controller.revealedIsFile;
        final tile = _EntryTile(
          entry: entry,
          depth: depth,
          label: projectFileName(entry.ref.path, windows: controller.windows),
          expanded: open,
          selected: revealed || activePath == entry.ref.path,
          onTap: () => onActivate(entry),
        );
        if (revealed) revealIndex = rows.length;
        rows.add(revealed ? KeyedSubtree(key: revealKey, child: tile) : tile);
        if (open) addFolder(entry.ref.path, depth + 1);
      }
    }

    addFolder(null, 0);
    onRows(revealIndex, rows.length);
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
              : fileTypeIcon(entry.ref.path) ?? Symbols.description,
          size: 20,
        ),
        title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    ),
  );
}
