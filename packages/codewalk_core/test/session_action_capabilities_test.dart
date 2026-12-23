import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('SessionActionCapabilities defines the canonical history keys', () {
    expect(SessionActionCapabilities.keys, [
      'history.rename',
      'history.delete',
      'history.countChildren',
      'history.deleteRunning',
    ]);
  });
}
