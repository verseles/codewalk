import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'conversation_fonts.dart';

/// Loads the conversation's bundled fonts (#714), only the ones in use: their
/// files are plain assets, since the Web fetches every font of the manifest
/// before its first frame.
///
/// Until a font is ready, or when it cannot be read, the system's stands in.
class ConversationFontLoader extends ChangeNotifier {
  ConversationFontLoader({
    AssetBundle? bundle,
    this.register = _registerWithEngine,
  }) : _bundle = bundle ?? rootBundle;

  static const files = {
    robotoFlexFamily: ['assets/fonts/roboto_flex/RobotoFlex.ttf'],
    monaspaceNeonFamily: [
      'assets/fonts/monaspace_neon/MonaspaceNeonNF-Regular.otf',
    ],
  };

  final AssetBundle _bundle;

  /// Gives the engine the [faces] of a family; replaced in tests.
  final Future<void> Function(String family, List<ByteData> faces) register;

  final _ready = <String>{};
  final _loading = <String, Future<void>>{};
  bool _disposed = false;

  /// [chosen], or the system's while it is not ready.
  ConversationTextFont text(ConversationTextFont chosen) =>
      _ready.contains(chosen.bundled) ? chosen : ConversationTextFont.system;
  ConversationCodeFont code(ConversationCodeFont chosen) =>
      _ready.contains(chosen.bundled) ? chosen : ConversationCodeFont.system;

  /// Loads what these choices need and is not loaded yet; never fails. A font
  /// that could not be read is tried again at the next call.
  Future<void> use(ConversationTextFont text, ConversationCodeFont code) =>
      Future.wait([
        for (final family in [text.bundled, code.bundled])
          if (family != null && !_ready.contains(family))
            _loading[family] ??= _load(family),
      ]);

  Future<void> _load(String family) async {
    try {
      // Every face before any is registered, so a family is whole or absent.
      final faces = await Future.wait(files[family]!.map(_bundle.load));
      if (_disposed) return;
      await register(family, faces);
      if (_disposed) return;
      _ready.add(family);
      notifyListeners();
    } catch (_) {
      // The system's font stays.
    } finally {
      _loading.remove(family)?.ignore();
    }
  }

  static Future<void> _registerWithEngine(String family, List<ByteData> faces) {
    final loader = FontLoader(family);
    for (final face in faces) {
      loader.addFont(SynchronousFuture(face));
    }
    return loader.load();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
