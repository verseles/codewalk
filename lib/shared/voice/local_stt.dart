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
  /// installed; on Windows the app records by itself.
  Future<String?> recorder();
}

/// Where the platform has no recognizer of its own and the model is used
/// instead: Linux and Windows (ADR-069).
bool get localSttPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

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

  LocalSttState state = LocalSttState.unknown;

  /// From 0 to 1 while downloading.
  double progress = 0;
  String? recorder;

  Future<void> refresh() async {
    bool installed;
    try {
      installed = await store.installed(model);
      recorder = await store.recorder();
    } on Object {
      // No support folder, or no way to look: the model counts as missing.
      installed = false;
    }
    if (state == LocalSttState.downloading) return;
    state = installed ? LocalSttState.installed : LocalSttState.missing;
    notifyListeners();
  }

  Future<void> download() async {
    if (state == LocalSttState.downloading) return;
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
      state = (await store.installed(model))
          ? LocalSttState.installed
          : LocalSttState.failed;
    }
    notifyListeners();
  }

  void cancel() => store.cancel();

  Future<void> remove() async {
    await store.remove(model);
    state = LocalSttState.missing;
    notifyListeners();
  }
}
