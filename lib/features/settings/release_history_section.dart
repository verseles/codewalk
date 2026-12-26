import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/releases/app_version.dart';
import '../../shared/releases/play_build.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'release_history_controller.dart';
import 'update_check_controller.dart';

/// The release history under Version and updates (#519): it lays out inside
/// that page's single scroll and loads when the page opens.
class ReleaseHistorySection extends StatefulWidget {
  const ReleaseHistorySection({super.key, this.playBuild = kPlayBuild});

  /// Google Play may still hold back a version the changelog already names, so
  /// its build lists only up to the installed one.
  final bool playBuild;

  @override
  State<ReleaseHistorySection> createState() => _ReleaseHistorySectionState();
}

class _ReleaseHistorySectionState extends State<ReleaseHistorySection> {
  ReleaseHistoryController? _controller;
  int _visible = 20;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<ReleaseHistoryController?>();
    if (identical(controller, _controller)) return;
    _controller = controller;
    _visible = 20;
    // Schedule outside build; mounted/generation ownership remains explicit.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(controller, _controller)) {
        unawaited(controller?.load());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ReleaseHistoryController?>();
    final l = context.v2L10n;
    final archived = controller?.entries ?? const [];
    final checks = context.watch<UpdateCheckController?>();
    final catalog = checks?.catalog ?? const [];
    final installed = AppVersion.tryParse(checks?.installedVersion ?? '');
    final archivedTags = archived.map((entry) => 'v${entry.version}').toSet();
    final entries = [
      for (final entry in archived)
        (
          version: AppVersion.tryParse('${entry.version}')!,
          date: entry.date,
          notes: entry.notes,
          announcement: entry.announcement,
        ),
      for (final entry in catalog)
        if (!archivedTags.contains(entry.tag))
          (
            version: entry.version,
            date: entry.publishedAt.toUtc().toIso8601String().substring(0, 10),
            notes: entry.notes,
            announcement: entry.announcement,
          ),
    ]..sort((a, b) => b.version.compareTo(a.version));
    if (widget.playBuild) {
      entries.removeWhere(
        (entry) => installed == null || entry.version.compareTo(installed) > 0,
      );
    }
    return Column(
      key: const ValueKey('settings_release_history'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l.releaseHistoryTitle,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(l.releaseHistoryDescription),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('release_history_refresh'),
            onPressed: controller == null || controller.loading
                ? null
                : () => controller.load(forceRefresh: true),
            icon: const Icon(Symbols.refresh),
            label: Text(l.chatRefresh),
          ),
        ),
        if (controller?.loading == true) const AppIndeterminateBar(),
        if (controller == null || controller.failed) ...[
          Text(
            controller?.savedCopyAvailable == true
                ? l.releaseHistoryStale
                : l.releaseHistoryLoadError,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('release_history_retry'),
              onPressed: controller == null || controller.loading
                  ? null
                  : () => controller.load(forceRefresh: true),
              child: Text(l.chatRetry),
            ),
          ),
        ],
        for (final entry in entries.take(_visible))
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'v${entry.version}',
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(entry.date, textDirection: TextDirection.ltr),
                  if (entry.announcement != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SelectableText(
                        entry.announcement!,
                        style: TextStyle(
                          color: Theme.of(
                            context,
                          ).colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                  if (entry.notes.isNotEmpty)
                    ExpansionTile(
                      key: ValueKey('release_notes_${entry.version}'),
                      tilePadding: EdgeInsets.zero,
                      title: Text(l.releaseHistoryDescription),
                      children: [
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SelectableText(entry.notes),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        if (entries.length > _visible)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('release_history_load_more'),
              onPressed: () => setState(() => _visible += 20),
              child: Text(l.chatLoadMore),
            ),
          ),
      ],
    );
  }
}
