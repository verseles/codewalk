import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

void main() {
  for (final shell in availableShells()) {
    test(
      '[${shell.name}] PNG project icons skip links and oversized files',
      () async {
        final h = TestHarness.create(shell, installClaude: false);
        addTearDown(h.dispose);
        final local = LocalClaudeShell(sh: shell.path, environment: h.env);
        final root = h.project.path;
        final web = Directory('$root/web')..createSync();
        const png =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        final image = File('${web.path}/favicon.png')
          ..writeAsBytesSync(base64Decode(png));
        final icons = await claudeProjectIcons(local, [h.home.path, root]);
        expect(icons.keys, [root]);
        expect(icons[root]!.data!.contentAsBytes(), base64Decode(png));
        image.renameSync('${h.home.path}/other.png');
        Link(image.path).createSync('${h.home.path}/other.png');
        File(
          '$root/favicon.png',
        ).writeAsBytesSync([...base64Decode(png), ...List.filled(48000, 0)]);
        expect(await claudeProjectIcons(local, [root]), isEmpty);
      },
    );
  }
}
