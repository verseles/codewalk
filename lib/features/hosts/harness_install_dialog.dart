import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/attachment_sniff.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';

/// Shows what installing [option] on this computer does, and does it once the
/// user agrees. True when it was installed.
Future<bool> showHarnessInstall(
  BuildContext context, {
  required HarnessInstaller installer,
  required HarnessOption option,
}) async =>
    await showDialog<bool>(
      context: context,
      // Closing it gives up, so not by a stray tap.
      barrierDismissible: false,
      builder: (_) =>
          HarnessInstallDialog(installer: installer, option: option),
    ) ??
    false;

class HarnessInstallDialog extends StatefulWidget {
  const HarnessInstallDialog({
    super.key,
    required this.installer,
    required this.option,
  });

  final HarnessInstaller installer;
  final HarnessOption option;

  @override
  State<HarnessInstallDialog> createState() => _HarnessInstallDialogState();
}

class _HarnessInstallDialogState extends State<HarnessInstallDialog> {
  HarnessInstallPlan? _plan;
  HarnessInstallFailure? _failure;
  HarnessInstalled? _installed;
  bool _working = false;
  bool _cancelled = false;
  double? _progress;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final plan = await widget.installer.plan(widget.option.kind);
      if (mounted) setState(() => _plan = plan);
    } on HarnessInstallException catch (error) {
      if (mounted) setState(() => _failure = error.failure);
    }
  }

  Future<void> _install(HarnessInstallPlan plan) async {
    if (_working) return;
    setState(() {
      _working = true;
      _progress = 0;
    });
    try {
      final installed = await widget.installer.install(
        plan,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
        isCancelled: () => _cancelled,
      );
      if (mounted) setState(() => _installed = installed);
    } on HarnessInstallException catch (error) {
      if (mounted) setState(() => _failure = error.failure);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  String _failureText(V2Localizations l, HarnessInstallFailure failure) {
    final name = widget.option.displayName;
    return switch (failure) {
      HarnessInstallFailure.notFresh => l.hostsInstallNotFresh(name),
      HarnessInstallFailure.unsupported => l.hostsInstallUnsupported(name),
      HarnessInstallFailure.network => l.updatesFailureNetwork,
      HarnessInstallFailure.integrity => l.hostsInstallIntegrity,
      HarnessInstallFailure.storage => l.hostsInstallStorage,
      HarnessInstallFailure.cancelled => l.commonCancel,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final name = widget.option.displayName;
    final plan = _plan;
    final installed = _installed;
    final failure = _failure;
    return AlertDialog(
      title: Text(l.hostsInstallTitle(name)),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (failure != null)
              Text(
                _failureText(l, failure),
                key: const ValueKey('install-failure'),
              )
            else if (plan == null)
              const AppIndeterminateBar()
            else if (installed != null) ...[
              Text(l.hostsInstallDone(name, plan.version)),
              if (installed.pathCommand case final command?) ...[
                const SizedBox(height: 12),
                Text(l.hostsInstallPath(name)),
                _Command(command),
              ],
            ] else ...[
              _Detail(l.hostsInstallComputer, plan.computer),
              _Detail(l.hostsInstallVersion, plan.version),
              _Detail(l.updatesDownload, '${plan.source}'),
              _Detail(l.hostsInstallSize, formatAttachmentBytes(plan.bytes)),
              _Detail(l.hostsInstallDestination, plan.destination),
              const SizedBox(height: 4),
              Text(l.hostsInstallEffects(name)),
              if (_working) ...[
                const SizedBox(height: 16),
                if (_progress case final progress?)
                  LinearProgressIndicator(value: progress)
                else ...[
                  const AppIndeterminateBar(),
                  const SizedBox(height: 8),
                  Text(l.statusChecking),
                ],
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('install-close'),
          onPressed: () => Navigator.of(context).pop(installed != null),
          child: Text(
            installed == null && failure == null ? l.commonCancel : l.chatClose,
          ),
        ),
        if (plan != null && installed == null && failure == null)
          FilledButton(
            key: const ValueKey('install-confirm'),
            onPressed: _working ? null : () => _install(plan),
            child: Text(l.updatesInstall),
          ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        SelectableText(value, textDirection: TextDirection.ltr),
      ],
    ),
  );
}

class _Command extends StatelessWidget {
  const _Command(this.command);
  final String command;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: SelectableText(
          command,
          key: const ValueKey('install-path-command'),
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontFamily: 'monospace'),
        ),
      ),
      IconButton(
        tooltip: context.v2L10n.serversCopy,
        icon: const Icon(Symbols.content_copy, size: 20),
        onPressed: () => Clipboard.setData(ClipboardData(text: command)),
      ),
    ],
  );
}
