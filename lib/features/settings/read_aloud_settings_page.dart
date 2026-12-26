import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/nvidia_tts_models.dart';
import '../../shared/voice/read_aloud.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/searchable_picker.dart';
import '../voice/read_aloud_controller.dart';
import '../voice/read_aloud_text.dart';

/// Settings > Read aloud (#541): whether messages offer it, the voice
/// service, its voice, model, address and key, the speed and a test.
class ReadAloudSettingsPage extends StatefulWidget {
  const ReadAloudSettingsPage({super.key});

  @override
  State<ReadAloudSettingsPage> createState() => _ReadAloudSettingsPageState();
}

class _ReadAloudSettingsPageState extends State<ReadAloudSettingsPage> {
  final _model = TextEditingController();
  final _baseUrl = TextEditingController();
  final _key = TextEditingController();
  final _phrase = TextEditingController();
  final _style = TextEditingController();
  // What the model takes, and the one it was asked for.
  SpeechModelTraits? _traits;
  (SpeechProvider, String?)? _traitsOf;
  bool _traitsFailed = false;
  int _traitsRead = 0;
  SpeechProvider? _shown;
  // The service and address the key status was read for.
  String? _keyScope;
  bool _keySaved = false;
  bool _loadingVoices = false;
  bool _loadingModels = false;
  // Which reading of the models counts: another service or key ends it.
  int _modelsRead = 0;
  int _keyRead = 0;
  ReadAloudController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = context.read<ReadAloudController?>();
  }

  @override
  void dispose() {
    // What the fields say is kept, and the voice test ends with the page,
    // once the tree is free again.
    final controller = _controller;
    if (controller != null) {
      final pending = _pending(controller);
      scheduleMicrotask(() {
        if (pending != null) unawaited(controller.update(pending));
        unawaited(
          controller.stopWhere((key) => key == ReadAloudController.testKey),
        );
      });
    }
    _model.dispose();
    _baseUrl.dispose();
    _key.dispose();
    _phrase.dispose();
    _style.dispose();
    super.dispose();
  }

  /// The settings with what the fields say, or null when they say nothing
  /// new.
  ReadAloudSettings? _pending(ReadAloudController controller) {
    final settings = controller.settings;
    if (_shown != settings.provider) return null;
    String? value(TextEditingController field) {
      final text = field.text.trim();
      return text.isEmpty ? null : text;
    }

    final baseUrl = value(_baseUrl);
    final model = value(_model);
    final phrase = value(_phrase);
    var next = settings;
    if (baseUrl != settings.baseUrl) {
      next = baseUrl == null
          ? next.copyWith(clearBaseUrl: true)
          : next.copyWith(baseUrl: baseUrl);
      // Another NIM has its own voices and models (#706).
      if (next.provider == SpeechProvider.nim &&
          speechKeyScope(next.provider, next.baseUrl) !=
              speechKeyScope(settings.provider, settings.baseUrl)) {
        next = next.copyWith(clearVoice: true, clearModel: true);
      }
    }
    if (model != settings.model) {
      next = model == null
          ? next.copyWith(clearModel: true)
          : next.copyWith(model: model);
    }
    if (phrase != settings.testPhrase) {
      next = phrase == null
          ? next.copyWith(clearTestPhrase: true)
          : next.copyWith(testPhrase: phrase);
    }
    final style = value(_style);
    if (style != settings.instructions) {
      next = style == null
          ? next.copyWith(clearInstructions: true)
          : next.copyWith(instructions: style);
    }
    return next == settings ? null : next;
  }

  /// Applies what the fields say, as the user leaves them or acts on them.
  Future<void> _commit(ReadAloudController controller) async {
    final next = _pending(controller);
    if (next == null) return;
    // The model of the server left is gone from its field too.
    if (next.model == null) _model.clear();
    await controller.update(next);
  }

  /// Fills the fields from [settings] when another service is shown, and
  /// reads whether a key is saved for the service at its address: a key
  /// belongs to one address and never goes to another.
  void _sync(ReadAloudController controller) {
    final settings = controller.settings;
    if (_shown != settings.provider) {
      _shown = settings.provider;
      _modelsRead++;
      _loadingModels = false;
      _model.text = settings.model ?? '';
      _baseUrl.text = settings.baseUrl ?? '';
      _phrase.text = settings.testPhrase ?? '';
      _style.text = settings.instructions ?? '';
      _key.clear();
    }
    final asked = (settings.provider, settings.model);
    if (asked != _traitsOf) {
      _traitsOf = asked;
      _traits = null;
      _traitsFailed = false;
      _traitsRead++;
      if (settings.provider == SpeechProvider.openRouter) {
        unawaited(_readTraits(controller));
      }
    }
    final scope = speechKeyScope(settings.provider, settings.baseUrl);
    if (scope == _keyScope) return;
    _keyScope = scope;
    _keySaved = false;
    // A service with no key never reads the storage.
    if (!settings.provider.keyed) return;
    final read = ++_keyRead;
    unawaited(
      controller.keys.read(scope).then(
        (key) {
          if (!mounted || read != _keyRead) return;
          setState(() => _keySaved = key != null && key.isNotEmpty);
        },
        // Unreadable storage shows no saved key.
        onError: (Object _) {},
      ),
    );
  }

  /// Reads what the model takes. Until it is known, its choices stay hidden;
  /// the model's row says when it cannot be.
  Future<void> _readTraits(ReadAloudController controller) async {
    final read = ++_traitsRead;
    SpeechModelTraits? traits;
    try {
      traits = await controller.modelTraits();
    } on Object {
      // Said by the model's row.
    }
    if (!mounted || read != _traitsRead) return;
    setState(() {
      _traits = traits;
      _traitsFailed = traits == null;
    });
  }

  /// The model's description of a voice, typed or picked from a few (#708).
  Future<void> _pickStyle(ReadAloudController controller) async {
    final chosen = await showSearchablePicker<String>(
      context,
      title: context.v2L10n.readAloudStyle,
      options: {for (final style in speechStyles) style: style},
      selected: _style.text.trim(),
    );
    if (chosen == null || !mounted) return;
    _style.text = chosen;
    await _commit(controller);
  }

  /// Saves or clears the key of [scope], saying so if storage refuses.
  Future<void> _writeKey(
    ReadAloudController controller,
    String scope,
    String? value,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    // A key status read still under way is older than this write.
    _keyRead++;
    setState(() {
      _modelsRead++;
      _loadingModels = false;
    });
    try {
      await controller.keys.write(scope, value);
      if (scope == speechKeyScope(SpeechProvider.nim, null)) {
        // One saved while NVIDIA had no address of its own (#706): it may be
        // for the user's server, so it is dropped, never sent to NVIDIA.
        await controller.keys.write(SpeechProvider.nim.name, null);
      }
    } on Object {
      showAppSnackBar(messenger, l10n.readAloudFailUnavailable);
      return;
    }
    final now = controller.settings;
    if (!mounted || speechKeyScope(now.provider, now.baseUrl) != scope) {
      return;
    }
    if (value != null) _key.clear();
    setState(() {
      _keyScope = scope;
      _keySaved = value != null;
    });
  }

  /// The scope the fields will apply to: the service shown, at the address
  /// typed, as a commit would store them; null while another service is
  /// being switched to, whose fields are not shown yet.
  String? _intendedScope(ReadAloudController controller) {
    if (_shown != controller.settings.provider) return null;
    final next = _pending(controller) ?? controller.settings;
    return speechKeyScope(next.provider, next.baseUrl);
  }

  /// Whether the model is picked from a list, as with a hosted service.
  static bool _picksModel(ReadAloudSettings settings) =>
      settings.provider.listsModels || nvidiaHostedModel(settings) != null;

  Future<void> _pickVoice(ReadAloudController controller) async {
    final l10n = context.v2L10n;
    await _commit(controller);
    if (!mounted) return;
    final settings = controller.settings;
    setState(() => _loadingVoices = true);
    List<SpeechVoice> voices;
    // Why the list is not the service's own.
    String? note;
    bool stale() {
      final now = controller.settings;
      return now.provider != settings.provider ||
          now.baseUrl != settings.baseUrl ||
          now.model != settings.model;
    }

    try {
      voices = await controller.voices();
    } on Object catch (error) {
      voices = nvidiaHostedModel(settings)?.voices ?? const [];
      note = [
        l10n.readAloudVoicesFailed,
        if (error is SpeechException) readAloudFailureText(l10n, error.failure),
        if (voices.isNotEmpty) l10n.readAloudVoicesDocumented,
      ].join('\n');
    } finally {
      if (mounted) setState(() => _loadingVoices = false);
    }
    // The list belongs to the service it came from.
    if (!mounted || stale()) return;
    final options = <String, String>{
      '': l10n.readAloudVoiceDefault,
      for (final voice in voices)
        voice.id: voice.locale == null
            ? voice.label
            : '${voice.label} · ${voice.locale}',
      if (settings.voice case final current?
          when !voices.any((v) => v.id == current))
        current: current,
    };
    final chosen = await showSearchablePicker<String>(
      context,
      title: l10n.readAloudVoice,
      options: options,
      selected: settings.voice ?? '',
      note: note,
    );
    // The list belongs to the service it came from: a choice made after
    // another service was picked is dropped.
    if (chosen == null || !mounted || stale()) return;
    final now = controller.settings;
    await controller.update(
      chosen.isEmpty
          ? now.copyWith(clearVoice: true)
          : now.copyWith(voice: chosen),
    );
    if (mounted) await _test(controller);
  }

  Future<void> _pickModel(ReadAloudController controller) async {
    final l10n = context.v2L10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // An address still being typed may be another server's.
    await _commit(controller);
    if (!mounted || !_picksModel(controller.settings)) return;
    final provider = controller.settings.provider;
    final baseUrl = controller.settings.baseUrl;
    // The models belong to the service, at the address, they came from.
    bool stale() =>
        controller.settings.provider != provider ||
        controller.settings.baseUrl != baseUrl;
    final read = ++_modelsRead;
    setState(() => _loadingModels = true);
    List<({String id, String label})>? models;
    var failed = l10n.voiceModelsFailed;
    try {
      models = await controller.models();
    } on SpeechException catch (error) {
      failed += '\n${readAloudFailureText(l10n, error.failure)}';
    } on Object {
      // Said below, with no cause to tell.
    }
    if (!mounted || read != _modelsRead) return;
    setState(() => _loadingModels = false);
    if (stale()) return;
    if (models == null) {
      showAppSnackBar(messenger, failed);
      return;
    }
    // The catalog is there now, if it was not before.
    if (_traitsFailed) unawaited(_readTraits(controller));
    final current =
        nvidiaHostedModel(controller.settings)?.id ??
        controller.settings.model ??
        speechDefaultModel[provider];
    final chosen = await showSearchablePicker<String>(
      context,
      title: l10n.readAloudModel,
      options: {
        for (final model in models) model.id: model.label,
        if (current != null && !models.any((m) => m.id == current))
          current: current,
      },
      selected: current,
    );
    if (chosen == null || !mounted || stale()) return;
    // The field says it too, as the other services' does.
    _model.text = chosen;
    final next = _pending(controller);
    if (next == null) return;
    // Each model of OpenRouter, and of NVIDIA, has its own voices.
    final voice = next.voice;
    final hosted = nvidiaHostedModel(next);
    final another = hosted != nvidiaHostedModel(controller.settings);
    await controller.update(
      next.copyWith(
        clearVoice:
            provider == SpeechProvider.openRouter ||
            another && voice != null && hosted?.owns(voice) == false,
      ),
    );
  }

  Future<void> _test(ReadAloudController controller) async {
    final l10n = context.v2L10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await _commit(controller);
    if (!mounted) return;
    final phrase = _phrase.text.trim().isEmpty
        ? l10n.readAloudTestPhraseDefault
        : _phrase.text.trim();
    final failure = await controller.read(ReadAloudController.testKey, phrase);
    if (failure != null) {
      showAppSnackBar(messenger, readAloudFailureText(l10n, failure));
    }
  }

  /// [field], whose text is applied once the focus leaves it.
  Widget _committed(ReadAloudController controller, Widget field) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused) unawaited(_commit(controller));
    },
    child: field,
  );

  /// Whether [address] would carry text and keys in the clear beyond the
  /// local network, which the services refuse.
  static bool _insecure(String? address) {
    if (address == null) return false;
    final uri = Uri.tryParse(address.trim());
    return uri != null && uri.hasScheme && !speechAddressSecure(uri);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ReadAloudController?>();
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    if (controller == null) {
      return Center(child: Text(l10n.readAloudFailUnavailable));
    }
    _sync(controller);
    final settings = controller.settings;
    final provider = settings.provider;
    final providers = controller.providers;
    Widget card(List<Widget> children) => Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
    final openRouter = provider == SpeechProvider.openRouter;
    final nvidia = nvidiaHostedModel(settings);
    final voiceLabel = settings.voice ?? l10n.readAloudVoiceDefault;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('read_aloud_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            card([
              SwitchListTile(
                key: const ValueKey('read_aloud_enabled'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.readAloudEnable),
                subtitle: Text(l10n.readAloudEnableDescription),
                value: settings.enabled,
                onChanged: (value) => unawaited(
                  controller.update(settings.copyWith(enabled: value)),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            card([
              Text(l10n.readAloudProvider, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              RadioGroup<SpeechProvider>(
                groupValue: provider,
                onChanged: (value) {
                  if (value == null) return;
                  unawaited(
                    controller.update(
                      settings.copyWith(
                        provider: value,
                        clearVoice: true,
                        clearModel: true,
                        clearBaseUrl: true,
                        clearInstructions: true,
                      ),
                    ),
                  );
                },
                child: Column(
                  children: [
                    for (final option in providers)
                      RadioListTile<SpeechProvider>(
                        key: ValueKey('read_aloud_provider_${option.name}'),
                        contentPadding: EdgeInsets.zero,
                        value: option,
                        title: Text(readAloudProviderName(l10n, option)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                [
                  readAloudNotice(l10n, provider),
                  if (openRouter) l10n.voiceOpenRouterFree,
                ].join('\n'),
                key: const ValueKey('read_aloud_privacy'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (provider == SpeechProvider.system)
                TextButton.icon(
                  key: const ValueKey('read_aloud_device_settings'),
                  onPressed: () => unawaited(controller.openNativeSettings()),
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(l10n.readAloudDeviceSettings),
                ),
            ]),
            const SizedBox(height: 12),
            card([
              if (!openRouter || (_traits?.voices ?? false))
                ListTile(
                  key: const ValueKey('read_aloud_voice'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.readAloudVoice),
                  subtitle: Text(voiceLabel),
                  trailing: _loadingVoices
                      ? const AppIndeterminateRing(size: 20)
                      : const Icon(Icons.chevron_right),
                  onTap: _loadingVoices
                      ? null
                      : () => unawaited(_pickVoice(controller)),
                ),
              if (_picksModel(settings))
                ListTile(
                  key: const ValueKey('read_aloud_models'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.readAloudModel),
                  subtitle: Text(
                    [
                      nvidia?.label ??
                          settings.model ??
                          speechDefaultModel[provider] ??
                          '',
                      if (_traitsFailed) l10n.voiceModelsFailed,
                    ].join('\n'),
                  ),
                  trailing: _loadingModels
                      ? const AppIndeterminateRing(size: 20)
                      : const Icon(Icons.chevron_right),
                  // Gemini lists them for a key.
                  onTap:
                      _loadingModels ||
                          !_keySaved && provider == SpeechProvider.gemini
                      ? null
                      : () => unawaited(_pickModel(controller)),
                ),
              if (provider.keyed && !provider.listsModels) ...[
                const SizedBox(height: 8),
                _committed(
                  controller,
                  TextField(
                    key: const ValueKey('read_aloud_base_url'),
                    controller: _baseUrl,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: l10n.readAloudBaseUrl,
                      // The service's own, used while the field is empty.
                      hintText: speechDefaultBase[provider],
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      errorText: _insecure(settings.baseUrl)
                          ? l10n.readAloudBaseUrlInsecure
                          : null,
                    ),
                    onSubmitted: (_) => unawaited(_commit(controller)),
                  ),
                ),
              ],
              if (provider.keyed && !_picksModel(settings)) ...[
                const SizedBox(height: 8),
                _committed(
                  controller,
                  TextField(
                    key: const ValueKey('read_aloud_model'),
                    controller: _model,
                    decoration: InputDecoration(labelText: l10n.readAloudModel),
                    onSubmitted: (_) => unawaited(_commit(controller)),
                  ),
                ),
              ],
              if (openRouter && (_traits?.instructions ?? false)) ...[
                const SizedBox(height: 8),
                _committed(
                  controller,
                  TextField(
                    key: const ValueKey('read_aloud_style'),
                    controller: _style,
                    decoration: InputDecoration(
                      labelText: l10n.readAloudStyle,
                      helperText: l10n.readAloudStyleHint,
                      helperMaxLines: 3,
                      suffixIcon: IconButton(
                        key: const ValueKey('read_aloud_style_pick'),
                        tooltip: l10n.readAloudStyle,
                        onPressed: () => unawaited(_pickStyle(controller)),
                        icon: const Icon(Icons.arrow_drop_down),
                      ),
                    ),
                    onSubmitted: (_) => unawaited(_commit(controller)),
                  ),
                ),
              ],
              if (provider.keyed) ...[
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('read_aloud_api_key'),
                  controller: _key,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: l10n.readAloudApiKey,
                    helperText: _keySaved ? l10n.readAloudApiKeySaved : null,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      key: const ValueKey('read_aloud_api_key_save'),
                      onPressed: () async {
                        final value = _key.text.trim();
                        if (value.isEmpty) return;
                        // For the service and address shown when tapped;
                        // if they change meanwhile, the key is not saved.
                        final intended = _intendedScope(controller);
                        if (intended == null) return;
                        await _commit(controller);
                        final now = controller.settings;
                        if (!mounted ||
                            speechKeyScope(now.provider, now.baseUrl) !=
                                intended) {
                          return;
                        }
                        await _writeKey(controller, intended, value);
                      },
                      child: Text(l10n.readAloudSave),
                    ),
                    if (_keySaved)
                      TextButton(
                        key: const ValueKey('read_aloud_api_key_clear'),
                        onPressed: () async {
                          final intended = _intendedScope(controller);
                          if (intended == null) return;
                          await _commit(controller);
                          final now = controller.settings;
                          if (!mounted ||
                              speechKeyScope(now.provider, now.baseUrl) !=
                                  intended) {
                            return;
                          }
                          await _writeKey(controller, intended, null);
                        },
                        child: Text(l10n.readAloudClear),
                      ),
                  ],
                ),
              ],
              if (provider != SpeechProvider.nim &&
                  provider != SpeechProvider.gemini &&
                  (!openRouter || _traits?.speed != null)) ...[
                const SizedBox(height: 8),
                Text(l10n.readAloudSpeed, style: theme.textTheme.titleSmall),
                Slider(
                  key: const ValueKey('read_aloud_speed'),
                  value: settings.rate,
                  divisions: 10,
                  label: readAloudSpeed(
                    provider,
                    settings.rate,
                    _traits?.speed,
                  ),
                  semanticFormatterCallback: (value) =>
                      readAloudSpeed(provider, value, _traits?.speed),
                  onChanged: (value) => unawaited(
                    controller.update(settings.copyWith(rate: value)),
                  ),
                ),
              ],
              // Only the device's engine takes a pitch (#554).
              if (provider == SpeechProvider.system) ...[
                const SizedBox(height: 8),
                Text(l10n.readAloudPitch, style: theme.textTheme.titleSmall),
                Slider(
                  key: const ValueKey('read_aloud_pitch'),
                  value: settings.pitch.clamp(0.5, 2.0),
                  min: 0.5,
                  max: 2.0,
                  divisions: 15,
                  label: '${settings.pitch.toStringAsFixed(1)}×',
                  onChanged: (value) => unawaited(
                    controller.update(settings.copyWith(pitch: value)),
                  ),
                ),
              ],
            ]),
            const SizedBox(height: 12),
            card([
              _committed(
                controller,
                TextField(
                  key: const ValueKey('read_aloud_test_phrase'),
                  controller: _phrase,
                  decoration: InputDecoration(
                    labelText: l10n.readAloudTestPhrase,
                    hintText: l10n.readAloudTestPhraseDefault,
                  ),
                  onSubmitted: (_) => unawaited(_commit(controller)),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                // While the test reads, the same button stops it.
                child: controller.active == ReadAloudController.testKey
                    ? FilledButton.icon(
                        key: const ValueKey('read_aloud_test_stop'),
                        onPressed: () => unawaited(controller.stop()),
                        icon: const Icon(Icons.stop),
                        label: Text(l10n.readAloudStop),
                      )
                    : FilledButton.icon(
                        key: const ValueKey('read_aloud_test'),
                        onPressed: () => unawaited(_test(controller)),
                        icon: const Icon(Icons.volume_up),
                        label: Text(l10n.readAloudTest),
                      ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
