import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/file_type_icon.dart';
import '../files/project_file_notice.dart';
import '../files/project_file_tree.dart';
import '../files/project_files_controller.dart';
import 'file_diff_view.dart';

/// Changed files and the diff of the chosen one: beside the list when [wide],
/// in its place otherwise. It knows only the files, not what they compare.
class ChangedFilesView extends StatefulWidget {
  const ChangedFilesView({
    super.key,
    required this.files,
    required this.chosen,
    required this.onChoose,
    required this.folds,
    required this.wide,
    this.pending,
    this.onOpenFile,
  });

  final List<FileChange> files;

  /// The path of the open file, which may have no changes any more.
  final String? chosen;
  final ValueChanged<String?> onChoose;
  final DiffFolds folds;
  final bool wide;

  /// Shown in place of a diff that was not read yet; null once diffs were.
  final Widget? pending;

  /// Opens a file of the project, at a line when one is known.
  final void Function(String path, int? line)? onOpenFile;

  @override
  State<ChangedFilesView> createState() => _ChangedFilesViewState();
}

class _ChangedFilesViewState extends State<ChangedFilesView> {
  String? _patch;
  FileDiff? _diff;

  /// The open file's diff, read again only when it changed.
  FileDiff? _diffOf(FileChange? change) {
    final patch = change?.patch;
    if (patch == null) return null;
    if (!identical(patch, _patch)) {
      _patch = patch;
      _diff = FileDiff.parse(patch);
    }
    return _diff;
  }

  @override
  Widget build(BuildContext context) {
    final chosen = widget.chosen;
    if (!widget.wide) return chosen == null ? _list(context) : _pane(chosen);
    return Row(
      children: [
        SizedBox(width: 340, child: _list(context)),
        const VerticalDivider(width: 1),
        Expanded(
          child: chosen == null
              ? ProjectFilesNotice(text: context.v2L10n.changesSelectFile)
              : _pane(chosen),
        ),
      ],
    );
  }

  Widget _list(BuildContext context) {
    var additions = 0;
    var deletions = 0;
    for (final file in widget.files) {
      additions += file.additions;
      deletions += file.deletions;
    }
    final style = Theme.of(context).textTheme.labelMedium;
    return ListView.builder(
      key: const PageStorageKey<String>('changed-files'),
      primary: false,
      itemCount: widget.files.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Wrap(
              spacing: 8,
              children: [
                Text(
                  context.v2L10n.changesFileCount(widget.files.length),
                  style: style,
                ),
                Text.rich(
                  changeCounts(context, additions, deletions),
                  textDirection: TextDirection.ltr,
                  style: style,
                ),
              ],
            ),
          );
        }
        final file = widget.files[i - 1];
        return ListTile(
          key: ValueKey('changes-file-${file.path}'),
          selected: widget.wide && file.path == widget.chosen,
          leading: Icon(_icon(file), size: 20),
          title: _name(context, file.path),
          subtitle: _summary(context, file.path, file),
          trailing: _kind(context, file.kind),
          onTap: () => widget.onChoose(file.path),
        );
      },
    );
  }

  static IconData _icon(FileChange file) => file.folder
      ? Symbols.folder
      : fileTypeIcon(file.path) ?? Symbols.description;

  static Widget _name(BuildContext context, String path) => Text(
    projectFileName(path),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textDirection: TextDirection.ltr,
    textAlign: startAlign(context),
  );

  /// The lines that changed, then the folder of the file; null without both.
  static Widget? _summary(
    BuildContext context,
    String path,
    FileChange? change,
  ) {
    final name = projectFileName(path).length + (path.endsWith('/') ? 1 : 0);
    final folder = path.substring(0, path.length - name);
    final counts = change != null && change.additions + change.deletions > 0;
    if (!counts && folder.isEmpty) return null;
    return Text.rich(
      TextSpan(
        children: [
          if (counts) changeCounts(context, change.additions, change.deletions),
          if (counts && folder.isNotEmpty) const TextSpan(text: '  '),
          TextSpan(text: folder),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textDirection: TextDirection.ltr,
      textAlign: startAlign(context),
    );
  }

  /// Git's letter, with its word for the tooltip and the screen reader.
  static Widget _kind(BuildContext context, OpenValue<FileChangeKind> kind) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final (letter, word, color) = switch (kind.known) {
      FileChangeKind.added => ('A', l.changesAdded, addedColor(context)),
      FileChangeKind.deleted => (
        'D',
        l.changesDeleted,
        theme.colorScheme.error,
      ),
      FileChangeKind.modified ||
      null => ('M', l.changesModified, theme.colorScheme.onSurfaceVariant),
    };
    return Tooltip(
      message: word,
      excludeFromSemantics: true,
      child: Text(
        letter,
        semanticsLabel: word,
        style: theme.textTheme.labelLarge?.copyWith(color: color),
      ),
    );
  }

  Widget _pane(String path) {
    final change = widget.files.where((file) => file.path == path).firstOrNull;
    final diff = _diffOf(change);
    final l = context.v2L10n;
    final onOpenFile = widget.onOpenFile;
    final openable =
        onOpenFile != null &&
        change != null &&
        change.inProject &&
        !change.folder &&
        change.kind.known != FileChangeKind.deleted &&
        !(diff?.submodule ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 4),
          child: Row(
            children: [
              if (widget.wide)
                const SizedBox(width: 12, height: 48)
              else
                IconButton(
                  key: const ValueKey('changes-back'),
                  icon: const BackButtonIcon(),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => widget.onChoose(null),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DefaultTextStyle.merge(
                      style: Theme.of(context).textTheme.titleSmall,
                      child: _name(context, path),
                    ),
                    if (_summary(context, path, change) case final summary?)
                      DefaultTextStyle.merge(
                        style: Theme.of(context).textTheme.bodySmall,
                        child: summary,
                      ),
                  ],
                ),
              ),
              if (openable)
                IconButton(
                  key: const ValueKey('changes-open-file'),
                  icon: const Icon(Symbols.file_open),
                  tooltip: l.changesOpenFile,
                  onPressed: () => onOpenFile(path, diff?.firstChangedLine),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _content(l, change, diff)),
      ],
    );
  }

  Widget _content(V2Localizations l, FileChange? change, FileDiff? diff) {
    if (change == null) return ProjectFileNotice(text: l.changesFileGone);
    if (change.folder) return ProjectFileNotice(text: l.changesNewFolder);
    if (diff == null) {
      if (widget.pending case final pending?) return pending;
      // Counts without lines are lines left out; none say nothing of a size.
      return ProjectFileNotice(
        text: change.additions + change.deletions > 0
            ? l.changesLinesLeftOut
            : l.changesNoText,
      );
    }
    if (diff.sections.isEmpty && diff.notes.isEmpty) {
      return ProjectFileNotice(
        text: diff.binary
            ? l.changesBinary
            : change.kind.known == FileChangeKind.added ||
                  change.kind.known == FileChangeKind.deleted
            ? l.filesEmptyFile
            : l.changesNoText,
      );
    }
    return FileDiffView(
      // Each file keeps its own scroll position.
      key: PageStorageKey<String>('changes-diff-${change.path}'),
      path: change.path,
      diff: diff,
      folds: widget.folds,
    );
  }
}
