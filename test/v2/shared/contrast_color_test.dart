import 'dart:ui';

import 'package:codewalk/shared/theme/contrast_color.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('contrastRatio returns 21 for black on white and 1 for identical', () {
    expect(
      contrastRatio(const Color(0xFF000000), const Color(0xFFFFFFFF)),
      closeTo(21.0, 0.01),
    );
    expect(
      contrastRatio(const Color(0xFF123456), const Color(0xFF123456)),
      closeTo(1.0, 0.001),
    );
  });

  test('ensureForegroundContrast keeps colors that already meet minRatio', () {
    const primary = Color(0xFF1E8E3E);
    const darkBg = Color(0xFF141218);
    expect(
      ensureForegroundContrast(primary, darkBg, minRatio: 3.0),
      equals(primary),
    );
  });

  test(
    'ensureForegroundContrast adjusts low-contrast presets only as needed',
    () {
      const yellowAccent = Color(0xFFDCDE8D);
      const lightSurface = Color(0xFFFFFFFF);
      expect(contrastRatio(yellowAccent, lightSurface), lessThan(3.0));

      final iconSafe = ensureForegroundContrast(
        yellowAccent,
        lightSurface,
        minRatio: 3.0,
      );
      expect(contrastRatio(iconSafe, lightSurface), greaterThanOrEqualTo(3.0));
      expect(contrastRatio(iconSafe, lightSurface), lessThan(3.5));

      const lightGreen = Color(0xFF1E8E3E);
      const lightComposer = Color(0xFFF3F0F4);
      final textSafe = ensureForegroundContrast(
        lightGreen,
        lightComposer,
        minRatio: 4.5,
      );
      expect(contrastRatio(textSafe, lightComposer), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(textSafe, lightComposer), lessThan(5.0));
    },
  );
}
