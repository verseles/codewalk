import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import 'session_builtin_commands.dart';

/// One selectable row in the `/` picker: either a CodeWalk local builtin or a
/// verified harness slash command (#292).
sealed class SessionCommandOption {
  const SessionCommandOption();
  String get key;
}

final class SessionBuiltinCommandOption extends SessionCommandOption {
  const SessionBuiltinCommandOption(this.command);
  final SessionBuiltinCommand command;
  @override
  String get key => 'builtin:${command.name}';
}

final class SessionServerCommandOption extends SessionCommandOption {
  const SessionServerCommandOption(this.entry);
  final CatalogEntry entry;
  @override
  String get key => 'server:${entry.id}';
}

/// The `/` picker of one composer field (#137, #292): open while the field
/// holds only `/` and a word, over local built-ins first and verified harness
/// commands second. Up and Down move the highlight, Enter or Tab picks it, and
/// Escape closes the picker until the text changes.
class SessionCommandMenu extends ChangeNotifier {
  SessionCommandMenu(this.text, {List<CatalogEntry> Function()? serverCommands})
    : _serverCommands = serverCommands {
    text.addListener(_changed);
    _changed();
  }

  final TextEditingController text;
  final List<CatalogEntry> Function()? _serverCommands;
  String? _query;
  String? _closedFor;
  int _active = 0;

  /// The text after the `/` while the picker is open, else null.
  String? get query => _query;

  /// The highlighted command's place among the matches.
  int get active => _active;

  /// Notifies the picker when the verified server command catalog updates.
  void catalogChanged() {
    if (_query != null) notifyListeners();
  }

  void _changed() {
    if (_closedFor != null && _closedFor != text.text) _closedFor = null;
    final query = _closedFor == null ? sessionCommandQuery(text.value) : null;
    if (query == _query) return;
    _query = query;
    _active = 0;
    notifyListeners();
  }

  /// The matching local built-ins (legacy accessor kept for callers/tests).
  List<SessionBuiltinCommand> commands(V2Localizations l10n) {
    final query = _query;
    return query == null ? const [] : sessionCommandSuggestions(query, l10n);
  }

  /// All matching options: local built-ins first, then verified harness
  /// commands (excluding any name shadowed by a local builtin).
  List<SessionCommandOption> options(V2Localizations l10n) {
    final query = _query;
    if (query == null) return const [];
    final key = query.toLowerCase();
    final builtins = sessionCommandSuggestions(query, l10n);
    final server = _serverCommands?.call() ?? const <CatalogEntry>[];
    return [
      for (final command in builtins) SessionBuiltinCommandOption(command),
      for (final entry in server)
        if (SessionBuiltinCommand.named(entry.id) == null &&
            (entry.id.toLowerCase().contains(key) ||
                entry.label.toLowerCase().contains(key) ||
                (entry.description?.toLowerCase().contains(key) ?? false)))
          SessionServerCommandOption(entry),
    ];
  }

  /// Closes the picker until the text changes.
  void close() {
    if (_query == null) return;
    _closedFor = text.text;
    _query = null;
    notifyListeners();
  }

  /// Handles [event] while the picker is [shown] with matches; [run]
  /// receives a local builtin and [onServerCommand] receives a harness command.
  KeyEventResult handleKey(
    KeyEvent event,
    V2Localizations l10n,
    ValueChanged<SessionBuiltinCommand> run, {
    ValueChanged<CatalogEntry>? onServerCommand,
    required bool shown,
  }) {
    final items = onServerCommand == null
        ? [for (final c in commands(l10n)) SessionBuiltinCommandOption(c)]
        : options(l10n);
    final keyboard = HardwareKeyboard.instance;
    if (!shown ||
        items.isEmpty ||
        event is KeyUpEvent ||
        !text.value.composing.isCollapsed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      _active = (min(_active, items.length - 1) + step) % items.length;
      notifyListeners();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      final picked = items[min(_active, items.length - 1)];
      switch (picked) {
        case SessionBuiltinCommandOption(:final command):
          run(command);
        case SessionServerCommandOption(:final entry):
          onServerCommand?.call(entry);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    text.removeListener(_changed);
    super.dispose();
  }
}

/// How tall the `/` picker may be with [room] left above its field: at most
/// 240 dp or 30% of the window, and nothing when not even a row fits, so no
/// command is picked unseen.
double sessionCommandPickerHeight(BuildContext context, double room) {
  final height = min(min(240.0, MediaQuery.sizeOf(context).height * 0.3), room);
  return height < kMinInteractiveDimension ? 0 : height;
}

/// The open [menu]'s matches above the field, in a list of bounded height
/// that scrolls, so an open keyboard never pushes the field away (#278).
/// A tap runs a command as Enter does.
class SessionCommandPicker extends StatefulWidget {
  const SessionCommandPicker({
    super.key,
    required this.menu,
    required this.onRun,
    this.onPickServerCommand,
    this.maxHeight = double.infinity,
  });

  final SessionCommandMenu menu;
  final ValueChanged<SessionBuiltinCommand> onRun;
  final ValueChanged<CatalogEntry>? onPickServerCommand;

  /// The room the composer leaves above its field; a keyboard-reduced
  /// composer clips anything taller, highlighted command included.
  final double maxHeight;

  @override
  State<SessionCommandPicker> createState() => _SessionCommandPickerState();
}

class _SessionCommandPickerState extends State<SessionCommandPicker> {
  final _scroll = ScrollController();
  final _tiles = <String, GlobalKey>{};

  GlobalKey _keyFor(SessionCommandOption option) =>
      _tiles.putIfAbsent(option.key, GlobalKey.new);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the list just enough to show [option], leaving the page and
  /// the composer where they are.
  void _reveal(SessionCommandOption option) {
    final box = _tiles[option.key]?.currentContext?.findRenderObject();
    if (box == null || !_scroll.hasClients) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    final position = _scroll.position;
    final top = viewport.getOffsetToReveal(box, 0).offset;
    final bottom = viewport.getOffsetToReveal(box, 1).offset;
    final target = position.pixels
        .clamp(min(bottom, top), max(bottom, top))
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (target != position.pixels) _scroll.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.menu,
    builder: (context, _) {
      final l10n = context.v2L10n;
      final options = widget.onPickServerCommand == null
          ? [
              for (final c in widget.menu.commands(l10n))
                SessionBuiltinCommandOption(c),
            ]
          : widget.menu.options(l10n);
      final height = sessionCommandPickerHeight(context, widget.maxHeight);
      if (options.isEmpty || height == 0) return const SizedBox.shrink();
      final hasServer = options.any((o) => o is SessionServerCommandOption);
      final active = options[min(widget.menu.active, options.length - 1)];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(active);
      });
      final scheme = Theme.of(context).colorScheme;
      final textTheme = Theme.of(context).textTheme;
      return TextFieldTapRegion(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Semantics(
            container: true,
            label: l10n.commandsTitle,
            child: Material(
              key: const ValueKey('live-command-picker'),
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height),
                child: ListView(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    for (final option in options)
                      KeyedSubtree(
                        key: _keyFor(option),
                        child: switch (option) {
                          SessionBuiltinCommandOption(:final command) =>
                            SessionCommandTile(
                              key: ValueKey('live-command-${command.name}'),
                              command: command,
                              selected: option.key == active.key,
                              sourceLabel: hasServer
                                  ? l10n.composerCommandSourceLocal
                                  : null,
                              onTap: () => widget.onRun(command),
                            ),
                          SessionServerCommandOption(:final entry) => ListTile(
                            key: ValueKey('live-server-command-${entry.id}'),
                            dense: true,
                            selected: option.key == active.key,
                            selectedTileColor: scheme.secondaryContainer,
                            contentPadding: const EdgeInsetsDirectional.only(
                              start: 12,
                              end: 8,
                            ),
                            visualDensity: VisualDensity.compact,
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '/${entry.id}',
                                    textDirection: TextDirection.ltr,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  l10n.composerCommandSourceServer,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            subtitle:
                                entry.description != null &&
                                    entry.description!.isNotEmpty
                                ? Text(
                                    entry.description!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : null,
                            onTap: () =>
                                widget.onPickServerCommand?.call(entry),
                          ),
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Reports its child's height after each layout that changed it, so the
/// picker above a composer field leaves that field whole (#278).
class SessionFieldHeightReporter extends SingleChildRenderObjectWidget {
  const SessionFieldHeightReporter({
    super.key,
    required this.onHeight,
    super.child,
  });

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _HeightReporterBox(onHeight);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _HeightReporterBox).onHeight = onHeight;
}

class _HeightReporterBox extends RenderProxyBox {
  _HeightReporterBox(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _reported) return;
    _reported = height;
    // A layout cannot rebuild its ancestors; the next frame takes it.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached) onHeight(height);
    });
  }
}
