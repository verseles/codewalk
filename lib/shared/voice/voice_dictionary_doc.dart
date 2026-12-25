import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'voice_dictionary.dart';

/// A word of the dictionary, with when it was last changed, in milliseconds
/// since the epoch; 0 for one from before changes were dated.
typedef DatedReplacement = ({String heard, String written, int at});

/// The dictionary as devices exchange it (#703): each word with the date of
/// its change, and the ones removed, so any two copies join into the same one
/// whatever the order.
final class VoiceDictionaryDoc {
  const VoiceDictionaryDoc({this.words = const {}, this.gone = const {}});

  /// Tells this document from any other kept under the same key. Throws a
  /// [FormatException] for one that is not whole: nothing is written over it.
  factory VoiceDictionaryDoc.fromJson(Object? json) {
    const wrong = FormatException('not a CodeWalk dictionary');
    if (json case {
      'type': _type,
      'words': final List<Object?> words,
      'gone': final Map<Object?, Object?> gone,
    }) {
      final dated = <String, DatedReplacement>{};
      for (final word in words) {
        if (word case {
          'heard': final String heard,
          'written': final String written,
          'at': final int at,
        } when VoiceDictionary.accepts(heard, written) && at >= 0) {
          dated[VoiceDictionary.keyOf(heard)] = (
            heard: heard,
            written: written,
            at: at,
          );
        } else {
          throw wrong;
        }
      }
      final removed = <String, int>{};
      for (final MapEntry(:key, :value) in gone.entries) {
        if (key is! String || value is! int) throw wrong;
        removed[key] = value;
      }
      return VoiceDictionaryDoc(words: dated, gone: removed);
    }
    throw wrong;
  }

  static const _type = 'codewalk.voice-dictionary.1';

  /// Removals kept, the latest ones: enough for a device that comes back late.
  static const maxGone = 1000;

  /// By [VoiceDictionary.keyOf].
  final Map<String, DatedReplacement> words;

  /// When each word was removed, by [markOf]: a word that is gone is not kept
  /// in plain sight.
  final Map<String, int> gone;

  /// What stands for the word [key] once it is removed.
  static String markOf(String key) =>
      sha256.convert(utf8.encode(key)).toString().substring(0, 32);

  bool get isEmpty => words.isEmpty && gone.isEmpty;

  Object toJson() => {
    'type': _type,
    'words': [
      for (final (:heard, :written, :at) in words.values)
        {'heard': heard, 'written': written, 'at': at},
    ],
    'gone': gone,
  };

  /// Both together: of each word, the latest change of either.
  VoiceDictionaryDoc merged(VoiceDictionaryDoc other) {
    final words = {...this.words};
    for (final MapEntry(:key, :value) in other.words.entries) {
      final mine = words[key];
      if (mine == null || _wins(value, mine)) words[key] = value;
    }
    final gone = {...this.gone};
    for (final MapEntry(:key, :value) in other.gone.entries) {
      if (value > (gone[key] ?? -1)) gone[key] = value;
    }
    // At the same moment the word stays.
    words.removeWhere((key, word) => (gone[markOf(key)] ?? -1) > word.at);
    words.keys.map(markOf).forEach(gone.remove);
    return VoiceDictionaryDoc(words: words, gone: latest(gone));
  }

  static Map<String, int> latest(Map<String, int> gone) {
    if (gone.length <= maxGone) return gone;
    final order = gone.entries.toList()
      ..sort((a, b) {
        final at = b.value.compareTo(a.value);
        return at != 0 ? at : a.key.compareTo(b.key);
      });
    return Map.fromEntries(order.take(maxGone));
  }

  static bool _wins(DatedReplacement a, DatedReplacement b) {
    if (a.at != b.at) return a.at > b.at;
    // Every device picks the same one.
    final written = a.written.compareTo(b.written);
    return written != 0 ? written > 0 : a.heard.compareTo(b.heard) > 0;
  }

  bool sameAs(VoiceDictionaryDoc other) =>
      words.length == other.words.length &&
      gone.length == other.gone.length &&
      words.entries.every((e) => other.words[e.key] == e.value) &&
      gone.entries.every((e) => other.gone[e.key] == e.value);
}
