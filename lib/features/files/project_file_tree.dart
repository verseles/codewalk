import 'dart:async';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/file_type_icon.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'project_files_controller.dart';
import 'project_files_memory.dart';

/// Quick Open results when a name is searched, the folder tree otherwise; the
/// Files dialog and the wide workspace's sidebar (#588) share it. Each row is
/// keyed [entryKeyPrefix] and its path.
class ProjectFileTree extends StatelessWidget {
  const ProjectFileTree({
    super.key,
    required this.controller,
    required this.activePath,
    required this.onActivate,
    required this.scroll,
    required this.onRetry,
    this.revealKey,
    this.onRows,
    this.entryKeyPrefix = 'files-entry-',
    this.maxIndentDepth = 8,
    this.onMenu,
  });

  /// Offers what can be done with a file's or folder's row, where it was
  /// pressed (#692, #786).
  final void Function(BuildContext context, FileEntry entry, Offset at)? onMenu;

  /// The deepest level a row is indented to; a narrow pane lowers it so a
  /// deep row still has room for its icon and name.
  final int maxIndentDepth;
  final ProjectFilesController controller;
  final String? activePath;
  final ValueChanged<FileEntry> onActivate;
  final ProjectTreeScroll scroll;
  final ValueChanged<String?> onRetry;

  /// Keys the revealed row, so it can be scrolled into view.
  final GlobalKey? revealKey;

  /// Told the revealed row's index (null when none is built) and the count.
  final void Function(int? reveal, int count)? onRows;
  final String entryKeyPrefix;

  void Function(BuildContext context, Offset at)? _menuOf(FileEntry entry) {
    final onMenu = this.onMenu;
    return onMenu == null ? null : (context, at) => onMenu(context, entry, at);
  }

  void _activate(FileEntry entry) {
    scroll.takeOver();
    onActivate(entry);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    if (controller.query.isNotEmpty) {
      if (controller.searching) {
        return const Center(child: AppIndeterminateRing());
      }
      if (controller.searchFailure != null) {
        return ProjectFilesNotice(text: l.filesSearchFailed);
      }
      final results = controller.results ?? const <FileEntry>[];
      if (results.isEmpty) return ProjectFilesNotice(text: l.filesNoResults);
      return ListView(
        key: PageStorageKey<String>('files-results-${controller.query}'),
        children: [
          for (final entry in results)
            ProjectFileEntryTile(
              entry: entry,
              depth: 0,
              label: entry.ref.path,
              keyPrefix: entryKeyPrefix,
              selected: activePath == entry.ref.path,
              onTap: () => _activate(entry),
              onMenu: _menuOf(entry),
            ),
        ],
      );
    }
    final rows = <Widget>[];
    // What each row stands for: its path, or the folder it tells about.
    final ids = <String>[];
    int? revealIndex;
    void addFolder(String? path, int depth) {
      final folder = controller.folder(path);
      final shownDepth = math.min(depth, maxIndentDepth);
      final indent = ProjectFileEntryTile.indent(shownDepth);
      // A folder read again keeps its rows; the bar shows only for a first read.
      if (folder.loading && folder.entries == null) {
        ids.add('in:$path');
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
        ids.add('in:$path');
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
        ids.add('in:$path');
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
        final tile = ProjectFileEntryTile(
          entry: entry,
          depth: shownDepth,
          label: projectFileName(entry.ref.path, windows: controller.windows),
          expanded: open,
          keyPrefix: entryKeyPrefix,
          selected: revealed || activePath == entry.ref.path,
          onTap: () => _activate(entry),
          onMenu: _menuOf(entry),
        );
        final key = revealKey;
        if (revealed && key != null) revealIndex = rows.length;
        ids.add('at:${entry.ref.path}');
        rows.add(
          revealed && key != null ? KeyedSubtree(key: key, child: tile) : tile,
        );
        if (open) addFolder(entry.ref.path, depth + 1);
      }
    }

    addFolder(null, 0);
    onRows?.call(revealIndex, rows.length);
    final layout = scroll.rows(ids, MediaQuery.paddingOf(context));
    return Listener(
      onPointerDown: (press) => scroll.press(press.localPosition.dy),
      onPointerUp: (_) => scroll.press(null),
      onPointerCancel: (_) => scroll.press(null),
      // The keyboard, which also scrolls without telling of it.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (inside) {
          if (inside) scroll.takeOver();
        },
        onKeyEvent: (_, _) {
          scroll.takeOver();
          return KeyEventResult.ignored;
        },
        // A wheel or a trackpad.
        child: NotificationListener<UserScrollNotification>(
          onNotification: (_) {
            scroll.takeOver();
            return false;
          },
          child: ListView(
            key: const PageStorageKey<String>('files-tree'),
            controller: scroll.controller,
            // A new one has the list laid out again.
            prototypeItem: ListTile(
              key: ValueKey(layout),
              dense: true,
              leading: const Icon(Symbols.folder, size: 20),
              title: const Text('x'),
            ),
            // By what it stands for, so that a press on a row stays with it
            // when others arrive above.
            children: [
              for (final (i, row) in rows.indexed)
                KeyedSubtree(key: ValueKey(ids[i]), child: row),
            ],
          ),
        ),
      ),
    );
  }
}

class ProjectFileEntryTile extends StatelessWidget {
  const ProjectFileEntryTile({
    super.key,
    required this.entry,
    required this.depth,
    required this.label,
    required this.onTap,
    this.onMenu,
    this.expanded = false,
    this.selected = false,
    this.keyPrefix = 'files-entry-',
  });

  final FileEntry entry;
  final int depth;
  final String label;
  final bool expanded;
  final bool selected;
  final VoidCallback onTap;

  /// The row's button, a right click, a long press, the Menu key or a screen
  /// reader's action.
  final void Function(BuildContext context, Offset at)? onMenu;
  final String keyPrefix;

  static double indent(int depth) => math.min(depth, 8) * 16.0;

  @override
  Widget build(BuildContext context) {
    final directory = entry.kind.known == FileKind.directory;
    final onMenu = this.onMenu;
    final tile = Semantics(
      container: true,
      expanded: directory ? expanded : null,
      customSemanticsActions: onMenu == null
          ? null
          : {
              CustomSemanticsAction(
                label: context.v2L10n.filesMoreActions,
              ): () =>
                  _menuHere(context),
            },
      child: ListTile(
        key: ValueKey('$keyPrefix${entry.ref.path}'),
        dense: true,
        selected: selected,
        contentPadding: EdgeInsetsDirectional.only(
          start: 8 + indent(depth),
          end: onMenu == null ? 8 : 0,
        ),
        leading: Icon(
          directory
              ? (expanded ? Symbols.folder_open : Symbols.folder)
              : fileTypeIcon(entry.ref.path) ?? Symbols.description,
          size: 20,
        ),
        title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        // The row's height bounds the button, so it never makes it taller.
        trailing: onMenu == null
            ? null
            : Builder(
                builder: (context) => IconButton(
                  key: ValueKey('${keyPrefix}menu-${entry.ref.path}'),
                  icon: const Icon(Symbols.more_vert, size: 20),
                  tooltip: context.v2L10n.filesMoreActions,
                  onPressed: () => _menuHere(context),
                ),
              ),
        onTap: onTap,
      ),
    );
    if (onMenu == null) return tile;
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: (press) => onMenu(context, press.globalPosition),
      onLongPressStart: (press) {
        unawaited(Feedback.forLongPress(context));
        onMenu(context, press.globalPosition);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
              _menuHere(context),
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
              _menuHere(context),
        },
        child: tile,
      ),
    );
  }

  void _menuHere(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    onMenu?.call(context, box.localToGlobal(box.size.center(Offset.zero)));
  }
}

class ProjectFilesNotice extends StatelessWidget {
  const ProjectFilesNotice({super.key, required this.text});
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
