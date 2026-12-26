import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/svg_block_guard.dart';
import 'package:codewalk/shared/rendering/svg_dashes.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_graphics_compiler/vector_graphics_compiler.dart' as vg;

String _svg(String body, {String viewBox = '0 0 100 100'}) =>
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="$viewBox">$body</svg>';

String _line(String attributes) =>
    _svg('<path d="M0 50H100" stroke="black" stroke-width="4" $attributes/>');

/// What the app draws of [source]: the commands of its stroked paths.
List<vg.PathCommand> _strokes(String source) {
  expect(svgBlockSize(source), isNotNull, reason: source);
  final drawing = vg.parseWithoutOptimizers(safeSvg(source));
  return [
    for (final command in drawing.commands)
      if (command.type == vg.DrawCommandType.path &&
          drawing.paints[command.paintId!].stroke != null)
        ...drawing.paths[command.objectId!].commands,
  ];
}

/// The dashes of a horizontal line, as `from-to`; a dash made of two pieces
/// that touch counts once.
List<String> _dashes(String source) {
  final dashes = <({double from, double to})>[];
  var x = 0.0;
  for (final command in _strokes(source)) {
    if (command is vg.MoveToCommand) x = command.x;
    if (command is vg.LineToCommand) {
      // Leave out what stands for an empty dash.
      if (command.x - x > 0.1) {
        final joined = dashes.isNotEmpty && x - dashes.last.to < 0.1;
        final from = joined ? dashes.removeLast().from : x;
        dashes.add((from: from, to: command.x));
      }
      x = command.x;
    }
  }
  return [for (final d in dashes) '${d.from.round()}-${d.to.round()}'];
}

/// How much the parser made of a drawing: its commands and, each time one is
/// drawn, the path, text, font name and gradient colors with it.
int _written(vg.VectorInstructions drawing) {
  var written = 0;
  for (final command in drawing.commands) {
    written++;
    if (command.paintId case final id?) {
      final paint = drawing.paints[id];
      written += paint.fill?.shader?.colors?.length ?? 0;
      written += paint.stroke?.shader?.colors?.length ?? 0;
    }
    final id = command.objectId;
    switch (command.type) {
      case vg.DrawCommandType.path || vg.DrawCommandType.clip:
        written += drawing.paths[id!].commands.length;
      case vg.DrawCommandType.text:
        final text = drawing.text[id!];
        written += text.text.length + (text.fontFamily?.length ?? 0);
      case vg.DrawCommandType.image:
        written += drawing.images[drawing.drawImages[id!].id].data.length;
      case _:
    }
  }
  return written;
}

/// One black pixel.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNg'
    'AAAAAgABSK+kcQAAAABJRU5ErkJggg==';

/// Small drawings of everything the parser copies, repeats or inherits, where
/// each part mostly refers to earlier ones, so that few are endless. Each
/// drawing has only some of the features, so that one the weight misses is not
/// hidden behind the others.
class _RandomSvg {
  _RandomSvg(int seed) : _random = math.Random(seed);

  final math.Random _random;
  final _parts = <String, List<String>>{};
  var _ids = 0;

  final _features = <String, bool>{};

  bool _chance(int percent) => _random.nextInt(100) < percent;
  bool _has(String feature, int percent) =>
      (_features[feature] ??= _random.nextBool()) && _chance(percent);
  T _pick<T>(List<T> from) => from[_random.nextInt(from.length)];
  String _many(int most, String Function() one) =>
      [for (var i = _random.nextInt(most + 1); i > 0; i--) one()].join();

  /// An earlier part of a [kind], or now and then any id.
  String _ref(String kind) => _has('any', 1)
      ? '#i${_random.nextInt(_ids + 1)}'
      : '#${_pick(_parts[kind] ?? ['none'])}';

  String draw() {
    // The root cannot refer to what is in it.
    final root = _pick(['', 'opacity="0.5"', 'font-family="${'f' * 300}"']);
    final body = [
      for (var i = 0; i < 9; i++) _part(),
      _many(6, () => _element(2)),
    ].join();
    return _svg(body).replaceFirst('<svg', '<svg $root');
  }

  /// A part that later ones refer to.
  String _part() {
    final id = 'i${_ids++}';
    final (kind, part) = _has('clip', 30)
        ? (
            'clip',
            _box(
              'clipPath',
              id,
              _many(8, () => _chance(80) ? _shape() : _use()),
            ),
          )
        : _has('mask', 20)
        ? ('mask', _box('mask', id, _many(3, () => _element(1))))
        : _has('pattern', 20)
        ? ('pattern', _box('pattern', id, _element(1), 'width="9" height="9"'))
        : _has('gradient', 20)
        ? ('gradient', _gradient(id))
        : (
            'drawn',
            _box(_pick(['g', 'a', 'symbol']), id, _many(4, () => _element(1))),
          );
    (_parts[kind] ??= []).add(id);
    return part;
  }

  String _gradient(String id) {
    final tag = _pick(['linearGradient', 'radialGradient']);
    // One without colors takes those of another.
    final from = _parts['gradient'];
    return from != null && _chance(50)
        ? '<$tag id="$id" href="#${_pick(from)}"/>'
        : '<$tag id="$id">'
              '${'<stop stop-color="red"/>' * (1 + _random.nextInt(200))}'
              '</$tag>';
  }

  String _box(String tag, String id, String body, [String look = '']) =>
      _has('empty', 10)
      ? '<$tag id="$id" $look/>'
      : '<$tag id="$id" $look>$body</$tag>';

  String _paint() => _pick([
    'red',
    'none',
    'url(${_ref('gradient')})',
    'url(${_ref('gradient')})',
    'url(${_ref('pattern')})',
  ]);

  String _look() => [
    if (_chance(25)) 'fill="${_paint()}"',
    if (_chance(35)) 'stroke="${_paint()}"',
    if (_has('layer', 20)) 'opacity="0.5"',
    if (_has('dashes', 20)) 'stroke-dasharray="none"',
    if (_has('font', 10)) 'font-family="${'f' * 300}"',
    if (_chance(5)) 'transform="scale(2) rotate(9)"',
    if (_has('hidden', 5)) 'display="none"',
    if (_has('clip', 20)) 'clip-path="url(${_ref('clip')})"',
    if (_has('mask', 7)) 'mask="url(${_ref('mask')})"',
    if (_has('mask', 7)) 'style="mask:url(${_ref('mask')})"',
  ].join(' ');

  String _shape() {
    final look = '${_look()} ${_has('rule', 50) ? 'clip-rule="evenodd"' : ''}';
    // A few outweigh all the rest, so that missing a copy of one shows.
    if (_chance(8)) return '<path d="M0 0${'z' * 3000}" $look/>';
    return switch (_random.nextInt(6)) {
      0 => '<rect width="9" height="9" rx="2" $look/>',
      1 => '<circle r="9" $look/>',
      2 => '<polygon points="0 0 9 9 0 9" $look/>',
      3 => '<path d="M0 0${'a1 1 0 111 1' * 9}" $look/>',
      4 => '<path d="M0 0${'zh1' * 9}t1 1 2 2" $look/>',
      _ => '<path d="M0 0h9" $look/>',
    };
  }

  String _use() => '<use href="${_ref('drawn')}" ${_look()}/>';

  String _element(int depth) => switch (_random.nextInt(depth > 0 ? 10 : 6)) {
    0 => _shape(),
    1 || 2 || 3 => _use(),
    4 => '<text ${_look()}>a<!-- -->b <tspan>c</tspan> d</text>',
    5 => '<image width="1" height="1" href="data:image/png;base64,$_png"/>',
    _ => '<g ${_look()}>${_many(4, () => _element(depth - 1))}</g>',
  };
}

void main() {
  test('usual patterns are drawn dashed', () {
    const tens = ['0-10', '20-30', '40-50', '60-70', '80-90'];
    for (final value in ['10', '10 10', '10,10', ' 10 , 10 ', '1e1', '10px']) {
      expect(
        _dashes(_line('stroke-dasharray="$value"')).take(5),
        tens,
        reason: value,
      );
    }
    expect(_dashes(_line('stroke-dasharray="10%"')).take(5), tens);
    expect(_dashes(_line("stroke-dasharray='40 20 10'")), [
      '0-40',
      '60-70',
      // An odd list repeats with dashes and gaps swapped.
    ]);
    expect(_strokes(_line('stroke-dasharray="4 2"')).length, greaterThan(30));
    expect(_strokes(_line('stroke-dasharray="5,5"')).length, 21);
    // A solid line stays as it was.
    expect(_dashes(_line('stroke-dasharray="none"')), ['0-100']);
    expect(_dashes(_line('')), ['0-100']);
  });

  test('empty dashes with round caps make dots', () {
    final strokes = _strokes(
      _line('stroke-linecap="round" stroke-dasharray="0 8"'),
    );
    expect(strokes.whereType<vg.LineToCommand>(), hasLength(13));
  });

  test('dashes come from groups, circles, curves and copies', () {
    for (final body in [
      '<g stroke="red" stroke-dasharray="4 2"><line x2="90" y2="9"/></g>',
      '<circle cx="50" cy="50" r="40" stroke="red" stroke-dasharray="4 2"/>',
      '<path d="M0 0C40 90 60 90 99 0" stroke="red" stroke-dasharray="4 2"/>',
      '<path d="M9 50A40 40 0 0 1 90 50" stroke="red" stroke-dasharray="4 2"/>',
      '<rect width="50" height="50" stroke="red" stroke-dasharray="4 2"/>',
      '<defs><path id="a" d="M0 0H90"/></defs>'
          '<use href="#a" stroke="red" stroke-dasharray="4 2"/>',
    ]) {
      expect(
        _strokes(_svg(body)).whereType<vg.MoveToCommand>().length,
        greaterThan(10),
        reason: body,
      );
    }
  });

  test('the offset shifts the pattern', () {
    String shifted(String offset) =>
        _line('stroke-dasharray="30 20" stroke-dashoffset="$offset"');
    expect(_dashes(shifted('0')), ['0-30', '50-80']);
    expect(_dashes(shifted('10')), ['0-20', '40-70', '90-100']);
    expect(_dashes(shifted('30')), ['20-50', '70-100']);
    expect(_dashes(shifted('40')), ['10-40', '60-90']);
    expect(_dashes(shifted('-20')), ['20-50', '70-100']);
    expect(_dashes(shifted('bad')), ['0-30', '50-80']);
    // Given apart from the pattern, on the element or around it.
    expect(
      _dashes(
        _svg(
          '<g stroke="red" stroke-dasharray="30 20">'
          '<path d="M0 0H100" stroke-dashoffset="10"/></g>',
        ),
      ),
      ['0-20', '40-70', '90-100'],
    );
    expect(
      _dashes(
        _svg(
          '<g stroke="red" stroke-dashoffset="10"><g/><g></g>'
          '<path d="M0 0H100" stroke-dasharray="30 20"/></g>',
        ),
      ),
      ['0-20', '40-70', '90-100'],
    );
  });

  test('values without a sound pattern draw a solid line', () {
    for (final value in [
      '0', '0 0', '-1', '5 -5', 'NaN', 'Infinity', '1e999', 'x', '', '5 5;', //
      List.filled(500, '1').join(' '),
    ]) {
      expect(_dashes(_line('stroke-dasharray="$value"')), [
        '0-100',
      ], reason: value);
    }
  });

  test('hostile dashes draw within a bound', () {
    final many = StringBuffer();
    for (var i = 0; i < 1400; i++) {
      many.write('<path d="M0 0H1e5"/>');
    }
    final nested = StringBuffer(
      '<defs><path id="a0" d="M0 0C9e4 9e5 9e5 9e4 0 9"/>',
    );
    for (var i = 1; i < 9; i++) {
      nested.write(
        '<g id="a$i"><use href="#a${i - 1}"/><use href="#a${i - 1}"/></g>',
      );
    }
    nested.write('</defs><use href="#a8" stroke="red" ');
    final curves = 'M0 0${'C9e4 9e5 9e5 9e4 0 9' * 1400}';
    for (final value in [
      '1e-9', '1e-300', '0 1e-9', '1e-9 0', '0.001', '5 1e-300', '1e300', //
    ]) {
      final dash = 'stroke-dasharray="$value"';
      for (final source in [
        _line(dash),
        _line('$dash stroke-dashoffset="1e-7"'),
        _line('$dash transform="scale(9000)"'),
        _svg('<path d="M0 0H1e6V1e6Z" stroke="red" $dash/>'),
        _svg('<path d="M1e6 1e6h1e-9h1e-9" stroke="red" $dash/>'),
        _svg('<path d="M999999 9c1e-9 0 1e-9 1e-9 0 0" stroke="red" $dash/>'),
        _svg('<circle r="9e5" stroke="red" $dash/>'),
        _svg('<path d="M0 0H1e30" stroke="red" $dash/>'),
        _svg('<circle r="1e25" stroke="red" $dash/>'),
        _svg('<path d="$curves" stroke="red" $dash/>'),
        _svg('<g stroke="red" $dash>$many</g>'),
        _svg('$nested$dash/>'),
        _svg('<path d="M0 0H1" stroke="red" $dash/>', viewBox: '0 0 1 1'),
        // A prefix, and a repeated attribute.
        _svg('<path d="M0 0H99" stroke="red" x:$dash/>'),
        _svg('<path d="M0 0H99" stroke="red" stroke-dasharray="5" $dash/>'),
      ]) {
        final clock = Stopwatch()..start();
        final strokes = _strokes(source);
        final what =
            '$value: ${source.substring(0, source.length.clamp(0, 160))}';
        expect(strokes, isNotEmpty, reason: what);
        expect(strokes.length, lessThan(maxSvgDashes + 6000), reason: what);
        // Far above what it takes, far below never ending.
        expect(
          clock.elapsed,
          lessThan(const Duration(seconds: 15)),
          reason: what,
        );
      }
    }
  });

  test('a long malformed value is refused at once, inherited or not', () {
    final clock = Stopwatch()..start();
    for (final value in [
      '${'9' * 15000}x',
      '5${' ' * 15000}x',
      '5${',' * 15000}x',
    ]) {
      for (final (first, second) in [
        ('stroke-dasharray', 'stroke-dashoffset'),
        ('stroke-dashoffset', 'stroke-dasharray'),
      ]) {
        final children = '<path d="M0 0H9" $second="1"/>' * 300;
        expect(
          _strokes(_svg('<g stroke="red" $first="$value">$children</g>')),
          isNotEmpty,
        );
      }
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a style is refused after any space, and its dashes are bounded', () {
    // Every space the XML parser takes between attributes.
    for (final space in [
      0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x20, 0x85, 0xa0, 0x1680, //
      for (var i = 0x2000; i <= 0x200a; i++) i,
      0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff,
    ]) {
      final s = String.fromCharCode(space);
      for (final style in ['${s}style=', ' style$s=']) {
        final source = _svg(
          '<path d="M0 0H100" fill="none" stroke="red"$style"stroke-dasharray:1e-300"/>',
        );
        expect(svgBlockSize(source), isNull, reason: '$space');
        // An icon has no such guard. U+1680 may also end a name, which then
        // is no style: the line stays solid.
        final drawing = vg.parseWithoutOptimizers(safeSvg(source));
        expect(
          drawing.paths.single.commands.length,
          lessThanOrEqualTo(maxSvgDashes + 1),
          reason: '$space',
        );
      }
    }
  });

  test('copies that make a drawing too large are refused, dashed or not', () {
    String copies(String path, int levels, String attributes) {
      final nested = StringBuffer('<defs><path id="a0" d="$path"/>');
      for (var i = 1; i <= levels; i++) {
        nested.write(
          '<g id="a$i"><use href="#a${i - 1}"/><use href="#a${i - 1}"/></g>',
        );
      }
      return _svg('$nested</defs><use href="#a$levels" $attributes/>');
    }

    final dense = 'M0 0${'h1' * 14000}';
    for (final attributes in [
      'stroke="red"',
      'stroke="red" stroke-dasharray="5"',
    ]) {
      final source = copies(dense, 8, attributes);
      expect(svgBlockSize(source), isNotNull);
      expect(() => safeSvg(source), throwsFormatException);
      // An icon used 256 times is an ordinary drawing.
      expect(_strokes(copies('M0 0H9V9Z', 8, attributes)), isNotEmpty);
    }
    for (final hostile in [
      // Clips and masks copy too, given in a style or not.
      '<clipPath id="c"><path d="$dense"/></clipPath>'
          '${'<path d="M0 0H9" clip-path="url(#c)"/>' * 40}',
      '<mask id="c"><path d="$dense"/></mask>'
          '${'<path d="M0 0H9" style="mask:url(#c)"/>' * 40}',
      // A copy of itself, and an element without an id, which the parser
      // finds as `null`.
      '<g id="a"><use href="#a"/></g>',
      '<path d="$dense"/>${'<use href="#null"/>' * 40}',
    ]) {
      expect(() => safeSvg(_svg(hostile)), throwsFormatException);
    }
    // A color is no reference.
    expect(
      safeSvg(_svg('<g id="fff"><path fill="#fff" d="M0 0H9"/></g>')),
      contains('#fff'),
    );
    // Badly nested, the parser would make other copies than were weighed.
    const copy = '<path id="a" d="M0 0H9"/><use href="#a"/>';
    for (final body in ['<g>$copy</x></g>', '<g>$copy']) {
      expect(() => safeSvg(_svg(body)), throwsFormatException);
    }
  });

  test('a drawing without dashes is left as it is', () {
    for (final body in [
      '<g style="fill:red"><path d="M0 0H9"/></g>',
      // Tags out of order, which the parser forgives, with nothing to copy.
      '<g><path fill="red" d="M0 0H9"></x>',
      // Links copy nothing.
      '<g id="top"><a href="#top"><path d="M0 0H9"/></a></g>',
      '<g id="top"><a href="#top">${'<path d="M0 0H9"/>' * 500}</a></g>',
    ]) {
      final source = _svg(body);
      expect(safeSvg(source), same(source));
      expect(vg.parseWithoutOptimizers(source).commands, isNotEmpty);
    }
  });

  test('dashes that are none are no dashes', () {
    for (final dashes in [
      'stroke-dasharray="none"',
      'stroke-dasharray="0"',
      'style="stroke-dasharray:none;stroke-dashoffset:0"',
      'stroke-dashoffset="5"',
    ]) {
      // Badly nested too, which only a drawing with dashes may not be.
      final source = _svg('<g><path d="M0 0H9" stroke="red" $dashes></x>');
      expect(safeSvg(source), same(source), reason: dashes);
      expect(vg.parseWithoutOptimizers(source).commands, isNotEmpty);
    }
    // One the parser would expand without end is not let through.
    final source = _line('stroke-dasharray="1e-300 -1"');
    expect(_dashes(source), ['0-100']);
  });

  test('a drawing with nothing to bound is not even read', () {
    // Reading this one would throw.
    final source = _svg('<path d="M0 0H9" stroke=/>');
    expect(safeSvg(source), same(source));
    expect(() => safeSvg('$source&'), throwsException);
  });

  test('every text that makes a drawing be read is needed', () {
    final long = 'h1' * 14000;
    final needed = {
      'stroke-dasharray': '<path d="M0 0H9" stroke-dasharray="1e-9"/>',
      'href': '<path id="a" d="M0 0$long"/>${'<use href="#a"/>' * 40}',
      'url(':
          '<clipPath id="a"><path d="M0 0$long"/></clipPath>'
          '${'<path d="M0 0H9" clip-path="url(#a)"/>' * 40}',
      'font-family': '<g font-family="$long">${'<text>a</text>' * 100}</g>',
      '&':
          '<mask id="a"><path d="M0 0$long"/></mask>'
          '${'<path d="M0 0H9" mask="url&#40;#a)"/>' * 40}',
    };
    expect(needed.keys, unorderedEquals(svgMultipliers));
    for (final MapEntry(key: text, value: body) in needed.entries) {
      final source = _svg(body);
      expect(svgMultipliers.where(source.contains), [text]);
      if (text == 'stroke-dasharray') {
        expect(safeSvg(source), isNot(source));
      } else {
        expect(() => safeSvg(source), throwsFormatException, reason: text);
      }
    }
  });

  test('nested clips of many paths are refused', () {
    const clip =
        '<path d="M0 0H9" clip-rule="evenodd"/><path id="n" d="M0 0H9"/>';
    String nested(String clip, int levels) => _svg(
      '<clipPath id="c">$clip</clipPath>'
      '${'<g clip-path="url(#c)">' * levels}<path d="M0 0H9" stroke="red"/>'
      '${'</g>' * levels}',
    );
    for (final hostile in [
      clip * 25,
      // The paths of a clip may be copies.
      '<use href="#g"/>',
    ]) {
      final source = nested(
        hostile,
        5,
      ).replaceFirst('<clip', '<defs><g id="g">${clip * 25}</g></defs><clip');
      expect(svgBlockSize(source), isNotNull);
      expect(() => safeSvg(source), throwsFormatException);
    }
    // Shapes that share a rule make one path, however many they are.
    for (final rule in ['', 'clip-rule="evenodd"']) {
      final source = nested('<path $rule d="M0 0H9"/>' * 100, 5);
      expect(_strokes(source), hasLength(2));
    }
  });

  test('an empty part does not take in what follows it', () {
    // The parser leaves a self-closed one open: each `<use>` would copy the
    // path after it.
    for (final tag in ['symbol', 'mask']) {
      final source = _svg(
        '${'<use href="#a"/>' * 20}<$tag id="a"/>'
        '<path d="M0 0${'h1' * 500}" stroke="red"/>',
      );
      expect(_strokes(source), hasLength(501), reason: tag);
    }
  });

  test('what each thing drawn inherits is weighed', () {
    final stops = '<stop stop-color="red"/>' * 600;
    final font = 'x' * 15000;
    for (final hostile in [
      '<linearGradient id="a">$stops</linearGradient>'
          '<g fill="url(#a)">${'<path d="M0 0H9"/>' * 600}</g>',
      '<g font-family="$font">${'<text>a</text>' * 100}</g>',
      // A long text and an image are written again in each copy.
      '<symbol id="a"><text>$font</text></symbol>${'<use href="#a"/>' * 50}',
      '<symbol id="a"><g data-x="$font"/></symbol>${'<use href="#a"/>' * 50}',
    ]) {
      expect(() => safeSvg(_svg(hostile)), throwsFormatException);
    }
    // An ordinary drawing with a gradient on every shape.
    expect(
      safeSvg(
        _svg(
          '<linearGradient id="a">${'<stop stop-color="red"/>' * 5}'
          '</linearGradient><g fill="url(#a)">${'<path d="M0 0H9"/>' * 600}</g>',
        ),
      ),
      isNotEmpty,
    );
  });

  test('no drawing gets more than its weight', () {
    var compiled = 0;
    var multiplied = 0;
    var closest = 0.0;
    for (var seed = 0; seed < 4000; seed++) {
      final source = _RandomSvg(seed).draw();
      final vg.VectorInstructions drawing;
      try {
        drawing = vg.parseWithoutOptimizers(safeSvg(source));
      } on FormatException {
        continue;
      } on StateError {
        // Over the parser's own limit of references, or a hidden root.
        continue;
      }
      final written = _written(drawing);
      compiled++;
      if (written > source.length) multiplied++;
      closest = math.max(closest, written / svgWeight(source));
      expect(
        svgWeight(source),
        greaterThanOrEqualTo(written),
        reason: 'seed $seed: $source',
      );
    }
    // The drawings must be worth comparing.
    printOnFailure(
      '$compiled compiled, $multiplied multiplied, closest $closest',
    );
    expect(compiled, greaterThan(2000));
    expect(multiplied, greaterThan(200));
  });

  test('the cap holds with the partial dash of every line', () {
    for (final lines in [1, 3, 7, 1000]) {
      final commands = _strokes(
        _svg(
          '<g stroke="red" stroke-dasharray="1e-9">'
          '${'<path d="M0 0H99"/>' * lines}</g>',
        ),
      );
      // Each line also has its own first move.
      expect(
        commands.length - lines,
        inInclusiveRange(maxSvgDashes * 0.9, maxSvgDashes),
        reason: '$lines',
      );
    }
  });

  test('an offset that needs a <use> to meet its pattern draws solid', () {
    for (final body in [
      '<defs><path id="a" d="M0 0H100" stroke-dasharray="30 20"/></defs>'
          '<use href="#a" stroke="red" stroke-dashoffset="10"/>',
      '<defs><path id="a" d="M0 0H100" stroke-dashoffset="10"/></defs>'
          '<use href="#a" stroke="red" stroke-dasharray="30 20"/>',
    ]) {
      expect(_dashes(_svg(body)), ['0-100'], reason: body);
    }
    // An offset on a `<use>` that needs no folding there changes nothing.
    for (final body in [
      '<g stroke="red" stroke-dasharray="30 20" stroke-dashoffset="10">'
          '<path d="M0 0H100"/><use href="#dot"/></g>',
      '<use href="#line" stroke="red" stroke-dasharray="30 20" '
          'stroke-dashoffset="10"/>',
    ]) {
      expect(
        _dashes(
          _svg(
            '<defs><g id="dot"/><path id="line" d="M0 0H100"/>'
            '<path id="other" stroke-dasharray="5"/></defs>$body',
          ),
        ),
        ['0-20', '40-70', '90-100'],
        reason: body,
      );
    }
    expect(
      _dashes(
        _svg(
          '<defs><path id="a" d="M0 0H100" stroke-dasharray="30 20" '
          'stroke-dashoffset="10"/></defs><use href="#a" stroke="red"/>',
        ),
      ),
      ['0-20', '40-70', '90-100'],
    );
  });

  test('raised gaps do not make the pattern drift', () {
    for (final (dash, last) in [
      ('stroke-dasharray="10 10" stroke-dashoffset="5"', 995.0),
      ('stroke-dasharray="0 20"', 980.0),
    ]) {
      final lines = [
        for (var y = 0; y < 10; y++) '<path d="M0 ${y}H1000"/>',
      ].join();
      final commands = _strokes(_svg('<g stroke="red" $dash>$lines</g>'));
      // Where the first line's last dash starts; its period is 20.
      final start = commands
          .takeWhile((c) => c is! vg.MoveToCommand || c.y == 0)
          .whereType<vg.MoveToCommand>()
          .map((c) => c.x)
          .lastWhere((x) => x < 999.5);
      expect(start, closeTo(last, 0.5), reason: dash);
    }
  });

  test('a style property that is no attribute name does no harm', () {
    final drawing = vg.parseWithoutOptimizers(
      safeSvg(
        _svg(
          '<path d="M0 0H100" style="fill:none;stroke:red;--x:1;'
          'stroke-dasharray:10;-inkscape-stroke:none"/>',
        ),
      ),
    );
    expect(drawing.paths.single.commands, hasLength(greaterThan(9)));
  });

  test('the loader is not taken for a plain one of the same text', () {
    const source = 'x';
    // ignore: prefer_const_constructors
    expect(SafeSvgLoader(source), SafeSvgLoader(source));
    expect(const SafeSvgLoader(source) == const SvgStringLoader(source), false);
    expect(const SvgStringLoader(source) == const SafeSvgLoader(source), false);
  });

  testWidgets('a block with dashes is drawn with its gaps', (tester) async {
    final key = GlobalKey();
    final source = _line('stroke-dasharray="20 20"');
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: key,
                child: MarkdownContent(
                  source: '```svg\n$source\n```',
                  enableCodeHighlight: true,
                  enableSvg: true,
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    final picture = tester.getRect(
      find.byKey(const ValueKey('svg-block-picture')),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final at = picture.topLeft - boundary.localToGlobal(Offset.zero);
    final dark = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      return [
        for (final x in [10, 30, 50, 70, 90])
          bytes.getUint8(
                ((at.dy.round() + 50) * image.width + at.dx.round() + x) * 4 +
                    3,
              ) >
              200,
      ];
    });
    expect(dark, [true, false, true, false, true]);
  });
}
