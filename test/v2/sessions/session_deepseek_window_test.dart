import 'package:codewalk/features/sessions/session_deepseek_window.dart';
import 'package:codewalk/shared/sessions/session_selection.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('deepSeekWindowAt (#576)', () {
    test('classifies every Monday–Friday UTC boundary and next transition', () {
      // Monday 2026-12-07.
      final cases = <(DateTime, DeepSeekPricingWindow, DateTime)>[
        (
          DateTime.utc(2026, 12, 7, 0, 59, 59),
          DeepSeekPricingWindow.offPeak,
          DateTime.utc(2026, 12, 7, 1),
        ),
        (
          DateTime.utc(2026, 12, 7, 1, 0, 0),
          DeepSeekPricingWindow.peak,
          DateTime.utc(2026, 12, 7, 4),
        ),
        (
          DateTime.utc(2026, 12, 7, 3, 59, 59),
          DeepSeekPricingWindow.peak,
          DateTime.utc(2026, 12, 7, 4),
        ),
        (
          DateTime.utc(2026, 12, 7, 4, 0, 0),
          DeepSeekPricingWindow.offPeak,
          DateTime.utc(2026, 12, 7, 6),
        ),
        (
          DateTime.utc(2026, 12, 7, 5, 59, 59),
          DeepSeekPricingWindow.offPeak,
          DateTime.utc(2026, 12, 7, 6),
        ),
        (
          DateTime.utc(2026, 12, 7, 6, 0, 0),
          DeepSeekPricingWindow.peak,
          DateTime.utc(2026, 12, 7, 10),
        ),
        (
          DateTime.utc(2026, 12, 7, 9, 59, 59),
          DeepSeekPricingWindow.peak,
          DateTime.utc(2026, 12, 7, 10),
        ),
        (
          DateTime.utc(2026, 12, 7, 10, 0, 0),
          DeepSeekPricingWindow.offPeak,
          DateTime.utc(2026, 12, 8, 1),
        ),
      ];

      for (final (instant, expectedWindow, expectedNext) in cases) {
        final status = deepSeekWindowAt(instant);
        expect(status.window, expectedWindow, reason: '$instant');
        expect(status.nextTransitionUtc, expectedNext, reason: '$instant');
        expect(
          status.label,
          expectedWindow == DeepSeekPricingWindow.peak
              ? deepSeekPeakLabel
              : deepSeekOffPeakLabel,
        );
      }
    });

    test('Friday 10:00 UTC and all weekend jump straight to Monday 01:00 UTC', () {
      final mondayPeak = DateTime.utc(2026, 12, 14, 1);
      for (final instant in [
        // Friday 2026-12-11 at 10:00 UTC.
        DateTime.utc(2026, 12, 11, 10, 0, 0),
        DateTime.utc(2026, 12, 11, 23, 59, 59),
        // Saturday 2026-12-12 during weekday peak hours.
        DateTime.utc(2026, 12, 12, 2, 30),
        DateTime.utc(2026, 12, 12, 8, 0),
        // Sunday 2026-12-13 during weekday peak hours and just before midnight.
        DateTime.utc(2026, 12, 13, 1, 30),
        DateTime.utc(2026, 12, 13, 23, 59, 59),
      ]) {
        final status = deepSeekWindowAt(instant);
        expect(
          status.window,
          DeepSeekPricingWindow.offPeak,
          reason: '$instant',
        );
        expect(status.nextTransitionUtc, mondayPeak, reason: '$instant');
      }
    });

    test('evaluates equivalent local and UTC instants identically', () {
      // Sunday 22:00 UTC-3 == Monday 01:00 UTC (PEAK 2x).
      final sundayNightBrtAsUtc = DateTime.parse('2026-12-06T22:00:00-03:00');
      expect(deepSeekWindowAt(sundayNightBrtAsUtc).isPeak, isTrue);

      final localNow = DateTime.now();
      expect(deepSeekWindowAt(localNow), deepSeekWindowAt(localNow.toUtc()));
    });
  });

  group('DeepSeek models of any provider (#576, #746)', () {
    ModelEntry entry(
      String id,
      String provider,
      String label, {
      String? family,
    }) =>
        ModelEntry(id: id, providerId: provider, label: label, family: family);
    final byId = entry('deepseek-v4.1-flash', 'opencode-go', 'V4.1 Flash');
    final byFamily = entry(
      'custom-alias',
      'proxy',
      'Fast Alias',
      family: 'deepseek-v4',
    );
    final branded = [
      entry('deepseek-chat', 'deepseek', 'DeepSeek Chat'),
      byId,
      entry('deepseek-flash-free', 'opencode', 'Flash'),
      entry('deepseek/deepseek-r1', 'openrouter', 'R1'),
      entry('deepseek-ai/DeepSeek-V4', 'nvidia', 'V4'),
      entry('us.deepseek.r1-v1:0', 'amazon-bedrock', 'R1'),
      byFamily,
      entry('chat', 'proxy', 'DeepSeek Chat'),
    ];
    // The brand decides, never the provider alone.
    final others = [
      entry('other-model', 'deepseek', 'Other Model'),
      entry('deepseeker-v1', 'other', 'DeepSeeker V1'),
      entry('ds-v4', 'other', 'DS V4'),
      entry('qwen-distill', 'other', 'Qwen Fine-tuned from DeepSeek'),
      entry('claude-opus', 'anthropic', 'Claude Opus'),
    ];
    Selection explicit(ModelEntry model) =>
        Selection(modelId: model.id, modelProviderId: model.providerId);
    const byDefault = Selection(agentId: 'build');

    test('match by id, family or label', () {
      for (final model in branded) {
        final reason = '${model.providerId}/${model.id}';
        expect(isDeepSeekModel(model), isTrue, reason: reason);
        expect(
          isDeepSeekSelection(
            SessionSelectionState(
              selection: explicit(model),
              models: [model, others.last],
            ),
          ),
          isTrue,
          reason: reason,
        );
      }
      // A branded id matches before the catalog loads, provider or not.
      for (final selection in [
        explicit(byId),
        Selection(modelId: byId.id),
        const Selection(
          modelId: 'us.deepseek.r1-v1:0',
          modelProviderId: 'amazon-bedrock',
        ),
      ]) {
        expect(
          isDeepSeekSelection(SessionSelectionState(selection: selection)),
          isTrue,
        );
      }
    });

    test('reject other models, also over a DeepSeek default', () {
      for (final model in others) {
        expect(isDeepSeekModel(model), isFalse, reason: model.id);
        expect(
          isDeepSeekSelection(
            SessionSelectionState(
              selection: explicit(model),
              models: [model, byId],
              defaultModel: 'DeepSeek V4.1 Flash',
              defaultModelRef: (providerId: byId.providerId, id: byId.id),
            ),
          ),
          isFalse,
          reason: model.id,
        );
      }
      // An unhydrated selection is never matched.
      expect(
        isDeepSeekSelection(
          SessionSelectionState(
            models: [byId],
            defaultModel: 'DeepSeek V4.1 Flash',
            defaultModelRef: (providerId: byId.providerId, id: byId.id),
          ),
        ),
        isFalse,
      );
    });

    test('a default matches by its id, or by its name alone', () {
      bool matches(
        String name, {
        List<ModelEntry> models = const [],
        ({String providerId, String id})? ref,
      }) => isDeepSeekSelection(
        SessionSelectionState(
          selection: byDefault,
          models: models,
          defaultModel: name,
          defaultModelRef: ref,
        ),
      );
      final ref = (providerId: byId.providerId, id: byId.id);
      expect(matches('V4.1 Flash#high', ref: ref), isTrue);
      expect(matches('V4.1 Flash#high', ref: ref, models: [byId]), isTrue);
      expect(matches('DeepSeek V4 Pro#high'), isTrue);
      expect(matches('DS V4#high'), isFalse);
      // An opaque id outside the catalog leaves the server's name to tell.
      const opaque = (providerId: 'proxy', id: 'custom-alias');
      expect(matches('DeepSeek V4 Pro#high', ref: opaque), isTrue);
      expect(matches('DS V4', ref: opaque), isFalse);
      // The catalog entry of the default decides over that name.
      expect(
        matches(
          'DeepSeek V4 Pro',
          ref: opaque,
          models: [entry('custom-alias', 'proxy', 'Other Model')],
        ),
        isFalse,
      );
      // With an id, another model of the same name says nothing.
      expect(
        matches(
          'Fast Alias',
          ref: (providerId: 'proxy', id: 'unlisted'),
          models: [byFamily],
        ),
        isFalse,
      );
      // An alias counts only when every model of that name is DeepSeek.
      expect(matches('Fast Alias#high', models: [byFamily]), isTrue);
      expect(
        matches(
          'Fast Alias#high',
          models: [byFamily, entry('deepseek-v4', 'other', 'Fast Alias')],
        ),
        isTrue,
      );
      expect(
        matches(
          'Fast Alias#high',
          models: [byFamily, entry('other', 'other', 'Fast Alias')],
        ),
        isFalse,
      );
    });
  });
}
