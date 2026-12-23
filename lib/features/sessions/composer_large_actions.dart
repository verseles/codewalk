// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'composer_input.dart';

/// The one button the car and voice mode makes of the mic and Send (#667):
/// it listens, takes back the send that counts down, or sends, always in the
/// same place, so a second tap never does something else by accident. A small
/// control beside it holds what else the moment offers.
class ComposerLargeActions extends StatelessWidget {
  const ComposerLargeActions({
    super.key,
    required this.mic,
    required this.send,
    required this.stop,
    required this.sending,
    required this.counting,
    required this.listening,
    required this.hasContent,
    required this.onCancel,
  });

  /// The mic at the side given; null where nothing can dictate.
  final Widget Function(double size)? mic;

  /// Send at the large size.
  final Widget send;

  /// Stop, while the assistant works; null otherwise.
  final Widget? stop;

  /// The field's own send is in flight.
  final bool sending;

  /// A spoken send counts down.
  final bool counting;
  final bool listening;

  /// Something can be sent.
  final bool hasContent;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final mic = this.mic;
    final listens = listening || (!sending && !counting && !hasContent);
    // While neither button is the mic, it stays, unseen: what it is still
    // doing, such as reporting a download, goes on.
    // Never beside a mic that is shown: they are the same one.
    final Widget? hidden = mic != null && !listens && (sending || counting)
        ? Offstage(child: mic(composerActionSize))
        : null;
    final Widget large;
    Widget? side;
    if (listens && mic != null) {
      large = mic(composerLargeActionSize);
      if (!listening) side = stop;
    } else if (sending) {
      large = SizedBox.square(
        dimension: composerLargeActionSize,
        child: Center(
          child: AppIndeterminateRing(
            size: 32,
            strokeWidth: 3,
            semanticsLabel: context.v2L10n.composerSending,
          ),
        ),
      );
    } else if (counting) {
      large = _Cancel(onPressed: onCancel);
    } else {
      large = send;
      side = hasContent ? mic?.call(composerActionSize) : stop;
    }
    return Row(
      key: const ValueKey('composer-large-actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        ?hidden,
        if (side != null) ...[side, const SizedBox(width: 12)],
        large,
      ],
    );
  }
}

class _Cancel extends StatelessWidget {
  const _Cancel({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: IconButton.filledTonal(
      key: const ValueKey('composer-large-cancel'),
      tooltip: context.v2L10n.commonCancel,
      onPressed: onPressed,
      iconSize: 36,
      constraints: const BoxConstraints.tightFor(
        width: composerLargeActionSize,
        height: composerLargeActionSize,
      ),
      icon: const Icon(Symbols.close),
    ),
  );
}
