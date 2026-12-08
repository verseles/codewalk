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

    test(
      'Friday 10:00 UTC and all weekend jump straight to Monday 01:00 UTC',
      () {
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
      },
    );

    test('evaluates equivalent local and UTC instants identically', () {
      // Sunday 22:00 UTC-3 == Monday 01:00 UTC (PEAK 2x).
      final sundayNightBrtAsUtc = DateTime.parse('2026-12-06T22:00:00-03:00');
      expect(deepSeekWindowAt(sundayNightBrtAsUtc).isPeak, isTrue);

      final localNow = DateTime.now();
      expect(deepSeekWindowAt(localNow), deepSeekWindowAt(localNow.toUtc()));
    });
  });

  group('isDeepSeekSelection (#576)', () {
    final dsGo = ModelEntry(
      id: 'deepseek-v4.1-flash',
      providerId: 'opencode-go',
      label: 'DeepSeek V4.1 Flash',
    );
    final dsOpenRouter = ModelEntry(
      id: 'deepseek/deepseek-r1',
      providerId: 'openrouter',
      label: 'DeepSeek R1',
    );
    final dsFamilyOnly = ModelEntry(
      id: 'custom-alias',
      providerId: 'proxy',
      label: 'Fast Alias',
      family: 'deepseek-v4',
    );
    final nonDsOnDsProvider = ModelEntry(
      id: 'other-model',
      providerId: 'deepseek',
      label: 'Other Model',
    );
    final falseMatchName = ModelEntry(
      id: 'deepseeker-v1',
      providerId: 'other',
      label: 'DeepSeeker V1',
    );
    final genericDs = ModelEntry(
      id: 'ds-v4',
      providerId: 'other',
      label: 'DS V4',
    );
    final descriptiveMention = ModelEntry(
      id: 'qwen-distill',
      providerId: 'other',
      label: 'Qwen Fine-tuned from DeepSeek',
    );
    final claude = ModelEntry(
      id: 'claude-opus',
      providerId: 'anthropic',
      label: 'Claude Opus',
    );

    test('matches canonical explicit DeepSeek IDs, families, and labels', () {
      for (final model in [dsGo, dsOpenRouter, dsFamilyOnly]) {
        final state = SessionSelectionState(
          selection: Selection(
            modelId: model.id,
            modelProviderId: model.providerId,
          ),
          models: [model, claude],
        );
        expect(isDeepSeekSelection(state), isTrue, reason: model.id);
      }

      // Clearly branded explicit ID still matches even before catalog loads.
      expect(
        isDeepSeekSelection(
          const SessionSelectionState(
            selection: Selection(
              modelId: 'deepseek-ai/DeepSeek-V4',
              modelProviderId: 'nvidia',
            ),
          ),
        ),
        isTrue,
      );
    });

    test(
      'rejects false positives and explicit non-DeepSeek over DeepSeek default',
      () {
        for (final model in [
          nonDsOnDsProvider,
          falseMatchName,
          genericDs,
          descriptiveMention,
          claude,
        ]) {
          final state = SessionSelectionState(
            selection: Selection(
              modelId: model.id,
              modelProviderId: model.providerId,
            ),
            models: [model, dsGo],
            defaultModel: 'DeepSeek V4.1 Flash',
            defaultModelRef: (
              providerId: 'opencode-go',
              id: 'deepseek-v4.1-flash',
            ),
          );
          expect(isDeepSeekSelection(state), isFalse, reason: model.id);
        }

        // Unhydrated selection is never matched.
        expect(
          isDeepSeekSelection(
            SessionSelectionState(
              models: [dsGo],
              defaultModel: 'DeepSeek V4.1 Flash',
              defaultModelRef: (
                providerId: 'opencode-go',
                id: 'deepseek-v4.1-flash',
              ),
            ),
          ),
          isFalse,
        );
      },
    );

    test(
      'resolves server/agent defaults via defaultModelRef or defaultModel string',
      () {
        expect(
          isDeepSeekSelection(
            SessionSelectionState(
              selection: const Selection(agentId: 'build'),
              models: [dsGo, claude],
              defaultModel: 'DeepSeek V4.1 Flash#high',
              defaultModelRef: (
                providerId: 'opencode-go',
                id: 'deepseek-v4.1-flash',
              ),
            ),
          ),
          isTrue,
        );

        // Without catalog or defaultModelRef, branded defaultModel string still works.
        expect(
          isDeepSeekSelection(
            const SessionSelectionState(
              selection: Selection(agentId: 'build'),
              defaultModel: 'DeepSeek V4 Pro#high',
            ),
          ),
          isTrue,
        );

        // Unrecognized defaultModel without ref stays hidden.
        expect(
          isDeepSeekSelection(
            const SessionSelectionState(
              selection: Selection(agentId: 'build'),
              defaultModel: 'DS V4#high',
            ),
          ),
          isFalse,
        );

        // Unique catalog label match without ref resolves family.
        expect(
          isDeepSeekSelection(
            SessionSelectionState(
              selection: const Selection(agentId: 'build'),
              models: [dsFamilyOnly],
              defaultModel: 'Fast Alias#high',
            ),
          ),
          isTrue,
        );
      },
    );
  });
}
