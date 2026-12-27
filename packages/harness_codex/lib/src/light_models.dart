import 'package:codewalk_core/codewalk_core.dart';

/// The Luna line, the smallest one of Codex (#744).
final codexLightModels = [
  for (final id in [r'^gpt-6-luna$', r'^gpt-[\d.]+-luna$'])
    LightModelRule(RegExp(id), efforts: const ['max', 'xhigh', 'high']),
];
