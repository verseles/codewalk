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

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) {
    final own = super.maxIntrinsicWidth(cells, containerWidth);
    if (cells.isEmpty || !available.isFinite || available <= 0) return own;
    final table = cells.first.parent;
    if (table is! RenderTable) return own;
    final mins = <double>[];
    final maxs = <double>[];
    int? self;
    for (var x = 0; x < table.columns; x++) {
      var low = 0.0;
      var high = 0.0;
      for (final cell in table.column(x)) {
        if (identical(cell, cells.first)) self = x;
        low = math.max(low, cell.getMinIntrinsicWidth(double.infinity));
        high = math.max(high, cell.getMaxIntrinsicWidth(double.infinity));
      }
      mins.add(low);
      maxs.add(high);
    }
    if (self == null) return own;
    double sum(List<double> values) => values.fold(0, (a, b) => a + b);
    if (sum(maxs) <= available) return maxs[self];
    final floors = [
      for (var x = 0; x < maxs.length; x++)
        math.min(math.max(mins[x], minColumn), math.max(maxs[x], mins[x])),
    ];
    final floorSum = sum(floors);
    if (floorSum >= available) return floors[self];
    final wants = [
      for (var x = 0; x < maxs.length; x++) math.max(0.0, maxs[x] - floors[x]),
    ];
    final wantSum = sum(wants);
    if (wantSum <= 0) return floors[self];
    return floors[self] + (available - floorSum) * wants[self] / wantSum;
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
