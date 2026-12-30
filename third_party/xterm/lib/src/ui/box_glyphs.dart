import 'dart:ui';

/// Draws the light, heavy and rounded lines and the blocks to the edges of the cell, so that
/// borders and bars have no gaps whatever the font and the line height are, and
/// the braille patterns that graphs are made of, which few fonts have.
abstract final class BoxGlyphs {
  /// What goes up, right, down and left from the center: `1` light, `2` heavy.
  static const _lines = {
    0x2500: '0101', 0x2501: '0202', 0x2502: '1010', 0x2503: '2020', //
    0x250C: '0110', 0x250F: '0220', 0x2510: '0011', 0x2513: '0022',
    0x2514: '1100', 0x2517: '2200', 0x2518: '1001', 0x251B: '2002',
    0x251C: '1110', 0x2523: '2220', 0x2524: '1011', 0x252B: '2022',
    0x252C: '0111', 0x2533: '0222', 0x2534: '1101', 0x253B: '2202',
    0x253C: '1111', 0x254B: '2222', 0x2574: '0001', 0x2575: '1000',
    0x2576: '0100', 0x2577: '0010', 0x2578: '0002', 0x2579: '2000',
    0x257A: '0200', 0x257B: '0020',
  };

  /// The quarters that are filled: upper left, upper right, lower left and
  /// lower right.
  static const _quarters = {
    0x2596: '0010', 0x2597: '0001', 0x2598: '1000', 0x2599: '1011', //
    0x259A: '1001', 0x259B: '1110', 0x259C: '1101', 0x259D: '0100',
    0x259E: '0110', 0x259F: '0111',
  };

  /// Draws [char] in [cell]. Returns false when the font has to.
  static bool paint(Canvas canvas, Rect cell, int char, Color color) {
    if (char >= 0x2800 && char <= 0x28FF) {
      _paintBraille(canvas, cell, char - 0x2800, color);
      return true;
    }
    if (char < 0x2500 || char > 0x259F) return false;
    if (char >= 0x2580) return _paintBlock(canvas, cell, char, color);

    final light = (cell.width / 8).roundToDouble().clamp(1.0, 4.0);
    // On whole pixels, so that the lines of neighbors meet.
    final x = (cell.center.dx - light / 2).roundToDouble();
    final y = (cell.center.dy - light / 2).roundToDouble();
    final paint = Paint()..color = color;

    if (char >= 0x256D && char <= 0x2570) {
      // ╭ ╮ ╯ ╰
      final right = char == 0x256D || char == 0x2570;
      final down = char == 0x256D || char == 0x256E;
      final center = Offset(x + light / 2, y + light / 2);
      canvas.drawPath(
        Path()
          ..moveTo(center.dx, down ? cell.bottom : cell.top)
          ..quadraticBezierTo(
            center.dx,
            center.dy,
            right ? cell.right : cell.left,
            center.dy,
          ),
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = light,
      );
      return true;
    }

    final arms = _lines[char];
    if (arms == null) return false;
    double weight(int arm) => light * (arms.codeUnitAt(arm) - 0x30);
    final thickest = [for (var i = 0; i < 4; i++) weight(i)]
        .reduce((a, b) => a > b ? a : b);
    // Every arm covers the joint in the middle.
    final joint = Rect.fromLTWH(
      x - (thickest - light) / 2,
      y - (thickest - light) / 2,
      thickest,
      thickest,
    );
    canvas.save();
    canvas.clipRect(cell, doAntiAlias: false);
    if (weight(0) > 0) {
      canvas.drawRect(
        Rect.fromLTRB(joint.left, cell.top, joint.right, joint.bottom),
        paint,
      );
    }
    if (weight(1) > 0) {
      canvas.drawRect(
        Rect.fromLTRB(joint.left, joint.top, cell.right, joint.bottom),
        paint,
      );
    }
    if (weight(2) > 0) {
      canvas.drawRect(
        Rect.fromLTRB(joint.left, joint.top, joint.right, cell.bottom),
        paint,
      );
    }
    if (weight(3) > 0) {
      canvas.drawRect(
        Rect.fromLTRB(cell.left, joint.top, joint.right, joint.bottom),
        paint,
      );
    }
    canvas.restore();
    return true;
  }

  /// Bits 0 to 2 are the upper dots on the left, 3 to 5 those on the right, 6
  /// and 7 the last row.
  static void _paintBraille(Canvas canvas, Rect cell, int bits, Color color) {
    final radius = cell.width / 7;
    final paint = Paint()..color = color;
    for (var bit = 0; bit < 8; bit++) {
      if (bits & (1 << bit) == 0) continue;
      final (column, row) = bit < 6 ? (bit ~/ 3, bit % 3) : (bit - 6, 3);
      canvas.drawCircle(
        Offset(
          cell.left + cell.width * (column + 0.5) / 2,
          cell.top + cell.height * (row + 0.5) / 4,
        ),
        radius,
        paint,
      );
    }
  }

  static bool _paintBlock(Canvas canvas, Rect cell, int char, Color color) {
    final Rect part;
    final w = cell.width, h = cell.height;
    switch (char) {
      case 0x2580: // ▀
        part = Rect.fromLTWH(cell.left, cell.top, w, h / 2);
      case >= 0x2581 && <= 0x2588: // ▁ to █
        final height = h * (char - 0x2580) / 8;
        part = Rect.fromLTWH(cell.left, cell.bottom - height, w, height);
      case >= 0x2589 && <= 0x258F: // ▉ to ▏
        part = Rect.fromLTWH(cell.left, cell.top, w * (0x2590 - char) / 8, h);
      case 0x2590: // ▐
        part = Rect.fromLTWH(cell.center.dx, cell.top, w / 2, h);
      case >= 0x2591 && <= 0x2593: // ░ ▒ ▓
        part = cell;
        color = color.withValues(alpha: color.a * (char - 0x2590) / 4);
      case 0x2594: // ▔
        part = Rect.fromLTWH(cell.left, cell.top, w, h / 8);
      case 0x2595: // ▕
        part = Rect.fromLTWH(cell.right - w / 8, cell.top, w / 8, h);
      default:
        final quarters = _quarters[char];
        if (quarters == null) return false;
        final paint = Paint()
          ..color = color
          ..isAntiAlias = false;
        for (var i = 0; i < 4; i++) {
          if (quarters.codeUnitAt(i) == 0x30) continue;
          canvas.drawRect(
            Rect.fromLTRB(
              i.isEven ? cell.left : cell.center.dx,
              i < 2 ? cell.top : cell.center.dy,
              i.isEven ? cell.center.dx : cell.right,
              i < 2 ? cell.center.dy : cell.bottom,
            ),
            paint,
          );
        }
        return true;
    }
    canvas.drawRect(
      part,
      Paint()
        ..color = color
        ..isAntiAlias = false,
    );
    return true;
  }
}
