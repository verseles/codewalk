import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/attachment_sniff.dart' show formatAttachmentBytes;
import '../../shared/media/file_export.dart';
import '../../shared/media/video_file.dart' show videoFileExtensions;
import '../../shared/rendering/file_path_markdown.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'project_files_controller.dart';

export '../../shared/media/file_export.dart' show mobileExportBytes;

/// Runs a [FileExportAction] on the project file at [path].
typedef ProjectFileAction = void Function(String path, FileExportAction action);

/// What can be done with the file of [files] at [path] (#692): nothing where
/// its harness reads no files or the platform keeps none.
Set<FileExportAction> projectFileActions(
  BuildContext context,
  ProjectFiles? files,
  String path,
) {
  if (files is! ProjectFileExporter) return const {};
  final windows = !files!.root.startsWith('/');
  return context.read<FileExportPort?>()?.actionsFor(
        projectFileName(path, windows: windows),
      ) ??
      const {};
}

/// The extensions of the videos of [files] the device's own player takes
/// (#736).
Set<String> videosHandedOver(BuildContext context, ProjectFiles? files) => {
  for (final extension in videoFileExtensions)
    if (projectFileActions(
      context,
      files,
      'video.$extension',
    ).contains(FileExportAction.open))
      extension,
};

String projectFileActionLabel(V2Localizations l, FileExportAction action) =>
    switch (action) {
      FileExportAction.save => l.filesSaveToDevice,
      FileExportAction.share => l.filesShare,
      FileExportAction.open => l.filesOpenWith,
    };

IconData _icon(FileExportAction action) => switch (action) {
  FileExportAction.save => Symbols.download,
  FileExportAction.share => Symbols.share,
  FileExportAction.open => Symbols.open_in_new,
};

List<PopupMenuEntry<FileExportAction>> _menuItems(
  BuildContext context,
  Set<FileExportAction> actions,
) => [
  for (final action in actions)
    _menuItem(
      'files-action-${action.name}',
      action,
      _icon(action),
      projectFileActionLabel(context.v2L10n, action),
    ),
];

PopupMenuItem<T> _menuItem<T>(
  String key,
  T value,
  IconData icon,
  String label,
) => PopupMenuItem(
  key: ValueKey(key),
  value: value,
  child: Row(
    children: [
      Icon(icon, size: 20),
      const SizedBox(width: 12),
      Flexible(child: Text(label)),
    ],
  ),
);

/// Offers the actions of a file where it was pressed, and runs the picked one.
Future<void> showProjectFileMenu(
  BuildContext context, {
  required Set<FileExportAction> actions,
  required Offset at,
  required ValueChanged<FileExportAction> onAction,
}) => _showMenuAt(context, at, _menuItems(context, actions), onAction);

/// The menu of a row of the tree or of an open file (#786): a file goes
/// to the message as a mention through [mentionFile], any path is copied as
/// the server spells it, and a file's [actions] follow.
Future<void> showProjectEntryMenu(
  BuildContext context, {
  required ProjectFiles files,
  required String path,
  required bool directory,
  required Offset at,
  required Set<FileExportAction> actions,
  required ValueChanged<FileExportAction> onAction,
  bool Function(String path)? mentionFile,
  ScaffoldMessengerState? messenger,
}) {
  final l = context.v2L10n;
  final says = messenger ?? ScaffoldMessenger.maybeOf(context);
  return _showMenuAt<VoidCallback>(context, at, [
    if (!directory && mentionFile != null)
      _menuItem(
        'files-action-mention',
        () {
          if (mentionFile(path)) showAppSnackBar(says, l.filesAddedToChat);
        },
        Symbols.add_comment,
        l.filesAddToChat,
      ),
    _menuItem(
      'files-action-copy-path',
      () async {
        await Clipboard.setData(
          ClipboardData(text: projectServerPath(files.root, path)),
        );
        showAppSnackBar(says, l.commonCopiedToClipboard);
      },
      Symbols.content_copy,
      l.filesCopyPath,
    ),
    if (!directory)
      for (final action in actions)
        _menuItem(
          'files-action-${action.name}',
          () => onAction(action),
          _icon(action),
          projectFileActionLabel(l, action),
        ),
  ], (run) => run());
}

Future<void> _showMenuAt<T>(
  BuildContext context,
  Offset at,
  List<PopupMenuEntry<T>> items,
  ValueChanged<T> onPicked,
) async {
  if (items.isEmpty) return;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final point = overlay.globalToLocal(at);
  final picked = await showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(
      point & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: items,
  );
  if (picked != null) onPicked(picked);
}

/// The menu of a file the conversation's work left on the server.
class ProjectFileActionsMenu extends StatelessWidget {
  const ProjectFileActionsMenu({
    super.key,
    required this.actions,
    required this.onAction,
  });

  final Set<FileExportAction> actions;
  final ValueChanged<FileExportAction> onAction;

  @override
  Widget build(BuildContext context) => PopupMenuButton<FileExportAction>(
    key: const ValueKey('files-more'),
    icon: const Icon(Symbols.more_vert, size: 20),
    tooltip: context.v2L10n.filesMoreActions,
    onSelected: onAction,
    itemBuilder: (context) => _menuItems(context, actions),
  );
}

/// The same actions as buttons, under a notice that shows no file.
class ProjectFileActionButtons extends StatelessWidget {
  const ProjectFileActionButtons({
    super.key,
    required this.actions,
    required this.onAction,
  });

  final Set<FileExportAction> actions;
  final ValueChanged<FileExportAction> onAction;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 8,
    children: [
      for (final action in actions)
        TextButton.icon(
          key: ValueKey('files-notice-${action.name}'),
          onPressed: () => onAction(action),
          icon: Icon(_icon(action), size: 18),
          label: Text(projectFileActionLabel(context.v2L10n, action)),
        ),
    ],
  );
}

/// The file links of the text below open files of [files], and offer their
/// actions on a long press or a right click.
class ProjectFileLinkScope extends StatelessWidget {
  const ProjectFileLinkScope({
    super.key,
    required this.files,
    required this.child,
  });

  final ProjectFiles? files;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final files = this.files;
    return FileLinkScope(
      root: files?.root,
      handsOver: videosHandedOver(context, files),
      onPlay: (_, path) {
        final file = files == null ? null : projectTextPath(files.root, path);
        if (file == null || !context.mounted) return;
        unawaited(
          exportProjectFile(
            context,
            files: files!,
            path: file,
            action: FileExportAction.open,
          ),
        );
      },
      onMenu: projectFileActions(context, files, '').isEmpty
          ? null
          : (link, path, at) {
              final file = projectTextPath(files!.root, path);
              if (file == null) return;
              unawaited(
                showProjectFileMenu(
                  link,
                  actions: projectFileActions(context, files, file),
                  at: at,
                  onAction: (action) {
                    // The link may have left the screen while the menu was
                    // open; this scope is still there.
                    if (!context.mounted) return;
                    unawaited(
                      exportProjectFile(
                        context,
                        files: files,
                        path: file,
                        action: action,
                        origin: at & const Size.square(1),
                      ),
                    );
                  },
                ),
              );
            },
      child: child,
    );
  }
}

/// Copies the server's file at [path] to this device and saves, shares or
/// opens it. While it copies, a dialog shows how far it is and cancels it;
/// [gone], when it turns true at a change of [owner], cancels it as well.
/// How it ended is said on [messenger], or the nearest one.
Future<void> exportProjectFile(
  BuildContext context, {
  required ProjectFiles files,
  required String path,
  required FileExportAction action,
  ScaffoldMessengerState? messenger,
  Rect? origin,
  Listenable? owner,
  bool Function()? gone,
}) async {
  final port = context.read<FileExportPort?>();
  if (port == null || files is! ProjectFileExporter) return;
  final l = context.v2L10n;
  final says = messenger ?? ScaffoldMessenger.maybeOf(context);
  final box = context.findRenderObject();
  // A tablet's or a Mac's sheet points at what was pressed.
  final pressed =
      origin ??
      (box is RenderBox && box.hasSize && !box.size.isEmpty
          ? box.localToGlobal(Offset.zero) & box.size
          : null);
  final navigator = Navigator.of(context, rootNavigator: true);
  final exporter = files as ProjectFileExporter;
  final ended = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ExportDialog(
      exporter: exporter,
      port: port,
      path: path,
      name: projectFileName(path, windows: !files.root.startsWith('/')),
      action: action,
      owner: owner,
      gone: gone,
    ),
  );
  final String? message;
  if (ended is ReceivedFile) {
    final outcome = await port.deliver(
      ended,
      action,
      origin: pressed,
      confirmReplace: (name) async =>
          navigator.mounted ? await _askReplace(navigator.context, name) : null,
    );
    // What was handed over may still be read by the app that took it, also
    // when a share sheet reports that nothing was chosen; the sweep has it.
    final kept =
        outcome == FileExportOutcome.handed ||
        (action == FileExportAction.share &&
            outcome == FileExportOutcome.cancelled);
    if (!kept) unawaited(ended.discard());
    message = switch (outcome) {
      FileExportOutcome.saved => l.filesSavedToDevice,
      FileExportOutcome.noApp => l.filesNoAppToOpen,
      FileExportOutcome.failed => l.filesExportFailed,
      FileExportOutcome.handed || FileExportOutcome.cancelled => null,
    };
  } else {
    final failed = ended as ProjectFileException?;
    message = switch (failed?.failure) {
      null || ProjectFileFailure.cancelled => null,
      ProjectFileFailure.notFound => l.filesNotFound,
      ProjectFileFailure.tooLarge =>
        action == FileExportAction.share &&
                _saveTakes(port, exporter, failed?.size)
            ? l.filesShareTooLarge
            : l.filesExportTooLarge,
      // A lease that is only being renewed is stale too, and moved nowhere.
      ProjectFileFailure.stale when gone?.call() ?? false => l.filesStale,
      ProjectFileFailure.unknownSize => l.filesIncompatible,
      _ => l.filesExportFailed,
    };
  }
  if (message != null) showAppSnackBar(says, message);
}

int _limit(
  FileExportPort port,
  ProjectFileExporter exporter,
  FileExportAction action,
) {
  final most = port.maxBytesFor(action);
  return math.min(most, exporter.maxExportBytes ?? most);
}

/// Whether a file of [size] too large to share may still be saved.
bool _saveTakes(FileExportPort port, ProjectFileExporter exporter, int? size) {
  final save = _limit(port, exporter, FileExportAction.save);
  return save > _limit(port, exporter, FileExportAction.share) &&
      (size == null || size <= save);
}

Future<bool> _askReplace(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('files-export-replace'),
        content: Text(context.v2L10n.filesReplaceQuestion(name)),
        actions: [
          TextButton(
            key: const ValueKey('files-export-replace-no'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.v2L10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('files-export-replace-yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.v2L10n.filesReplace),
          ),
        ],
      ),
    ) ??
    false;

/// Copies one file. It closes with the [ReceivedFile], with the
/// [ProjectFileException] that ended it, or with null when the user did.
class _ExportDialog extends StatefulWidget {
  const _ExportDialog({
    required this.exporter,
    required this.port,
    required this.path,
    required this.name,
    required this.action,
    required this.owner,
    required this.gone,
  });

  final ProjectFileExporter exporter;
  final FileExportPort port;
  final String path;
  final String name;
  final FileExportAction action;
  final Listenable? owner;
  final bool Function()? gone;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  final _received = ValueNotifier(0);
  ProjectFileRead<ProjectFileDownload>? _read;
  int? _size;

  /// The mobile question is on screen; [_size] is null when unknown.
  bool _asking = false;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    widget.owner?.addListener(_ownerChanged);
    unawaited(_start());
  }

  @override
  void dispose() {
    _left = true;
    widget.owner?.removeListener(_ownerChanged);
    _read?.cancel();
    _received.dispose();
    super.dispose();
  }

  void _ownerChanged() {
    if (widget.gone?.call() ?? false) {
      _leave(const ProjectFileException(ProjectFileFailure.stale));
    }
  }

  void _leave([Object? result]) {
    if (_left) return;
    _left = true;
    _read?.cancel();
    // Its own route, whatever opened over it meanwhile.
    final route = ModalRoute.of<Object>(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(context).pop(result);
    } else {
      Navigator.of(context).removeRoute(route, result);
    }
  }

  Future<void> _start({bool agreed = false}) async {
    final most = _limit(widget.port, widget.exporter, widget.action);
    // The size of most files is known only once they are asked for: on a
    // mobile network the first try stops at what needs no question.
    final asks =
        !agreed &&
        most > mobileExportBytes &&
        await widget.port.onMobileNetwork();
    if (_left) return;
    final read = _read = widget.exporter.download(
      widget.path,
      maxBytes: asks ? mobileExportBytes : most,
    );
    ReceivedFile? copy;
    try {
      final file = await read.result;
      if (_left) return;
      setState(() => _size = file.size);
      copy = await widget.port.receive(
        file.chunks,
        name: widget.name,
        action: widget.action,
        onReceived: (total) {
          if (!_left) _received.value = total;
        },
      );
    } on Object catch (error) {
      if (_left) return;
      final failure = error is ProjectFileException ? error : null;
      final size = failure?.size;
      if (asks &&
          failure?.failure == ProjectFileFailure.tooLarge &&
          (size == null || size <= most)) {
        _received.value = 0;
        setState(() {
          _size = size;
          _asking = true;
        });
        return;
      }
      _leave(
        failure ?? const ProjectFileException(ProjectFileFailure.unavailable),
      );
      return;
    }
    // Left meanwhile: nobody waits for this copy.
    if (_left) return copy.discard();
    _leave(copy);
  }

  void _agree() {
    setState(() => _asking = false);
    unawaited(_start(agreed: true));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final size = _size;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _leave},
      child: PopScope(
        // Back leaves too: a copy that ends while the dialog fades away must
        // not close what is behind it.
        onPopInvokedWithResult: (_, _) {
          _left = true;
          _read?.cancel();
        },
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            key: const ValueKey('files-export-dialog'),
            title: Text(
              widget.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            content: _asking
                ? Text(
                    l.filesMobileData(
                      size == null
                          ? '> ${formatAttachmentBytes(mobileExportBytes)}'
                          : formatAttachmentBytes(size),
                    ),
                  )
                : ValueListenableBuilder(
                    valueListenable: _received,
                    builder: (context, received, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(l.filesDownloading),
                        const SizedBox(height: 12),
                        if (size == null || size == 0)
                          const AppIndeterminateBar()
                        else
                          LinearProgressIndicator(
                            key: const ValueKey('files-export-progress'),
                            // A size told for packed bytes may be passed.
                            value: math.min(1, received / size),
                          ),
                        const SizedBox(height: 8),
                        Text(
                          [
                            formatAttachmentBytes(received),
                            if (size != null) formatAttachmentBytes(size),
                          ].join(' / '),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
            actions: [
              TextButton(
                key: const ValueKey('files-export-cancel'),
                onPressed: _leave,
                child: Text(l.commonCancel),
              ),
              if (_asking)
                FilledButton(
                  key: const ValueKey('files-export-continue'),
                  onPressed: _agree,
                  child: Text(l.filesExportContinue),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether to copy a file whose edits here are not saved: only the server's
/// file is copied.
Future<bool> askExportUnsaved(BuildContext context) async {
  final l = context.v2L10n;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('files-export-unsaved'),
          title: Text(l.filesUnsavedTitle),
          content: Text(l.filesExportUnsaved),
          actions: [
            TextButton(
              key: const ValueKey('files-export-unsaved-cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('files-export-unsaved-continue'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l.filesExportContinue),
            ),
          ],
        ),
      ) ??
      false;
}
