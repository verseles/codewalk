// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/voice_dictionary.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// The dictionary in Settings > Voice input (#640): what the mic writes in
/// place of what it hears.
class VoiceDictionarySection extends StatefulWidget {
  const VoiceDictionarySection({super.key, required this.dictionary});

  final VoiceDictionary dictionary;

  @override
  State<VoiceDictionarySection> createState() => _VoiceDictionarySectionState();
}

class _VoiceDictionarySectionState extends State<VoiceDictionarySection> {
  final _heard = TextEditingController();
  final _written = TextEditingController();
  final _heardFocus = FocusNode();

  @override
  void dispose() {
    _heard.dispose();
    _written.dispose();
    _heardFocus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final heard = _heard.text;
    final written = _written.text;
    if (heard.trim().isEmpty || written.trim().isEmpty) return;
    final kept = await widget.dictionary.add(heard, written);
    if (!mounted) return;
    if (!kept) return _notSaved();
    // What was typed meanwhile stays.
    if (_heard.text != heard || _written.text != written) return;
    _heard.clear();
    _written.clear();
    _heardFocus.requestFocus();
  }

  Future<void> _remove(String heard) async {
    if (!await widget.dictionary.remove(heard) && mounted) _notSaved();
  }

  void _notSaved() => showAppSnackBar(
    ScaffoldMessenger.maybeOf(context),
    context.v2L10n.voiceDictionaryNotSaved,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    Widget field(
      String name,
      TextEditingController controller,
      String label, {
      FocusNode? focus,
      required TextInputAction action,
      VoidCallback? onSubmitted,
    }) => TextField(
      key: ValueKey('voice-dictionary-$name'),
      controller: controller,
      focusNode: focus,
      maxLength: VoiceDictionary.maxLength,
      autocorrect: false,
      textInputAction: action,
      decoration: InputDecoration(labelText: label, counterText: ''),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
    );
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ListenableBuilder(
          listenable: widget.dictionary,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.voiceDictionaryTitle,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(l10n.voiceDictionaryInfo, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 8),
              for (final (:heard, :written) in widget.dictionary.entries)
                ListTile(
                  key: ValueKey('voice-dictionary-entry-$heard'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(written),
                  subtitle: Text(heard),
                  // Back into the fields, to change it.
                  onTap: () {
                    _heard.text = heard;
                    _written.text = written;
                  },
                  trailing: IconButton(
                    tooltip: l10n.voiceInputRemove,
                    onPressed: () => _remove(heard),
                    icon: const Icon(Symbols.delete),
                  ),
                ),
              field(
                'heard',
                _heard,
                l10n.voiceDictionaryHeard,
                focus: _heardFocus,
                action: TextInputAction.next,
              ),
              const SizedBox(height: 8),
              field(
                'written',
                _written,
                l10n.voiceDictionaryWritten,
                action: TextInputAction.done,
                onSubmitted: _add,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('voice-dictionary-add'),
                  onPressed: _add,
                  icon: const Icon(Symbols.add),
                  label: Text(l10n.voiceDictionaryAdd),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
