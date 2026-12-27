import 'package:codewalk_core/codewalk_core.dart';

/// Haiku, by the alias that follows its newest release or by a full id (#744).
final claudeLightModels = [
  for (final id in [r'^haiku$', r'^claude-haiku-'])
    LightModelRule(RegExp(id), efforts: const ['max', 'xhigh', 'high']),
];
