import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../platform/storage/metadata_store.dart';
import '../../platform/voice/speech_factory.dart';
import '../../platform/voice/stt_model_store.dart';
import 'api_stt.dart';
import 'memory_speech_keys.dart';
import 'read_aloud.dart' show SpeechKeyStore;
import 'stt_model_catalog.dart';
import 'tinyasr_catalog.dart';

/// Where the local speech models live and how they get there (#625).
abstract interface class SttModelStore {
  /// Whether this build can run [model] here at all.
  bool supports(SttModel model);

  Future<bool> installed(SttModel model);

  /// Downloads, verifies and unpacks [model]; throws when it cannot.
  Future<void> install(
    SttModel model, {
    void Function(int received, int total)? onProgress,
  });

  void cancel();
  Future<void> remove(SttModel model);

  /// The folder [model] is in once installed.
  String directory(SttModel model);

  /// The recorder the platform offers for the mic, or null when none is
  /// installed; only Linux depends on one, elsewhere the app records by
  /// itself.
  Future<String?> recorder();

  /// Whether the device has the memory [model] needs.
  Future<bool> fits(SttModel model);
}

/// Where a local model can run: every platform CodeWalk ships but the Web
/// (ADR-069, #637).
bool get localSttPlatform =>
    !kIsWeb &&
    (localSttOptional ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

/// Where the platform's own recognizer can be chosen too; Linux and Windows
/// have none CodeWalk uses.
bool get localSttOptional =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// What the mic dictates with (#640, ADR-070); [api] is a speech-to-text
/// service (#639, ADR-071).
enum SttChoice { system, tinyasr, parakeet, api }

enum LocalSttState { unknown, missing, downloading, installed, failed }

/// The mic's recognizer and the local models, for the whole app: a download
/// goes on when its page closes, and one runs at a time (#625, #640).
final class LocalSttController extends ChangeNotifier {
  LocalSttController(
    this.store, {
    V2MetadataStore? metadata,
    SpeechKeyStore? keys,
    SttModelLister? listModels,
    List<Locale> Function()? deviceLocales,
  }) : _metadata = metadata,
       _keys = keys ?? MemorySpeechKeys(),
       _listModels = listModels,
       _deviceLocales =
           deviceLocales ?? (() => PlatformDispatcher.instance.locales);

  static LocalSttController? _instance;

  /// The app's controller, or null where no local model is used.
  static LocalSttController? get instance {
    if (!localSttPlatform) return null;
    final store = createSttModelStore();
    if (store == null) return null;
    return _instance ??= LocalSttController(
      store,
      keys: createSpeechKeyStore(),
      listModels: createSttModelLister(),
    )..refresh();
  }

  static const settingsKey = 'cw2.settings.voiceInput';

  final SttModelStore store;
  V2MetadataStore? _metadata;
  final SpeechKeyStore _keys;
  final SttModelLister? _listModels;
  final List<Locale> Function() _deviceLocales;
  Future<void>? _loading;

  /// What the user chose; null until they do.
  SttChoice? _chosen;

  /// A choice is kept that could not be read.
  bool _unreadable = false;
  String? _language;

  /// The service the mic sends to when [SttChoice.api] is chosen.
  SttApiSettings get api => _api ?? const SttApiSettings();
  SttApiSettings? _api;

  /// Whether a key is saved for [api]; null until it was looked up.
  bool? apiKeySaved;

  final _installed = <String>{};
  final _tooBig = <String>{};
  bool _known = false;
  SttModel? _downloading;
  String? _failed;

  /// From 0 to 1 while downloading.
  double progress = 0;
  String? recorder;

  /// Counts downloads and removals, so a look from before one is taken again.
  int _changes = 0;
  bool _cancelled = false;
  final _releasers = <Future<bool> Function()>[];

  /// True while a model is being removed: no dictation starts meanwhile.
  bool removing = false;

  /// Completes once what is chosen and installed is known.
  Future<void> get ready => _known ? Future.value() : refresh();

  /// Reads the choice kept in [metadata], and keeps it there from now on.
  void attach(V2MetadataStore metadata) {
    if (identical(_metadata, metadata)) return;
    _metadata = metadata;
    _loading = null;
    _known = false;
    _changes++;
    refresh();
  }

  /// The choices this device has, in their order.
  List<SttChoice> get choices => [
    if (localSttOptional) SttChoice.system,
    if (store.supports(tinyasrModels.first)) SttChoice.tinyasr,
    SttChoice.parakeet,
    SttChoice.api,
  ];

  /// What the mic uses. Until the user chooses: a Parakeet they already
  /// downloaded, else tinyasr if it knows the device's language, else the
  /// system's recognizer.
  /// A choice this build cannot run, or that cannot be read, never turns
  /// into the system's recognizer.
  SttChoice get choice {
    if (_chosen case final chosen?) return chosen;
    if (_installed.contains(parakeetTdtV3.id)) return SttChoice.parakeet;
    if (choices.contains(SttChoice.tinyasr) && _deviceLanguage != null) {
      return SttChoice.tinyasr;
    }
    return choices.firstWhere(
      (choice) => !_unreadable || choice != SttChoice.system,
    );
  }

  /// The choice to show: none while the kept one cannot be read, so that
  /// the user makes it again.
  SttChoice? get selected => _unreadable && _chosen == null ? null : choice;

  /// Whether the mic can dictate with [model] now.
  bool get usable {
    final model = this.model;
    return model != null &&
        !removing &&
        choices.contains(selected) &&
        stateOf(model) == LocalSttState.installed;
  }

  /// Whether any model of [choice] is here to remove.
  bool installedAny(SttChoice choice) =>
      _modelsOf(choice).any((model) => _installed.contains(model.id));

  static List<SttModel> _modelsOf(SttChoice choice) => switch (choice) {
    SttChoice.system || SttChoice.api => const [],
    SttChoice.tinyasr => tinyasrModels,
    SttChoice.parakeet => [parakeetTdtV3],
  };

  /// The language tinyasr listens for, by its own code.
  String get language => _language ?? _deviceLanguage ?? 'en';

  /// The first of the device's languages tinyasr knows, or null.
  String? get _deviceLanguage {
    for (final locale in _deviceLocales()) {
      final code = tinyasrLanguageFor(locale.toLanguageTag());
      if (code != null) return code;
    }
    return null;
  }

  /// Starts the download the mic waits for, when it is the small model's: a
  /// tap on the mic asks for it. False when the user has to set it up.
  bool prepare() {
    if (selected != SttChoice.tinyasr ||
        !choices.contains(SttChoice.tinyasr) ||
        recorder == null ||
        // Which language would it be? The page asks.
        (_language ?? _deviceLanguage) == null ||
        downloading ||
        removing) {
      return false;
    }
    unawaited(download(SttChoice.tinyasr));
    return true;
  }

  /// [choice]'s model; null for one that has none here.
  SttModel? modelOf(SttChoice choice) => switch (choice) {
    SttChoice.system || SttChoice.api => null,
    SttChoice.tinyasr => tinyasrModelFor(language),
    SttChoice.parakeet => parakeetTdtV3,
  };

  /// The model the mic uses; null when it uses none here.
  SttModel? get model => modelOf(choice);

  LocalSttState stateOf(SttModel model) => _downloading?.id == model.id
      ? LocalSttState.downloading
      : _installed.contains(model.id)
      ? LocalSttState.installed
      : !_known
      ? LocalSttState.unknown
      : _failed == model.id
      ? LocalSttState.failed
      : LocalSttState.missing;

  /// Whether what is installed was looked up.
  bool get known => _known;

  /// Whether a download runs, of any model.
  bool get downloading => _downloading != null;

  /// False on a device without the memory for [model]: no download then.
  bool fits(SttModel model) => !_tooBig.contains(model.id);

  /// Runs [release] before a model is removed: whatever holds it loaded
  /// lets it go first, answering false when it could not.
  void addReleaser(Future<bool> Function() release) => _releasers.add(release);

  /// Completes once the stored choice is known.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _metadata?.read(settingsKey);
      if (raw == null) {
        _unreadable = false;
        return;
      }
      final stored = jsonDecode(raw as String) as Map;
      final engine = stored['engine'];
      final kept = SttChoice.values.asNameMap()[engine];
      _unreadable = engine != null && kept == null;
      if (_unreadable) _loading = null;
      // A choice made while it was read is the newer one.
      _chosen ??= kept;
      final language = stored['language'];
      if (language is String && tinyasrModelFor(language) != null) {
        _language ??= language;
      }
      if (stored['api'] case final api?) _api ??= SttApiSettings.parse(api);
    } on Object {
      // Read again at the next look.
      _unreadable = true;
      _loading = null;
    }
  }

  Future<void> _save() async {
    // A language alone never takes the place of a choice nobody could read.
    if (selected == null) return;
    try {
      await _metadata?.write(
        settingsKey,
        jsonEncode({
          'engine': ?_chosen?.name,
          'language': ?_language,
          'api': ?_api?.toJson(),
        }),
      );
    } on Object {
      // The choice holds until the app quits.
    }
  }

  Future<void> choose(SttChoice next) async {
    await load();
    _chosen = next;
    notifyListeners();
    await _save();
  }

  Future<void> chooseLanguage(String next) async {
    await load();
    if (tinyasrModelFor(next) == null) return;
    _language = next;
    notifyListeners();
    await _save();
  }

  Future<void> chooseApi(SttApiSettings next) async {
    await load();
    if (next == api) return;
    _api = next;
    apiKeySaved = null;
    notifyListeners();
    await _save();
    await lookUpApiKey();
  }

  /// The models of the service shown, to pick one from; throws when the
  /// service does not tell them.
  Future<List<SttApiModel>> apiModels() async => switch (api.service) {
    SttApiService.nvidia => [
      for (final (:id, :label, function: _, language: _) in nvidiaSttModels)
        (id: id, label: label),
    ],
    _ => await _listModels?.call(api, await readApiKeyStrict()) ?? const [],
  };

  /// The key saved for [api]'s service at its address, or null when none is
  /// saved; rethrows storage failures so requests never drop auth silently.
  Future<String?> readApiKeyStrict() async {
    final scope = api.keyScope;
    if (scope == null) return null;
    final key = await _keys.read(scope);
    return key == null || key.isEmpty ? null : key;
  }

  /// The key saved for [api]'s service at its address, or null; a storage
  /// that cannot be read counts as none.
  Future<String?> readApiKey() async {
    try {
      return await readApiKeyStrict();
    } on Object {
      return null;
    }
  }

  /// Saves [key] for the service shown, or forgets it when null; false when
  /// the storage refuses.
  Future<bool> saveApiKey(String? key) async {
    final scope = api.keyScope;
    if (scope == null) return false;
    try {
      await _keys.write(scope, key);
    } on Object {
      return false;
    }
    await lookUpApiKey();
    return true;
  }

  Future<void> lookUpApiKey() async {
    final settings = api;
    final saved = await readApiKey() != null;
    if (settings != api) return;
    apiKeySaved = saved;
    notifyListeners();
  }

  Future<void> refresh() async {
    final changes = _changes;
    await load();
    final installed = <String>{};
    final tooBig = <String>{};
    for (final model in [parakeetTdtV3, ...tinyasrModels]) {
      try {
        if (await store.installed(model)) installed.add(model.id);
        if (!await store.fits(model)) tooBig.add(model.id);
      } on Object {
        // No support folder, or no way to look: the model counts as missing.
      }
    }
    String? found;
    try {
      found = await store.recorder();
    } on Object {
      // Counts as none.
    }
    if (changes != _changes) return refresh();
    recorder = found;
    _installed
      ..clear()
      ..addAll(installed);
    _tooBig
      ..clear()
      ..addAll(tooBig);
    _known = true;
    notifyListeners();
  }

  /// Downloads [wanted]'s model; once it is in, the mic uses it, unless the
  /// user chose another meanwhile.
  Future<void> download(SttChoice wanted) async {
    final model = modelOf(wanted);
    if (model == null || downloading || removing) return;
    final before = _chosen;
    _downloading = model;
    _cancelled = false;
    _failed = null;
    progress = 0;
    // Kept from here on: the device's language may change meanwhile.
    if (wanted == SttChoice.tinyasr) _language ??= language;
    notifyListeners();
    var installed = false;
    try {
      await store.install(
        model,
        onProgress: (received, total) {
          final next = total == 0 ? 0.0 : received / total;
          // A hundred steps at most, not one per chunk.
          if ((next * 100).floor() != (progress * 100).floor()) {
            progress = next;
            notifyListeners();
          }
        },
      );
      installed = true;
    } on Object {
      try {
        installed = await store.installed(model);
      } on Object {
        // Counts as not installed.
      }
      // A cancel is not a failure: the download resumes next time.
      if (!installed && !_cancelled) _failed = model.id;
    }
    _downloading = null;
    if (installed) {
      _installed.add(model.id);
      // A choice made while it downloaded is the newer one.
      if (_chosen == before) _chosen = wanted;
    }
    _changes++;
    _known = true;
    notifyListeners();
    if (installed) await _save();
  }

  void cancel() {
    _cancelled = true;
    store.cancel();
  }

  /// Removes [choice]'s model; for tinyasr, every language's.
  Future<void> remove(SttChoice choice) async {
    if (downloading || removing) return;
    removing = true;
    notifyListeners();
    try {
      var released = true;
      for (final release in _releasers) {
        released = await release() && released;
      }
      // A model still held stays installed; Remove can be tried again.
      if (released) {
        for (final model in _modelsOf(choice)) {
          await store.remove(model);
        }
      }
    } on Object {
      // What could not be deleted is found by the look below.
    }
    _changes++;
    await refresh();
    // Only now: a dictation that starts meanwhile would still find it.
    removing = false;
    notifyListeners();
  }
}
