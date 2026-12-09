import 'dart:math';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/theme/chat_appearance.dart';

final _lineBreak = RegExp(r'\r\n|\r|\n');
final _fenceStart = RegExp(r'^\s{0,3}(`{3,}|~{3,})(.*)$');
final _tableSeparator = RegExp(r'^[|\s:\-]+$');

/// Whether the desktop timeline policy applies. On Web this is the browser's
/// operating system, so phone browsers keep the mobile geometry.
bool isDesktopTimelinePlatform([TargetPlatform? platform]) =>
    (platform ?? defaultTargetPlatform) == TargetPlatform.linux ||
    (platform ?? defaultTargetPlatform) == TargetPlatform.macOS ||
    (platform ?? defaultTargetPlatform) == TargetPlatform.windows;

bool _desktopContext(BuildContext context) =>
    isDesktopTimelinePlatform(Theme.of(context).platform);

double _widening(BuildContext context) {
  if (!_desktopContext(context)) return 0;
  return ChatAppearance.maybeOf(
        context,
      )?.timelineWidth.clamp(0.0, 1.0).toDouble() ??
      0;
}

double _widen(BuildContext context, double base, double target) {
  if (!target.isFinite || target <= base) return base;
  return base + (target - base) * _widening(context);
}

/// The conversation timeline's outer lane. Other page chrome stays at 960 dp.
double timelineLaneWidth(BuildContext context, double available) {
  if (!available.isFinite) return 960.0;
  final base = min(960.0, available);
  return _widen(context, base, available);
}

/// The shared reading cap for messages and their compact timeline rows.
double timelineReadingWidth(BuildContext context, double available) {
  final cap = _desktopContext(context) ? 912.0 : 760.0;
  if (!available.isFinite) return cap;
  final base = min(cap, available);
  return _widen(context, base, available);
}

/// Ordinary user prose keeps its prior proportion while the pane widens.
double timelineUserWidth(BuildContext context, double available) {
  final cap = _desktopContext(context) ? 768.0 : 640.0;
  if (!available.isFinite) return cap;
  final target = available * 0.85;
  final base = min(cap, target);
  return _widen(context, base, target);
}

/// Wide user content may use the reading cap instead of the prose cap.
double timelineWideUserWidth(BuildContext context, double available) =>
    timelineReadingWidth(context, available);

/// Detects content with its own horizontal viewport that can benefit from the
/// reading cap. The long-line guard prevents short fenced cards from filling
/// the wider allowance merely because they contain an Expanded row.
bool hasWideUserContent(String source) {
  String? fenceChar;
  var fenceLength = 0;
  for (final line in source.split(_lineBreak)) {
    final fence = _fenceStart.firstMatch(line);
    if (fence != null) {
      final run = fence.group(1)!;
      final rest = fence.group(2)!;
      final char = run[0];
      if (fenceChar == null) {
        if (char == '`' && rest.contains('`')) {
          // Inline triple-backtick code span starting at column 0, not a fence.
        } else {
          fenceChar = char;
          fenceLength = run.length;
          continue;
        }
      } else if (char == fenceChar &&
          run.length >= fenceLength &&
          rest.trim().isEmpty) {
        fenceChar = null;
        fenceLength = 0;
        continue;
      }
    }
    if (fenceChar != null) {
      if (line.runes.length > 72) return true;
      continue;
    }
    final leading = line.length - line.trimLeft().length;
    final trimmed = line.trim();
    if (leading <= 3 &&
        trimmed.contains('|') &&
        trimmed.contains('-') &&
        _tableSeparator.hasMatch(trimmed)) {
      return true;
    }
  }
  return false;
}
