import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('WorkCapabilities defines the canonical work.moveToBackground key', () {
    expect(WorkCapabilities.moveToBackground, 'work.moveToBackground');
    expect(WorkCapabilities.keys, contains(WorkCapabilities.moveToBackground));
  });
}
