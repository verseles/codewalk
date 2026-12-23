import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../platform/storage/metadata_store.dart';
import 'speech_dictation.dart';

/// What the mic writes in place of what it hears (#640).
typedef VoiceReplacement = ({String heard, String written});

/// A letter or digit of a script that puts spaces between words, as a
/// pattern; the others have no boundary to look for.
const voiceWordLetter =
    r'(?![\p{Script=Han}\p{scx=Hiragana}\p{scx=Katakana}'
    r'\p{Script=Thai}\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}])'
    r'[\p{L}\p{M}\p{N}]';

/// The user's own replacements for dictated text, kept on this device:
/// whole words or phrases, whatever their case, written exactly as typed.
final class VoiceDictionary extends ChangeNotifier {
  VoiceDictionary({V2MetadataStore? metadata}) : _metadata = metadata;

  static const key = 'cw2.settings.voiceDictionary';
  static const maxEntries = 500;

  /// In characters as the user sees them, of either side.
  static const maxLength = 120;

  final V2MetadataStore? _metadata;
  var _entries = const <VoiceReplacement>[];
  Future<void>? _loading;
  Future<void> _saving = Future.value();
  bool _unreadable = false;
  bool _disposed = false;
  RegExp? _pattern;
  var _ordered = const <VoiceReplacement>[];

  List<VoiceReplacement> get entries => _entries;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final raw = await _metadata?.read(key);
      if (raw == null) return;
      final entries = <VoiceReplacement>[];
      for (final entry in jsonDecode(raw as String) as List) {
        if (entry case {
          'heard': final String heard,
          'written': final String written,
        } when _key(heard).isNotEmpty) {
          entries.add((heard: heard, written: written));
        } else {
          // The rest still applies, but saving would drop this one.
          _unreadable = true;
        }
      }
      _set(entries);
    } on Object {
      // Never overwritten: that would lose what the user wrote.
      _unreadable = true;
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
    return _change((entries) {
      final at = entries.indexWhere((e) => _key(e.heard) == _key(from));
      if (at >= 0) {
        entries[at] = (heard: from, written: to);
      } else if (entries.length < maxEntries) {
        entries.add((heard: from, written: to));
      } else {
        return false;
      }
      return true;
    });
  }

  Future<bool> remove(String heard) => _change((entries) {
    entries.removeWhere((e) => _key(e.heard) == _key(heard));
    return true;
  });

  /// Changes run one after another, and count only once saved.
  Future<bool> _change(bool Function(List<VoiceReplacement> entries) change) {
    final result = _saving.then((_) async {
      await load();
      if (_unreadable || _disposed) return false;
      final next = [..._entries];
      if (!change(next)) return false;
      try {
        await _metadata?.write(
          key,
          jsonEncode([
            for (final (:heard, :written) in next)
              {'heard': heard, 'written': written},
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

  void _set(List<VoiceReplacement> entries) {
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

  static String _key(String heard) =>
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
