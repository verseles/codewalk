// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';

/// Settings > Voice input (#625): the local speech model the mic can use,
/// downloaded here on request.
class VoiceInputSettingsPage extends StatelessWidget {
  const VoiceInputSettingsPage({super.key, this.controller});

  /// The app's model controller; [LocalSttController.instance] by default.
  final LocalSttController? controller;

  @override
  Widget build(BuildContext context) {
    final c = controller ?? LocalSttController.instance;
    final l10n = context.v2L10n;
    if (c == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final theme = Theme.of(context);
        final model = c.model;
        final size = '${(model.bytes / (1024 * 1024)).round()} MiB';
        return ListView(
          key: const ValueKey('voice-input-settings'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.voiceInputDescription, style: theme.textTheme.bodyMedium),
            if (localSttOptional) ...[
              const SizedBox(height: 4),
              Text(
                l10n.voiceInputSystemFallback,
                key: const ValueKey('voice-input-system-fallback'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Symbols.graphic_eq,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            model.name,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(l10n.voiceInputModelInfo(size)),
                    const SizedBox(height: 12),
                    switch (c.state) {
                      // The archive is in; it unpacks for a minute or two.
                      LocalSttState.downloading when c.progress >= 1 => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const AppIndeterminateBar(),
                          const SizedBox(height: 8),
                          Text(l10n.voiceInputUnpacking),
                        ],
                      ),
                      LocalSttState.downloading => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LinearProgressIndicator(value: c.progress),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.voiceInputDownloading(
                                    (c.progress * 100).floor(),
                                  ),
                                ),
                              ),
                              TextButton(
                                key: const ValueKey('voice-input-cancel'),
                                onPressed: c.cancel,
                                child: Text(
                                  MaterialLocalizations.of(
                                    context,
                                  ).cancelButtonLabel,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      LocalSttState.installed => Row(
                        children: [
                          Icon(
                            Symbols.check_circle,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(l10n.voiceInputInstalled)),
                          TextButton(
                            key: const ValueKey('voice-input-remove'),
                            onPressed: c.remove,
                            child: Text(l10n.voiceInputRemove),
                          ),
                        ],
                      ),
                      LocalSttState.unknown => const AppIndeterminateBar(),
                      _ when !c.fits => Text(
                        l10n.voiceInputLowMemory,
                        key: const ValueKey('voice-input-low-memory'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      _ => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (c.state == LocalSttState.failed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                l10n.voiceInputFailed,
                                style: TextStyle(
                                  color: theme.colorScheme.error,
                                ),
                              ),
                            ),
                          FilledButton.icon(
                            key: const ValueKey('voice-input-download'),
                            onPressed: c.download,
                            icon: const Icon(Symbols.download),
                            label: Text(l10n.voiceInputDownload),
                          ),
                        ],
                      ),
                    },
                    const SizedBox(height: 12),
                    Text(
                      '${model.credit} · ${model.license}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            if (c.recorder == null && c.state != LocalSttState.unknown)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.voiceInputNoRecorder,
                  key: const ValueKey('voice-input-no-recorder'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        );
      },
    );
  }
}
