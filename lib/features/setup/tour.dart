import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/route_covered.dart';

/// What the tour of the chat shows, in this order. One that is not on the
/// screen is passed over.
enum TourTarget { conversations, newChat, folder, message, send }

/// The optional tour (#766). It only starts when the user asks for it.
class TourController extends ChangeNotifier {
  TourController({this.patience = const Duration(seconds: 15)});

  /// How long an asked tour waits for a chat to show itself on.
  final Duration patience;

  bool _requested = false;
  bool _running = false;
  bool _disposed = false;
  Timer? _wait;
  final Map<TourTarget, Set<_TourAnchorState>> _anchors = {};

  bool get requested => _requested;

  /// Asked for or under way: nothing else asks for attention meanwhile.
  bool get busy => _requested || _running;

  void request() {
    if (busy) return;
    _requested = true;
    _wait = Timer(patience, end);
    notifyListeners();
  }

  void _start() {
    _wait?.cancel();
    _requested = false;
    _running = true;
    notifyListeners();
  }

  void end() {
    _wait?.cancel();
    if (!busy || _disposed) return;
    _requested = _running = false;
    notifyListeners();
  }

  /// Where [target] is on the window; null when it is not on the screen.
  Rect? rectOf(TourTarget target) {
    for (final anchor in _anchors[target] ?? const <_TourAnchorState>{}) {
      final box = anchor.context.findRenderObject();
      if (box is RenderBox &&
          box.attached &&
          box.hasSize &&
          !box.size.isEmpty) {
        return MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        );
      }
    }
    return null;
  }

  void _reveal(TourTarget target) {
    for (final anchor in _anchors[target] ?? const <_TourAnchorState>{}) {
      unawaited(Scrollable.ensureVisible(anchor.context, alignment: 0.5));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wait?.cancel();
    super.dispose();
  }
}

/// Marks what the tour points at.
class TourAnchor extends StatefulWidget {
  const TourAnchor(this.target, {required this.child, super.key});

  final TourTarget target;
  final Widget child;

  @override
  State<TourAnchor> createState() => _TourAnchorState();
}

class _TourAnchorState extends State<TourAnchor> {
  TourController? _tour;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tour ??= context.read<TourController?>()
      ?.._anchors.putIfAbsent(widget.target, () => {}).add(this);
  }

  @override
  void dispose() {
    _tour?._anchors[widget.target]?.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shows an asked tour over [child] once it is [ready], and takes it away with
/// the page.
class TourHost extends StatefulWidget {
  const TourHost({required this.child, required this.ready, super.key});

  final Widget child;
  final bool ready;

  @override
  State<TourHost> createState() => _TourHostState();
}

class _TourHostState extends State<TourHost> {
  TourController? _tour;
  Route<void>? _route;

  void _begin() {
    final tour = _tour;
    if (!mounted ||
        tour == null ||
        !tour.requested ||
        _route != null ||
        routeCovered(context)) {
      return;
    }
    final still = MediaQuery.disableAnimationsOf(context);
    final route = _route = RawDialogRoute<void>(
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      transitionDuration: still
          ? Duration.zero
          : const Duration(milliseconds: 150),
      pageBuilder: (_, _, _) => _TourOverlay(tour),
    );
    tour._start();
    unawaited(
      Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
        _route = null;
        tour.end();
      }),
    );
  }

  @override
  void dispose() {
    final route = _route;
    if (route != null) {
      // The tree is locked now, and another page is taking this one's place.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tour = _tour = context.watch<TourController?>();
    if (widget.ready && (tour?.requested ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
    }
    return widget.child;
  }
}

class _TourOverlay extends StatefulWidget {
  const _TourOverlay(this.tour);

  final TourController tour;

  @override
  State<_TourOverlay> createState() => _TourOverlayState();
}

class _TourOverlayState extends State<_TourOverlay> {
  List<TourTarget> _targets = const [];
  TourTarget? _target;
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    _measure();
    _follow();
  }

  /// Looks again after every frame drawn, as a rotation, the keyboard or a
  /// late answer moves what is under the tour. It asks for no frame itself.
  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final before = (_target, _rect, _targets.length);
    _measure();
    if (before != (_target, _rect, _targets.length)) setState(() {});
    _follow();
  });

  void _measure() {
    final tour = widget.tour;
    _targets = [
      for (final target in TourTarget.values)
        if (tour.rectOf(target) != null) target,
    ];
    final now = _target;
    if (now == null || !_targets.contains(now)) {
      // One that left the screen gives its place to the next.
      _target =
          _targets
              .where((target) => now == null || target.index > now.index)
              .firstOrNull ??
          _targets.lastOrNull;
      if (_target case final next?) tour._reveal(next);
    }
    _rect = _target == null ? null : tour.rectOf(_target!);
  }

  void _close() => Navigator.of(context).pop();

  void _go(int step) {
    final at = _targets.indexOf(_target ?? TourTarget.conversations) + step;
    if (at < 0 || at >= _targets.length) return _close();
    widget.tour._reveal(_targets[at]);
    setState(() {
      _target = _targets[at];
      _rect = widget.tour.rectOf(_targets[at]);
    });
  }

  static String _text(V2Localizations l, TourTarget? target) =>
      switch (target) {
        TourTarget.conversations => l.tourConversations,
        TourTarget.newChat => l.tourNewChat,
        TourTarget.folder => l.tourFolder,
        TourTarget.message || null => l.tourMessage,
        TourTarget.send => l.tourSend,
      };

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final at = math.max(0, _targets.indexOf(_target ?? TourTarget.message));
    final last = at >= _targets.length - 1;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: PopScope(
        canPop: at == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _go(-1);
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: ExcludeSemantics(
                child: CustomPaint(
                  painter: _Spotlight(
                    _rect?.inflate(6),
                    theme.colorScheme.scrim.withValues(alpha: 0.6),
                    theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
            CustomSingleChildLayout(
              delegate: _Beside(_rect, MediaQuery.viewPaddingOf(context)),
              child: Card(
                key: const ValueKey('tour-card'),
                margin: EdgeInsets.zero,
                elevation: 6,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.tourStep(at + 1, math.max(1, _targets.length)),
                        style: theme.textTheme.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _text(l, _target),
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            key: const ValueKey('tour-next'),
                            autofocus: true,
                            onPressed: () => _go(1),
                            child: Text(last ? l.tourDone : l.tourNext),
                          ),
                          if (at > 0)
                            TextButton(
                              key: const ValueKey('tour-back'),
                              onPressed: () => _go(-1),
                              child: Text(l.settingsBack),
                            ),
                          if (!last)
                            TextButton(
                              key: const ValueKey('tour-skip'),
                              onPressed: _close,
                              child: Text(l.tourSkip),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Puts the card below what it speaks of, or above it where there is more
/// room, and always inside the window.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(this.rect, this.padding);

  final Rect? rect;
  final EdgeInsets padding;

  static const _gap = 16.0;

  bool _below(Size size) =>
      rect == null || size.height - rect!.bottom >= rect!.top;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final around = rect;
    final whole = size.height - padding.vertical - 2 * _gap;
    final room = around == null
        ? whole
        : _below(size)
        ? size.height - padding.bottom - around.bottom - 2 * _gap
        : around.top - padding.top - 2 * _gap;
    return BoxConstraints(
      maxWidth: math.max(0, math.min(360, size.width - 2 * _gap)),
      // Something tall leaves no room beside it: the card then covers it.
      maxHeight: math.max(0, room < 160 ? whole : room),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final around = rect;
    double inside(double at, double length, double from, double to) =>
        at.clamp(from + _gap, math.max(from + _gap, to - length - _gap));
    return Offset(
      inside(
        around == null
            ? (size.width - child.width) / 2
            : around.center.dx - child.width / 2,
        child.width,
        0,
        size.width,
      ),
      inside(
        around == null
            ? (size.height - child.height) / 2
            : _below(size)
            ? around.bottom + _gap
            : around.top - child.height - _gap,
        child.height,
        padding.top,
        size.height - padding.bottom,
      ),
    );
  }

  @override
  bool shouldRelayout(_Beside old) =>
      old.rect != rect || old.padding != padding;
}

class _Spotlight extends CustomPainter {
  const _Spotlight(this.hole, this.shade, this.line);

  final Rect? hole;
  final Color shade;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final around = hole == null
        ? null
        : RRect.fromRectAndRadius(hole!, const Radius.circular(12));
    if (around != null) path.addRRect(around);
    canvas.drawPath(path, Paint()..color = shade);
    if (around != null) {
      canvas.drawRRect(
        around,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_Spotlight old) =>
      old.hole != hole || old.shade != shade || old.line != line;
}
