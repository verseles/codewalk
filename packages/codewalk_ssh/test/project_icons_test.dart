import 'dart:io';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:test/test.dart';

void main() {
  for (final shell in ['/bin/dash', '/bin/bash']) {
    if (!File(shell).existsSync()) continue;
    test('$shell: quoted project paths and bounded PNG lookup', () async {
      final home = await Directory.systemTemp.createTemp("icon's home ");
      addTearDown(() => home.delete(recursive: true));
      final root = home.path;
      final public = await Directory('$root/public').create();
      final image = File('${public.path}/favicon.png');
      final bytes = [137, 80, 78, 71, 13, 10, 26, 10, ...List.filled(47992, 0)];
      await image.writeAsBytes(bytes);
      final icons = await readProjectIcons((roots, timeout) async {
        final command = shellCommand(projectIconsScript, roots);
        final result = await Process.run(shell, [
          '-c',
          command.replaceFirst('sh -c', '$shell -c'),
        ]).timeout(timeout);
        return result.stdout as String;
      }, ['relative', '/bad/../path', root, ...List.filled(64, '/missing')]);
      expect(icons.keys, [root]);
      expect(icons[root]!.data!.contentAsBytes(), bytes);
    });
  }
}
