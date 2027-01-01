import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:codewalk/shared/widgets/image_bytes_lightbox.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Shows a picture of [width] by [height] in a view of 400 by 800.
  Future<void> show(WidgetTester tester, int width, int height) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bytes = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.red, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      return Uint8List.sublistView(data!);
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: ImageBytesZoomView(bytes: bytes, mimeType: 'image/png'),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(bytes),
        tester.element(find.byType(ImageBytesZoomView)),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The picture as it is on the screen.
  Rect shown(WidgetTester tester) => tester.getRect(find.byType(Image));

  double scale(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value
      .getMaxScaleOnAxis();

  /// Two fingers around [center] that go from 40 apart to [apart].
  Future<void> pinch(WidgetTester tester, Offset center, double apart) async {
    final one = await tester.startGesture(center - const Offset(20, 0));
    final two = await tester.startGesture(center + const Offset(20, 0));
    for (var step = 1; step <= 10; step++) {
      final half = 20 + (apart / 2 - 20) * step / 10;
      await one.moveTo(center - Offset(half, 0));
      await two.moveTo(center + Offset(half, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a zoomed image takes the whole view, from a pinch anywhere', (
    tester,
  ) async {
    await show(tester, 800, 400);
    expect(shown(tester), const Rect.fromLTWH(0, 300, 400, 200));
    expect(
      tester.getSize(find.byType(InteractiveViewer)),
      const Size(400, 800),
    );
    // Far above the image, where the view is black.
    await pinch(tester, const Offset(200, 100), 200);
    expect(scale(tester), greaterThan(4));
    final zoomed = shown(tester);
    expect(zoomed.top, lessThanOrEqualTo(0));
    expect(zoomed.bottom, greaterThanOrEqualTo(800));
  });

  testWidgets('a drag stops at the edges of the image', (tester) async {
    await show(tester, 800, 400);
    await pinch(tester, const Offset(200, 400), 80);
    // Wider than the view and still not as tall: it moves only sideways.
    final height = shown(tester).height;
    expect(height, inExclusiveRange(200, 800));
    for (final (drag, left) in [(900.0, true), (-1800.0, false)]) {
      await tester.dragFrom(const Offset(200, 400), Offset(drag, 300));
      await tester.pumpAndSettle();
      final rect = shown(tester);
      expect(rect.center.dy, moreOrLessEquals(400, epsilon: 0.01));
      expect(
        left ? rect.left : rect.right,
        moreOrLessEquals(left ? 0 : 400, epsilon: 0.01),
      );
    }
  });

  testWidgets('a small image opens in its size and may fill the view', (
    tester,
  ) async {
    await show(tester, 20, 20);
    expect(
      shown(tester),
      Rect.fromCenter(center: const Offset(200, 400), width: 20, height: 20),
    );
    for (var i = 0; i < 4; i++) {
      await pinch(tester, const Offset(200, 400), 300);
    }
    expect(shown(tester).width, greaterThan(400));
  });

  testWidgets('a turned phone keeps the image in sight', (tester) async {
    await show(tester, 800, 400);
    await pinch(tester, const Offset(200, 400), 200);
    await tester.dragFrom(const Offset(200, 400), const Offset(900, 900));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(800, 400);
    await tester.pumpAndSettle();
    final rect = shown(tester);
    expect(rect.left, lessThanOrEqualTo(0.01));
    expect(rect.right, greaterThanOrEqualTo(799.99));
    expect(rect.top, lessThanOrEqualTo(0.01));
    expect(rect.bottom, greaterThanOrEqualTo(399.99));
  });
}
