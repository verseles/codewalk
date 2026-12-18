// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/project_trust.dart';

/// Guards against a second confirmation dialog while one is open: the later
/// caller sends nothing.
bool _confirmingTrust = false;

/// Runs before the composer records a send or starts creating its session.
Future<bool> confirmProjectTrust(
  BuildContext context,
  ProjectTrustSource? source, {
  String? directory,
  bool Function()? isCurrent,
}) async {
  if (source == null) return true;
  if (_confirmingTrust) return false;
  _confirmingTrust = true;
  try {
    final gate = await source.projectTrust(directory: directory);
    if (!context.mounted || isCurrent?.call() == false) return false;
    if (gate == null) return true;
    final l10n = context.v2L10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.projectTrustTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.projectTrustBody),
            const SizedBox(height: 8),
            SelectableText(
              gate.directory,
              key: const ValueKey('project-trust-directory'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.projectTrustContinue),
          ),
        ],
      ),
    );
    return context.mounted &&
        confirmed == true &&
        isCurrent?.call() != false &&
        await gate.approve();
  } on Object {
    return false;
  } finally {
    _confirmingTrust = false;
  }
}
