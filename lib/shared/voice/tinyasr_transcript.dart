/// The words of one tinyasr take (#640), from the events its header
/// describes: final words add up, and the newest partial follows them.
final class TinyAsrTranscript {
  final _final = <(String, bool)>[];
  List<(String, bool)> _partial = const [];

  /// The last pause's verdict: whether the speaker had more to say.
  bool _open = false;

  /// Takes [events]; true when the text may have changed.
  bool add(List<Object?> events) {
    var changed = false;
    for (final event in events) {
      if (event is! Map) continue;
      switch (event['type']) {
        case 'commit':
          _final.addAll(_words(event['words']));
          _partial = const [];
          changed = true;
        case 'replace':
          _final
            ..clear()
            ..addAll(_words(event['words']));
          _partial = const [];
          changed = true;
        case 'partial':
          _partial = [..._words(event['open']), ..._words(event['tail'])];
          changed = true;
        case 'eou':
          _open = (event['p'] as num? ?? 1) <= 0.5;
      }
    }
    return changed;
  }

  /// The text so far.
  String get text => _join([..._final, ..._partial]);

  /// The text once the take finished with [events]. A last sentence cut off
  /// mid-thought gets "..." from the engine; the user wrote no such thing.
  String finish(List<Object?> events) {
    _open = false;
    _partial = const [];
    add(events);
    final words = text;
    return _open && words.endsWith('...')
        ? words.substring(0, words.length - 3).trimRight()
        : words;
  }

  static List<(String, bool)> _words(Object? words) => [
    if (words is List)
      for (final word in words)
        if (word is Map)
          if (word['text'] case final String text) (text, word['join'] == true),
  ];

  /// Spaces between words, but none before one that joins the last.
  static String _join(List<(String, bool)> words) {
    final out = StringBuffer();
    for (final (word, join) in words) {
      if (out.isNotEmpty && !join) out.write(' ');
      out.write(word);
    }
    return out.toString().trim();
  }
}
