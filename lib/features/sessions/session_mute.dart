import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/attention_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// Whether [session] is muted here (#701), or null where nothing can notify
/// and there is nothing to mute, as for a sub-agent, which follows its
/// conversation.
bool? watchSessionMuted(BuildContext context, SessionRef session) {
  final attention = context.watch<AttentionController?>();
  return attention != null &&
          attention.available &&
          !attention.isSubagent(session)
      ? attention.isMuted(session)
      : null;
}

/// Silences the notifications of [session] on this device, or brings them
/// back; a choice that was not saved says so.
Future<void> setSessionMuted(
  BuildContext context,
  SessionRef session, {
  required bool muted,
}) async {
  final attention = context.read<AttentionController?>();
  // Taken before the wait: the menu that asked closes meanwhile.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final failed = context.v2L10n.sessionMuteNotSaved;
  if (await attention?.setMuted(session, muted: muted) ?? true) return;
  showAppSnackBar(messenger, failed);
}

/// The mark of a muted conversation; nothing for any other.
class SessionMutedIcon extends StatelessWidget {
  const SessionMutedIcon({
    super.key,
    required this.session,
    this.size = 14,
    this.padding = EdgeInsets.zero,
  });

  final SessionRef session;
  final double size;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) =>
      watchSessionMuted(context, session) ?? false
      ? Padding(
          padding: padding,
          child: Icon(
            Symbols.notifications_off,
            size: size,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            semanticLabel: context.v2L10n.sessionMutedMark,
          ),
        )
      : const SizedBox.shrink();
}
