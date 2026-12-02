import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('FileCapabilities defines canonical files.write key', () {
    expect(FileCapabilities.write, 'files.write');
    expect(FileCapabilities.keys, contains(FileCapabilities.write));
  });
}
