import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:harness_opencode/harness_opencode.dart';

// #744: the model each harness recommends for the app's own errand.
void main() {
  ModelEntry model(
    String id, {
    String provider = 'opencode',
    bool free = false,
    bool? tools,
    bool deprecated = false,
    DateTime? released,
    List<String> variants = const [],
  }) => ModelEntry(
    id: id,
    providerId: provider,
    label: 'The $id',
    tools: tools,
    deprecated: deprecated,
    released: released,
    variants: variants,
    cost: [
      ModelCost(
        input: free ? 0 : 1,
        output: free ? 0 : 1,
        cacheRead: 0,
        cacheWrite: 0,
      ),
    ],
  );

  test('OpenCode: DeepSeek free, then any free model of its own tier', () {
    LightModel? pick(List<ModelEntry> models) =>
        pickLightModel(models, openCodeLightModels);
    final flash = model(
      'deepseek-v4.1-flash-free',
      free: true,
      variants: ['low', 'high', 'max'],
    );
    final found = pick([
      model('big-pickle', free: true),
      model('deepseek-v9-free', free: true),
      model('deepseek-v4-flash-free', free: true),
      flash,
    ])!;
    expect(found.selection.modelId, flash.id);
    expect(found.selection.modelProviderId, 'opencode');
    expect(found.selection.modelVariant, 'high');
    expect(found.label, 'The deepseek-v4.1-flash-free · high');
    expect(found.free, isTrue);
    // The effort steps down to one it offers, or none is sent.
    expect(
      pick([
        model('deepseek-flash', free: true, variants: ['medium', 'low']),
      ])!.selection.modelVariant,
      'medium',
    );
    expect(
      pick([model('deepseek-flash', free: true)])!.selection.modelVariant,
      isNull,
    );
    expect(
      pick([
        model('grok-free', free: true),
        model('deepseek-r2', free: true),
      ])!.selection.modelId,
      'deepseek-r2',
    );
    expect(pick([model('grok-free', free: true)])!.label, 'The grok-free');
    // Paid, retired, without tools, or free only by another provider's word.
    expect(
      pick([
        model('deepseek-flash'),
        model('deepseek-flash-a', free: true, deprecated: true),
        model('deepseek-flash-b', free: true, tools: false),
        model('deepseek-flash-c', free: true, provider: 'openrouter'),
      ]),
      isNull,
    );
  });

  test('Codex, Claude Code and Antigravity', () {
    final luna = pickLightModel([
      model('gpt-9-luna', variants: ['max']),
      model('gpt-6-luna', variants: ['high', 'xhigh']),
    ], codexLightModels)!;
    expect(luna.selection.modelId, 'gpt-6-luna');
    expect(luna.selection.modelVariant, 'xhigh');
    expect(luna.free, isFalse);
    expect(
      pickLightModel([
        model('gpt-6.2-luna'),
        model('gpt-6.10-luna'),
        model('gpt-7-sol'),
      ], codexLightModels)!.selection.modelId,
      'gpt-6.10-luna',
    );
    expect(pickLightModel([model('gpt-6-sol')], codexLightModels), isNull);

    expect(
      pickLightModel([
        model('claude-haiku-5-5'),
        model('haiku', variants: ['high', 'max']),
      ], claudeLightModels)!.label,
      'The haiku · max',
    );
    // A stated release date wins over the numbers of the id.
    expect(
      pickLightModel([
        model('claude-haiku-9', released: DateTime.utc(2025)),
        model('claude-haiku-5-5', released: DateTime.utc(2026)),
      ], claudeLightModels)!.selection.modelId,
      'claude-haiku-5-5',
    );
    expect(pickLightModel([model('sonnet')], claudeLightModels), isNull);

    final helium = pickLightModel([
      model('gemini-4-neon', variants: ['medium']),
      model('gemini-helium', variants: ['low', 'medium', 'high']),
    ], antigravityLightModels)!;
    expect(helium.selection.modelId, 'gemini-helium');
    expect(helium.selection.modelVariant, 'medium');
    expect(
      pickLightModel([
        model('gemini-helium-high'),
        model('gemini-helium-medium'),
      ], antigravityLightModels)!.selection.modelId,
      'gemini-helium-medium',
    );
  });
}
