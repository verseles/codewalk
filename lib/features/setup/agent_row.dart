import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../hosts/endpoint_status_view.dart';

/// One agent of the computer looked at: its state in an icon and words, and
/// the one thing to do about it (#766).
class AgentRow extends StatelessWidget {
  const AgentRow({
    required this.option,
    required this.found,
    required this.local,
    required this.added,
    required this.using,
    required this.open,
    required this.onUse,
    required this.onSetUp,
    required this.onAgain,
    required this.installs,
    required this.onInstall,
    super.key,
  });

  final HarnessOption option;

  /// Null while it is being looked for.
  final EndpointAssessment? found;
  final bool local;

  /// Already one of the saved servers.
  final bool added;

  /// Being checked and saved.
  final bool using;

  /// Its help shows below it.
  final bool open;
  final VoidCallback? onUse;
  final VoidCallback? onSetUp;
  final VoidCallback? onAgain;

  /// The app itself can install it.
  final bool installs;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = found?.status;
    // The state, and the name of what opens the way out of it.
    final (icon, color, state, action) = switch (status) {
      _ when added => (
        Symbols.check_circle,
        scheme.primary,
        l.setupStateAdded,
        null,
      ),
      null => (
        Symbols.search,
        scheme.onSurfaceVariant,
        l.setupStateLooking,
        null,
      ),
      EndpointStatus.compatible => (
        Symbols.check_circle,
        scheme.primary,
        l.onboardingReady,
        null,
      ),
      EndpointStatus.harnessSignedOut => (
        Symbols.login,
        scheme.tertiary,
        l.setupStateSignedOut,
        l.setupSignIn,
      ),
      EndpointStatus.belowMinimum || EndpointStatus.legacyServer => (
        Symbols.upgrade,
        scheme.tertiary,
        l.setupStateOutdated,
        l.setupUpdate,
      ),
      EndpointStatus.harnessMissing => (
        Symbols.download,
        scheme.onSurfaceVariant,
        l.setupStateMissing,
        l.updatesInstall,
      ),
      EndpointStatus.unsupportedPlatform || EndpointStatus.sshUnsupported => (
        Symbols.block,
        scheme.onSurfaceVariant,
        l.setupStateCannotRun,
        null,
      ),
      _ => (Symbols.help, scheme.error, l.setupStateUnknown, null),
    };
    final cannotRun =
        status == EndpointStatus.unsupportedPlatform ||
        status == EndpointStatus.sshUnsupported;
    final unknown = found != null && !added && icon == Symbols.help;
    // A reason with nothing to do about it shows at once.
    final explains =
        !added &&
        found != null &&
        (open || cannotRun || unknown) &&
        status != EndpointStatus.compatible &&
        status != EndpointStatus.cancelled;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MergeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: color),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            option.displayName,
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(state, style: theme.textTheme.bodyMedium),
                          if (option.runsProjectHooks &&
                              !added &&
                              status == EndpointStatus.compatible)
                            Text(
                              l.hostsProjectHooks,
                              key: ValueKey('setup-hooks-${option.kind}'),
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (!added && status == EndpointStatus.compatible)
                FilledButton.tonal(
                  key: ValueKey('setup-use-${option.kind}'),
                  onPressed: onUse,
                  child: Text(
                    l.setupUse,
                    semanticsLabel: '${l.setupUse} ${option.displayName}',
                  ),
                )
              else if (action != null)
                OutlinedButton(
                  key: ValueKey('setup-fix-${option.kind}'),
                  onPressed: onSetUp,
                  child: Text(
                    action,
                    semanticsLabel: '$action ${option.displayName}',
                  ),
                )
              else if (unknown)
                OutlinedButton(
                  key: ValueKey('setup-retry-${option.kind}'),
                  onPressed: onAgain,
                  child: Text(l.hostsCheckAgain),
                ),
            ],
          ),
          if (using)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: AppIndeterminateBar(),
            ),
          if (explains)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EndpointStatusView(
                    assessment: found!,
                    showVersion: false,
                    harnessName: option.displayName,
                    option: option,
                    local: local,
                  ),
                  if (open && action != null)
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (status == EndpointStatus.harnessMissing && installs)
                          FilledButton.tonal(
                            key: ValueKey('setup-install-${option.kind}'),
                            onPressed: onInstall,
                            child: Text(
                              l.hostsInstallTitle(option.displayName),
                            ),
                          ),
                        OutlinedButton(
                          key: ValueKey('setup-recheck-${option.kind}'),
                          onPressed: onAgain,
                          child: Text(l.hostsCheckAgain),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
