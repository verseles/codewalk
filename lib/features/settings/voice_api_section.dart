import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/api_stt.dart';
import '../../shared/voice/local_stt.dart';
import '../../shared/voice/read_aloud.dart' show speechAddressSecure;
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/searchable_picker.dart';

/// Settings > Voice input: the speech-to-text service the mic sends to, its
/// key and, for the user's own server, its address and model (#639).
class VoiceApiSection extends StatefulWidget {
  const VoiceApiSection({super.key, required this.controller});

  final LocalSttController controller;

  @override
  State<VoiceApiSection> createState() => _VoiceApiSectionState();
}

class _VoiceApiSectionState extends State<VoiceApiSection> {
  late final _address = TextEditingController(text: _settings.baseUrl);
  late final _model = TextEditingController(text: _settings.model);
  final _key = TextEditingController();
  var _loadingModels = false;
  // Which reading of the models counts: another service or key ends it.
  var _modelsRead = 0;

  LocalSttController get _controller => widget.controller;
  SttApiSettings get _settings => _controller.api;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.lookUpApiKey());
  }

  @override
  void dispose() {
    // What was typed holds, also when the page closes with the field focused.
    unawaited(_commit());
    _address.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  /// Applies the address and the model, as the user leaves them.
  Future<void> _commit() async {
    if (_settings.service != SttApiService.custom) return;
    String? value(TextEditingController field) {
      final text = field.text.trim();
      return text.isEmpty ? null : text;
    }

    await _controller.chooseApi(
      SttApiSettings(
        service: SttApiService.custom,
        baseUrl: value(_address),
        model: value(_model),
        models: _settings.models,
      ),
    );
  }

  /// The name shown for the model in use, or the service's own id for it.
  static String _modelName(SttApiSettings settings) =>
      nvidiaSttModels
          .where((m) => m.id == settings.modelId)
          .firstOrNull
          ?.label ??
      settings.modelId;

  Future<void> _pickModel() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    final service = _settings.service;
    final read = ++_modelsRead;
    setState(() => _loadingModels = true);
    List<SttApiModel>? models;
    try {
      models = await _controller.apiModels();
    } on Object {
      // Said below.
    }
    if (!mounted || read != _modelsRead) return;
    setState(() => _loadingModels = false);
    if (models == null) {
      showAppSnackBar(messenger, l10n.voiceModelsFailed);
      return;
    }
    final picked = _settings.modelId;
    final id = await showSearchablePicker<String>(
      context,
      title: l10n.readAloudModel,
      options: {
        for (final model in models) model.id: model.label,
        if (!models.any((m) => m.id == picked)) picked: picked,
      },
      selected: picked,
    );
    if (id == null || !mounted || service != _settings.service) return;
    await _controller.chooseApi(_settings.withModel(id));
  }

  void _dropModels() {
    _modelsRead++;
    if (_loadingModels) setState(() => _loadingModels = false);
  }

  Future<void> _saveKey(String? value) async {
    _dropModels();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.v2L10n.voiceApiKeyNotSaved;
    // For the address shown, also one still being typed.
    await _commit();
    if (await _controller.saveApiKey(value)) {
      if (mounted && value != null) _key.clear();
    } else {
      showAppSnackBar(messenger, failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final settings = _settings;
    final custom = settings.service == SttApiService.custom;
    final saved = _controller.apiKeySaved;
    final typed = Uri.tryParse(settings.baseUrl ?? '');
    final waiting = settings.uri == null
        ? l10n.voiceApiAddressFirst
        : settings.keyRequired && saved == false
        ? l10n.voiceApiKeyFirst
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<SttApiService>(
          key: const ValueKey('voice-api-service'),
          isExpanded: true,
          initialValue: settings.service,
          decoration: InputDecoration(labelText: l10n.voiceApiService),
          items: [
            for (final service in SttApiService.values)
              DropdownMenuItem(
                value: service,
                child: Text(
                  service.brand ?? l10n.voiceApiCustom,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (service) async {
            if (service == null) return;
            _dropModels();
            await _commit();
            _key.clear();
            await _controller.chooseApi(_settings.withService(service));
          },
        ),
        const SizedBox(height: 12),
        if (settings.service.choosesModel) ...[
          ListTile(
            key: const ValueKey('voice-api-models'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.readAloudModel),
            subtitle: Text(_modelName(settings)),
            trailing: _loadingModels
                ? const AppIndeterminateRing(size: 20)
                : const Icon(Symbols.chevron_right),
            // A service that lists its models does it for a key.
            onTap:
                _loadingModels || saved != true && settings.service.listsForKey
                ? null
                : () => unawaited(_pickModel()),
          ),
          const SizedBox(height: 4),
        ],
        if (custom) ...[
          _leaving(
            TextField(
              key: const ValueKey('voice-api-address'),
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l10n.readAloudBaseUrl,
                hintText: 'https://',
                errorText:
                    typed != null &&
                        typed.host.isNotEmpty &&
                        !speechAddressSecure(typed)
                    ? l10n.readAloudBaseUrlInsecure
                    : null,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => unawaited(_commit()),
            ),
          ),
          const SizedBox(height: 12),
          _leaving(
            TextField(
              key: const ValueKey('voice-api-model'),
              controller: _model,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l10n.readAloudModel,
                hintText: SttApiService.custom.model,
              ),
              onSubmitted: (_) => unawaited(_commit()),
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const ValueKey('voice-api-key'),
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: l10n.readAloudApiKey,
            helperText: saved == true ? l10n.readAloudApiKeySaved : null,
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonal(
              key: const ValueKey('voice-api-key-save'),
              onPressed: _key.text.trim().isEmpty
                  ? null
                  : () => unawaited(_saveKey(_key.text.trim())),
              child: Text(l10n.readAloudSave),
            ),
            if (saved == true)
              TextButton(
                key: const ValueKey('voice-api-key-clear'),
                onPressed: () => unawaited(_saveKey(null)),
                child: Text(l10n.readAloudClear),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (waiting != null)
          Text(waiting, key: const ValueKey('voice-api-waiting'))
        else if (_controller.selected == SttChoice.api && saved != null)
          Row(
            key: const ValueKey('voice-api-ready'),
            children: [
              Icon(Symbols.check_circle, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(l10n.voiceApiReady)),
            ],
          ),
        const SizedBox(height: 8),
        Text(
          [
            l10n.voiceApiPrivacy(
              settings.service.brand ??
                  settings.uri?.host ??
                  l10n.voiceApiCustom,
            ),
            if (settings.service == SttApiService.openRouter)
              l10n.voiceOpenRouterFree,
          ].join('\n'),
          key: const ValueKey('voice-api-privacy'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _leaving(Widget field) => Focus(
    skipTraversal: true,
    canRequestFocus: false,
    onFocusChange: (focused) {
      if (!focused) unawaited(_commit());
    },
    child: field,
  );
}
