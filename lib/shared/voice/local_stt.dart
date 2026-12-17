import 'package:flutter/foundation.dart';

import '../../platform/voice/stt_model_store.dart';
import 'stt_model_catalog.dart';

/// Where the local speech model lives and how it gets there (#625).
abstract interface class SttModelStore {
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

/// Where the model can run: every platform CodeWalk ships but the Web
/// (ADR-069, #637).
bool get localSttPlatform =>
    !kIsWeb &&
    (localSttOptional ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

/// Where the platform's own recognizer serves until the model is
/// downloaded; Linux and Windows have none CodeWalk uses.
bool get localSttOptional =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.macOS);

enum LocalSttState { unknown, missing, downloading, installed, failed }

/// The local model's state for the whole app: a download goes on when its
/// page closes, and one runs at a time (#625).
final class LocalSttController extends ChangeNotifier {
  LocalSttController(this.store, {SttModel? model})
    : model = model ?? parakeetTdtV3;

  static LocalSttController? _instance;

  /// The app's controller, or null where the model is not used.
  static LocalSttController? get instance {
    if (!localSttPlatform) return null;
    final store = createSttModelStore();
    if (store == null) return null;
    return _instance ??= LocalSttController(store)..refresh();
  }

  final SttModelStore store;
  final SttModel model;

  /// The language a dictation is in, for a model that asks for one.
  String? get language => null;

  LocalSttState state = LocalSttState.unknown;

  /// From 0 to 1 while downloading.
  double progress = 0;
  String? recorder;

  /// False on a device without the memory for the model: no download then.
  bool fits = true;

  /// Counts refreshes and installs, so only the newest one sets the state.
  int _turn = 0;
  bool _cancelled = false;
  final _releasers = <Future<bool> Function()>[];

  /// True while the model is being removed: no dictation starts meanwhile.
  bool removing = false;

  /// Runs [release] before the model is removed: whatever holds it loaded
  /// lets it go first, answering false when it could not.
  void addReleaser(Future<bool> Function() release) => _releasers.add(release);

  Future<void> refresh() async {
    final turn = ++_turn;
    bool installed;
    try {
      installed = await store.installed(model);
      recorder = await store.recorder();
      fits = await store.fits(model);
    } on Object {
      // No support folder, or no way to look: the model counts as missing.
      installed = false;
    }
    if (turn != _turn || state == LocalSttState.downloading) return;
    state = installed ? LocalSttState.installed : LocalSttState.missing;
    notifyListeners();
  }

  Future<void> download() async {
    if (state == LocalSttState.downloading) return;
    ++_turn;
    _cancelled = false;
    state = LocalSttState.downloading;
    progress = 0;
    notifyListeners();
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
      state = LocalSttState.installed;
    } on Object {
      var installed = false;
      try {
        installed = await store.installed(model);
      } on Object {
        // Counts as not installed.
      }
      // A cancel is not a failure: the download resumes next time.
      state = installed
          ? LocalSttState.installed
          : _cancelled
          ? LocalSttState.missing
          : LocalSttState.failed;
    }
    ++_turn;
    notifyListeners();
  }

  void cancel() {
    _cancelled = true;
    store.cancel();
  }

  Future<void> remove() async {
    if (state == LocalSttState.downloading || removing) return;
    ++_turn;
    removing = true;
    try {
      var released = true;
      for (final release in _releasers) {
        released = await release() && released;
      }
      // A model still held stays installed; Remove can be tried again.
      if (released) await store.remove(model);
    } on Object {
      // What could not be deleted is found by the refresh below.
    } finally {
      removing = false;
    }
    await refresh();
  }
}
