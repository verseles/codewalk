import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// The block an empty timeline shows, in the space the header leaves: it
/// adds no scroll extent, so it never pushes the header away, and it scales
/// down, or steps aside, when that space is small.
class SessionTimelineEmptySpace extends SingleChildRenderObjectWidget {
  SessionTimelineEmptySpace({super.key, required WidgetBuilder builder})
    : super(
        child: LayoutBuilder(
          builder: (context, box) => box.maxHeight < 48
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: max(0, box.maxWidth - 32),
                        child: Center(child: builder(context)),
                      ),
                    ),
                  ),
                ),
        ),
      );

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNoIntrinsicHeight();
}

/// A box that asks for no height of its own, so the remaining space alone
/// sizes it.
class _RenderNoIntrinsicHeight extends RenderProxyBox {
  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}
