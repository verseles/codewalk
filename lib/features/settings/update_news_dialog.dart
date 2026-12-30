import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/releases/app_version.dart';
import '../../shared/releases/release_catalog.dart';
import '../../shared/releases/update_selector.dart';
import 'apk_update_controller.dart';
import 'desktop_update_controller.dart';
import 'update_check_controller.dart';

/// Downloads and installs [candidate]; its progress shows over any page.
void installUpdate(BuildContext context, UpdateCandidate candidate) {
  final apk = context.read<ApkUpdateController?>();
  if (apk != null) {
    unawaited(apk.start(candidate));
  } else if (context.read<DesktopUpdateController?>() case final linux?) {
    unawaited(linux.install(candidate));
  }
}

/// What came after the installed version, up to [candidate], newest first.
List<ReleaseCatalogEntry> updateNews(
  UpdateCheckController checks,
  UpdateCandidate candidate,
) {
  final installed = AppVersion.tryParse(checks.installedVersion ?? '');
  return [
    for (final entry in checks.catalog ?? const <ReleaseCatalogEntry>[])
      if (entry.version.compareTo(candidate.version) <= 0 &&
          (installed == null
              ? entry.tag == candidate.tag
              : entry.version.compareTo(installed) > 0) &&
          (candidate.version.isPrerelease || !entry.version.isPrerelease))
        entry,
  ]..sort((a, b) => b.version.compareTo(a.version));
}

/// Tells what [candidate] brings before it is installed (#721).
Future<void> showUpdateNews(
  BuildContext context,
  UpdateCandidate candidate,
) async {
  final checks = context.read<UpdateCheckController>();
  final channel = checks.channel;
  final news = updateNews(checks, candidate);
  final install = await showDialog<bool>(
    context: context,
    builder: (context) {
      final l = context.v2L10n;
      final theme = Theme.of(context);
      return AlertDialog(
        key: const ValueKey('update-news'),
        title: Text(l.settingsAboutWhatsNew('${candidate.version}')),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (news.isEmpty) Text(l.releaseHistoryLoadError),
              for (final entry in news) ...[
                Text(
                  entry.tag,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.titleMedium,
                ),
                if (entry.announcement case final text?)
                  SelectableText(text, style: theme.textTheme.bodyLarge),
                if (entry.notes.isNotEmpty) SelectableText(entry.notes),
                const SizedBox(height: 16),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.chatClose),
          ),
          FilledButton(
            key: const ValueKey('update-news-install'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.updatesInstall),
          ),
        ],
      );
    },
  );
  if (install != true || !context.mounted) return;
  // Not one the person left meanwhile, with its channel for instance.
  final now = checks.visibleCandidate;
  if (now?.tag == candidate.tag ||
      checks.candidate == null && checks.channel == channel) {
    installUpdate(context, candidate);
  }
}
