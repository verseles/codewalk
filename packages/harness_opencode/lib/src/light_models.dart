import 'package:codewalk_core/codewalk_core.dart';

/// OpenCode's own free tier, DeepSeek first (#744). A zero price of another
/// provider may still spend a subscription, so only `opencode` counts.
final openCodeLightModels = [
  for (final id in [r'^deepseek-.*flash', r'^deepseek', ''])
    LightModelRule(
      RegExp(id),
      providerId: 'opencode',
      efforts: const ['high', 'medium', 'low'],
      free: true,
    ),
];
