import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('work stop action is optional across harnesses', () {
    const ref = SessionRef(
      HostId('host'),
      HarnessInstanceId('harness'),
      'work',
    );
    WorkItem work({bool? canStop}) => WorkItem(
      id: const WorkId('id'),
      owner: const SessionOwner(ref),
      status: const OpenValue.known(WorkStatus.running),
      completionScope: const OpenValue.known(CompletionScope.work),
      canStop: canStop,
    );
    expect(work().canStop, isNull);
    expect(work(canStop: true).canStop, isTrue);
  });
}
