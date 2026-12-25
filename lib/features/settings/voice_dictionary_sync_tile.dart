import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/voice_dictionary.dart';
import '../../shared/voice/voice_dictionary_sync.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// Keeps the dictionary in step with the user's other devices (#703): off
/// until turned on, with a random key the other devices are given.
class VoiceDictionarySyncTile extends StatefulWidget {
  const VoiceDictionarySyncTile({super.key, required this.sync});

  final VoiceDictionarySync sync;

  @override
  State<VoiceDictionarySyncTile> createState() =>
      _VoiceDictionarySyncTileState();
}

class _VoiceDictionarySyncTileState extends State<VoiceDictionarySyncTile> {
  VoiceDictionarySync get _sync => widget.sync;

  void _say(String text) =>
      showAppSnackBar(ScaffoldMessenger.maybeOf(context), text);

  Future<void> _turn(bool on) async {
    if (!await _sync.setEnabled(on) && mounted) {
      _say(context.v2L10n.voiceDictionaryNotSaved);
    }
  }

  Future<void> _copy(String key) async {
    await Clipboard.setData(ClipboardData(text: key));
    if (mounted) _say(context.v2L10n.commonCopiedToClipboard);
  }

  Future<void> _useKey() async {
    final key = await showDialog<String>(
      context: context,
      builder: (_) => const _KeyDialog(),
    );
    if (key == null || !mounted) return;
    if (!await _sync.useKey(key.isEmpty ? null : key) && mounted) {
      _say(context.v2L10n.voiceDictionaryNotSaved);
    }
  }

  Future<void> _delete() async {
    final l10n = context.v2L10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.voiceDictionarySyncDelete),
        content: Text(l10n.voiceDictionarySyncDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            key: const ValueKey('voice-dictionary-sync-delete-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    if (!await _sync.deleteOnline() && mounted) {
      _say(l10n.voiceDictionarySyncDeleteFailed);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sync,
    builder: (context, _) {
      final l10n = context.v2L10n;
      final theme = Theme.of(context);
      final key = _sync.key;
      final busy = _sync.deleting;
      final status = switch (_sync.status) {
        VoiceDictionarySyncStatus.working => l10n.voiceDictionarySyncWorking,
        VoiceDictionarySyncStatus.failed => l10n.voiceDictionarySyncFailed,
        VoiceDictionarySyncStatus.foreign => l10n.voiceDictionarySyncForeign,
        VoiceDictionarySyncStatus.full => l10n.voiceDictionarySyncFull(
          VoiceDictionary.maxEntries,
        ),
        VoiceDictionarySyncStatus.notSaved => l10n.voiceDictionaryNotSaved,
        VoiceDictionarySyncStatus.idle => switch (_sync.lastAt) {
          final at? => l10n.voiceDictionarySyncDone(
            TimeOfDay.fromDateTime(at.toLocal()).format(context),
          ),
          null => null,
        },
      };
      final wrong = !const {
        VoiceDictionarySyncStatus.idle,
        VoiceDictionarySyncStatus.working,
      }.contains(_sync.status);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          SwitchListTile.adaptive(
            key: const ValueKey('voice-dictionary-sync'),
            title: Text(l10n.voiceDictionarySyncTitle),
            subtitle: Text(l10n.voiceDictionarySyncDescription),
            value: _sync.enabled,
            onChanged: busy ? null : _turn,
          ),
          if (key != null)
            ListTile(
              key: const ValueKey('voice-dictionary-sync-key'),
              title: Text(l10n.voiceDictionarySyncKey),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Letters and digits read left to right in any language.
                  Text(key, textDirection: TextDirection.ltr),
                  const SizedBox(height: 4),
                  Text(l10n.voiceDictionarySyncHelp),
                ],
              ),
              trailing: IconButton(
                key: const ValueKey('voice-dictionary-sync-copy'),
                tooltip: l10n.serversCopy,
                onPressed: () => unawaited(_copy(key)),
                icon: const Icon(Symbols.content_copy),
              ),
            ),
          if (_sync.enabled && status != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                status,
                key: const ValueKey('voice-dictionary-sync-status'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: wrong
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (_sync.enabled)
                  OutlinedButton(
                    key: const ValueKey('voice-dictionary-sync-now'),
                    onPressed:
                        busy ||
                            _sync.status == VoiceDictionarySyncStatus.working
                        ? null
                        : () => unawaited(_sync.sync()),
                    child: Text(l10n.voiceDictionarySyncNow),
                  ),
                TextButton(
                  key: const ValueKey('voice-dictionary-sync-use-key'),
                  onPressed: busy ? null : _useKey,
                  child: Text(l10n.voiceDictionarySyncUseKey),
                ),
                if (key != null)
                  TextButton(
                    key: const ValueKey('voice-dictionary-sync-delete'),
                    onPressed: busy ? null : _delete,
                    child: Text(l10n.voiceDictionarySyncDelete),
                  ),
              ],
            ),
          ),
          const Divider(),
        ],
      );
    },
  );
}

/// Asks for the key of another device; empty makes a new one.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _key = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _use() {
    final key = _key.text.trim();
    if (key.isNotEmpty && !VoiceDictionarySync.validKey(key)) {
      return setState(() => _invalid = true);
    }
    Navigator.pop(context, key);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return AlertDialog(
      title: Text(l10n.voiceDictionarySyncUseKey),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.voiceDictionarySyncJoins),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('voice-dictionary-sync-key-field'),
            controller: _key,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textDirection: TextDirection.ltr,
            onChanged: (_) {
              if (_invalid) setState(() => _invalid = false);
            },
            onSubmitted: (_) => _use(),
            decoration: InputDecoration(
              labelText: l10n.voiceDictionarySyncKey,
              helperText: l10n.voiceDictionarySyncHint,
              helperMaxLines: 3,
              errorText: _invalid ? l10n.voiceDictionarySyncInvalid : null,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('voice-dictionary-sync-key-use'),
          onPressed: _use,
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}
