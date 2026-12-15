import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('ComposerCapabilities exposes canonical keys', () {
    expect(ComposerCapabilities.commands, 'composer.commands');
    expect(ComposerCapabilities.skills, 'composer.skills');
    expect(ComposerCapabilities.mentionFiles, 'composer.mentions.files');
    expect(ComposerCapabilities.mentionAgents, 'composer.mentions.agents');
    expect(ComposerCapabilities.sideQuestion, 'composer.sideQuestion');
    expect(ComposerCapabilities.keys, const [
      'composer.commands',
      'composer.skills',
      'composer.mentions.files',
      'composer.mentions.agents',
      'composer.sideQuestion',
    ]);
  });

  test('MutationOperation.command defaults to reconcileOnly', () {
    const harness = HarnessRef(HostId('h1'), HarnessInstanceId('oc'));
    final contract = OperationContract(
      harness: harness,
      operation: const OpenValue.known(MutationOperation.command),
      connectedVersion: '2.4.2',
      phase: const OpenValue.known(OperationPhase.initial),
    );
    expect(contract.replay, ReplayPolicy.reconcileOnly);
  });

  test('MentionRef validates optional UTF-16 ranges and value equality', () {
    final withoutRange = MentionRef(
      id: 'm1',
      kind: const OpenValue.known(MentionKind.file),
      label: 'lib/main.dart',
      target: 'lib/main.dart',
    );
    expect(withoutRange.start, isNull);
    expect(withoutRange.end, isNull);

    final withRange = withoutRange.withRange(0, 14);
    expect(withRange.start, 0);
    expect(withRange.end, 14);
    expect(
      withRange,
      equals(
        MentionRef(
          id: 'm1',
          kind: const OpenValue.known(MentionKind.file),
          label: 'lib/main.dart',
          target: 'lib/main.dart',
          start: 0,
          end: 14,
        ),
      ),
    );
    expect(withRange.hashCode, equals(withoutRange.withRange(0, 14).hashCode));
    expect(withRange, isNot(equals(withoutRange)));

    expect(
      () => MentionRef(
        id: 'm2',
        kind: const OpenValue.known(MentionKind.agent),
        label: 'explore',
        target: 'explore',
        start: 0,
      ),
      throwsArgumentError,
    );
    expect(
      () => MentionRef(
        id: 'm3',
        kind: const OpenValue.known(MentionKind.skill),
        label: 'review',
        target: 'skill_1',
        end: 5,
      ),
      throwsArgumentError,
    );
    expect(
      () => MentionRef(
        id: 'm4',
        kind: const OpenValue.known(MentionKind.file),
        label: 'a.dart',
        target: 'a.dart',
        start: -1,
        end: 3,
      ),
      throwsArgumentError,
    );
    expect(
      () => MentionRef(
        id: 'm5',
        kind: const OpenValue.known(MentionKind.file),
        label: 'a.dart',
        target: 'a.dart',
        start: 5,
        end: 2,
      ),
      throwsArgumentError,
    );
  });
}
