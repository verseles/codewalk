import 'dart:convert';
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

    test('$shell: caps total icon output at 256 KB', () async {
      final home = await Directory.systemTemp.createTemp('icon cap ');
      addTearDown(() => home.delete(recursive: true));
      final bytes = [137, 80, 78, 71, 13, 10, 26, 10, ...List.filled(47992, 0)];
      final roots = <String>[];
      for (var i = 1; i <= 6; i++) {
        final dir = await Directory('${home.path}/p$i').create();
        await File('${dir.path}/favicon.png').writeAsBytes(bytes);
        roots.add(dir.path);
      }
      String? raw;
      final icons = await readProjectIcons((rs, timeout) async {
        final command = shellCommand(projectIconsScript, rs);
        final result = await Process.run(shell, [
          '-c',
          command.replaceFirst('sh -c', '$shell -c'),
        ]).timeout(timeout);
        raw = result.stdout as String;
        return raw!;
      }, roots);
      expect(icons.length, 4);
      expect(utf8.encode(raw!).length, lessThanOrEqualTo(262144));
    });
  }
}
