import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../platform/storage/metadata_store.dart';
import '../../platform/storage/storage_support.dart';
import 'voice_dictionary.dart';

/// The words that send a dictated message when they end it (#669), kept on
/// this device and used by every dictation in a composer. Empty until the
/// user picks one.
final class VoiceSendWords extends ChangeNotifier {
  VoiceSendWords({V2MetadataStore? metadata}) : _metadata = metadata;

  static const key = 'cw2.settings.voiceSendWords';
  static const maxEntries = 10;

  /// In characters as the user sees them.
  static const maxLength = 40;

  /// In letters, over the whole phrase: a word as short as "OK" would send
  /// messages nobody asked to send.
  static const minLetters = 4;

  /// How long nothing new is heard after a send word before the mic stops.
  static const pause = Duration(seconds: 1);

  final V2MetadataStore? _metadata;
  var _entries = const <String>[];
  Future<void>? _loading;
  final _queue = KeySerialExecutor();
  bool _disposed = false;
  RegExp? _pattern;

  List<String> get entries => _entries;
  bool get full => _entries.length >= maxEntries;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      _set((await _read()).entries);
    } on Object {
      // None apply; nor is the record written over, see [_change].
    }
  }

  /// What is stored; not [whole] with something in it that is no word: the
  /// rest still applies, but saving would drop it.
  Future<({List<String> entries, bool whole})> _read() async {
    final metadata = _metadata;
    if (metadata == null) return (entries: [..._entries], whole: true);
    final raw = await metadata.read(key);
    final stored = raw == null ? const [] : jsonDecode(raw as String) as List;
    // One too short for today's rule sends nothing, but stays listed to be
    // removed.
    final entries = stored.whereType<String>().toList();
    return (entries: entries, whole: entries.length == stored.length);
  }

  static final _letters = RegExp(r'\p{L}', unicode: true);

  /// Whether [word] has the letters a send word needs.
  static bool longEnough(String word) =>
      _letters.allMatches(word).length >= minLetters;

  /// Adds [word]; true when it is kept, also when it already was. False for
  /// one that is too short or too long, past the limit, or not saved.
  Future<bool> add(String word) async {
    final next = word.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (!longEnough(next) || next.characters.length > maxLength) return false;
    return _change((entries) {
      if (entries.any((entry) => same(entry, next))) return true;
      if (entries.length >= maxEntries) return false;
      entries.add(next);
      return true;
    });
  }

  Future<bool> remove(String word) => _change((entries) {
    entries.removeWhere((entry) => same(entry, word));
    return true;
  });

  bool contains(String word) => _entries.any((entry) => same(entry, word));

  /// Whether two words are heard as one: case, accents and punctuation aside.
  static bool same(String a, String b) => spokenKey(a) == spokenKey(b);

  /// The words of [text] alone, folded.
  static String spokenKey(String text) => _words(_fold(text).text).join(' ');

  /// Changes run one after another, in other tabs too, each on what is stored
  /// by then (#788), and count only once saved.
  Future<bool> _change(bool Function(List<String> entries) change) =>
      _queue.exclusive(key, () async {
        await load();
        if (_disposed) return false;
        try {
          final (:entries, :whole) = await _read();
          final next = [...entries];
          var shown = entries;
          try {
            // Never overwritten: that would lose what the user chose.
            if (!whole || !change(next)) return false;
            await _metadata?.write(key, jsonEncode(next));
            shown = next;
            return true;
          } finally {
            if (!listEquals(shown, _entries)) _set(shown);
          }
        } on Object {
          return false;
        }
      });

  void _set(List<String> entries) {
    _entries = List.unmodifiable(entries);
    final usable = entries.where(longEnough);
    _pattern = usable.isEmpty
        ? null
        : RegExp(
            '(?:${usable.map(_phrase).join('|')})$_between*\$',
            unicode: true,
          );
    if (!_disposed) notifyListeners();
  }

  /// What stands between words, whatever punctuation the recognizer writes.
  static const _between = r'[^\p{L}\p{M}\p{N}]';
  static final _separator = RegExp('$_between+', unicode: true);
  static final _startsWord = RegExp('^$voiceWordLetter', unicode: true);

  static Iterable<String> _words(String folded) =>
      folded.split(_separator).where((word) => word.isNotEmpty);

  /// [entry] as whole words, however the recognizer spaces them; a script without spaces between words has no
  /// boundary to look for.
  static String _phrase(String entry) {
    final words = _words(_fold(entry).text).toList();
    return '${_startsWord.hasMatch(words.first) ? '(?<!$voiceWordLetter)' : ''}'
        '${words.map(RegExp.escape).join('$_between*')}';
  }

  /// [spoken] without the send word that ends it and what joined the two, or
  /// null when it ends with none.
  String? strip(String spoken) {
    final pattern = _pattern;
    if (pattern == null) return null;
    final (:text, :at) = _fold(spoken);
    // The leftmost match is the longest phrase.
    final match = pattern.firstMatch(text);
    return match == null
        ? null
        : spoken.substring(0, at[match.start]).replaceFirst(_joint, '');
  }

  static final _joint = RegExp(r'[\s,;:،؛、，；：¡¿\-–—]+$');

  /// [text] in lower case and without the marks recognizers write or leave
  /// out (Latin accents, the Russian ё, the hamza of an Arabic alef), with where each of its
  /// UTF-16 units comes from in [text].
  static ({String text, List<int> at}) _fold(String text) {
    final folded = StringBuffer();
    final at = <int>[];
    var offset = 0;
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      for (final lower in char.toLowerCase().runes) {
        // A combining accent, as İ leaves in lower case.
        if (lower >= 0x300 && lower <= 0x36F) continue;
        final plain = _plain[lower] ?? String.fromCharCode(lower);
        folded.write(plain);
        for (var i = 0; i < plain.length; i++) {
          at.add(offset);
        }
      }
      offset += char.length;
    }
    return (text: folded.toString(), at: at);
  }

  static final _plain = <int, String>{
    for (final MapEntry(key: plain, value: accented) in const {
      'a': 'àáâãäåāăą',
      'ae': 'æ',
      'c': 'çćĉċč',
      'd': 'ďđð',
      'e': 'èéêëēĕėęě',
      'g': 'ĝğġģ',
      'h': 'ĥħ',
      'i': 'ìíîïĩīĭįı',
      'j': 'ĵ',
      'k': 'ķ',
      'l': 'ĺļľŀł',
      'n': 'ñńņň',
      'o': 'òóôõöøōŏő',
      'oe': 'œ',
      'r': 'ŕŗř',
      's': 'śŝşšș',
      'ss': 'ß',
      't': 'ţťŧț',
      'u': 'ùúûüũūŭůűų',
      'w': 'ŵ',
      'y': 'ýÿŷ',
      'z': 'źżž',
      'е': 'ё',
      'ا': 'أإآ',
    }.entries)
      for (final rune in accented.runes) rune: plain,
  };

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
