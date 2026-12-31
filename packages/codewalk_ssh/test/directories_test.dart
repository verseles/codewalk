import 'dart:io';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late LocalHostConnection here;
  setUp(() {
    final made = (Directory(
      '/tmp/opencode',
    )..createSync(recursive: true)).createTempSync('cw-directories-');
    temp = Directory(made.resolveSymbolicLinksSync());
    here = LocalHostConnection(
      LocalEnvironment(login: Platform.environment, stateHome: temp.path),
    );
  });
  tearDown(() async {
    await here.close();
    temp.deleteSync(recursive: true);
  });

  test('tells the real path of a directory, whatever its name', () async {
    for (final name in [
      'plain',
      'two words',
      '-n',
      'q\'uote" \$(id) `id`',
      'é ü',
      'line\nbreak\n',
    ]) {
      final at = Directory('${temp.path}/$name')..createSync();
      expect(await resolveDirectory(here, at.path), at.path, reason: name);
      expect(await resolveDirectory(here, '${at.path}/../$name/'), at.path);
    }
    final link = Link('${temp.path}/link')..createSync('${temp.path}/plain');
    expect(await resolveDirectory(here, link.path), '${temp.path}/plain');
    expect(await resolveDirectory(here, '/'), '/');
  });

  test('refuses what is not a directory the user can enter', () async {
    final file = File('${temp.path}/file')..writeAsStringSync('x');
    expect(await resolveDirectory(here, file.path), isNull);
    expect(await resolveDirectory(here, '${temp.path}/missing'), isNull);
    expect(await resolveDirectory(here, 'relative'), isNull);
    expect(await resolveDirectory(here, '/tmp\u0000/x'), isNull);
  });
}
