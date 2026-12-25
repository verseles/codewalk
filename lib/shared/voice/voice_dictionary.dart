import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../platform/storage/metadata_store.dart';
import 'speech_dictation.dart';
import 'voice_dictionary_doc.dart';

/// What the mic writes in place of what it hears (#640).
typedef VoiceReplacement = ({String heard, String written});

/// A letter or digit of a script that puts spaces between words, as a
/// pattern; the others have no boundary to look for.
const voiceWordLetter =
    r'(?![\p{Script=Han}\p{scx=Hiragana}\p{scx=Katakana}'
    r'\p{Script=Thai}\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}])'
    r'[\p{L}\p{M}\p{N}]';

/// The user's own replacements for dictated text, kept on this device, and in
/// step with the user's others where they ask for it (#703): whole words or
/// phrases, whatever their case, written exactly as typed.
final class VoiceDictionary extends ChangeNotifier {
  VoiceDictionary({V2MetadataStore? metadata, DateTime Function()? now})
    : _metadata = metadata,
      _now = now ?? DateTime.now;

  static const key = 'cw2.settings.voiceDictionary';

  /// When each removed entry was, apart from [key], which older versions read.
  static const goneKey = 'cw2.settings.voiceDictionaryGone';
  static const maxEntries = 500;

  /// In characters as the user sees them, of either side.
  static const maxLength = 120;

  final V2MetadataStore? _metadata;
  final DateTime Function() _now;
  var _doc = const VoiceDictionaryDoc();
  var _entries = const <VoiceReplacement>[];
  Future<void>? _loading;
  Future<void> _saving = Future.value();
  bool _unreadable = false;
  bool _disposed = false;
  RegExp? _pattern;
  var _ordered = const <VoiceReplacement>[];

  List<VoiceReplacement> get entries => _entries;

  /// The same with the dates of its changes, to join with another copy.
  VoiceDictionaryDoc get document => _doc;

  static bool accepts(String heard, String written) =>
      keyOf(heard).isNotEmpty &&
      written.trim().isNotEmpty &&
      heard.characters.length <= maxLength &&
      written.characters.length <= maxLength;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _metadata?.read(key);
      if (raw == null) return;
      final words = <String, DatedReplacement>{};
      for (final entry in jsonDecode(raw as String) as List) {
        if (entry case {
          'heard': final String heard,
          'written': final String written,
        } when keyOf(heard).isNotEmpty) {
          final at = entry['at'];
          words[keyOf(heard)] = (
            heard: heard,
            written: written,
            at: at is int ? at : 0,
          );
        } else {
          // The rest still applies, but saving would drop this one.
          _unreadable = true;
        }
      }
      _set(VoiceDictionaryDoc(words: words, gone: await _readGone(words)));
    } on Object {
      // Never overwritten: that would lose what the user wrote.
      _unreadable = true;
    }
  }

  /// Only devices kept in step use it: unread, a removed word may come back.
  Future<Map<String, int>> _readGone(Map<String, Object?> words) async {
    try {
      final raw = await _metadata?.read(goneKey);
      if (raw == null) return const {};
      final here = words.keys.map(VoiceDictionaryDoc.markOf).toSet();
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(raw as String) as Map<String, Object?>).entries)
          if (value is int && !here.contains(key)) key: value,
      };
    } on Object {
      return const {};
    }
  }

  /// Writes [written] wherever [heard] is heard, in place of an earlier
  /// entry for it; false when it was not kept.
  Future<bool> add(String heard, String written) async {
    final from = heard.trim().replaceAll(_spaces, ' ');
    final to = written.trim();
    if (from.isEmpty ||
        to.isEmpty ||
        from.characters.length > maxLength ||
        to.characters.length > maxLength) {
      return false;
    }
    return _change((doc) {
      final key = keyOf(from);
      if (!doc.words.containsKey(key) && doc.words.length >= maxEntries) {
        return null;
      }
      return VoiceDictionaryDoc(
        words: {
          ...doc.words,
          key: (heard: from, written: to, at: _after(doc, key)),
        },
        gone: {...doc.gone}..remove(VoiceDictionaryDoc.markOf(key)),
      );
    });
  }

  Future<bool> remove(String heard) => _change((doc) {
    final key = keyOf(heard);
    if (!doc.words.containsKey(key)) return doc;
    return VoiceDictionaryDoc(
      words: {...doc.words}..remove(key),
      gone: VoiceDictionaryDoc.latest({
        ...doc.gone,
        VoiceDictionaryDoc.markOf(key): _after(doc, key),
      }),
    );
  });

  /// Joins [other] in; false when it was not kept, as when both together
  /// have too many words.
  Future<bool> merge(VoiceDictionaryDoc other) => _change((doc) {
    final next = doc.merged(other);
    return next.words.length > maxEntries ? null : next;
  });

  /// Now, or just after the change of [key] being replaced when a clock,
  /// here or on another device, runs ahead: what the user does last counts.
  int _after(VoiceDictionaryDoc doc, String key) {
    final last = max(
      doc.words[key]?.at ?? 0,
      doc.gone[VoiceDictionaryDoc.markOf(key)] ?? 0,
    );
    return max(_now().millisecondsSinceEpoch, last + 1);
  }

  /// Changes run one after another, and count only once saved.
  Future<bool> _change(
    VoiceDictionaryDoc? Function(VoiceDictionaryDoc doc) change,
  ) {
    final result = _saving.then((_) async {
      await load();
      if (_unreadable || _disposed) return false;
      final next = change(_doc);
      if (next == null) return false;
      if (next.sameAs(_doc)) return true;
      try {
        // First, so a removal is never saved without its date; one undone
        // now stays in it, as it says nothing of a word that is there.
        await _metadata?.write(
          goneKey,
          jsonEncode({..._doc.gone, ...next.gone}),
        );
        await _metadata?.write(
          key,
          jsonEncode([
            for (final (:heard, :written, :at) in next.words.values)
              {'heard': heard, 'written': written, 'at': at},
          ]),
        );
      } on Object {
        return false;
      }
      _set(next);
      return true;
    });
    _saving = result.then((_) {});
    return result;
  }

  void _set(VoiceDictionaryDoc doc) {
    _doc = doc;
    final entries = [
      for (final (:heard, :written, at: _) in doc.words.values)
        (heard: heard, written: written),
    ];
    _entries = List.unmodifiable(entries);
    // The longest first, so a phrase wins over a word in it; one pass, so
    // what was written is never replaced again.
    _ordered = [...entries]
      ..sort((a, b) => b.heard.length.compareTo(a.heard.length));
    _pattern = entries.isEmpty
        ? null
        : RegExp(_runs(_ordered), caseSensitive: false, unicode: true);
    if (!_disposed) notifyListeners();
  }

  /// [text] with every entry in it replaced.
  String apply(String text) {
    final pattern = _pattern;
    if (pattern == null) return text;
    return text.replaceAllMapped(pattern, (match) {
      for (final (i, entry) in _ordered.indexed) {
        if (match[i + 1] != null) return entry.written;
      }
      return match[0]!;
    });
  }

  static final _spaces = RegExp(r'\s+');
  static final _wordStart = RegExp('^$voiceWordLetter', unicode: true);
  static final _wordEnd = RegExp('$voiceWordLetter\$', unicode: true);

  /// The same for every way of writing the same words.
  static String keyOf(String heard) =>
      heard.trim().replaceAll(_spaces, ' ').toLowerCase();

  /// The pattern of [entries], each in a group of its own that says whose
  /// match it is; neighbours with the same boundaries share one check, which
  /// keeps a long list fast.
  static String _runs(List<VoiceReplacement> entries) {
    final runs = <(bool, bool, List<String>)>[];
    for (final (:heard, written: _) in entries) {
      final start = _wordStart.hasMatch(heard);
      final end = _wordEnd.hasMatch(heard);
      if (runs.isEmpty || (runs.last.$1, runs.last.$2) != (start, end)) {
        runs.add((start, end, []));
      }
      runs.last.$3.add('(${_phrase(heard)})');
    }
    return [
      for (final (start, end, phrases) in runs)
        '${start ? '(?<!$voiceWordLetter)' : ''}'
            '(?:${phrases.join('|')})'
            '${end ? '(?!$voiceWordLetter)' : ''}',
    ].join('|');
  }

  /// [heard] with any space between its words, and Turkish's two letters i
  /// in either case, which case folding does not pair.
  static String _phrase(String heard) => heard
      .split(' ')
      .map(RegExp.escape)
      .join(r'\s+')
      .replaceAllMapped(
        RegExp('[iİıI]'),
        (letter) => switch (letter[0]) {
          'i' || 'İ' => '[iİ]',
          _ => '[ıI]',
        },
      );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Any recognizer, with the user's dictionary applied to what it hears, live
/// words included (#640).
final class DictionarySpeechDictation implements SpeechDictation {
  DictionarySpeechDictation(this.inner, this.dictionary);

  final SpeechDictation inner;
  final VoiceDictionary dictionary;

  @override
  bool get supported => inner.supported;

  @override
  Future<bool> start({
    required void Function(String words, bool done) onWords,
    required void Function(double level) onLevel,
    required void Function(SpeechDictationEnd end) onEnd,
  }) => inner.start(
    onWords: (words, done) => onWords(dictionary.apply(words), done),
    onLevel: onLevel,
    onEnd: onEnd,
  );

  @override
  Future<void> stop() => inner.stop();

  @override
  Future<void> cancel() => inner.cancel();
}
