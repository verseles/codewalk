import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../shared/l10n/generated/v2_localizations.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/l10n/l10n_context.dart';
import '../shared/storage/old_data.dart';
import '../shared/widgets/app_indeterminate_progress.dart';
import '../shared/widgets/app_snack_bar.dart';

/// Settles the old data before anything reads the storage (#249), and tells
/// whether some was left waiting. A failure holds the app at [OldDataGate], so
/// it never opens looking empty without the user knowing why.
Future<WaitingOldData?> settleOldData(
  OldDataPort? port, {
  void Function(Widget) show = runApp,
}) async {
  if (port == null) return null;
  var outcome = await port.bring();
  if (outcome == OldDataOutcome.failed) {
    final settled = Completer<OldDataOutcome>();
    show(OldDataGate(port: port, onSettled: settled.complete));
    outcome = await settled.future;
  }
  return outcome == OldDataOutcome.waiting ? WaitingOldData(port) : null;
}

/// The whole app while the old data could not be copied. The preferences are
/// not read yet, so it follows the system's theme and language.
class OldDataGate extends StatelessWidget {
  const OldDataGate({super.key, required this.port, required this.onSettled});

  final OldDataPort port;
  final ValueChanged<OldDataOutcome> onSettled;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'CodeWalk',
    theme: ThemeData(brightness: Brightness.light),
    darkTheme: ThemeData(brightness: Brightness.dark),
    supportedLocales: V2Localizations.supportedLocales,
    localizationsDelegates: V2Localizations.localizationsDelegates,
    localeListResolutionCallback: resolveV2LocaleList,
    home: _OldDataPage(port: port, onSettled: onSettled),
  );
}

class _OldDataPage extends StatefulWidget {
  const _OldDataPage({required this.port, required this.onSettled});

  final OldDataPort port;
  final ValueChanged<OldDataOutcome> onSettled;

  @override
  State<_OldDataPage> createState() => _OldDataPageState();
}

class _OldDataPageState extends State<_OldDataPage> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    final outcome = await widget.port.bring();
    if (outcome != OldDataOutcome.failed) return widget.onSettled(outcome);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _startWithout() async {
    final l = context.v2L10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.oldDataSkipTitle),
        content: Text(l.oldDataSkipBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('old_data_skip_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.oldDataSkip),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = l.settingsStorageError;
    setState(() => _busy = true);
    try {
      await widget.port.startWithout();
    } on Exception {
      if (mounted) setState(() => _busy = false);
      showAppSnackBar(messenger, failed);
      return;
    }
    widget.onSettled(OldDataOutcome.waiting);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  Symbols.drive_file_move,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  l.oldDataFailedTitle,
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(l.oldDataFailedBody, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                SizedBox(
                  height: 4,
                  child: _busy ? const AppIndeterminateBar() : null,
                ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const ValueKey('old_data_retry'),
                  onPressed: _busy ? null : () => unawaited(_retry()),
                  child: Text(l.updatesRetry),
                ),
                const SizedBox(height: 8),
                TextButton(
                  key: const ValueKey('old_data_skip'),
                  onPressed: _busy ? null : () => unawaited(_startWithout()),
                  child: Text(l.oldDataSkip),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
