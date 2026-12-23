// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/voice/tinyasr_catalog.dart';
import '../../shared/voice/voice_send_words.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// The Send words tab of Settings > Voice input (#669): the words that send a
/// dictated message, picked from this language's or written by the user.
class VoiceSendWordsSection extends StatefulWidget {
  const VoiceSendWordsSection({super.key, required this.words, this.models});

  final VoiceSendWords words;

  /// The mic's recognizers; null where there is no choice of one.
  final LocalSttController? models;

  @override
  State<VoiceSendWordsSection> createState() => _VoiceSendWordsSectionState();
}

class _VoiceSendWordsSectionState extends State<VoiceSendWordsSection>
    with AutomaticKeepAliveClientMixin {
  /// What is being typed outlives a look at the other tabs.
  @override
  bool get wantKeepAlive => true;

  final _own = TextEditingController();
  bool _tooShort = false;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final word = _own.text;
    if (word.trim().isEmpty || widget.words.full) return;
    if (!VoiceSendWords.longEnough(word)) {
      setState(() => _tooShort = true);
      return;
    }
    // What was typed meanwhile stays.
    if (await _keep(widget.words.add(word)) && _own.text == word) _own.clear();
  }

  Future<bool> _keep(Future<bool> change) async {
    final kept = await change;
    if (!mounted) return false;
    if (!kept) {
      showAppSnackBar(
        ScaffoldMessenger.maybeOf(context),
        context.v2L10n.voiceSendWordsNotSaved,
      );
    }
    return kept;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final words = widget.words;
    final suggestions = l10n.voiceSendWordsSuggestions.split('|');
    final common = l10n.voiceSendWordsCommonList.split('|');
    bool isIn(List<String> list, String word) =>
        list.any((other) => VoiceSendWords.same(other, word));
    Widget note(String name, String text, {Color? color}) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        text,
        key: ValueKey('voice-send-words-$name'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: color ?? theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([words, widget.models]),
      builder: (context, _) {
        final own = [
          for (final word in words.entries)
            if (!isIn(suggestions, word)) word,
        ];
        final models = widget.models;
        return ListView(
          key: const ValueKey('voice-send-words'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.voiceSendWordsInfo, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final word in suggestions)
                  FilterChip(
                    key: ValueKey('voice-send-words-suggestion-$word'),
                    label: Text(word),
                    selected: words.contains(word),
                    onSelected: words.full && !words.contains(word)
                        ? null
                        : (picked) => _keep(
                            picked ? words.add(word) : words.remove(word),
                          ),
                  ),
                for (final word in own)
                  InputChip(
                    key: ValueKey('voice-send-words-own-$word'),
                    label: Text(word),
                    selected: true,
                    deleteIcon: const Icon(Symbols.close, size: 18),
                    deleteButtonTooltipMessage: l10n.voiceInputRemove,
                    onDeleted: () => _keep(words.remove(word)),
                  ),
              ],
            ),
            for (final word in own)
              if (isIn(common, word))
                note(
                  'common-$word',
                  l10n.voiceSendWordsCommon(word, suggestions.first),
                  color: theme.colorScheme.error,
                ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('voice-send-words-field'),
              controller: _own,
              maxLength: VoiceSendWords.maxLength,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: l10n.voiceSendWordsOwn,
                counterText: '',
                errorText: _tooShort ? l10n.voiceSendWordsTooShort : null,
                errorMaxLines: 4,
              ),
              onChanged: (_) {
                if (_tooShort) setState(() => _tooShort = false);
              },
              onSubmitted: (_) => _add(),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonalIcon(
                key: const ValueKey('voice-send-words-add'),
                onPressed: words.full ? null : _add,
                icon: const Icon(Symbols.add),
                label: Text(l10n.voiceDictionaryAdd),
              ),
            ),
            if (models != null) ...[
              if (const {
                SttChoice.parakeet,
                SttChoice.api,
              }.contains(models.selected))
                note('after-stop', l10n.voiceSendWordsAfterStop),
              if (models.choices.contains(SttChoice.tinyasr) &&
                  models.selected != SttChoice.tinyasr)
                note(
                  'try-live',
                  l10n.voiceSendWordsTryLive(tinyasrModels.first.name),
                ),
            ],
          ],
        );
      },
    );
  }
}
