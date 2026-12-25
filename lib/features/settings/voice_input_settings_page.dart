import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/voice/stt_model_catalog.dart';
import '../../shared/voice/tinyasr_catalog.dart';
import '../../shared/voice/voice_dictionary.dart';
import '../../shared/voice/voice_dictionary_sync.dart';
import '../../shared/voice/voice_send_words.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'voice_api_section.dart';
import 'voice_dictionary_section.dart';
import 'voice_send_words_section.dart';

/// Settings > Voice input (#625, #640): what the mic dictates with, the local
/// speech models, downloaded here on request, and the service it can send to
/// instead (#639); then the user's dictionary, and the words that send a
/// dictated message (#669), the one part iOS and the Web have.
class VoiceInputSettingsPage extends StatelessWidget {
  const VoiceInputSettingsPage({super.key, this.controller, this.initialTab});

  /// The tab a link opens, by its name, as `send-words` (#667).
  final String? initialTab;

  /// The app's model controller; [LocalSttController.instance] by default.
  final LocalSttController? controller;

  @override
  Widget build(BuildContext context) {
    final c = controller ?? LocalSttController.instance;
    final l10n = context.v2L10n;
    final dictionary = c == null ? null : context.read<VoiceDictionary?>();
    final sendWords = context.read<VoiceSendWords?>();
    final sections = [
      if (c != null)
        (
          'recognition',
          l10n.voiceInputRecognition,
          _Recognition(controller: c),
        ),
      if (dictionary != null)
        (
          'dictionary',
          l10n.voiceDictionaryTitle,
          VoiceDictionarySection(
            dictionary: dictionary,
            sync: context.read<VoiceDictionarySync?>(),
          ),
        ),
      if (sendWords != null)
        (
          'send-words',
          l10n.voiceSendWordsTitle,
          VoiceSendWordsSection(words: sendWords, models: c),
        ),
    ];
    if (sections.isEmpty) return const SizedBox.shrink();
    if (sections.length == 1) return sections.single.$3;
    final initial = sections.indexWhere((section) => section.$1 == initialTab);
    return DefaultTabController(
      length: sections.length,
      initialIndex: initial < 0 ? 0 : initial,
      child: Column(
        children: [
          TabBar(
            // Three names in any language outgrow a third of a phone.
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            tabs: [
              for (final (name, title, _) in sections)
                Tab(key: ValueKey('voice-input-tab-$name'), text: title),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [for (final (_, _, section) in sections) section],
            ),
          ),
        ],
      ),
    );
  }
}

/// What the mic dictates with, then the models' credits, all together.
class _Recognition extends StatelessWidget {
  const _Recognition({required this.controller});

  final LocalSttController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l10n = context.v2L10n;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final theme = Theme.of(context);
        return RadioGroup<SttChoice>(
          groupValue: c.selected,
          onChanged: (choice) {
            if (choice != null) unawaited(c.choose(choice));
          },
          child: ListView(
            key: const ValueKey('voice-input-settings'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              if (c.recorder == null && c.known)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Text(
                    l10n.voiceInputNoRecorder,
                    key: const ValueKey('voice-input-no-recorder'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              for (final choice in c.choices)
                _Choice(controller: c, choice: choice),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Text(
                  [
                    for (final choice in c.choices)
                      if (c.modelOf(choice) case final model?)
                        '${model.credit} · ${model.license}',
                  ].join('\n'),
                  key: const ValueKey('voice-input-credits'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.controller, required this.choice});

  final LocalSttController controller;
  final SttChoice choice;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final model = controller.modelOf(choice);
    final (title, badge, info) = switch (choice) {
      SttChoice.system => (
        l10n.voiceInputSystem,
        null,
        l10n.voiceInputSystemInfo,
      ),
      SttChoice.tinyasr => (
        tinyasrModels.first.name,
        l10n.voiceInputRecommended,
        l10n.voiceInputLiveInfo,
      ),
      SttChoice.parakeet => (
        parakeetTdtV3.name,
        l10n.voiceInputMoreAccurate,
        l10n.voiceInputStopInfo,
      ),
      SttChoice.api => (l10n.voiceApiTitle, null, l10n.voiceApiInfo),
    };
    return Padding(
      key: ValueKey('voice-input-${choice.name}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RadioListTile<SttChoice>(
            key: ValueKey('voice-input-choice-${choice.name}'),
            value: choice,
            title: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [Text(title), if (badge != null) _Badge(badge)],
            ),
            subtitle: Text(info),
          ),
          if (model != null)
            Padding(
              // Under its name, past the radio.
              padding: const EdgeInsetsDirectional.fromSTEB(_indent, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (choice == SttChoice.tinyasr) ...[
                    _language(l10n),
                    const SizedBox(height: 12),
                  ],
                  _state(context, l10n, theme, model),
                ],
              ),
            ),
          // Nothing to set up until it is chosen.
          if (choice == SttChoice.api && controller.selected == choice)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(_indent, 4, 16, 8),
              child: VoiceApiSection(controller: controller),
            ),
        ],
      ),
    );
  }

  static const _indent = 72.0;

  static String _size(SttModel model) =>
      '${(model.bytes / (1024 * 1024)).round()} MiB';

  Widget _language(V2Localizations l10n) => DropdownButtonFormField<String>(
    // Follows a language the download kept.
    key: ValueKey('voice-input-language-${controller.language}'),
    isExpanded: true,
    menuMaxHeight: 400,
    initialValue: controller.language,
    decoration: InputDecoration(labelText: l10n.voiceInputLanguage),
    items: [
      for (final MapEntry(key: code, value: name) in tinyasrLanguages.entries)
        DropdownMenuItem(value: code, child: Text(name)),
    ],
    // The choice shows its own language's download until it ends.
    onChanged: controller.downloading
        ? null
        : (code) {
            if (code != null) unawaited(controller.chooseLanguage(code));
          },
  );

  Widget _state(
    BuildContext context,
    V2Localizations l10n,
    ThemeData theme,
    SttModel model,
  ) {
    final chosen = controller.selected == choice;
    final progress = controller.progress;
    final state = controller.stateOf(model);
    return switch (state) {
      // The files are in; a large one unpacks for a minute or two.
      LocalSttState.downloading when progress >= 1 => Column(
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
          LinearProgressIndicator(value: progress),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.voiceInputDownloading((progress * 100).floor()),
                ),
              ),
              TextButton(
                key: const ValueKey('voice-input-cancel'),
                onPressed: controller.cancel,
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                ),
              ),
            ],
          ),
        ],
      ),
      LocalSttState.installed => Row(
        children: [
          Icon(Symbols.check_circle, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              chosen ? l10n.voiceInputInstalled : l10n.voiceInputDownloaded,
            ),
          ),
          _remove(l10n),
        ],
      ),
      LocalSttState.unknown => const AppIndeterminateBar(),
      _ when !controller.fits(model) => Text(
        l10n.voiceInputLowMemory,
        key: const ValueKey('voice-input-low-memory'),
        style: TextStyle(color: theme.colorScheme.error),
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state == LocalSttState.failed || chosen)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: state == LocalSttState.failed
                  ? Text(
                      l10n.voiceInputFailed,
                      style: TextStyle(color: theme.colorScheme.error),
                    )
                  : Text(l10n.voiceInputDownloadFirst),
            ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                key: ValueKey('voice-input-download-${choice.name}'),
                // One download at a time.
                onPressed: controller.downloading || controller.removing
                    ? null
                    : () => unawaited(controller.download(choice)),
                icon: const Icon(Symbols.download),
                label: Text('${l10n.voiceInputDownload} · ${_size(model)}'),
              ),
              // Another language's model still takes space.
              if (controller.installedAny(choice)) _remove(l10n),
            ],
          ),
        ],
      ),
    };
  }

  Widget _remove(V2Localizations l10n) => TextButton(
    key: ValueKey('voice-input-remove-${choice.name}'),
    onPressed: controller.downloading || controller.removing
        ? null
        : () => unawaited(controller.remove(choice)),
    child: Text(l10n.voiceInputRemove),
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.colorScheme.secondaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}
