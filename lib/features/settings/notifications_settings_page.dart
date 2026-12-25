import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../app/attention_controller.dart';
import '../../shared/attention/attention.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../attention/attention_text.dart';
import '../push/push_controller.dart';

/// Which notifications arrive and how (#309), with the permission they need
/// and what this platform cannot do.
class NotificationsSettingsPage extends StatefulWidget {
  const NotificationsSettingsPage({super.key});

  @override
  State<NotificationsSettingsPage> createState() =>
      _NotificationsSettingsPageState();
}

class _NotificationsSettingsPageState extends State<NotificationsSettingsPage> {
  @override
  void initState() {
    super.initState();
    // The permission or the service may have changed since the last look.
    unawaited(context.read<AttentionController?>()?.refreshPermission());
  }

  @override
  Widget build(BuildContext context) {
    final attention = context.watch<AttentionController?>();
    if (attention == null) return const SizedBox.shrink();
    final preferences = context.watch<AppPreferencesController>();
    final l = context.v2L10n;
    final surface = attention.port.surface;
    final muted = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('notifications_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            if (_permission(l, attention) case final card?) ...[
              card,
              const SizedBox(height: 12),
            ],
            if (surface != AttentionSurface.phoneBrowser) ...[
              Card(
                child: Column(
                  children: [
                    for (final kind in AttentionKind.values)
                      _kind(l, preferences, kind),
                    if (surface == AttentionSurface.android)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            key: const ValueKey('settings_attention_sounds'),
                            onPressed: attention.openSystemSettings,
                            child: Text(l.attentionSoundsInSystem),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: SwitchListTile.adaptive(
                  key: const ValueKey('settings_attention_hide_content'),
                  title: Text(l.attentionHideContent),
                  subtitle: Text(l.attentionHideContentDescription),
                  value: preferences.attentionHideContent,
                  onChanged: preferences.setAttentionHideContent,
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  '${switch (surface) {
                    AttentionSurface.android when context.watch<PushController?>()?.enabled ?? false => l.pushLimitAndroid,
                    AttentionSurface.android => l.attentionLimitAndroid,
                    AttentionSurface.browser => l.attentionLimitBrowser,
                    _ => l.attentionLimitDesktop,
                  }}\n\n${l.attentionLimitReported}',
                  key: const ValueKey('settings_attention_limits'),
                  style: muted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// What keeps the notifications from arriving, and the way out.
  Widget? _permission(V2Localizations l, AttentionController attention) {
    final surface = attention.port.surface;
    final system =
        surface == AttentionSurface.android ||
        surface == AttentionSurface.macOS;
    final (
      String text,
      String? label,
      Future<void> Function()? action,
    ) = switch (attention.permission) {
      null || AttentionPermission.granted => ('', null, null),
      AttentionPermission.askable || AttentionPermission.needsGesture => (
        l.attentionAllowInfo,
        l.attentionAllow,
        attention.requestPermission,
      ),
      AttentionPermission.denied when system => (
        l.attentionDenied,
        l.attentionOpenSettings,
        attention.openSystemSettings,
      ),
      AttentionPermission.denied => (l.attentionDeniedBrowser, null, null),
      AttentionPermission.unavailable => (
        surface == AttentionSurface.phoneBrowser
            ? l.attentionPhoneBrowser
            : l.attentionUnavailable,
        null,
        null,
      ),
    };
    if (text.isEmpty) return null;
    return Card(
      key: const ValueKey('settings_attention_permission'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            if (label != null) ...[
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('settings_attention_action'),
                onPressed: () => unawaited(action!()),
                child: Text(label),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _kind(
    V2Localizations l,
    AppPreferencesController preferences,
    AttentionKind kind,
  ) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          attentionKind(l, kind),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        SegmentedButton<AttentionMode>(
          key: ValueKey('settings_attention_${kind.name}'),
          showSelectedIcon: false,
          segments: [
            for (final mode in AttentionMode.values)
              ButtonSegment(
                value: mode,
                label: Text(switch (mode) {
                  AttentionMode.sound => l.attentionModeSound,
                  AttentionMode.silent => l.attentionModeSilent,
                  AttentionMode.off => l.attentionModeOff,
                }),
              ),
          ],
          selected: {preferences.attentionMode(kind)},
          onSelectionChanged: (selection) =>
              preferences.setAttentionMode(kind, selection.single),
        ),
      ],
    ),
  );
}
