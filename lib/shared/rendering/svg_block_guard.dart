/// Whether a ```svg block in a message may be drawn (#619), and its size.
///
/// The drawing happens in the app, from the text alone: nothing is fetched,
/// and the parser drops scripts, `foreignObject` and filters by itself. What
/// it would still do badly is refused here, so the block shows as code:
/// - an unfinished block, which a streaming answer would redraw half done
///   (it must end in `</svg>`);
/// - a block over 32,000 characters or 1,500 elements;
/// - a root without a finite size: a `viewBox` of four numbers with a
///   positive width and height, or numeric `width` and `height` (no `%`),
///   which the parser would otherwise take as infinite;
/// - `<image>` and `<pattern>`, which decode or allocate pictures of any size
///   on the UI thread;
/// - `<style>`, whose CSS the parser ignores, drawing everything black, and
///   inline `style` attributes, where CSS could hide a refused property;
/// - character references (`&#…;`) and declarations (`<!DOCTYPE`,
///   `<!ENTITY`), which could spell a refused name the checks above miss;
/// - a drawing more than 20 times as tall as it is wide, or the reverse, or
///   sized beyond what a screen shows.
///
/// Dashed lines are drawn, with their number bounded, and a drawing its
/// copies make too large fails to draw (`svg_dashes.dart`).
library;

/// The size of the drawing a ```svg block holds, or null when it shows as
/// code.
({double width, double height})? svgBlockSize(String code) {
  final source = code.trim();
  if (source.runes.length > 32000) return null;
  if (!source.endsWith('</svg>')) return null;
  final elements = '<'.allMatches(source).length;
  if (elements > 1500) return null;
  // Each `<use>` copies what it points at: uses times elements is a rough
  // estimate of the drawing's real size, enough to turn away blocks built
  // to multiply their work, not an exact bound.
  if ('<use'.allMatches(source).length * elements > 20000) return null;
  final lower = source.toLowerCase();
  for (final refused in _refused) {
    if (lower.contains(refused)) return null;
  }
  if (_styleAttribute.hasMatch(source)) return null;
  final attributes = _rootAttributes(source);
  if (attributes == null) return null;
  ({double width, double height})? sized(double width, double height) {
    if (width < 1e-3 || height < 1e-3 || width > 1e6 || height > 1e6) {
      return null;
    }
    if (width / height > 20 || height / width > 20) return null;
    return (width: width, height: height);
  }

  final box = _attribute(attributes, 'viewBox');
  if (box != null) {
    final numbers = box
        .trim()
        .split(RegExp(r'[\s,]+'))
        .map(double.tryParse)
        .toList();
    if (numbers.length != 4 || numbers.any((n) => n == null || !n.isFinite)) {
      return null;
    }
    final width = numbers[2]!;
    final height = numbers[3]!;
    return sized(width, height);
  }
  final width = _length(_attribute(attributes, 'width'));
  final height = _length(_attribute(attributes, 'height'));
  if (width == null || height == null) return null;
  return sized(width, height);
}

const _refused = [
  '&#',
  '<!doctype',
  '<!entity',
  '<image',
  '<pattern',
  '<style',
  // Some writers spell the namespace prefix out.
  ':image',
  ':pattern',
  ':style',
];

/// An inline `style` attribute, with any prefix (`svg:style=`). U+0085 is the
/// one space the XML parser takes and `\s` does not.
final _styleAttribute = RegExp(
  r'[\s\x85:]style[\s\x85]*=',
  caseSensitive: false,
);

/// The root element's attributes, after an XML declaration and comments:
/// nothing else may come first. Read by hand, one pass, so malformed input
/// cannot make it backtrack.
String? _rootAttributes(String source) {
  int skip(int i) {
    while (i < source.length && ' \t\r\n'.contains(source[i])) {
      i++;
    }
    return i;
  }

  var i = 0;
  if (source.startsWith('<?xml', i)) {
    final end = source.indexOf('?>', i);
    if (end < 0 || source.substring(i, end).contains('>')) return null;
    i = skip(end + 2);
  }
  while (source.startsWith('<!--', i)) {
    final end = source.indexOf('-->', i + 4);
    if (end < 0) return null;
    i = skip(end + 3);
  }
  if (!source.startsWith('<svg', i)) return null;
  final start = i + 4;
  final close = source.indexOf('>', start);
  if (close < 0) return null;
  // `<svg` itself, not `<svgfoo`.
  if (start < close && !' \t\r\n/'.contains(source[start])) return null;
  return source.substring(start, close);
}

String? _attribute(String attributes, String name) {
  final match = RegExp(
    '(?:^|\\s)$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
  ).firstMatch(attributes);
  return match == null ? null : (match.group(1) ?? match.group(2));
}

/// A positive finite length in user units or pixels; a percentage or any
/// other unit gives no size.
double? _length(String? value) {
  // One unambiguous form, so a long run of digits cannot backtrack.
  final match = RegExp(
    r'^\s*(\d+(?:\.\d+)?|\.\d+)(?:\s*px)?\s*$',
  ).firstMatch(value ?? '');
  final number = double.tryParse(match?.group(1) ?? '');
  if (number == null || !number.isFinite || number <= 0) return null;
  return number;
}
