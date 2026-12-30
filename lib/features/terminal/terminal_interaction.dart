import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:xterm/xterm.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'terminal_links.dart';

enum _Command { copy, paste, larger, smaller, normalSize }

class _CommandIntent extends Intent {
  const _CommandIntent(this.command);
  final _Command command;
}

/// The keys of [platform]. Everything else, Ctrl+C and Ctrl+A included, is the
/// shell's.
Map<ShortcutActivator, Intent> terminalShortcuts(TargetPlatform platform) {
  final apple =
      platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;
  SingleActivator key(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(key, control: !apple, meta: apple, shift: shift);
  const copy = _CommandIntent(_Command.copy);
  const paste = _CommandIntent(_Command.paste);
  return {
    key(LogicalKeyboardKey.keyC, shift: !apple): copy,
    key(LogicalKeyboardKey.keyV, shift: !apple): paste,
    // Windows users expect it, and no shell there needs the other meaning.
    if (platform == TargetPlatform.windows) key(LogicalKeyboardKey.keyV): paste,
    if (!apple) ...{
      const SingleActivator(LogicalKeyboardKey.insert, control: true): copy,
      const SingleActivator(LogicalKeyboardKey.insert, shift: true): paste,
    },
    for (final plus in [
      key(LogicalKeyboardKey.equal),
      key(LogicalKeyboardKey.equal, shift: true),
      key(LogicalKeyboardKey.add, shift: true),
      key(LogicalKeyboardKey.numpadAdd),
    ])
      plus: const _CommandIntent(_Command.larger),
    for (final minus in [
      key(LogicalKeyboardKey.minus),
      key(LogicalKeyboardKey.numpadSubtract),
    ])
      minus: const _CommandIntent(_Command.smaller),
    for (final zero in [
      key(LogicalKeyboardKey.digit0),
      key(LogicalKeyboardKey.numpad0),
    ])
      zero: const _CommandIntent(_Command.normalSize),
  };
}

/// Pastes the clipboard in [terminal]. Where it cannot be read, as in a browser
/// that was not allowed to, a field takes the paste instead.
///
/// [shell] is the one that takes input now: the text is only for the one that
/// was there when the user asked.
Future<void> pasteInTerminal(
  BuildContext context,
  Terminal terminal,
  Object? Function() shell,
) async {
  final asked = shell();
  if (asked == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final nothing = context.v2L10n.composerPasteNothing;
  String? text;
  try {
    text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  } on Object {
    if (!context.mounted || !identical(shell(), asked)) return;
    text = await showDialog<String>(
      context: context,
      builder: (_) => const _PasteDialog(),
    );
    if (text == null) return;
  }
  if (!context.mounted || !identical(shell(), asked)) return;
  if (text == null || text.isEmpty) {
    showAppSnackBar(messenger, nothing);
    return;
  }
  terminal.paste(text);
}

/// The terminal's view with what a hand or a mouse can do in it: select, copy,
/// paste, open links and change the size of the letters (#773).
class TerminalInteraction extends StatefulWidget {
  const TerminalInteraction({
    super.key,
    required this.terminal,
    required this.selection,
    required this.focusNode,
    required this.shell,
    required this.build,
    this.openLink = openExternalMarkdownLink,
  });

  final Terminal terminal;
  final TerminalController selection;
  final FocusNode focusNode;

  /// The shell that takes input now, or null.
  final Object? Function() shell;
  final Future<void> Function(BuildContext context, String url) openLink;

  /// Builds the view with what this widget needs of it.
  final TerminalView Function(BuildContext context, TerminalViewHooks hooks)
  build;

  @override
  State<TerminalInteraction> createState() => _TerminalInteractionState();
}

/// What [TerminalInteraction] gives the view it wraps.
final class TerminalViewHooks {
  const TerminalViewHooks({
    required this.key,
    required this.scroll,
    required this.fontSize,
    required this.shortcuts,
    required this.onTapUp,
    required this.onSecondaryTapUp,
    required this.onLongPressEnd,
  });
  final GlobalKey<TerminalViewState> key;
  final ScrollController scroll;
  final double fontSize;
  final Map<ShortcutActivator, Intent> shortcuts;
  final void Function(TapUpDetails, CellOffset) onTapUp;
  final void Function(TapUpDetails, CellOffset) onSecondaryTapUp;
  final void Function(Offset) onLongPressEnd;
}

class _TerminalInteractionState extends State<TerminalInteraction> {
  final _view = GlobalKey<TerminalViewState>();
  final _stack = GlobalKey();
  final _scroll = ScrollController();
  final _menu = ContextMenuController();
  final _menuGroup = Object();
  late Buffer _screen;

  /// Grows when the text may have moved in the view.
  final _placed = ValueNotifier(0);

  /// Whether a finger made the selection, which then has handles.
  bool _touched = false;

  /// Whether the pointer that went down only ended a selection.
  bool _endedSelection = false;

  /// While a handle is held: which one, the other end of the selection, where
  /// the finger went down and is on the window, and how far it is from the text.
  bool? _held;
  CellAnchor? _fixed;
  Offset _down = Offset.zero;
  Offset _finger = Offset.zero;
  Offset _grip = Offset.zero;
  Timer? _edge;

  final _fingers = <int, Offset>{};
  double? _pinchDistance;

  /// Whether the last touch had two fingers, and whether it still goes on: then
  /// it neither scrolls, taps nor selects.
  bool _pinched = false;
  bool _pinching = false;
  double _pinchStart = 0;
  double? _pinchSize;

  double get _fontSize =>
      _pinchSize ??
      context.read<AppPreferencesController?>()?.terminalFontSize ??
      AppPreferencesController.terminalFontSizeDefault;

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_onSelection);
    _screen = widget.terminal.buffer;
    widget.terminal.addListener(_onOutput);
  }

  @override
  void didUpdateWidget(TerminalInteraction old) {
    super.didUpdateWidget(old);
    if (old.terminal != widget.terminal) {
      old.terminal.removeListener(_onOutput);
      _screen = widget.terminal.buffer;
      widget.terminal.addListener(_onOutput);
    }
    if (old.selection != widget.selection) {
      old.selection.removeListener(_onSelection);
      widget.selection.addListener(_onSelection);
    }
  }

  @override
  void dispose() {
    widget.selection.removeListener(_onSelection);
    widget.terminal.removeListener(_onOutput);
    _letGo();
    _menu.remove();
    _scroll.dispose();
    _placed.dispose();
    if (kIsWeb) unawaited(BrowserContextMenu.enableContextMenu());
    super.dispose();
  }

  /// What is selected on one screen means nothing on the program's other one.
  void _onOutput() {
    if (identical(_screen, widget.terminal.buffer)) return;
    _screen = widget.terminal.buffer;
    widget.selection.clearSelection();
  }

  void _onSelection() {
    if (widget.selection.selection == null) {
      _touched = false;
      _letGo();
      _menu.remove();
    }
  }

  // Copy and paste

  Future<void> _copy() async {
    final range = widget.selection.selection;
    if (range == null) return;
    final text = widget.terminal.buffer.getText(range);
    widget.selection.clearSelection();
    if (text.isNotEmpty) await Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> _paste() async {
    if (widget.shell() == null) return;
    widget.selection.clearSelection();
    await pasteInTerminal(context, widget.terminal, widget.shell);
  }

  void _selectAll() {
    final buffer = widget.terminal.buffer;
    widget.selection.setSelection(
      buffer.createAnchor(0, 0),
      buffer.createAnchor(buffer.viewWidth, buffer.height - 1),
      mode: SelectionMode.line,
    );
  }

  // The menu

  void _showMenu(Offset at, {String? link}) {
    final l10n = context.v2L10n;
    final selected = widget.selection.selection != null;
    void run(VoidCallback action) {
      _menu.remove();
      action();
    }

    final items = [
      if (selected)
        ContextMenuButtonItem(
          type: ContextMenuButtonType.copy,
          label: l10n.filesMenuCopy,
          onPressed: () => run(() => unawaited(_copy())),
        ),
      if (widget.shell() != null)
        ContextMenuButtonItem(
          type: ContextMenuButtonType.paste,
          label: l10n.filesMenuPaste,
          onPressed: () => run(() => unawaited(_paste())),
        ),
      ContextMenuButtonItem(
        type: ContextMenuButtonType.selectAll,
        label: l10n.filesMenuSelectAll,
        onPressed: () => run(() {
          _selectAll();
          _showMenu(at);
        }),
      ),
      if (link != null)
        ContextMenuButtonItem(
          label: l10n.terminalOpenLink,
          onPressed: () => run(() {
            widget.selection.clearSelection();
            unawaited(widget.openLink(context, link));
          }),
        ),
      ContextMenuButtonItem(
        label: l10n.terminalLinks,
        onPressed: () => run(() => unawaited(_showLinks())),
      ),
    ];
    _menu.show(
      context: context,
      contextMenuBuilder: (_) => TapRegion(
        groupId: _menuGroup,
        onTapOutside: (_) => _menu.remove(),
        child: AdaptiveTextSelectionToolbar.buttonItems(
          anchors: TextSelectionToolbarAnchors(
            primaryAnchor: at,
            // Below the handles, which it would cover on the first rows.
            secondaryAnchor: at + Offset(0, _touched ? 96 : 32),
          ),
          buttonItems: items,
        ),
      ),
    );
  }

  Future<void> _showLinks() async {
    final links = terminalLinks(widget.terminal.buffer);
    if (links.isEmpty) {
      showAppSnackBar(
        ScaffoldMessenger.maybeOf(context),
        context.v2L10n.terminalNoLinks,
      );
      return;
    }
    widget.selection.clearSelection();
    final link = await showDialog<String>(
      context: context,
      builder: (_) => _LinksDialog(links: links),
    );
    if (link != null && mounted) await widget.openLink(context, link);
  }

  void _onTapUp(TapUpDetails details, CellOffset cell) {
    if (_endedSelection || _pinched) return;
    final keys = HardwareKeyboard.instance;
    final wanted =
        details.kind != PointerDeviceKind.mouse ||
        (_isApple ? keys.isMetaPressed : keys.isControlPressed);
    if (!wanted) return;
    final link = terminalLinkAt(widget.terminal.buffer, cell);
    if (link != null) unawaited(widget.openLink(context, link));
  }

  bool get _isApple =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;

  void _onSecondaryTapUp(TapUpDetails details, CellOffset cell) => _showMenu(
    details.globalPosition,
    link: terminalLinkAt(widget.terminal.buffer, cell),
  );

  void _onLongPressEnd(Offset at) {
    if (_pinched) return widget.selection.clearSelection();
    final render = _view.currentState!.renderTerminal;
    setState(() => _touched = widget.selection.selection != null);
    _showMenu(
      at - const Offset(0, 24),
      link: terminalLinkAt(
        widget.terminal.buffer,
        render.getCellOffset(render.globalToLocal(at)),
      ),
    );
  }

  // The handles

  void _dragStart(bool start, CellOffset cell, CellOffset other, Offset at) {
    if (_held != null) return;
    _menu.remove();
    _held = start;
    _fixed = widget.terminal.buffer.createAnchorFromOffset(other);
    _down = _finger = at;
    final render = _view.currentState!.renderTerminal;
    _grip =
        render.globalToLocal(at) -
        render.getOffset(cell) -
        Offset(0, render.lineHeight / 2);
    _edge = Timer.periodic(const Duration(milliseconds: 60), (_) => _pull());
  }

  /// Where the held end of the selection is wanted, in the view.
  Offset get _wanted =>
      _view.currentState!.renderTerminal.globalToLocal(_finger) - _grip;

  void _dragTo(bool start, Offset at) {
    if (_held != start) return;
    _finger = at;
    _extend();
  }

  /// Ends the drag when the text it selects is gone, as when its line left the
  /// scrollback, which nobody tells of.
  bool get _lost {
    final lost =
        !(_fixed?.attached ?? false) || widget.selection.selection == null;
    if (lost) _letGo();
    return lost;
  }

  void _extend() {
    if (_lost) return;
    final buffer = widget.terminal.buffer;
    final fixed = _fixed!;
    final render = _view.currentState!.renderTerminal;
    final at = _wanted - render.getOffset(const CellOffset(0, 0));
    // An end lies between two cells, so also after the last one of a row.
    final cell = CellOffset(
      (at.dx / render.cellSize.width).round().clamp(0, buffer.viewWidth),
      (at.dy / render.lineHeight).floor().clamp(0, buffer.lines.length - 1),
    );
    widget.selection.setSelection(
      buffer.createAnchorFromOffset(fixed.offset),
      buffer.createAnchorFromOffset(cell),
      mode: SelectionMode.line,
    );
  }

  /// Scrolls while the finger is at the upper or lower edge.
  void _pull() {
    if (_lost || !_scroll.hasClients) return;
    final render = _view.currentState!.renderTerminal;
    final wanted = _wanted.dy;
    final low =
        render.globalToLocal(_finger).dy > render.size.height - 24 &&
        _finger.dy > _down.dy + render.lineHeight / 2;
    final step = wanted < 4
        ? -render.lineHeight
        : low || wanted > render.size.height - 4
        ? render.lineHeight
        : 0.0;
    if (step == 0) return;
    final position = _scroll.position;
    final to = (position.pixels + step).clamp(0.0, position.maxScrollExtent);
    if (to == position.pixels) return;
    position.jumpTo(to);
    _extend();
  }

  void _letGo() {
    _edge?.cancel();
    _edge = null;
    _fixed?.dispose();
    _fixed = null;
    _held = null;
  }

  void _dragEnd(bool start) {
    if (_held != start) return;
    _letGo();
    if (mounted && widget.selection.selection != null) {
      setState(() {});
      _showMenu(_finger - const Offset(0, 48));
    }
  }

  List<Widget> _handles(BuildContext context) {
    final range = widget.selection.selection?.normalized;
    final view = _view.currentState;
    final stack = _stack.currentContext?.findRenderObject() as RenderBox?;
    if (!_touched || range == null || view == null || stack == null) {
      return const [];
    }
    final render = view.renderTerminal;
    if (!render.hasSize || !stack.hasSize) return const [];
    Widget? handle(CellOffset cell, CellOffset other, {required bool start}) {
      final local = render.getOffset(cell) + Offset(0, render.lineHeight);
      // One that is held stays, or its finger would be lost.
      if (_held == null &&
          (local.dy < 0 || local.dy > render.size.height + render.lineHeight)) {
        return null;
      }
      final at = stack.globalToLocal(render.localToGlobal(local));
      double inside(double value, double size) =>
          value.clamp(0, max(0, size - _Handle.size)).toDouble();
      // Outside the terminal no finger would reach it.
      return Positioned(
        key: ValueKey(start ? 'terminal-select-start' : 'terminal-select-end'),
        left: inside(at.dx - (start ? _Handle.size - 4 : 4), stack.size.width),
        top: inside(at.dy, stack.size.height),
        child: _Handle(
          start: start,
          onStart: (at) => _dragStart(start, cell, other, at),
          onMove: (at) => _dragTo(start, at),
          onEnd: () => _dragEnd(start),
        ),
      );
    }

    return [
      ?handle(range.begin, range.end, start: true),
      ?handle(range.end, range.begin, start: false),
    ];
  }

  // The size of the letters

  void _setFontSize(double? size) =>
      context.read<AppPreferencesController?>()?.setTerminalFontSize(size);

  double? get _fingersApart => _fingers.length == 2
      ? (_fingers.values.first - _fingers.values.last).distance
      : null;

  void _onPointerDown(PointerDownEvent event) {
    _endedSelection = widget.selection.selection != null;
    if (_fingers.isEmpty) _pinched = false;
    if (event.kind != PointerDeviceKind.touch) return;
    _fingers[event.pointer] = event.position;
    if (_fingers.length == 2) {
      _pinched = true;
      widget.selection.clearSelection();
      setState(() => _pinching = true);
    }
    _pinchDistance = _fingersApart;
    _pinchStart = _fontSize;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) return;
    _fingers[event.pointer] = event.position;
    final from = _pinchDistance, now = _fingersApart;
    if (from == null || now == null || from < 1) return;
    // Whole sizes: each one gives the program another number of columns.
    final size = (_pinchStart * now / from).roundToDouble().clamp(
      AppPreferencesController.terminalFontSizeMin,
      AppPreferencesController.terminalFontSizeMax,
    );
    if (size != _fontSize) setState(() => _pinchSize = size);
  }

  void _onPointerEnd(PointerEvent event) {
    if (_fingers.remove(event.pointer) == null) return;
    if (_fingers.isEmpty) {
      _pinchDistance = null;
      if (_pinching) setState(() => _pinching = false);
    }
    final size = _pinchSize;
    if (size == null) return;
    _setFontSize(size);
    setState(() => _pinchSize = null);
  }

  Object? _run(_CommandIntent intent) {
    switch (intent.command) {
      case _Command.copy:
        unawaited(_copy());
      case _Command.paste:
        unawaited(_paste());
      case _Command.larger:
        _setFontSize(_fontSize + 1);
      case _Command.smaller:
        _setFontSize(_fontSize - 1);
      case _Command.normalSize:
        _setFontSize(null);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds with the size that the user picked.
    context.select<AppPreferencesController?, double?>(
      (preferences) => preferences?.terminalFontSize,
    );
    if (_touched) {
      // The handles follow the text once it has its new place.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _placed.value++;
      });
    }
    final view = widget.build(
      context,
      TerminalViewHooks(
        key: _view,
        scroll: _scroll,
        fontSize: _fontSize,
        shortcuts: terminalShortcuts(defaultTargetPlatform),
        onTapUp: _onTapUp,
        onSecondaryTapUp: _onSecondaryTapUp,
        onLongPressEnd: _onLongPressEnd,
      ),
    );
    final scrolling = ScrollConfiguration.of(context);
    final child = Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          if (_touched) _placed.value++;
          return false;
        },
        child: ScrollConfiguration(
          behavior: scrolling.copyWith(
            physics: _pinching
                ? const NeverScrollableScrollPhysics()
                : scrolling.getScrollPhysics(context),
          ),
          child: RawGestureDetector(
            gestures: {
              _TwoFingers: GestureRecognizerFactoryWithHandlers<_TwoFingers>(
                _TwoFingers.new,
                (_) {},
              ),
            },
            child: view,
          ),
        ),
      ),
    );
    Widget whole = Stack(
      key: _stack,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: child),
        Positioned.fill(
          child: ListenableBuilder(
            listenable: Listenable.merge([
              widget.selection,
              _Drawn(widget.terminal),
              _scroll,
              _placed,
            ]),
            builder: (context, _) =>
                Stack(clipBehavior: Clip.none, children: _handles(context)),
          ),
        ),
      ],
    );
    if (kIsWeb) {
      // The browser's own menu stays everywhere else.
      whole = MouseRegion(
        onEnter: (_) => unawaited(BrowserContextMenu.disableContextMenu()),
        onExit: (_) => unawaited(BrowserContextMenu.enableContextMenu()),
        child: whole,
      );
    }
    return Actions(
      actions: {_CommandIntent: CallbackAction<_CommandIntent>(onInvoke: _run)},
      child: whole,
    );
  }
}

/// The terminal's own notifications, for a [ListenableBuilder].
class _Drawn implements Listenable {
  const _Drawn(this.terminal);
  final Terminal terminal;

  @override
  void addListener(VoidCallback listener) => terminal.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      terminal.removeListener(listener);
}

/// One end of the selection, to be moved with a finger.
class _Handle extends StatelessWidget {
  const _Handle({
    required this.start,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
  });

  static const size = 40.0;

  final bool start;
  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onMove;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    const round = Radius.circular(11);
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        // At once: no scroll or tap below may take the finger.
        EagerPan: GestureRecognizerFactoryWithHandlers<EagerPan>(
          EagerPan.new,
          (pan) => pan
            ..onStart = ((details) => onStart(details.globalPosition))
            ..onUpdate = ((details) => onMove(details.globalPosition))
            ..onEnd = ((_) => onEnd())
            ..onCancel = onEnd,
        ),
      },
      child: SizedBox.square(
        dimension: size,
        child: Align(
          alignment: start ? Alignment.topRight : Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.only(
                  topLeft: start ? round : Radius.zero,
                  topRight: start ? Radius.zero : round,
                  bottomLeft: round,
                  bottomRight: round,
                ),
              ),
              child: const SizedBox.square(dimension: 22),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes both fingers of a pinch from the taps, holds and scrolls below.
class _TwoFingers extends OneSequenceGestureRecognizer {
  _TwoFingers() : super(supportedDevices: const {PointerDeviceKind.touch});

  int _down = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (++_down > 1) resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is! PointerUpEvent && event is! PointerCancelEvent) return;
    _down--;
    stopTrackingPointer(event.pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) =>
      resolve(GestureDisposition.rejected);

  @override
  String get debugDescription => 'two fingers';
}

/// A pan that owns the pointer from the first touch.
class EagerPan extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _LinksDialog extends StatelessWidget {
  const _LinksDialog({required this.links});
  final List<String> links;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return AlertDialog(
      title: Text(l10n.terminalLinks),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: Container(
        width: 480,
        // Without a limit every row would be built.
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: links.length,
          itemBuilder: (context, index) {
            final link = links[index];
            return ListTile(
              title: Text(link, maxLines: 3, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(context, link),
              trailing: IconButton(
                tooltip: l10n.filesMenuCopy,
                icon: const Icon(Symbols.content_copy, size: 20),
                onPressed: () {
                  unawaited(Clipboard.setData(ClipboardData(text: link)));
                  Navigator.pop(context);
                },
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.chatClose),
        ),
      ],
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog();

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return AlertDialog(
      title: Text(l10n.filesMenuPaste),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.terminalPasteBlocked),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('terminal-paste-field'),
            controller: _text,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: Text(l10n.filesMenuPaste),
        ),
      ],
    );
  }
}
