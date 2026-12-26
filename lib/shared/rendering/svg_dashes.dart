/// Drawings from outside (```svg blocks, project icons), with their dashes
/// and their copies bounded (#734).
///
/// The parser (`vector_graphics_compiler`) turns every dash and every gap
/// into one path command, after transforms and `<use>` copies, in the
/// drawing's own units. A tiny, zero or negative interval, or a very long
/// line, would make it run forever or fill the memory. So the dash values
/// are rewritten before it reads them:
///
/// 1. The drawing is parsed once with every line solid, which gives the final
///    paths, copies included, and so an upper bound of the length to dash.
/// 2. Every interval is raised to at least that bound over [maxSvgDashes].
///    Each dash or gap uses up at least that much, so the whole drawing has
///    at most [maxSvgDashes] of them, besides the commands it already had.
///
/// Before any of that the drawing is weighed: an upper bound of what the
/// parser makes of it, copies included, with one too large refused.
///
/// A dash too fine for the drawing becomes coarser this way; where a bound
/// makes no sense (absurd coordinates, invalid values) the line is solid.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics_compiler/vector_graphics_compiler.dart' as vg;
import 'package:xml/xml_events.dart';

/// The most dashes and gaps a whole drawing gets.
const maxSvgDashes = 50000;

/// The most a drawing weighs (see [_Element.weigh]): about as many commands,
/// characters and gradient colors as the parser may write for it. A ```svg
/// block that copies and inherits nothing stays under a quarter of this.
const _maxWeight = 500000;

/// More than the commands of any element but its path data, drawn once for
/// its fill and once for its stroke, with its layers.
const _elementWeight = 30;

/// Coordinates past this are not dashed: the parser measures curves to a
/// fixed 1.5 units, and would never get there with the precision left.
const _maxCoordinate = 1e6;

/// The most weight (see [_shortestDash]) of the drawing's own segments: the
/// parser measures each once more to dash it, however long its dashes are.
const _maxSegments = 100000;

/// A longer dash value is no real pattern, and every element below it may
/// have to read it again.
const _maxValueLength = 200;

/// Loads a drawing with its dashes and copies bounded; one too large fails
/// to load. The work is done where the drawing is parsed, off the UI isolate
/// (but on the Web).
class SafeSvgLoader extends SvgLoader<void> {
  const SafeSvgLoader(this.source);

  final String source;

  @override
  String provideSvg(void message) => safeSvg(source);

  @override
  int get hashCode => Object.hash(SafeSvgLoader, source);

  @override
  bool operator ==(Object other) =>
      other is SafeSvgLoader && other.source == source;
}

/// [source] as the parser can safely read it. Throws when it is malformed or
/// too large.
String safeSvg(String source) {
  if (!svgMultipliers.any(source.contains)) return source;
  final drawing = _Drawing(source);
  if (!(drawing.weigh() <= _maxWeight)) {
    throw const FormatException('The SVG drawing is too large');
  }
  final elements = drawing.elements.nonNulls;
  // An offset alone dashes nothing. An invalid pattern counts: the parser may
  // still expand it, so it has to be rewritten.
  final dashed = elements.any(
    (e) => !_noDashes.hasMatch(e.own[_dashes] ?? 'none'),
  );
  if (!dashed && !elements.any((e) => e.copies.isNotEmpty)) return source;
  // The copies weighed are the ones the parser makes only when both see the
  // same tree.
  if (!drawing.nested) {
    throw const FormatException('The SVG drawing is not well formed');
  }
  if (!dashed) return drawing.reopened ? _rewrite(drawing, null)! : source;
  final solid = _rewrite(drawing, null)!;
  final parsed = vg.parseWithoutOptimizers(solid);
  final shortest = _shortestDash(parsed);
  if (shortest == null) return solid;
  final diagonal = math.sqrt(
    (parsed.width * parsed.width + parsed.height * parsed.height) / 2,
  );
  return _rewrite(drawing, (shortest: shortest, diagonal: diagonal)) ?? solid;
}

/// Without any of these in its text a drawing has no dashes, and the parser
/// writes nothing in it twice: clips, masks, patterns and gradients are only
/// reached through `url(`, and a character reference may spell the others.
@visibleForTesting
const svgMultipliers = [_dashes, 'href', 'url(', 'font-family', '&'];

/// What [source] weighs, to compare with what the parser makes of it.
@visibleForTesting
double svgWeight(String source) => _Drawing(source).weigh();

const _dashes = 'stroke-dasharray';
const _offset = 'stroke-dashoffset';

/// An element's attributes as the parser reads them: names without their
/// prefix, `style` taken apart, the last one of a name wins.
Map<String, String> _attributes(XmlStartElementEvent event) {
  final attributes = <String, String>{};
  void add(String name, String value) {
    if (value != 'inherit') attributes[name] = value;
  }

  for (final attribute in event.attributes) {
    if (attribute.localName == 'style') {
      for (final property in attribute.value.split(';')) {
        final parts = property.split(':');
        if (parts.length > 1) add(parts[0].trim(), parts[1].trim());
      }
    } else {
      add(attribute.localName, attribute.value.trim());
    }
  }
  return attributes;
}

/// The elements of a drawing, and which of them the parser copies where.
class _Drawing {
  _Drawing(String source) {
    for (final event in parseEvents(source)) {
      if (event is XmlStartElementEvent &&
          event.isSelfClosing &&
          _containers.contains(event.localName)) {
        // The parser never closes these, and puts what follows inside them.
        reopened = true;
        events
          ..add(XmlStartElementEvent(event.name, event.attributes, false))
          ..add(XmlEndElementEvent(event.name));
      } else {
        events.add(event);
      }
    }
    _build();
  }

  static const _containers = {'svg', 'symbol', 'mask', 'pattern', 'clipPath'};
  static const _gradients = {'linearGradient', 'radialGradient'};

  final events = <XmlEvent>[];

  /// The element each of [events] starts, if it starts one.
  final elements = <_Element?>[];
  var reopened = false;

  /// Whether every tag closes the one it should.
  var nested = true;

  /// The most that a gradient and a font, inherited by any element, add to
  /// each thing it draws.
  var _inherited = 0;

  final _root = _Element('', const {}, null);

  double weigh() => _root.weigh(_inherited);

  void _build() {
    final open = [_root];
    final names = <String>[];
    // By the name references use; the parser keeps clips apart, and files an
    // element without an id under `null`.
    final drawables = <String, List<_Element>>{};
    final clips = <String, List<_Element>>{};
    final patterns = <String>{};
    var colors = 0;
    var font = 0;
    for (final event in events) {
      _Element? element;
      if (event is XmlStartElementEvent) {
        final parent = open.last;
        final own = _attributes(event);
        final name = event.localName;
        element = _Element(name, own, parent.gradient);
        if (_gradients.contains(name)) element.gradient ??= element;
        if (element.gradient case final gradient?) {
          // Every element inside counts as a color, and is not drawn.
          colors = math.max(colors, ++gradient.colors);
          element.drawn = 0;
        }
        font = math.max(font, own['font-family']?.length ?? 0);
        final id = 'url(#${own['id']})';
        ((name == 'clipPath' ? clips : drawables)[id] ??= []).add(element);
        if (name == 'pattern') patterns.add(id);
        parent.children.add(element);
        if (!event.isSelfClosing) {
          open.add(element);
          names.add(event.name);
        }
      } else if (event is XmlEndElementEvent) {
        if (names.isEmpty || names.removeLast() != event.name) nested = false;
        if (open.length > 1) open.removeLast();
      } else if (event is XmlTextEvent) {
        open.last.addText(event.value);
      } else if (event is XmlCDATAEvent) {
        open.last.addText(event.value);
      }
      elements.add(element);
    }
    nested &= names.isEmpty;
    // Each thing drawn may take the longest font, and a gradient for its fill
    // and one for its stroke.
    _inherited = 2 * colors + font;
    for (final element in elements.nonNulls) {
      final own = element.own;
      if (element.name == 'use') {
        // The parser does not find a `<use>` by its own reference.
        element.used = (drawables['url(${own['href']})'] ?? const []).where(
          (target) => !identical(target, element),
        );
      }
      element.clips = clips[own['clip-path']] ?? const [];
      element.copies = [
        element.used,
        element.clips,
        ?drawables[own['mask']],
        for (final paint in [own['fill'], own['stroke']])
          if (patterns.contains(paint)) drawables[paint]!,
      ].where((targets) => targets.isNotEmpty).toList();
    }
  }
}

class _Element {
  _Element(this.name, this.own, this.gradient)
    : _size =
          _elementWeight +
          own.values.fold<int>(0, (sum, value) => sum + value.length) +
          // Drawn apart for the fill and the stroke.
          (own['d'] ?? '').length +
          (own['points'] ?? '').length;

  static const _shapes = {
    'path', 'rect', 'circle', 'ellipse', 'line', 'polygon', 'polyline', //
  };

  final String name;
  final Map<String, String> own;

  /// The gradient this is part of, and the colors a gradient has.
  _Element? gradient;
  int colors = 0;

  final children = <_Element>[];

  /// What a `<use>` shows; there may be several of one id, of which the
  /// parser takes one.
  Iterable<_Element> used = const [];
  List<_Element> clips = const [];

  /// All it refers to: [used], [clips], masks and patterns.
  List<Iterable<_Element>> copies = const [];

  int _size;

  /// How many things it draws itself.
  int drawn = 1;

  double? _weight;
  double _evenOdd = 0;
  double _nonZero = 0;

  void addText(String text) {
    if (text.trim().isEmpty) return;
    _size += _elementWeight + text.length;
    drawn++;
  }

  /// At least the commands, characters and colors the parser writes for this
  /// element, with what it refers to written out each time; infinite when it
  /// is inside what it refers to.
  double weigh(int inherited) {
    if (_weight case final known?) return known;
    // What a reference to this element from inside it finds.
    _weight = double.infinity;
    var sum = (_size + drawn * inherited).toDouble();
    if (_shapes.contains(name)) {
      own['clip-rule'] == 'evenodd' ? _evenOdd++ : _nonZero++;
    }
    for (final inside in [children, ...copies]) {
      if (identical(inside, clips)) continue;
      for (final element in inside) {
        sum += element.weigh(inherited);
        _evenOdd += element._evenOdd;
        _nonZero += element._nonZero;
      }
    }
    // A clip is one path for each run of shapes with the same rule, and what
    // it clips is drawn again for each path.
    var evenOdd = 0.0;
    var nonZero = 0.0;
    var clipping = 0.0;
    for (final clip in clips) {
      clipping += clip.weigh(inherited);
      evenOdd += clip._evenOdd;
      nonZero += clip._nonZero;
    }
    return _weight = sum * (1 + 2 * math.min(evenOdd, nonZero)) + clipping;
  }

  /// Whether a copy of this has a pattern whose offset, or an offset whose
  /// pattern, is only known where it is copied to.
  late final bool lonePattern =
      !own.containsKey(_offset) &&
      ((own[_dashes] ?? 'none') != 'none' ||
          children.followedBy(used).any((e) => e.lonePattern));
  late final bool loneOffset =
      !own.containsKey(_dashes) &&
      ((_length(own[_offset] ?? '0', 1) ?? 0) != 0 ||
          children.followedBy(used).any((e) => e.loneOffset));
}

/// The document with each element's dash attributes replaced by one
/// `stroke-dasharray`, solid without [bound]. The offset, which the parser
/// ignores, goes into it; both are inherited, so an element with only one
/// takes the other from the elements around it. Null when an offset and a
/// pattern would only meet through a `<use>`.
String? _rewrite(
  _Drawing drawing,
  ({double shortest, double diagonal})? bound,
) {
  final parents = <({String? dashes, double offset})>[];
  var around = (dashes: null as String?, offset: 0.0);
  final rewritten = <XmlEvent>[];
  for (final (i, event) in drawing.events.indexed) {
    if (event is XmlEndElementEvent) around = parents.removeLast();
    if (event is! XmlStartElementEvent) {
      rewritten.add(event);
      continue;
    }
    final element = drawing.elements[i]!;
    final own = element.own;
    final offset = own[_offset];
    final here = (
      dashes: own[_dashes] ?? around.dashes,
      offset: offset == null
          ? around.offset
          : _length(offset, bound?.diagonal ?? 0) ?? 0,
    );
    if (bound != null &&
        element.used.any(
          (e) =>
              here.offset != 0 && e.lonePattern ||
              here.dashes != null && e.loneOffset,
        )) {
      return null;
    }
    if (!event.isSelfClosing) {
      parents.add(around);
      around = here;
    }
    final dashes = own.containsKey(_dashes) || offset != null
        ? here.dashes
        : null;
    rewritten.add(
      XmlStartElementEvent(event.name, [
        for (final MapEntry(:key, :value) in own.entries)
          // A style may name what no attribute can, such as `-inkscape-…`.
          if (key != _dashes && key != _offset && _name.hasMatch(key))
            _attribute(key, value),
        if (dashes != null)
          _attribute(
            _dashes,
            bound == null
                ? 'none'
                : _pattern(dashes, here.offset, bound.shortest, bound.diagonal),
          ),
      ], event.isSelfClosing),
    );
  }
  return XmlEventEncoder().convert(rewritten);
}

final _name = RegExp(r'^[A-Za-z_][\w.-]*$');

XmlEventAttribute _attribute(String name, String value) =>
    XmlEventAttribute(name, value, XmlAttributeType.DOUBLE_QUOTE);

/// The shortest interval that keeps the drawing under [maxSvgDashes], or null
/// when it is not to be dashed at all.
///
/// A line's dashes use up its length. A curve is cut by its parameter: with
/// `d` its longest control leg, what is left after parameter `s` measures at
/// most `3d(1-s)`, so a dash of length `l` advances `s` by at least `l / 3d`,
/// and `3d` stands for the curve's length. Each cut also measures the rest of
/// the curve in up to about `5√d` steps, so long curves weigh more. Each
/// stroke may also end on a partial dash.
double? _shortestDash(vg.VectorInstructions drawing) {
  final paths = <int, ({double length, double segments, double reach})>{};
  var strokes = 0;
  var length = 0.0;
  var segments = 0.0;
  var reach = 0.0;
  for (final command in drawing.commands) {
    if (command.type != vg.DrawCommandType.path) continue;
    if (drawing.paints[command.paintId!].stroke == null) continue;
    final id = command.objectId!;
    final path = paths[id] ??= _measure(drawing.paths[id]);
    strokes++;
    length += path.length;
    segments += path.segments;
    reach = math.max(reach, path.reach);
  }
  // Written so that NaN is refused too.
  if (!(reach <= _maxCoordinate && segments <= _maxSegments)) return null;
  if (strokes > maxSvgDashes / 2) return null;
  // Far from the origin, a step must stay well above the rounding there.
  return math.max(length / (maxSvgDashes - strokes), math.max(reach, 1) * 1e-6);
}

({double length, double segments, double reach}) _measure(vg.Path path) {
  var length = 0.0;
  var segments = 0.0;
  var reach = 0.0;
  var at = vg.Point.zero;
  var start = at;
  void see(vg.Point point) {
    final far = math.max(point.x.abs(), point.y.abs());
    // `math.max` keeps a NaN from either side.
    reach = math.max(reach, far);
  }

  void line(vg.Point to) {
    length += vg.Point.distance(at, to);
    segments++;
    at = to;
  }

  for (final command in path.commands) {
    switch (command) {
      case vg.MoveToCommand(:final x, :final y):
        at = start = vg.Point(x, y);
        see(at);
      case vg.LineToCommand(:final x, :final y):
        line(vg.Point(x, y));
        see(at);
      case vg.CubicToCommand():
        final leg = math.max(
          vg.Point.distance(at, command.controlPoint1),
          math.max(
            vg.Point.distance(command.controlPoint1, command.controlPoint2),
            vg.Point.distance(command.controlPoint2, command.endPoint),
          ),
        );
        final weight = math.max(1.0, math.sqrt(leg) / 16);
        length += 3 * leg * weight;
        segments += weight;
        see(command.controlPoint1);
        see(command.controlPoint2);
        see(at = command.endPoint);
      case vg.CloseCommand():
        line(start);
    }
  }
  return (length: length, segments: segments, reach: reach);
}

/// The `stroke-dasharray` for the parser: [dashes] from [offset] on, with no
/// interval under [shortest], or `none` for a solid line.
String _pattern(
  String dashes,
  double offset,
  double shortest,
  double diagonal,
) {
  final intervals = _intervals(dashes, diagonal);
  if (intervals == null) return 'none';
  final shifted = _shifted(intervals, offset);
  final raised = [for (final value in shifted) math.max(value, shortest)];
  // What was added comes out of the longest interval, when it has the room,
  // so the pattern keeps its period and does not drift along the line.
  final added = _sum(raised) - _sum(shifted);
  final longest = raised.indexOf(raised.reduce(math.max));
  if (raised[longest] - added >= shortest) raised[longest] -= added;
  return raised.join(' ');
}

double _sum(List<double> values) => values.reduce((a, b) => a + b);

/// The dash and gap lengths, in pairs, or null for a solid line: `none`, all
/// zeros, or anything invalid.
List<double>? _intervals(String value, double diagonal) {
  if (value.length > _maxValueLength) return null;
  final parts = value.replaceAll(',', ' ').trim().split(_spaces);
  final intervals = <double>[];
  for (final part in parts) {
    final length = _length(part, diagonal);
    if (length == null || length < 0) return null;
    intervals.add(length);
  }
  if (intervals.every((length) => length == 0)) return null;
  return intervals.length.isOdd ? [...intervals, ...intervals] : intervals;
}

/// [intervals] as they repeat from [offset] on. The parser always starts on a
/// dash, so a start inside a gap gets an empty one first.
List<double> _shifted(List<double> intervals, double offset) {
  final period = _sum(intervals);
  var into = offset % period;
  if (into == 0 || !into.isFinite) return intervals;
  var i = 0;
  while (i < intervals.length - 1 && into >= intervals[i]) {
    into -= intervals[i++];
  }
  final rest = [
    math.max(0.0, intervals[i] - into),
    ...intervals.skip(i + 1),
    ...intervals.take(i),
  ];
  if (i.isOdd) return [0, ...rest, into];
  return into == 0 ? rest : [...rest, into, 0];
}

/// What the parser itself takes for no pattern.
final _noDashes = RegExp(r'^(?:none|[0 ,]*)$');

final _spaces = RegExp(r'\s+');

// One way to read any run of digits, so it cannot backtrack.
final _number = RegExp(
  r'^([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)(px|pt|em|rem|ex|%)?$',
);

/// A length in user units, with the sizes the parser gives each unit, or null
/// when it is not one.
double? _length(String value, double diagonal) {
  if (value.length > _maxValueLength) return null;
  final match = _number.firstMatch(value);
  if (match == null) return null;
  const theme = SvgTheme();
  final unit = switch (match.group(2)) {
    'pt' => 4 / 3,
    'em' || 'rem' => theme.fontSize,
    'ex' => theme.xHeight,
    '%' => diagonal / 100,
    _ => 1.0,
  };
  final length = double.parse(match.group(1)!) * unit;
  // Longer than any line that is dashed, and safe to add up.
  return length.isFinite ? length.clamp(-1e12, 1e12) : null;
}
