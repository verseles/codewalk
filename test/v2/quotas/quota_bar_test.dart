import 'dart:ui' show SemanticsRole;

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/quotas/quota_bar.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

void main() {
  late AppPreferencesController preferences;

  setUp(() async {
    preferences = AppPreferencesController(
      store: V2MetadataStore(backend: FakeMetadataBackend()),
    );
    await preferences.initialize();
  });

  tearDown(() => preferences.dispose());

  final scheme = ThemeData().colorScheme;
  final track = scheme.onSurface.withValues(alpha: 0.14);

  Future<void> pump(
    WidgetTester tester,
    num used, {
    double width = 98,
    TextDirection direction = TextDirection.ltr,
    bool provided = true,
  }) async {
    final bar = Directionality(
      textDirection: direction,
      child: Center(
        child: SizedBox(
          width: width,
          child: QuotaBar(used: used, label: 'Weekly'),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: provided
            ? ChangeNotifierProvider<AppPreferencesController>.value(
                value: preferences,
                child: bar,
              )
            : bar,
      ),
    );
  }

  Finder paint() => find.descendant(
    of: find.byType(QuotaBar),
    matching: find.byType(CustomPaint),
  );

  /// [count] equal blocks of [color] across [width], 2 dp apart.
  PaintPattern blocks(
    PaintPattern pattern,
    int count,
    double width,
    Color color,
  ) {
    final block = (width - 2 * (count - 1)) / count;
    for (var i = 0; i < count; i++) {
      pattern.rrect(
        rrect: RRect.fromRectAndRadius(
          Rect.fromLTWH(i * (block + 2), 0, block, 6),
          const Radius.circular(2),
        ),
        color: color,
      );
    }
    return pattern;
  }

  testWidgets('blocks are the default, the last one filled in part (#664)', (
    tester,
  ) async {
    for (final provided in [true, false]) {
      await pump(tester, 45, provided: provided);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.getSize(paint()), const Size(98, 6));
      final pattern = blocks(paints, 10, 98, track)
        ..clipRect(rect: const Rect.fromLTWH(0, 0, 98 * 0.45, 6));
      expect(paint(), blocks(pattern, 10, 98, scheme.primary));
    }
  });

  testWidgets('blocks fill from the right in right-to-left layouts', (
    tester,
  ) async {
    await pump(tester, 50, direction: TextDirection.rtl);
    expect(paint(), paints..clipRect(rect: const Rect.fromLTWH(49, 0, 49, 6)));
  });

  testWidgets('the number of blocks follows the width', (tester) async {
    await pump(tester, 0, width: 45);
    expect(paint(), blocks(paints, 4, 45, track));
    expect(paint(), isNot(paints..clipRect()));
    await pump(tester, 0, width: 5);
    expect(paint(), blocks(paints, 1, 5, track));
  });

  testWidgets('the color follows the usage in both styles', (tester) async {
    for (final blocks in [true, false]) {
      preferences.setQuotaBarBlocks(blocks);
      for (final (used, color) in [
        (64, scheme.primary),
        (65, scheme.tertiary),
        (84, scheme.tertiary),
        (85, scheme.error),
        (120, scheme.error),
      ]) {
        await pump(tester, used);
        final pattern = blocks
            ? (paints..clipRect())
            : (paints..rrect(color: track));
        expect(paint(), pattern..rrect(color: color));
      }
    }
  });

  testWidgets('the continuous bar has round ends on both parts', (
    tester,
  ) async {
    await pump(tester, 50);
    preferences.setQuotaBarBlocks(false);
    await tester.pump();
    const radius = Radius.circular(3);
    expect(
      paint(),
      paints
        ..rrect(
          rrect: RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, 98, 6),
            radius,
          ),
          color: track,
        )
        ..rrect(
          rrect: RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, 49, 6),
            radius,
          ),
          color: scheme.primary,
        ),
    );
  });

  testWidgets('what is left fills the bar in the color of the usage (#665)', (
    tester,
  ) async {
    preferences.setQuotaShowRemaining(true);
    for (final (used, left, color) in [
      (30, 0.7, scheme.primary),
      (90, 0.1, scheme.error),
    ]) {
      preferences.setQuotaBarBlocks(true);
      await pump(tester, used);
      expect(
        paint(),
        paints
          ..clipRect(rect: Rect.fromLTWH(0, 0, 98 * left, 6))
          ..rrect(color: color),
      );
      preferences.setQuotaBarBlocks(false);
      await tester.pump();
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(left, 0.0001));
      expect(bar.color, color);
    }
    // Past the limit nothing is left, never less.
    preferences.setQuotaBarBlocks(true);
    await pump(tester, 120);
    expect(paint(), isNot(paints..clipRect()));
  });

  testWidgets('a screen reader hears the window and its value', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (blocks, remaining, used, value) in [
      for (final blocks in [true, false]) ...[
        (blocks, false, 41.6, '42'),
        (blocks, false, 120, '100'),
        (blocks, true, 41.6, '58'),
        (blocks, true, 120, '0'),
      ],
    ]) {
      preferences
        ..setQuotaBarBlocks(blocks)
        ..setQuotaShowRemaining(remaining);
      await pump(tester, used);
      expect(
        tester.getSemantics(find.byType(QuotaBar)),
        isSemantics(
          role: SemanticsRole.progressBar,
          label: 'Weekly',
          value: value,
          minValue: '0',
          maxValue: '100',
        ),
      );
    }
    handle.dispose();
  });
}
