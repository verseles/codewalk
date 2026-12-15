import 'dart:math' as math;

import 'package:flutter/rendering.dart';

/// Column widths for a Markdown table that fit it to the message (#633): a
/// table whose columns fit at their widest keeps them; otherwise each column
/// starts at the larger of its longest word and [minColumn] (never past its
/// widest), and the room left goes to the columns in proportion to what they
/// still want, so long text wraps inside its cell. When even those starts do
/// not fit [available], the columns keep them and the table scrolls sideways.
///
/// It stays an [IntrinsicColumnWidth], so the Markdown package keeps the
/// horizontal scroll around the table.
class WrappingColumnWidth extends IntrinsicColumnWidth {
  const WrappingColumnWidth({required this.available, this.minColumn = 96});

  /// The message's width, measured outside the table's sideways scroll.
  final double available;

  /// The narrowest a column wraps to, so a narrow column does not hold one
  /// word per line.
  final double minColumn;

  /// Each table's column measures, taken when its first column is asked:
  /// the table asks for its columns in order, so one measure serves all of
  /// them instead of one per column.
  static final _measures =
      Expando<({List<double> widths, Map<RenderBox, int> firsts})>();

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    if (cells.isEmpty || !available.isFinite || available <= 0) {
      return super.maxIntrinsicWidth(cells, containerWidth);
    }
    final table = cells.first.parent;
    if (table is! RenderTable) {
      return super.maxIntrinsicWidth(cells, containerWidth);
    }
    var measures = _measures[table];
    var self = measures?.firsts[cells.first];
    // The first column starts a sweep; a column not met yet means the table
    // changed since.
    if (measures == null || self == null || self == 0) {
      final mins = <double>[];
      final maxs = <double>[];
      final firsts = Map<RenderBox, int>.identity();
      for (var x = 0; x < table.columns; x++) {
        var low = 0.0;
        var high = 0.0;
        for (final cell in table.column(x)) {
          firsts.putIfAbsent(cell, () => x);
          low = math.max(low, cell.getMinIntrinsicWidth(double.infinity));
          high = math.max(high, cell.getMaxIntrinsicWidth(double.infinity));
        }
        mins.add(low);
        maxs.add(high);
      }
      measures = _measures[table] = (
        widths: _widths(mins, maxs),
        firsts: firsts,
      );
      self = firsts[cells.first];
      if (self == null) return super.maxIntrinsicWidth(cells, containerWidth);
    }
    return measures.widths[self];
  }

  /// Each column's width for [available]: as wide as it wants when all fit,
  /// otherwise its floor plus a share of the room left by how much more it
  /// wants.
  List<double> _widths(List<double> mins, List<double> maxs) {
    double sum(List<double> values) => values.fold(0, (a, b) => a + b);
    if (sum(maxs) <= available) return maxs;
    final floors = [
      for (var x = 0; x < maxs.length; x++)
        math.min(math.max(mins[x], minColumn), math.max(maxs[x], mins[x])),
    ];
    final floorSum = sum(floors);
    if (floorSum >= available) return floors;
    final wants = [
      for (var x = 0; x < maxs.length; x++) math.max(0.0, maxs[x] - floors[x]),
    ];
    final wantSum = sum(wants);
    if (wantSum <= 0) return floors;
    return [
      for (var x = 0; x < maxs.length; x++)
        floors[x] + (available - floorSum) * wants[x] / wantSum,
    ];
  }

  // The style sheet holding this compares by value; an equal width must not
  // make the message parse again.
  @override
  bool operator ==(Object other) =>
      other is WrappingColumnWidth &&
      other.available == available &&
      other.minColumn == minColumn;

  @override
  int get hashCode => Object.hash(available, minColumn);
}
