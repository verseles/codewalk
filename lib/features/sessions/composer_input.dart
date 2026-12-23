/// What a live session's composer and a new chat's share, like the retained
/// reference's composer: a rounded bubble around the field, the platform's
/// spell check unless the reader turned it off (#88), and a physical Enter
/// that sends (#174).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/layout/window_size_class.dart';
import '../../shared/theme/app_surface_tokens.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/voice/speech_dictation.dart';
import 'composer_text_controller.dart';

/// The size of the round Send and Stop buttons beside the bubble.
const composerActionSize = 42.0;

/// The car and voice mode's one button in their place (#667), half as large
/// again.
const composerLargeActionSize = 63.0;

/// Whether this platform has a physical keyboard by default, where Enter
/// sends and Shift+Enter breaks the line; an on-screen keyboard's Enter
/// always breaks the line.
bool get composerEnterSends =>
    kIsWeb ||
    const {
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }.contains(defaultTargetPlatform);

/// Whether [event] is an Enter that sends what [value] holds: pressed on a
/// physical keyboard, without a modifier, outside an IME composition.
bool isComposerSendKey(KeyEvent event, TextEditingValue value) {
  if (!composerEnterSends || event is! KeyDownEvent) return false;
  if (event.logicalKey != LogicalKeyboardKey.enter &&
      event.logicalKey != LogicalKeyboardKey.numpadEnter) {
    return false;
  }
  final keyboard = HardwareKeyboard.instance;
  return !keyboard.isShiftPressed &&
      !keyboard.isControlPressed &&
      !keyboard.isAltPressed &&
      !keyboard.isMetaPressed &&
      value.composing.isCollapsed;
}

/// The field's spell check: the platform's own when the reader keeps it on
/// and the platform has one; nothing is sent to another service. It pauses
/// while [field] shows a picked mention, whose tint the platform's marks
/// would hide (#603); autocorrection and suggestions keep going.
SpellCheckConfiguration composerSpellCheckConfiguration(
  BuildContext context, {
  TextEditingController? field,
}) {
  final enabled = ChatAppearance.maybeOf(context)?.composerSpellCheck ?? true;
  final paused = field is ComposerTextController && field.hasMentions;
  if (!enabled ||
      paused ||
      !WidgetsBinding
          .instance
          .platformDispatcher
          .nativeSpellCheckServiceDefined) {
    return const SpellCheckConfiguration.disabled();
  }
  return const SpellCheckConfiguration();
}

/// Whether the field autocorrects and suggests, as the reader chose.
bool composerSuggests(BuildContext context) =>
    ChatAppearance.maybeOf(context)?.composerSpellCheck ?? true;

/// Whether the composer always shows its open layout (#484): everywhere but
/// a touch-first platform, where it opens while the field has focus.
bool get composerAlwaysOpen => !const {
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.fuchsia,
}.contains(defaultTargetPlatform);

/// The room between the composer's controls.
const _gap = 4.0;

/// Whether the mic may stand in for an idle Send here (#501): on a
/// touch-first platform or a compact window (< 600 dp) that can dictate.
bool composerVoiceMayTakeAction(BuildContext context) =>
    (!composerAlwaysOpen || context.windowSizeClass.isCompact) &&
    (context.read<SpeechDictation?>()?.supported ?? false);

/// Scrolls the field that owns [field] to [text]'s cursor once the next frame
/// is laid out (#634). Words written by code, as a dictation writes them,
/// never scroll a field by themselves, focused or not, so without this the
/// end of what is being said falls below a field that stopped growing.
void composerRevealCaret(FocusNode field, TextEditingController text) {
  // A frame comes even when nothing else asks for one (reduced motion).
  WidgetsBinding.instance
    ..ensureVisualUpdate()
    ..addPostFrameCallback((_) {
      final context = field.context;
      if (context == null || !context.mounted) return;
      final editable = context.findAncestorStateOfType<EditableTextState>();
      // The field may have moved to another conversation's text meanwhile.
      if (editable == null ||
          !editable.mounted ||
          !identical(editable.widget.controller, text)) {
        return;
      }
      final selection = text.selection;
      if (!selection.isValid) return;
      editable.bringIntoView(selection.extent);
    });
}

/// The rounded bubble the field and its controls sit in, without an outline.
class ComposerBubble extends StatelessWidget {
  const ComposerBubble({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).surfaceTokens;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: composerActionSize),
      child: DecoratedBox(
        key: const ValueKey('composer-bubble'),
        decoration: BoxDecoration(
          color: tokens.composerSurface,
          borderRadius: tokens.cardRadius,
          boxShadow: tokens.composerShadow,
        ),
        child: ClipRRect(
          borderRadius: tokens.cardRadius,
          // 4 keeps the open composer (two rows) at 98 dp, so a phone with
          // its keyboard open still has room for the `/` picker (#278).
          child: Padding(padding: const EdgeInsets.all(4), child: child),
        ),
      ),
    );
  }
}

/// The composer (#484), one bubble for the field and every control. Closed
/// it is one line: Attach, the field, Voice and [action]. Open, the field
/// sits on top and one row below holds Attach, [chip], Voice and [action].
/// It opens while anything inside it has focus or the draft has text on a
/// phone, so Tab can reach the chip and an unfocused draft stays visible;
/// it stays open elsewhere.
/// Attach names what is coming and stays disabled until it does; [voice] is
/// the mic, or a disabled one with [voiceTooltip] when none is given.
/// While [voiceTakesAction] is set, the mic slides into the action's place
/// and the action steps aside (#501).
class ComposerFrame extends StatefulWidget {
  const ComposerFrame({
    super.key,
    required this.field,
    required this.action,
    required this.attachTooltip,
    required this.voiceTooltip,
    this.attach,
    this.attachmentsStrip,
    this.voice,
    this.chip,
    this.chipBuilder,
    this.voiceTakesAction = false,
    this.listening = false,
    this.hasText = false,
    this.anchor,
    this.largeActions,
  });

  /// Wraps the bubble, so what floats over the composer follows its edge and
  /// counts as part of it: the focus inside keeps a phone's composer open.
  final Widget Function(Widget bubble)? anchor;

  /// The field, given whether the composer is open.
  final Widget Function(BuildContext context, bool open) field;
  final Widget action;
  final String attachTooltip;
  final String voiceTooltip;
  final Widget? attach;
  final Widget? attachmentsStrip;
  final Widget? voice;
  final Widget? chip;

  /// Optional builder for [chip] receiving whether the composer is open, so
  /// controls inside the maintained hidden row can pause background timers.
  final Widget Function(BuildContext context, bool open)? chipBuilder;

  /// Whether the mic stands where [action] is: on a phone or a small window
  /// while Send would only show the idle check (#501). The action is then
  /// neither shown, tapped nor focused.
  final bool voiceTakesAction;

  /// A dictation is under way: the composer opens, with its second row and
  /// a field that grows with the words, without the keyboard (#546).
  final bool listening;

  /// The draft has text, so the composer stays open even without focus.
  /// The owner rebuilds the frame whenever that text changes.
  final bool hasText;

  /// Takes the place of [voice] and [action] where the car and voice mode
  /// merges them (#667); the composer then stays open.
  final Widget? largeActions;

  /// How long the mic takes to slide between its place and the action's.
  static const voiceSlide = Duration(milliseconds: 220);

  /// How long the mic waits before taking the action's place, so a send
  /// whose work starts at once never moves it there and back (#545). It
  /// leaves that place at once.
  static const voiceTakeDelay = Duration(milliseconds: 1500);

  @override
  State<ComposerFrame> createState() => _ComposerFrameState();
}

class _ComposerFrameState extends State<ComposerFrame> {
  final _attach = GlobalKey(debugLabel: 'composer attach');

  /// Moves the mic between the closed and the open row without losing it:
  /// a dictation in flight, or the keyboard focus that opened the composer,
  /// stays with it (#307).
  final _voice = GlobalKey(debugLabel: 'composer voice');

  /// Holds the focus of everything inside the frame, never its own.
  final _frame = FocusNode(
    debugLabel: 'composer frame',
    canRequestFocus: false,
    skipTraversal: true,
  );

  // Whether the mic stands in the action's place now: it follows
  // [ComposerFrame.voiceTakesAction] after [ComposerFrame.voiceTakeDelay].
  late bool _takes = widget.voiceTakesAction;
  Timer? _takeAfter;

  @override
  void didUpdateWidget(ComposerFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.voiceTakesAction) {
      _takeAfter?.cancel();
      _takeAfter = null;
      _takes = false;
    } else if (!_takes && _takeAfter == null) {
      _takeAfter = Timer(ComposerFrame.voiceTakeDelay, () {
        _takeAfter = null;
        if (mounted && widget.voiceTakesAction) setState(() => _takes = true);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _frame.addListener(_changed);
    // A field that already had focus when the frame was built (a draft that
    // focuses itself) gives the frame no focus change to hear, so the frame
    // looks once more after its first layout. A closed field is one line,
    // and a one-line field drops line breaks from what is typed into it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    _takeAfter?.cancel();
    _frame
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _soon(String key, IconData icon, String tooltip) => SizedBox.square(
    key: ValueKey(key),
    dimension: composerActionSize,
    child: IconButton(
      tooltip: tooltip,
      onPressed: null,
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 22),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final large = widget.largeActions;
    final open =
        large != null ||
        composerAlwaysOpen ||
        _frame.hasFocus ||
        widget.listening ||
        widget.hasText;
    final attach = KeyedSubtree(
      key: _attach,
      child:
          widget.attach ??
          _soon('composer-attach', Symbols.add, widget.attachTooltip),
    );
    final voice = KeyedSubtree(
      key: _voice,
      child:
          widget.voice ??
          _soon('composer-voice', Symbols.mic, widget.voiceTooltip),
    );
    // The field keeps its place in the first row whether the composer is
    // open or not, so opening never rebuilds it and never drops its focus.
    final field = Expanded(
      key: const ValueKey('composer-field'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: widget.field(context, open),
      ),
    );
    final chip = widget.chipBuilder?.call(context, open) ?? widget.chip;
    const gap = SizedBox(width: _gap);
    final takes = _takes;
    Widget actionSlot(double t) => PositionedDirectional(
      key: const ValueKey('composer-action-slot'),
      end: 0,
      child: ExcludeFocus(
        excluding: takes,
        child: ExcludeSemantics(
          excluding: takes,
          child: IgnorePointer(
            ignoring: takes,
            child: Opacity(
              opacity: 1 - t,
              child: SizedBox.square(
                dimension: composerActionSize,
                child: widget.action,
              ),
            ),
          ),
        ),
      ),
    );
    Widget voiceSlot(double t) => PositionedDirectional(
      key: const ValueKey('composer-voice-slot'),
      end: (composerActionSize + _gap) * (1 - t),
      child: voice,
    );
    // The mic and the action share one end slot, so the mic slides between
    // its place and the action's without leaving its parent: a dictation in
    // flight keeps going while it moves (#501).
    final trailing =
        large ??
        TweenAnimationBuilder<double>(
          key: const ValueKey('composer-trailing'),
          tween: Tween(end: takes ? 1 : 0),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : ComposerFrame.voiceSlide,
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => SizedBox(
            width: composerActionSize * (2 - t) + _gap * (1 - t),
            height: composerActionSize,
            child: Stack(
              clipBehavior: Clip.none,
              // The end slot belongs to whichever control is arriving there: it
              // is on top and takes a tap at once, even while the mic still
              // slides, so a Send the user just made available never waits on
              // the animation (#501).
              children: [
                if (takes) actionSlot(t),
                voiceSlot(t),
                if (!takes) actionSlot(t),
              ],
            ),
          ),
        );
    final bubble = ComposerBubble(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?widget.attachmentsStrip,
          Row(children: [if (!open) attach, field, if (!open) trailing]),
          // The second row stays in the tree, hidden, while the composer
          // is closed: a pick opened from the chip moves the focus away,
          // and the chip must outlive that to apply the pick.
          Visibility(
            visible: open,
            maintainState: true,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  if (open) ...[attach, gap],
                  // The chip may use the whole gap; what it leaves stays
                  // after it, so the mic and Send keep to the end.
                  Expanded(
                    key: const ValueKey('composer-chip'),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: chip ?? const SizedBox.shrink(),
                    ),
                  ),
                  if (open) trailing,
                ],
              ),
            ),
          ),
        ],
      ),
    );
    // The controls are part of the field's region, so pressing one keeps a
    // desktop field's focus (#174).
    return Focus(
      focusNode: _frame,
      child: TextFieldTapRegion(child: widget.anchor?.call(bubble) ?? bubble),
    );
  }
}

/// The field's decoration inside the bubble: the hint and no border.
InputDecoration composerDecoration(BuildContext context, String hint) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return InputDecoration(
    hintText: hint,
    hintStyle: theme.textTheme.bodyMedium?.copyWith(
      color: theme.brightness == Brightness.dark
          ? scheme.onSurface.withValues(alpha: 0.72)
          : scheme.onSurfaceVariant.withValues(alpha: 0.88),
    ),
    isDense: true,
    filled: false,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    contentPadding: const EdgeInsets.symmetric(vertical: 10),
  );
}

/// The round Send button: filled while there is something to send.
class ComposerSendButton extends StatelessWidget {
  const ComposerSendButton({
    super.key,
    this.buttonKey,
    required this.tooltip,
    required this.onPressed,
    this.onDoubleTap,
    this.onChoose,
    // An upward arrow, not v1's plane (owner, beta.21).
    this.icon = Symbols.arrow_upward,
    this.size = composerActionSize,
  });

  /// The key of the button itself, so its state can be read.
  final Key? buttonKey;
  final String tooltip;
  final VoidCallback? onPressed;

  /// A double tap while the button has nothing to send (#82).
  final VoidCallback? onDoubleTap;

  /// Opens the delivery choice (#470) on a hold, enabled or not, and on a
  /// right click. Touch then no longer opens the tooltip; a mouse still shows
  /// it on hover.
  final VoidCallback? onChoose;
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    Widget button = SizedBox.square(
      dimension: size,
      child: IconButton.filled(
        key: buttonKey,
        tooltip: tooltip,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          fixedSize: Size.square(size),
          minimumSize: Size.square(size),
          shape: const CircleBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: scheme.surfaceContainerHighest,
          disabledForegroundColor: scheme.onSurfaceVariant,
          elevation: enabled ? 1.5 : 0,
          shadowColor: scheme.primary.withValues(alpha: 0.3),
        ),
        icon: Icon(icon, size: 24 * size / composerActionSize),
      ),
    );
    final choose = onChoose;
    if (choose != null) {
      button = TooltipTheme(
        data: TooltipTheme.of(
          context,
        ).copyWith(triggerMode: TooltipTriggerMode.manual),
        child: button,
      );
    }
    // A click on Send is part of the field's region, so a desktop field
    // keeps its focus for the next prompt (#174).
    return TextFieldTapRegion(
      child: onDoubleTap == null && choose == null
          ? button
          : GestureDetector(
              onDoubleTap: onDoubleTap,
              onLongPress: choose,
              onSecondaryTapUp: choose == null ? null : (_) => choose(),
              child: button,
            ),
    );
  }
}
