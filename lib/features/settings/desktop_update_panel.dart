import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/releases/update_selector.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'desktop_update_controller.dart';
import 'update_failure_text.dart';

class DesktopUpdatePanel extends StatelessWidget {
  const DesktopUpdatePanel({super.key, required this.candidate});
  final UpdateCandidate candidate;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<DesktopUpdateController?>();
    if (controller == null) return const SizedBox.shrink();
    final l = context.v2L10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (controller.busy) ...[
          if (controller.status == DesktopUpdateStatus.downloading &&
              controller.progress > 0)
            LinearProgressIndicator(value: controller.progress)
          else
            const AppIndeterminateBar(),
          Text(
            controller.status == DesktopUpdateStatus.installing
                ? l.appShellInstallingUpdate
                : controller.status == DesktopUpdateStatus.downloading
                ? '${l.updatesDownload} ${(controller.progress * 100).round()}%'
                : l.updatesVerifying,
          ),
        ],
        if (controller.failure != null)
          Text(
            desktopUpdateFailureText(l, controller.failure!),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (controller.status == DesktopUpdateStatus.ready) ...[
          Text(
            controller.appliesOnRestart
                ? l.updatesPrepared
                : l.settingsAboutUpdateInstalled,
          ),
          FilledButton(
            onPressed: () => unawaited(controller.restart()),
            child: Text(l.appShellRestart),
          ),
        ] else if (!controller.busy)
          FilledButton(
            key: const ValueKey('desktop_update_install'),
            onPressed: () => unawaited(controller.install(candidate)),
            child: Text(
              controller.status == DesktopUpdateStatus.failed
                  ? l.updatesRetry
                  : l.updatesInstall,
            ),
          ),
      ],
    );
  }
}
