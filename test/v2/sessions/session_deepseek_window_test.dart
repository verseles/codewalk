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

  group('official DeepSeek models (#576, #671)', () {
    final byId = ModelEntry(
      id: 'deepseek-v4.1-flash',
      providerId: deepSeekProviderId,
      label: 'V4.1 Flash',
    );
    final byFamily = ModelEntry(
      id: 'custom-alias',
      providerId: deepSeekProviderId,
      label: 'Fast Alias',
      family: 'deepseek-v4',
    );
    final byLabel = ModelEntry(
      id: 'chat',
      providerId: deepSeekProviderId,
      label: 'DeepSeek Chat',
    );
    // The same models through anyone else, who sets its own prices.
    final routed = [
      ModelEntry(
        id: 'deepseek-v4.1-flash',
        providerId: 'opencode-go',
        label: 'DeepSeek V4.1 Flash',
      ),
      ModelEntry(
        id: 'deepseek/deepseek-r1',
        providerId: 'openrouter',
        label: 'DeepSeek R1',
      ),
      ModelEntry(
        id: 'deepseek-ai/DeepSeek-V4',
        providerId: 'nvidia',
        label: 'DeepSeek V4',
      ),
      ModelEntry(
        id: 'custom-alias',
        providerId: 'proxy',
        label: 'Fast Alias',
        family: 'deepseek-v4',
      ),
      ModelEntry(
        id: 'deepseek-chat',
        providerId: 'minha-deepseek',
        label: 'DeepSeek Chat',
      ),
    ];
    // Other models of the official provider: the brand decides.
    final unbranded = [
      for (final (id, label) in [
        ('other-model', 'Other Model'),
        ('deepseeker-v1', 'DeepSeeker V1'),
        ('ds-v4', 'DS V4'),
        ('qwen-distill', 'Qwen Fine-tuned from DeepSeek'),
      ])
        ModelEntry(id: id, providerId: deepSeekProviderId, label: label),
    ];
    final claude = ModelEntry(
      id: 'claude-opus',
      providerId: 'anthropic',
      label: 'Claude Opus',
    );
    Selection explicit(ModelEntry model) =>
        Selection(modelId: model.id, modelProviderId: model.providerId);
    const byDefault = Selection(agentId: 'build');

    test('match by id, family or label under the official provider', () {
      for (final model in [byId, byFamily, byLabel]) {
        expect(isOfficialDeepSeekModel(model), isTrue, reason: model.id);
        expect(
          isDeepSeekSelection(
            SessionSelectionState(
              selection: explicit(model),
              models: [model, claude],
            ),
          ),
          isTrue,
          reason: model.id,
        );
      }
      // A branded id matches before the catalog loads.
      expect(
        isDeepSeekSelection(SessionSelectionState(selection: explicit(byId))),
        isTrue,
      );
    });

    test('never match through another provider', () {
      for (final model in routed) {
        final reason = '${model.providerId}/${model.id}';
        expect(isOfficialDeepSeekModel(model), isFalse, reason: reason);
        for (final models in [
          <ModelEntry>[],
          [model, byId],
        ]) {
          expect(
            isDeepSeekSelection(
              SessionSelectionState(selection: explicit(model), models: models),
            ),
            isFalse,
            reason: '$reason, ${models.length} listed',
          );
        }
      }
    });

    test('reject other models, also over a DeepSeek default', () {
      for (final model in [...unbranded, claude]) {
        expect(isOfficialDeepSeekModel(model), isFalse, reason: model.id);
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

    test('a selection without provider needs one catalog entry', () {
      final selection = Selection(modelId: byId.id);
      bool matches(List<ModelEntry> models) => isDeepSeekSelection(
        SessionSelectionState(selection: selection, models: models),
      );
      expect(matches([byId, claude]), isTrue);
      expect(matches([byId, routed.first]), isFalse);
      expect(matches([routed.first]), isFalse);
      expect(matches(const []), isFalse);
    });

    test('a default needs its provider, not only a name', () {
      for (final (provider, expected) in [
        (deepSeekProviderId, true),
        ('opencode-go', false),
      ]) {
        for (final models in [
          <ModelEntry>[],
          [byId, routed.first, claude],
        ]) {
          expect(
            isDeepSeekSelection(
              SessionSelectionState(
                selection: byDefault,
                models: models,
                defaultModel: 'DeepSeek V4.1 Flash#high',
                defaultModelRef: (providerId: provider, id: byId.id),
              ),
            ),
            expected,
            reason: '$provider, ${models.length} listed',
          );
        }
      }
      // Not even when one official model has that very name.
      expect(
        isDeepSeekSelection(
          SessionSelectionState(
            selection: byDefault,
            models: [byLabel],
            defaultModel: 'DeepSeek Chat#high',
          ),
        ),
        isFalse,
      );
    });
  });
}
