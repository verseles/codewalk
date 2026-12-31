import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/attachment_picker.dart';
import '../../shared/media/clipboard_choice.dart';
import '../../shared/media/incoming_files.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'composer_attachments_controller.dart';
import 'composer_drop_zone.dart';
import 'composer_incoming.dart';

/// Lets the composer's field take files and pictures from the clipboard
/// (#739): by the paste keys, its menu and the browser's own paste. Text goes
/// in as the field's own paste would put it. The pictures an Android keyboard
/// inserts by itself go in the same way (#742).
class ComposerPaste extends StatefulWidget {
  const ComposerPaste({
    super.key,
    required this.attachments,
    required this.accepts,
    required this.focusNode,
    this.shell,
    required this.builder,
  });

  final ComposerAttachmentsController attachments;

  /// Whether files go in now; where not, the clipboard is not even looked at.
  final bool accepts;
  final FocusNode focusNode;

  /// Whether the field writes a command now, where it may.
  final bool Function()? shell;

  /// Builds the field with its menu and what it takes from a keyboard.
  final Widget Function(
    BuildContext context,
    EditableTextContextMenuBuilder menu,
    ContentInsertionConfiguration? inserts,
  )
  builder;

  /// The pictures every harness reads, of those a keyboard inserts.
  static const insertable = [
    'image/png',
    'image/jpeg',
    'image/jpg',
    'image/gif',
    'image/webp',
  ];

  /// How long the clipboard's text may take to come.
  static const textWithin = Duration(seconds: 10);

  @override
  State<ComposerPaste> createState() => _ComposerPasteState();
}

class _ComposerPasteState extends State<ComposerPaste> {
  late final _action = _PasteAction(this);
  IncomingFilesPort? _port;
  StreamSubscription<IncomingPaste>? _pastes;

  /// The pastes asked for so far: each is decided after the one before.
  Future<void>? _turn;

  /// The field as each paste not decided yet found it.
  final _found = <_Found>[];

  @override
  void initState() {
    super.initState();
    _port = context.read<IncomingFilesPort?>();
    _pastes = _port?.pastes.listen(_browserPaste);
  }

  @override
  void dispose() {
    unawaited(_pastes?.cancel());
    super.dispose();
  }

  /// Whether a paste looks for files at all.
  bool get _looks =>
      _port != null &&
      widget.accepts &&
      context.read<AttachmentBlobRepository?>() != null;

  /// Whether files go in now: as for a drop, the field is there to be touched.
  bool get _open => _looks && composerInReach(context);

  EditableTextState? get _field =>
      widget.focusNode.context?.findAncestorStateOfType<EditableTextState>();

  /// Runs one paste: the files of the clipboard, or else its text, once.
  ///
  /// It takes its turn now, at the gesture. What it pastes is read at once,
  /// whatever waits before it; only the pasting goes in the order asked for,
  /// and Send and later files wait behind a paste that may be of files.
  void _paste(
    EditableTextState field,
    SelectionChangedCause cause, {
    bool tellNothing = false,
  }) {
    // As in Flutter's own paste, before anything is read.
    if (field.widget.readOnly || !field.textEditingValue.selection.isValid) {
      return;
    }
    final fromMenu = cause == SelectionChangedCause.toolbar;
    if (fromMenu) field.hideToolbar();
    final attachments = widget.attachments;
    final binding = attachments.binding;
    final shell = widget.shell?.call();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    final found = _Found(field.textEditingValue);
    _found.add(found);
    // Another conversation's field, or none: the paste is not for it.
    bool here() =>
        mounted &&
        field.mounted &&
        identical(attachments, widget.attachments) &&
        binding == attachments.binding;
    // The same field may write a message or a command.
    bool sameMode() => shell == widget.shell?.call();
    final looking = _looks ? _look(_port!) : null;
    final copying = _copied(looking, here);

    Future<({Future<IncomingBatch> files})> decide() async {
      ({Future<IncomingBatch> files}) none([IncomingRefusal? why]) =>
          (files: Future.value(IncomingBatch(refused: {?why})));
      final copied = await copying;
      _found.remove(found);
      final files = copied?.files;
      if (files != null) {
        // The menu is hidden from the next frame on, and may cover the field.
        if (fromMenu && here() && !_open) {
          await WidgetsBinding.instance.endOfFrame;
        }
        if (here() && sameMode() && _open) return (files: files.open());
        files.close();
      }
      if (!here()) return none(IncomingRefusal.left);
      if (files != null || !sameMode()) return none(IncomingRefusal.notNow);
      final now = field.textEditingValue;
      if (copied == null || field.widget.readOnly || !now.selection.isValid) {
        return none();
      }
      final text = copied.text ?? '';
      if (text.isEmpty) {
        if (tellNothing) {
          showAppSnackBar(messenger, l10n.composerPasteNothing);
        }
        return none();
      }
      field.userUpdateTextEditingValue(
        pastedInto(found.value, now, text),
        cause,
      );
      // For the pastes that wait, these words were there already.
      for (final next in _found) {
        next.value = pastedInto(found.value, next.value, text);
      }
      if (fromMenu) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (field.mounted) {
            field.bringIntoView(field.textEditingValue.selection.extent);
          }
        });
      }
      return none();
    }

    final decided = _turn?.then((_) => decide()) ?? decide();
    final turn = _turn = decided.then((_) {}, onError: (_) {});
    unawaited(
      turn.whenComplete(() {
        if (identical(_turn, turn)) _turn = null;
      }),
    );
    final files = decided.then((decision) => decision.files);
    if (looking != null) {
      unawaited(_stage(files, decided: turn));
      return;
    }
    unawaited(
      files.then((batch) {
        for (final why in batch.refused) {
          showAppSnackBar(messenger, refusalText(l10n, why));
        }
      }),
    );
  }

  /// What one paste is of: the files [looking] found, or else the text, from
  /// that same look where it saw one. Null when the text cannot be read, or is
  /// not wanted any more: not [here].
  static Future<({IncomingClipboard? files, String? text})?> _copied(
    Future<IncomingClipboard?>? looking,
    bool Function() here,
  ) async {
    final clipboard = looking == null ? null : await looking;
    if (clipboard != null) {
      if (clipboard.attaches) return (files: clipboard, text: null);
      clipboard.close();
      return (files: null, text: clipboard.text);
    }
    if (!here()) return null;
    try {
      final data = await Clipboard.getData(
        Clipboard.kTextPlain,
      ).timeout(ComposerPaste.textWithin);
      return (files: null, text: data?.text);
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'composer',
          context: ErrorDescription('while pasting text'),
        ),
      );
      return null;
    }
  }

  /// What the clipboard holds besides text, or null for text alone, and when
  /// it fails or takes too long to say.
  static Future<IncomingClipboard?> _look(IncomingFilesPort port) async {
    final reading = port.readClipboard();
    try {
      return await reading.timeout(port.clipboardWithin);
    } on Object {
      unawaited(reading.then((late) => late?.close()).catchError((_) {}));
      return null;
    }
  }

  Future<void> _stage(Future<IncomingBatch> files, {Future<void>? decided}) =>
      stageIncoming(
        context,
        widget.attachments,
        files,
        unnamed: context.v2L10n.composerPastedImage,
        decided: decided,
      );

  void _refuse() => showAppSnackBar(
    ScaffoldMessenger.maybeOf(context),
    context.v2L10n.composerAttachNotNow,
  );

  /// The browser pastes text by itself unless the files are taken here, while
  /// its event lasts.
  void _browserPaste(IncomingPaste paste) {
    if (paste.taken ||
        !widget.focusNode.hasFocus ||
        !paste.clipboard.attaches) {
      return;
    }
    paste.taken = true;
    _open ? unawaited(_stage(paste.clipboard.open())) : _refuse();
  }

  /// What the field tells the keyboard that it takes: it is told once, when it
  /// opens, so a moment without files is answered at the insertion instead.
  ContentInsertionConfiguration? get _inserts =>
      !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          context.read<AttachmentBlobRepository?>() != null
      ? ContentInsertionConfiguration(
          allowedMimeTypes: ComposerPaste.insertable,
          onContentInserted: _keyboardInsert,
        )
      : null;

  /// Flutter has read the whole picture by now, whatever its size: only the
  /// limit of an attachment is left to apply.
  void _keyboardInsert(KeyboardInsertedContent content) {
    if (!widget.accepts || !composerInReach(context)) {
      _refuse();
      return;
    }
    final data = content.data;
    unawaited(
      _stage(
        Future.value(
          data == null
              ? IncomingBatch(refused: const {IncomingRefusal.unreadable})
              : IncomingBatch(
                  files: [
                    PickedAttachmentFile(
                      name: '',
                      byteSize: data.length,
                      mimeHint: content.mimeType,
                      openRead: () => Stream.value(data),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _menu(BuildContext context, EditableTextState field) {
    if (SystemContextMenu.isSupportedByField(field)) {
      return SystemContextMenu.editableText(editableTextState: field);
    }
    final items = field.contextMenuButtonItems;
    if (_looks) {
      final own = items.indexWhere(
        (item) => item.type == ContextMenuButtonType.paste,
      );
      final hasText = own >= 0;
      final paste = ContextMenuButtonItem(
        type: ContextMenuButtonType.paste,
        onPressed: () =>
            _paste(field, SelectionChangedCause.toolbar, tellNothing: !hasText),
      );
      if (hasText) {
        items[own] = paste;
      } else if (field.clipboardStatus.value == ClipboardStatus.notPasteable) {
        // The field offers it for text only. What else there is shows when it
        // is pressed: the clipboard is not read to draw a menu.
        final all = items.indexWhere(
          (item) => item.type == ContextMenuButtonType.selectAll,
        );
        items.insert(all < 0 ? items.length : all, paste);
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: field.contextMenuAnchors,
      buttonItems: items,
    );
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {PasteTextIntent: _action},
    child: Builder(
      builder: (context) => widget.builder(context, _menu, _inserts),
    ),
  );
}

class _Found {
  _Found(this.value);
  TextEditingValue value;
}

/// Takes the paste keys' place; what it cannot take goes to the field.
class _PasteAction extends Action<PasteTextIntent> {
  _PasteAction(this.paste);
  final _ComposerPasteState paste;

  @override
  bool get isActionEnabled => callingAction?.isActionEnabled ?? false;

  @override
  bool isEnabled(PasteTextIntent intent) =>
      callingAction?.isEnabled(intent) ?? false;

  @override
  bool consumesKey(PasteTextIntent intent) =>
      callingAction?.consumesKey(intent) ?? true;

  @override
  void invoke(PasteTextIntent intent) {
    final field = paste._field;
    if (field == null) {
      callingAction?.invoke(intent);
      return;
    }
    paste._paste(field, intent.cause);
  }
}

/// [now] with [text] pasted, for a paste asked for in [before].
///
/// It goes where it was asked for, before the words typed there since. When
/// the field changed in another way it goes to the cursor, and words selected
/// since stay: they are not those it was to replace.
@visibleForTesting
TextEditingValue pastedInto(
  TextEditingValue before,
  TextEditingValue now,
  String text,
) {
  if (now.text == before.text && now.selection == before.selection) {
    return now
        .copyWith(selection: TextSelection.collapsed(offset: now.selection.end))
        .replaced(now.selection, text);
  }
  final start = before.selection.isValid ? before.selection.start : -1;
  if (start >= 0 && now.text != before.text && now.selection.isCollapsed) {
    final after = before.selection.textAfter(before.text);
    final end = now.text.length - after.length;
    if (end > start &&
        now.selection.end == end &&
        now.text.startsWith(before.text.substring(0, start)) &&
        now.text.endsWith(after)) {
      return now.replaced(TextRange.collapsed(start), text);
    }
  }
  final at = now.selection.end;
  final next = now.replaced(TextRange.collapsed(at), text);
  return next.copyWith(
    selection: TextSelection.collapsed(offset: at + text.length),
  );
}

extension on IncomingClipboard {
  bool get attaches =>
      clipboardAttaches(text: text, names: names, files: files, image: image);
}
