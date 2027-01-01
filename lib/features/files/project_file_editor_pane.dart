import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/file_export.dart';
import '../../shared/rendering/file_type_icon.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/rendering/message_render_budget.dart';
import '../../shared/rendering/render_code_block.dart';
import '../../shared/rendering/render_highlight_theme.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/theme/opencode_theme_presets.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/image_bytes_lightbox.dart';
import 'project_file_editor.dart';
import 'project_file_editor_controller.dart';
import 'project_file_export.dart';
import 'project_file_markdown.dart';
import 'project_file_media.dart';
import 'project_file_notice.dart';
import 'project_file_text.dart';
import 'project_files_controller.dart';

/// Multi-tab strip + editor/viewer + bottom action bar for open project files
/// (#289, #290).
class ProjectFileEditorPane extends StatefulWidget {
  const ProjectFileEditorPane({
    super.key,
    required this.editor,
    required this.tab,
    required this.wide,
    required this.undoController,
    required this.editorKey,
    required this.showWriteChrome,
    required this.onBack,
    required this.onActivateTab,
    required this.onCloseTab,
    required this.onRetryRead,
    required this.onSave,
    required this.onForceSave,
    required this.onReload,
    required this.onAutosaveChanged,
    required this.images,
    required this.markdownSource,
    required this.onMarkdownSource,
    required this.onOpenFile,
    required this.onOpenFolder,
    this.actions = const {},
    this.onAction,
    this.onFileMenu,
    this.onAddToChat,
  });

  final ProjectFileEditorController editor;
  final ProjectFileTab tab;
  final bool wide;
  final UndoHistoryController undoController;
  final GlobalKey<ProjectFileEditorState> editorKey;

  /// True when the dialog is wired to a session that can offer editor controls
  /// (writer present or explicit writes flag/Add-to-chat).
  final bool showWriteChrome;
  final VoidCallback? onBack;
  final ValueChanged<String> onActivateTab;
  final ValueChanged<String> onCloseTab;
  final ValueChanged<String> onRetryRead;
  final VoidCallback onSave;
  final VoidCallback onForceSave;
  final VoidCallback onReload;
  final ValueChanged<bool> onAutosaveChanged;

  /// The pictures of the dialog's Markdown files.
  final MarkdownImageCache images;

  /// Whether Markdown files show their source instead of formatted (#689).
  final bool markdownSource;
  final ValueChanged<bool> onMarkdownSource;

  /// Opens what a Markdown file links to in the project.
  final ProjectFileOpener onOpenFile;
  final ValueChanged<String> onOpenFolder;

  /// What can be done with this file outside the app (#692).
  final Set<FileExportAction> actions;
  final ValueChanged<FileExportAction>? onAction;
  final void Function(BuildContext context, String path, Offset at)? onFileMenu;

  /// Whether the text went into the message.
  final bool Function(String snippet)? onAddToChat;

  @override
  State<ProjectFileEditorPane> createState() => _ProjectFileEditorPaneState();
}

class _ProjectFileEditorPaneState extends State<ProjectFileEditorPane> {
  final _readOnlyScroll = ScrollController();
  String? _selectedSnippet;

  /// The source was shown: from then on it stays built behind the formatted
  /// view, with its undo history, cursor and place.
  bool _sourceBuilt = false;

  final _activeTab = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Each file shown has a pane of its own, whose strip starts at its start.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _activeTab.currentContext;
      if (!mounted || tab == null) return;
      unawaited(
        Scrollable.ensureVisible(
          tab,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  @override
  void didUpdateWidget(ProjectFileEditorPane old) {
    super.didUpdateWidget(old);
    if (old.tab.path != widget.tab.path) {
      _selectedSnippet = null;
    }
  }

  @override
  void dispose() {
    _readOnlyScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final tab = widget.tab;
    final editor = widget.editor;
    final editable = tab.isEditable(
      writerAvailable: editor.writerAvailable,
      writesEnabled: editor.writesEnabled,
    );
    final readOnlyReason = tab.readOnlyReason(
      writerAvailable: editor.writerAvailable,
      writesEnabled: editor.writesEnabled,
    );
    final showEditorSurface =
        tab.hasLoadedText &&
        (tab.text!.kind == ProjectFileTextKind.text ||
            (tab.text!.kind == ProjectFileTextKind.empty &&
                (editable || tab.isDirty)));
    final markdown = showEditorSurface && tab.text!.language == 'markdown'
        ? markdownWithFrontmatter(tab.draftText)
        : null;
    final tooLong =
        markdown != null &&
        MessageRenderBudget.decide(markdown).kind ==
            RenderDecisionKind.plainTruncated;
    final formatted =
        markdown != null &&
        !tooLong &&
        !widget.markdownSource &&
        !tab.openedBlank &&
        tab.initialLine == null;
    if (markdown != null && !formatted) _sourceBuilt = true;
    // The cut text of a file too large to edit is all the view has.
    final cut =
        formatted && tab.text!.truncated && !tab.text!.isEditableCandidate;

    return Column(
      key: const ValueKey('files-viewer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context, l, theme, [
          if (formatted ||
              (markdown != null && !tooLong && markdown.trim().isNotEmpty))
            IconButton(
              key: const ValueKey('files-markdown-toggle'),
              icon: Icon(formatted ? Symbols.code : Symbols.article, size: 20),
              tooltip: formatted ? l.filesShowSource : l.filesShowFormatted,
              onPressed: () {
                editor.leaveSource(tab.path);
                widget.onMarkdownSource(formatted);
              },
            ),
          if (widget.onFileMenu case final onFileMenu?)
            Builder(
              builder: (context) => IconButton(
                key: const ValueKey('files-more'),
                icon: const Icon(Symbols.more_vert, size: 20),
                tooltip: l.filesMoreActions,
                onPressed: () {
                  final box = context.findRenderObject()! as RenderBox;
                  onFileMenu(
                    context,
                    tab.path,
                    box.localToGlobal(box.size.center(Offset.zero)),
                  );
                },
              ),
            ),
        ]),
        if (tab.saving) const AppIndeterminateBar(),
        ?_statusBanner(context, l, theme, readOnlyReason, editable, formatted),
        if (tooLong || cut)
          Container(
            key: const ValueKey('files-markdown-notice'),
            color: theme.colorScheme.surfaceContainerHigh,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              tooLong ? l.filesTooLongFormatted : l.filesTruncated,
              style: theme.textTheme.bodySmall,
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: markdown == null
              ? _buildBody(context, l, editable, showEditorSurface)
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_sourceBuilt)
                      Visibility(
                        key: const ValueKey('files-source'),
                        visible: !formatted,
                        maintainState: true,
                        child: ExcludeFocus(
                          excluding: formatted,
                          child: _buildBody(
                            context,
                            l,
                            editable,
                            showEditorSurface,
                          ),
                        ),
                      ),
                    if (formatted)
                      ProjectFileMarkdownView(
                        key: const ValueKey('files-markdown'),
                        files: editor.files,
                        path: tab.path,
                        source: markdown,
                        images: widget.images,
                        onOpenFile: widget.onOpenFile,
                        onOpenFolder: widget.onOpenFolder,
                        onFileMenu: widget.onFileMenu,
                      ),
                  ],
                ),
        ),
        if (showEditorSurface &&
            widget.showWriteChrome &&
            (tab.isDirty || (editable && !formatted))) ...[
          const Divider(height: 1),
          _buildBottomBar(context, l, theme, editable, formatted),
        ],
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context,
    V2Localizations l,
    ThemeData theme,
    List<Widget> actions,
  ) {
    final tabs = widget.editor.tabs;
    final onBack = widget.onBack;
    if (tabs.length <= 1 && !widget.showWriteChrome) {
      return Padding(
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
            Icon(
              fileTypeIcon(widget.tab.path) ?? Symbols.description,
              key: const ValueKey('files-tab-icon'),
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.tab.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
            ...actions,
          ],
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              key: const ValueKey('files-back'),
              icon: const Icon(Symbols.arrow_back),
              tooltip: l.filesBack,
              onPressed: onBack,
            ),
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey('files-tab-strip'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                spacing: 4,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final item in tabs) _buildTab(l, theme, item)],
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }

  Widget _buildTab(V2Localizations l, ThemeData theme, ProjectFileTab item) {
    final active = item.path == widget.tab.path;
    final name = projectFileName(item.path, windows: widget.editor.windows);
    final label = item.isDirty ? '$name *' : name;
    final color = active
        ? theme.colorScheme.onSecondaryContainer
        : theme.colorScheme.onSurfaceVariant;
    final shown = Material(
      key: ValueKey('files-tab-${item.path}'),
      color: active
          ? theme.colorScheme.secondaryContainer
          : theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onActivateTab(item.path),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                fileTypeIcon(item.path) ?? Symbols.description,
                key: ValueKey('files-tab-icon-${item.path}'),
                size: 16,
                color: color,
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: ValueKey('files-tab-close-${item.path}'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 24,
                  height: 24,
                ),
                tooltip: l.filesCloseTab,
                icon: const Icon(Symbols.close, size: 16),
                onPressed: () => widget.onCloseTab(item.path),
              ),
            ],
          ),
        ),
      ),
    );
    final onFileMenu = widget.onFileMenu;
    return GestureDetector(
      key: active ? _activeTab : null,
      excludeFromSemantics: true,
      onSecondaryTapUp: onFileMenu == null
          ? null
          : (press) => onFileMenu(context, item.path, press.globalPosition),
      onLongPressStart: onFileMenu == null
          ? null
          : (press) => onFileMenu(context, item.path, press.globalPosition),
      child: shown,
    );
  }

  Widget? _statusBanner(
    BuildContext context,
    V2Localizations l,
    ThemeData theme,
    ProjectFileReadOnlyReason reason,
    bool editable,
    bool formatted,
  ) {
    final tab = widget.tab;
    if (widget.editor.stale) {
      return Container(
        key: const ValueKey('files-stale-banner'),
        color: theme.colorScheme.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          l.filesStale,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onErrorContainer,
          ),
        ),
      );
    }
    if (tab.saveFailure case final failure?) {
      final canRetry =
          failure != ProjectFileWriteFailure.conflict &&
          failure != ProjectFileWriteFailure.stale &&
          failure != ProjectFileWriteFailure.untrusted &&
          tab.canSave(
            writerAvailable: widget.editor.writerAvailable,
            writesEnabled: widget.editor.writesEnabled,
          );
      return Container(
        key: const ValueKey('files-save-error-banner'),
        color: theme.colorScheme.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                writeFailureText(l, failure),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
            if (failure == ProjectFileWriteFailure.conflict) ...[
              TextButton(
                key: const ValueKey('files-conflict-reload'),
                onPressed: widget.onReload,
                child: Text(l.filesReload),
              ),
              TextButton(
                key: const ValueKey('files-conflict-overwrite'),
                onPressed: widget.onForceSave,
                child: Text(l.filesSaveAnyway),
              ),
            ] else if (failure == ProjectFileWriteFailure.stale) ...[
              TextButton(
                key: const ValueKey('files-stale-reload'),
                onPressed: widget.onReload,
                child: Text(l.filesReload),
              ),
            ] else if (failure == ProjectFileWriteFailure.untrusted) ...[
              TextButton(
                key: const ValueKey('files-untrusted-reload'),
                onPressed: widget.onReload,
                child: Text(l.filesReload),
              ),
            ] else if (canRetry) ...[
              TextButton(
                key: const ValueKey('files-retry-save'),
                onPressed: widget.onSave,
                child: Text(l.filesRetry),
              ),
            ],
          ],
        ),
      );
    }

    if (editable && tab.draftExceedsLimit) {
      return Container(
        key: const ValueKey('files-draft-too-large-banner'),
        color: theme.colorScheme.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          l.filesDraftTooLarge,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onErrorContainer,
          ),
        ),
      );
    }

    if (!widget.showWriteChrome || formatted) return null;
    final notice = switch (reason) {
      ProjectFileReadOnlyReason.writesDisabled => l.filesReadOnlyWritesOff,
      ProjectFileReadOnlyReason.unsupported => l.filesReadOnlyUnsupported,
      ProjectFileReadOnlyReason.tooLarge => l.filesReadOnlyTooLarge,
      ProjectFileReadOnlyReason.truncated => l.filesReadOnlyTruncated,
      _ => null,
    };
    if (notice == null) return null;
    return Container(
      key: const ValueKey('files-readonly-banner'),
      color: theme.colorScheme.surfaceContainerHigh,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Text(notice, style: theme.textTheme.bodySmall),
    );
  }

  Widget _buildBody(
    BuildContext context,
    V2Localizations l,
    bool editable,
    bool showEditorSurface,
  ) {
    final tab = widget.tab;
    final actions = widget.actions.isEmpty || widget.onAction == null
        ? null
        : ProjectFileActionButtons(
            actions: widget.actions,
            onAction: widget.onAction!,
          );
    if (tab.loading) return const Center(child: AppIndeterminateRing());
    if (tab.readFailure case final failure?) {
      return ProjectFileNotice(
        text: readFailureText(l, failure),
        onRetry: readMayPass(failure)
            ? () => widget.onRetryRead(tab.path)
            : null,
        actions:
            failure == ProjectFileFailure.tooLarge ||
                (tab.media == ProjectFileMediaKind.image &&
                    failure != ProjectFileFailure.notFound)
            ? actions
            : null,
      );
    }
    if (tab.media == ProjectFileMediaKind.video) {
      return ProjectFileVideoView(files: widget.editor.files, path: tab.path);
    }
    if (tab.media == ProjectFileMediaKind.audio) {
      return ProjectFileAudioView(
        files: widget.editor.files,
        path: tab.path,
        actions: actions,
      );
    }
    if (tab.pictureFailure case final failure?) {
      return ProjectFileNotice(
        text: pictureFailureText(l, failure),
        actions: actions,
      );
    }
    if (tab.picture case final picture?) {
      return ColoredBox(
        color: Colors.black,
        child: Semantics(
          image: true,
          label: projectFileName(tab.path, windows: widget.editor.windows),
          child: ImageBytesZoomView(
            key: const ValueKey('files-picture'),
            bytes: picture.bytes,
            mimeType: picture.mimeType,
            probedDimensions: (width: picture.width, height: picture.height),
          ),
        ),
      );
    }

    final text = tab.text;
    // A picture let go of while another file showed is read again.
    if (text == null) return const Center(child: AppIndeterminateRing());
    switch (text.kind) {
      case ProjectFileTextKind.empty:
        if (!editable && !tab.isDirty) {
          return ProjectFileNotice(text: l.filesEmptyFile);
        }
      case ProjectFileTextKind.binary:
        return ProjectFileNotice(text: l.filesBinary, actions: actions);
      case ProjectFileTextKind.unknownEncoding:
        return ProjectFileNotice(
          text: l.filesUnknownEncoding,
          actions: actions,
        );
      case ProjectFileTextKind.text:
        break;
    }

    if (widget.showWriteChrome && showEditorSurface) {
      return ProjectFileEditor(
        key: widget.editorKey,
        path: tab.path,
        text: tab.draftText,
        language: text.language,
        writable: editable,
        undoController: widget.undoController,
        initialLine: tab.initialLine,
        initialColumn: tab.initialColumn,
        onChanged: (next) => widget.editor.updateDraft(tab.path, next),
        onFocusLost: () {
          if (widget.editor.autosave &&
              tab.isDirty &&
              tab.saveFailure == null) {
            widget.onSave();
          }
        },
        onSelectionChanged: widget.onAddToChat == null
            ? null
            : (snippet) {
                if (_selectedSnippet != snippet) {
                  setState(() => _selectedSnippet = snippet);
                }
              },
      );
    }

    // Pure read-only viewer path when no write chrome is wired (#289).
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall!.copyWith(
      fontFamily: 'monospace',
      height: 1.45,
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
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SelectionArea(
              child: Scrollbar(
                controller: _readOnlyScroll,
                child: SingleChildScrollView(
                  key: const ValueKey('files-text'),
                  controller: _readOnlyScroll,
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

  Widget _buildBottomBar(
    BuildContext context,
    V2Localizations l,
    ThemeData theme,
    bool editable,
    bool formatted,
  ) {
    final tab = widget.tab;
    final canSave = tab.canSave(
      writerAvailable: widget.editor.writerAvailable,
      writesEnabled: widget.editor.writesEnabled,
    );
    final snippet = _selectedSnippet;
    final onAddToChat = widget.onAddToChat;

    return Padding(
      key: const ValueKey('files-editor-bar'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            key: const ValueKey('files-save'),
            onPressed: canSave ? widget.onSave : null,
            icon: const Icon(Symbols.save, size: 18),
            label: Text(tab.saving ? l.filesSaving : l.filesSave),
          ),
          ValueListenableBuilder<UndoHistoryValue>(
            valueListenable: widget.undoController,
            builder: (context, undo, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const ValueKey('files-undo'),
                  tooltip: l.filesUndo,
                  icon: const Icon(Symbols.undo, size: 20),
                  onPressed: editable && undo.canUndo
                      ? widget.undoController.undo
                      : null,
                ),
                IconButton(
                  key: const ValueKey('files-redo'),
                  tooltip: l.filesRedo,
                  icon: const Icon(Symbols.redo, size: 20),
                  onPressed: editable && undo.canRedo
                      ? widget.undoController.redo
                      : null,
                ),
              ],
            ),
          ),
          if (onAddToChat != null && snippet != null && !formatted)
            OutlinedButton.icon(
              key: const ValueKey('files-add-to-chat'),
              onPressed: () {
                if (onAddToChat(snippet)) return;
                showAppSnackBar(
                  ScaffoldMessenger.maybeOf(context),
                  l.goalUnavailable,
                );
              },
              icon: const Icon(Symbols.add_comment, size: 18),
              label: Text(l.filesAddToChat),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l.filesAutosave, style: theme.textTheme.labelMedium),
              const SizedBox(width: 4),
              Switch.adaptive(
                key: const ValueKey('files-autosave-toggle'),
                value: widget.editor.autosave,
                onChanged: widget.onAutosaveChanged,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String writeFailureText(V2Localizations l, ProjectFileWriteFailure failure) =>
    switch (failure) {
      ProjectFileWriteFailure.conflict => l.filesSaveConflict,
      ProjectFileWriteFailure.untrusted => l.filesSaveUntrusted,
      ProjectFileWriteFailure.stale => l.filesSaveStale,
      ProjectFileWriteFailure.notFound => l.filesSaveNotFound,
      ProjectFileWriteFailure.tooLarge => l.filesDraftTooLarge,
      ProjectFileWriteFailure.unsupported => l.filesReadOnlyUnsupported,
      _ => l.filesSaveFailed,
    };
