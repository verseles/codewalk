import 'dart:io';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/files/project_file_editor.dart';
import 'package:codewalk/features/files/project_file_markdown.dart';
import 'package:codewalk/features/files/project_file_text.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';
import 'files_fakes.dart';

final _l = V2LocalizationsEn();
final _formatted = find.byType(ProjectFileMarkdownView);
final _toggle = find.byKey(const ValueKey('files-markdown-toggle'));
const _compact = Size(400, 800);

Finder _text(String text) => find.textContaining(text, findRichText: true);

/// The link of a Markdown file whose text is [text].
Future<void> _tapLink(WidgetTester tester, String text) async {
  await tester.tapOnText(find.textRange.ofSubstring(text));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a Markdown file opens formatted and the switch is remembered', (
    tester,
  ) async {
    useWindow(tester);
    final backend = FakeMetadataBackend();
    final prefs = AppPreferencesController(
      store: V2MetadataStore(backend: backend),
    );
    addTearDown(prefs.dispose);
    await prefs.initialize();
    final files = ProjectFake({'README.md': '# Hello\n\nSome *words*'});
    await openFrom(
      tester,
      (context) => showProjectFiles(
        context,
        files,
        file: 'README.md',
        preferences: prefs,
      ),
    );
    expect(_formatted, findsOneWidget);
    expect(_text('# Hello'), findsNothing);
    expect(_text('Hello'), findsOneWidget);
    expect(prefs.markdownSource, isFalse);

    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    await prefs.flush();
    expect(backend.values['cw2.settings.markdownSource'], isTrue);
    expect(_formatted, findsNothing);
    expect(_text('# Hello'), findsOneWidget);

    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    await prefs.flush();
    expect(backend.values.containsKey('cw2.settings.markdownSource'), isFalse);
    expect(_formatted, findsOneWidget);
  });

  testWidgets('the unsaved draft shows formatted and undo survives', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({'README.md': 'first'});
    await openFrom(
      tester,
      (context) => showProjectFiles(
        context,
        files,
        file: 'README.md',
        writer: WriterFake(files),
        writesEnabled: true,
      ),
    );
    // Without changes the formatted view has no Save bar.
    expect(find.byKey(const ValueKey('files-save')), findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    for (final draft in ['# earlier', '# second']) {
      await tester.enterText(
        find.descendant(
          of: find.byType(ProjectFileEditor),
          matching: find.byType(EditableText),
        ),
        draft,
      );
      // The history takes an entry after a moment.
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(_formatted, findsOneWidget);
    expect(_text('second'), findsOneWidget);
    expect(find.byKey(const ValueKey('files-save')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files-undo')));
    await tester.pumpAndSettle();
    expect(_text('earlier'), findsOneWidget);
    expect(_text('second'), findsNothing);
  });

  testWidgets('a file opened blank stays in its source while it is written', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({'new.md': ''});
    await openFrom(
      tester,
      (context) => showProjectFiles(
        context,
        files,
        file: 'new.md',
        writer: WriterFake(files),
        writesEnabled: true,
      ),
    );
    expect(_formatted, findsNothing);
    expect(_toggle, findsNothing);
    await tester.enterText(
      find.descendant(
        of: find.byType(ProjectFileEditor),
        matching: find.byType(EditableText),
      ),
      '# a',
    );
    await tester.pumpAndSettle();
    expect(_formatted, findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(_formatted, findsOneWidget);
  });

  testWidgets('a link to a line opens the source and keeps the choice', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({'README.md': '# Hello\n\ntwo'});
    await openFrom(
      tester,
      (context) =>
          showProjectFiles(context, files, file: 'README.md', initialLine: 3),
    );
    expect(_formatted, findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(_formatted, findsOneWidget);
  });

  testWidgets('its links open project files from its own folder', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({
      'docs/README.md':
          'Go [up](../a.md), [code](../lib/x.dart#L2), '
          '[docs/a.md](docs/a.md), [`docs/b.md`](docs/a.md), '
          '[pictures](img/), run lib/x.dart.',
      'docs/img/p.png': pngBytes,
      'docs/docs/a.md': 'nested one',
      'docs/a.md': 'root one',
      'a.md': 'the upper file',
      'lib/x.dart': 'void main() {}\nvar x;',
    });
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'docs/README.md'),
    );
    // Paths in labels follow their link: only the bare one is a file link.
    expect(find.byType(FilePathLink), findsOneWidget);
    await _tapLink(tester, 'up');
    expect(_text('the upper file'), findsOneWidget);
    expect(files.reads.last.$1, 'a.md');

    await tester.tap(find.byKey(const ValueKey('files-tab-docs/README.md')));
    await tester.pumpAndSettle();
    await _tapLink(tester, 'docs/a.md');
    expect(files.reads.last.$1, 'docs/docs/a.md');
    // The tree shows the file it opened.
    expect(
      find.byKey(const ValueKey('files-entry-docs/docs/a.md')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('files-tab-docs/README.md')));
    await tester.pumpAndSettle();
    await _tapLink(tester, 'docs/b.md');
    expect(
      tester
          .widget<ProjectFileMarkdownView>(find.byType(ProjectFileMarkdownView))
          .path,
      'docs/docs/a.md',
    );

    await tester.tap(find.byKey(const ValueKey('files-tab-docs/README.md')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilePathLink));
    await tester.pumpAndSettle();
    expect(files.reads.last.$1, 'lib/x.dart');

    await tester.tap(find.byKey(const ValueKey('files-tab-docs/README.md')));
    await tester.pumpAndSettle();
    await _tapLink(tester, 'pictures');
    expect(
      find.byKey(const ValueKey('files-entry-docs/img/p.png')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('at the root a label path still follows its link', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({
      'README.md': '[lib/a.dart](lib/b.dart)',
      'lib/a.dart': 'a',
      'lib/b.dart': 'b',
    });
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'README.md'),
    );
    await _tapLink(tester, 'lib/a.dart');
    expect(files.reads.last.$1, 'lib/b.dart');
  });

  testWidgets('compact: a folder link shows the tree', (tester) async {
    useWindow(tester, size: _compact);
    final files = ProjectFake({'README.md': '[code](lib/)', 'lib/a.dart': 'a'});
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'README.md'),
    );
    await _tapLink(tester, 'code');
    expect(_formatted, findsNothing);
    expect(
      find.byKey(const ValueKey('files-entry-lib/a.dart')),
      findsOneWidget,
    );
  });

  for (final size in [_compact, const Size(1200, 800)]) {
    testWidgets('a link out of the project reads nothing at $size', (
      tester,
    ) async {
      useWindow(tester, size: size);
      final files = ProjectFake({'README.md': '[out](../../etc/passwd)'});
      await openFrom(
        tester,
        (context) => showProjectFiles(context, files, file: 'README.md'),
      );
      final before = files.reads.length;
      await _tapLink(tester, 'out');
      expect(files.reads.length, before);
      // The message shows once, in the dialog.
      expect(
        find.descendant(
          of: find.byType(ProjectFilesView),
          matching: find.text(_l.chatMessageUnableToOpenLink),
        ),
        findsOneWidget,
      );
      expect(find.text(_l.chatMessageUnableToOpenLink), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });
  }

  testWidgets('a place in the same document goes nowhere, in silence', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({'README.md': '[below](#usage)'});
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'README.md'),
    );
    await _tapLink(tester, 'below');
    expect(find.byType(SnackBar), findsNothing);
    expect(files.reads, hasLength(1));
  });

  testWidgets('a folder link deeper than any tree is refused', (tester) async {
    useWindow(tester, size: _compact);
    final files = ProjectFake({'README.md': '[deep](${'a/' * 5000})'});
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'README.md'),
    );
    await _tapLink(tester, 'deep');
    expect(find.text(_l.chatMessageUnableToOpenLink), findsOneWidget);
    // The document stays open: nothing was shown in its place.
    expect(_formatted, findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a formatted file builds no source until it is shown', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({'README.md': '# Hello'});
    await openFrom(
      tester,
      (context) => showProjectFiles(
        context,
        files,
        file: 'README.md',
        writer: WriterFake(files),
        writesEnabled: true,
      ),
    );
    final source = find.byType(ProjectFileEditor, skipOffstage: false);
    expect(_formatted, findsOneWidget);
    expect(source, findsNothing);
    await tester.tap(_toggle);
    await tester.pumpAndSettle();
    expect(source, findsOneWidget);
  });

  testWidgets('its pictures come from its folder and never from a host', (
    tester,
  ) async {
    useWindow(tester);
    final fetcher = FetcherFake();
    final http = NoHttp();
    final previous = HttpOverrides.current;
    HttpOverrides.global = http;
    addTearDown(() => HttpOverrides.global = previous);
    final files = ProjectFake({
      'docs/README.md':
          '![local](img/p.png?raw=true)\n\nand\n\n'
          '![remote](https://tracker.test/pixel.png)\n\n'
          'inline ![chip](https://tracker.test/chip.png) too\n\n'
          '![outside](../../secret.png)\n\n'
          '<img src="https://tracker.test/html.png">\n\n'
          '```svg\n<svg xmlns="http://www.w3.org/2000/svg" '
          'xmlns:xlink="http://www.w3.org/1999/xlink" width="4" height="4">'
          '<image xlink:href="https://tracker.test/svg.png" width="4" '
          'height="4"/></svg>\n```\n',
      'docs/img/p.png': pngBytes,
    });
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'docs/README.md'),
      providers: [Provider<ExternalImageFetcher?>.value(value: fetcher)],
    );
    expect(
      [for (final read in files.reads) read.$1],
      ['docs/README.md', 'docs/img/p.png'],
    );
    expect(fetcher.fetched, isEmpty);
    expect(http.clients, 0);
    expect(find.text(_l.markdownImageOpenExternal), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file too long to format shows its source and says so', (
    tester,
  ) async {
    useWindow(tester);
    final files = ProjectFake({
      'long.md': '${List.filled(63999, 'a').join()}\nb',
      'fits.md': '${List.filled(6399, 'a').join()}\nb',
    });
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'long.md'),
    );
    expect(_formatted, findsNothing);
    expect(_toggle, findsNothing);
    expect(find.text(_l.filesTooLongFormatted), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files-entry-fits.md')));
    await tester.pumpAndSettle();
    expect(_formatted, findsOneWidget);
    expect(find.text(_l.filesTooLongFormatted), findsNothing);
  });

  testWidgets('a cut file says so above the formatted view', (tester) async {
    useWindow(tester);
    // More lines than the viewer keeps, and too large to edit.
    final files = ProjectFake({
      'cut.md':
          '# Top\n${'\n' * ProjectFileText.maxLines}'
          '${'x' * ProjectFileText.maxEditableBytes}',
    });
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'cut.md'),
    );
    expect(_formatted, findsOneWidget);
    expect(find.text(_l.filesTruncated), findsOneWidget);
  });

  testWidgets('frontmatter shows as data', (tester) async {
    useWindow(tester);
    final files = ProjectFake({'a.md': '---\ntitle: A\n---\n# Hi'});
    await openFrom(
      tester,
      (context) => showProjectFiles(context, files, file: 'a.md'),
    );
    expect(
      tester
          .widget<MarkdownContent>(
            find.descendant(
              of: _formatted,
              matching: find.byType(MarkdownContent),
            ),
          )
          .source,
      startsWith('```yaml\ntitle: A\n```'),
    );
    expect(_text('title'), findsOneWidget);
  });
}
