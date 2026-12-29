import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/storage/old_data.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// Offers again the old data the user started without (#249). The copy waits
/// for the next start, when no open store can write over it.
class OldDataCard extends StatefulWidget {
  const OldDataCard({super.key});

  @override
  State<OldDataCard> createState() => _OldDataCardState();
}

class _OldDataCardState extends State<OldDataCard> {
  Future<void> _retry(WaitingOldData waiting) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.v2L10n.settingsStorageError;
    try {
      await waiting.port.bringAtNextStart();
      waiting.retryScheduled = true;
      if (mounted) setState(() {});
    } on Exception {
      showAppSnackBar(messenger, failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = context.watch<WaitingOldData?>();
    if (waiting == null) return const SizedBox.shrink();
    final asked = waiting.retryScheduled;
    final l = context.v2L10n;
    return Card(
      key: const ValueKey('old_data_card'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.oldDataWaitingTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(asked ? l.oldDataReopen : l.oldDataWaitingBody),
            if (!asked) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                key: const ValueKey('old_data_card_retry'),
                onPressed: () => unawaited(_retry(waiting)),
                child: Text(l.updatesRetry),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
