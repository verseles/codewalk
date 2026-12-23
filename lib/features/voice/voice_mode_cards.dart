import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/theme/chat_appearance.dart';
import 'voice_mode_controller.dart';

/// The cards of what the agent asks while the mode is on (#667): their text
/// grows with the conversation's, and a card that just came up takes no tap
/// for a second, since it moves under a finger that aimed at something else.
class VoiceModeCards extends StatefulWidget {
  const VoiceModeCards({
    super.key,
    required this.requests,
    required this.scales,
    required this.child,
  });

  /// The identity of every request that shows a card.
  final Set<String> requests;

  /// Whether the cards already follow the conversation's text size, and the
  /// mode's with it.
  final bool scales;
  final Widget child;

  static const still = Duration(seconds: 1);

  @override
  State<VoiceModeCards> createState() => _VoiceModeCardsState();
}

class _VoiceModeCardsState extends State<VoiceModeCards> {
  Set<String> _known = const {};
  Timer? _still;

  @override
  void dispose() {
    _still?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final voice = context.watch<VoiceModeController?>();
    final open = widget.requests;
    if (voice == null || !voice.active) {
      _still?.cancel();
      _still = null;
    } else if (open.any((key) => !_known.contains(key))) {
      _still?.cancel();
      _still = Timer(VoiceModeCards.still, () {
        if (mounted) setState(() => _still = null);
      });
    }
    _known = open;
    final factor = widget.scales ? 1.0 : voice?.scale ?? 1;
    final media = MediaQuery.of(context);
    return AbsorbPointer(
      absorbing: _still != null,
      child: MediaQuery(
        data: factor == 1
            ? media
            : media.copyWith(
                textScaler: MultipliedTextScaler(media.textScaler, factor),
              ),
        child: widget.child,
      ),
    );
  }
}
