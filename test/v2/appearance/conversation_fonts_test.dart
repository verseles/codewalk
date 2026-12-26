import 'dart:async';
import 'dart:io';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/sessions/session_request_details.dart';
import 'package:codewalk/features/sessions/session_script_details.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/features/sessions/session_tool_result.dart';
import 'package:codewalk/features/settings/appearance_settings_page.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/mermaid_flowchart_view.dart';
import 'package:codewalk/shared/rendering/message_render_budget.dart';
import 'package:codewalk/shared/rendering/render_mermaid_block.dart';
import 'package:codewalk/shared/rendering/reply_code.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:codewalk/shared/theme/conversation_font_loader.dart';
import 'package:codewalk/shared/theme/conversation_fonts.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mermaid_core/mermaid_core.dart' show RenderScene;
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

const _flex = 'Roboto Flex';
const _neon = 'Monaspace Neon NF';

/// The style [text] is drawn in, its spans' inheritance resolved.
TextStyle _drawn(WidgetTester tester, String text) {
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    final at = rich.text.toPlainText().indexOf(text);
    if (at < 0) continue;
    TextStyle? found;
    var offset = 0;
    void visit(InlineSpan span, TextStyle inherited) {
      if (span is! TextSpan) return;
      final style = inherited.merge(span.style);
      final length = span.text?.length ?? 0;
      if (at >= offset && at < offset + length) found = style;
      offset += length;
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }

    visit(rich.text, const TextStyle());
    if (found != null) return found!;
  }
  throw StateError('"$text" is not drawn');
}

/// The style of the selectable source that starts with [text].
TextStyle _source(WidgetTester tester, String text) => tester
    .widgetList<SelectableText>(find.byType(SelectableText))
    .firstWhere((source) => source.data!.startsWith(text))
    .style!;

/// Math and a diagram that cannot be drawn, so their sources show.
final _undrawn =
    'x \$\\nocommand{a}\$ y\n\n\$\$\n\\nocommand{b}\n\$\$\n\n'
    '<b>\$\\nocommand{c}\$</b>\n\n'
    '```mermaid\ngraph TD\n${'%% long\n' * 1100}```';

final _fullscreen = find.byKey(const ValueKey('mermaid-fullscreen-open'));

double? _opsz(TextStyle style) =>
    style.fontVariations?.where((v) => v.axis == 'opsz').firstOrNull?.value;

Widget _app(
  Widget child, {
  double scale = 1,
  ConversationTextFont textFont = ConversationTextFont.robotoFlex,
  ConversationCodeFont codeFont = ConversationCodeFont.monaspaceNeon,
}) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  // Above the navigator, as in the app, so pushed pages have it too.
  builder: (_, app) => ChatAppearance(
    mathRendering: true,
    conversationTextScale: scale,
    textFont: textFont,
    codeFont: codeFont,
    child: app!,
  ),
  home: Scaffold(
    body: ConversationTextScale(child: SingleChildScrollView(child: child)),
  ),
);

const _body = CanonicalMessageBody(
  source:
      '# Heading\n\nplain **strong** *slanted* `inline` x<sup>raised</sup>\n\n'
      '```dart\nfinal a = 1;\n```\n\n```\nuntagged\n```',
  complete: true,
  bodyStyle: TextStyle(fontFamily: 'Roboto', fontSize: 16),
);

ShellRun _shell() => ShellRun(
  meta: ItemMeta(
    id: const ItemId('shell'),
    generation: 'g',
    status: const OpenValue.known(ItemStatus.completed),
    source: SourceProvenance(
      harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
      version: '1',
      nativeType: 'test',
    ),
  ),
  command: 'git status',
  exitCode: 0,
  shellStatus: const OpenValue.known(ShellStatus.exited),
);

/// Answers each font file when the test says so.
class _Files extends CachingAssetBundle {
  final asked = <String>[];
  var _answer = Completer<ByteData>();

  void deliver() => _answer.complete(ByteData(4));
  void fail() {
    _answer.completeError(FlutterError('no network'));
    _answer = Completer();
  }

  @override
  Future<ByteData> load(String key) {
    asked.add(key);
    return _answer.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('preferences', () {
    AppPreferencesController controller(FakeMetadataBackend backend) {
      final p = AppPreferencesController(
        store: V2MetadataStore(backend: backend),
      );
      addTearDown(p.dispose);
      return p;
    }

    test('an existing install gets the bundled fonts, unwritten', () async {
      final backend = FakeMetadataBackend()
        ..values['cw2.settings.themeMode'] = 'dark';
      final p = controller(backend);
      await p.initialize();
      expect(p.textFont, ConversationTextFont.robotoFlex);
      expect(p.codeFont, ConversationCodeFont.monaspaceNeon);
      expect(backend.values, isNot(contains('cw2.settings.textFont')));
      expect(backend.values, isNot(contains('cw2.settings.codeFont')));
    });

    test('each choice is kept apart; the default is unwritten', () async {
      final backend = FakeMetadataBackend();
      final first = controller(backend);
      await first.initialize();
      first.setTextFont(ConversationTextFont.system);
      await first.flush();
      expect(backend.values['cw2.settings.textFont'], 'system');
      expect(backend.values, isNot(contains('cw2.settings.codeFont')));

      final second = controller(backend);
      await second.initialize();
      expect(second.textFont, ConversationTextFont.system);
      expect(second.codeFont, ConversationCodeFont.monaspaceNeon);
      second
        ..setTextFont(ConversationTextFont.robotoFlex)
        ..setCodeFont(ConversationCodeFont.system);
      await second.flush();
      expect(backend.values, isNot(contains('cw2.settings.textFont')));
      expect(backend.values['cw2.settings.codeFont'], 'system');

      final third = controller(backend);
      await third.initialize();
      expect(third.codeFont, ConversationCodeFont.system);
    });

    test('an unknown stored font keeps the default', () async {
      final backend = FakeMetadataBackend()
        ..values['cw2.settings.textFont'] = 'comic'
        ..values['cw2.settings.codeFont'] = 7;
      final p = controller(backend);
      await p.initialize();
      expect(p.textFont, ConversationTextFont.robotoFlex);
      expect(p.codeFont, ConversationCodeFont.monaspaceNeon);
    });

    testWidgets('Appearance changes each font', (tester) async {
      final p = controller(FakeMetadataBackend());
      await p.initialize();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: p,
          child: const MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
            home: Scaffold(body: AppearanceSettingsPage()),
          ),
        ),
      );
      Future<void> pickSystem(String field) async {
        await tester.scrollUntilVisible(find.byKey(ValueKey(field)), 200);
        await tester.ensureVisible(find.byKey(ValueKey(field)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey(field)));
        await tester.pumpAndSettle();
        await tester.tap(find.text('System font').last);
        await tester.pumpAndSettle();
      }

      await pickSystem('settings_text_font_robotoFlex');
      expect(p.textFont, ConversationTextFont.system);
      expect(p.codeFont, ConversationCodeFont.monaspaceNeon);
      await pickSystem('settings_code_font_monaspaceNeon');
      expect(p.codeFont, ConversationCodeFont.system);
    });
  });

  group('loading', () {
    late _Files files;
    late List<String> registered;
    late ConversationFontLoader loader;
    // Made inside each test, whose clock then runs its futures.
    void prepare() {
      files = _Files();
      registered = [];
      loader = ConversationFontLoader(
        bundle: files,
        register: (family, faces) async =>
            registered.add('$family ${faces.length}'),
      );
    }

    Future<AppPreferencesController> start(
      WidgetTester tester, {
      Map<String, Object> saved = const {},
    }) async {
      prepare();
      final graph = createAppDependencies(
        metadataStore: V2MetadataStore(
          backend: FakeMetadataBackend()..values.addAll(saved),
        ),
        conversationFonts: loader,
      );
      await graph.preferences.initialize();
      await tester.pumpWidget(CodeWalkV2Bootstrap(dependencies: graph));
      return graph.preferences;
    }

    (ConversationTextFont, ConversationCodeFont) shown(WidgetTester tester) {
      final appearance = tester.widget<ChatAppearance>(
        find.byType(ChatAppearance),
      );
      return (appearance.textFont, appearance.codeFont);
    }

    const system = (ConversationTextFont.system, ConversationCodeFont.system);
    const bundled = (
      ConversationTextFont.robotoFlex,
      ConversationCodeFont.monaspaceNeon,
    );
    const bothSystem = {
      'cw2.schema': 1,
      'cw2.settings.textFont': 'system',
      'cw2.settings.codeFont': 'system',
    };

    testWidgets('the first frame has the system fonts, then the bundled', (
      tester,
    ) async {
      await start(tester);
      expect(shown(tester), system);
      expect(files.asked, hasLength(2));
      await tester.pump(const Duration(seconds: 5));
      expect(shown(tester), system);
      files.deliver();
      await tester.pumpAndSettle();
      expect(shown(tester), bundled);
      expect(registered, unorderedEquals(['$_flex 1', '$_neon 1']));
    });

    testWidgets('a failed load keeps the system fonts, and is tried again', (
      tester,
    ) async {
      final p = await start(tester);
      files.fail();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shown(tester), system);
      expect(registered, isEmpty);
      expect(p.textFont, ConversationTextFont.robotoFlex);
      p.setMathRendering(false);
      expect(files.asked, hasLength(4));
      files.deliver();
      await tester.pumpAndSettle();
      expect(shown(tester), bundled);
    });

    testWidgets('system fonts load nothing until one is chosen', (
      tester,
    ) async {
      final p = await start(tester, saved: bothSystem);
      await tester.pumpAndSettle();
      expect(files.asked, isEmpty);
      p.setCodeFont(ConversationCodeFont.monaspaceNeon);
      expect(files.asked, ConversationFontLoader.files[_neon]);
      files.deliver();
      await tester.pumpAndSettle();
      expect(shown(tester), (
        ConversationTextFont.system,
        ConversationCodeFont.monaspaceNeon,
      ));
      expect(registered, ['$_neon 1']);
      // Back and forth asks for nothing more.
      p
        ..setCodeFont(ConversationCodeFont.system)
        ..setCodeFont(ConversationCodeFont.monaspaceNeon);
      expect(files.asked, hasLength(1));
    });

    test('nothing is registered once the app is gone', () async {
      prepare();
      final use = loader.use(bundled.$1, bundled.$2);
      loader.dispose();
      files.deliver();
      await use;
      expect(registered, isEmpty);
      expect(loader.text(bundled.$1), system.$1);
    });

    test('a font registered as the app goes is not ready', () async {
      prepare();
      final registering = Completer<void>();
      final late = ConversationFontLoader(
        bundle: files,
        register: (_, _) => registering.future,
      );
      final use = late.use(bundled.$1, system.$2);
      files.deliver();
      await pumpEventQueue();
      late.dispose();
      registering.complete();
      await use;
      expect(late.text(bundled.$1), system.$1);
    });

    test('natively they are ready before the app starts', () async {
      prepare();
      files.deliver();
      final graph = await loadAppDependencies(
        metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
        conversationFonts: loader,
      );
      addTearDown(graph.dispose);
      expect(loader.text(bundled.$1), bundled.$1);
      expect(loader.code(bundled.$2), bundled.$2);
    });
  });

  group('a message', () {
    testWidgets('has its text in Roboto Flex and its code in Neon', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_body));
      for (final text in ['Heading', 'plain', 'strong', 'slanted', 'raised']) {
        expect(_drawn(tester, text).fontFamily, _flex, reason: text);
      }
      expect(_drawn(tester, 'strong').fontWeight, FontWeight.bold);
      for (final text in ['inline', 'final', 'untagged', 'dart']) {
        final style = _drawn(tester, text);
        expect(style.fontFamily, _neon, reason: text);
        // What the font lacks comes from the system's monospace.
        expect(style.fontFamilyFallback, ['monospace'], reason: text);
        expect(style.fontFeatures, const [FontFeature.disable('liga')]);
      }
    });

    testWidgets('follows its size with the optical size', (tester) async {
      await tester.pumpWidget(_app(_body));
      expect(_opsz(_drawn(tester, 'plain')), 16);
      expect(_opsz(_drawn(tester, 'strong')), 16);
      expect(_opsz(_drawn(tester, 'raised')), 12);
      expect(_opsz(_drawn(tester, 'Heading')), 24);
      await tester.pumpWidget(_app(_body, scale: 1.5));
      expect(_opsz(_drawn(tester, 'plain')), 24);
      expect(_opsz(_drawn(tester, 'raised')), 18);
      expect(_opsz(_drawn(tester, 'Heading')), 36);
    });

    testWidgets('changes to the system fonts at once, each apart', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_body));
      await tester.pumpWidget(
        _app(_body, textFont: ConversationTextFont.system),
      );
      expect(_drawn(tester, 'plain').fontFamily, 'Roboto');
      expect(_opsz(_drawn(tester, 'plain')), isNull);
      expect(_drawn(tester, 'final').fontFamily, _neon);
      await tester.pumpWidget(
        _app(_body, codeFont: ConversationCodeFont.system),
      );
      expect(_drawn(tester, 'plain').fontFamily, _flex);
      for (final text in ['inline', 'final', 'untagged']) {
        expect(_drawn(tester, text).fontFamily, 'monospace', reason: text);
        expect(_drawn(tester, text).fontFeatures, isNull, reason: text);
      }
    });
  });

  testWidgets('text outside the Markdown has the text font without a style of '
      'its own', (tester) async {
    // The missing start of a message.
    await tester.pumpWidget(
      _app(
        const CanonicalMessageBody(
          source: 'reasoning',
          complete: true,
          prefixMissing: true,
        ),
        scale: 1.5,
      ),
    );
    for (final text in ['…', 'reasoning']) {
      expect(_drawn(tester, text).fontFamily, _flex, reason: text);
      expect(_opsz(_drawn(tester, text)), 21, reason: text);
    }
    // A message too long for Markdown.
    final long = 'long ${'x' * MessageRenderBudget.richRenderMaxChars}';
    await tester.pumpWidget(
      _app(CanonicalMessageBody(source: long, complete: true), scale: 1.5),
    );
    expect(_drawn(tester, 'long').fontFamily, _flex);
    expect(_opsz(_drawn(tester, 'long')), 21);
    // The same in a side question's answer, drawn without that body.
    await tester.pumpWidget(
      _app(ConversationFonts(child: MarkdownContent(source: long)), scale: 1.5),
    );
    expect(_drawn(tester, 'long').fontFamily, _flex);
    expect(_opsz(_drawn(tester, 'long')), 21);
  });

  testWidgets('an offered reply has the optical size of its own size', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        CanonicalMessageBody(
          source: 'Choose $replyCodeMark`yes`',
          complete: true,
          bodyStyle: const TextStyle(fontSize: 20),
          onReply: (_) {},
        ),
      ),
    );
    final reply = _drawn(tester, 'yes');
    expect(reply.fontFamily, _flex);
    expect(reply.fontSize, 17);
    expect(_opsz(reply), 17);
  });

  testWidgets('a note has the text font closed and open', (tester) async {
    await tester.pumpWidget(
      _app(const SessionLightNote(text: 'noted'), scale: 1.5),
    );
    final closed = _drawn(tester, 'noted');
    await tester.tap(find.text('noted'));
    await tester.pumpAndSettle();
    expect(find.byType(CanonicalMessageBody), findsOneWidget);
    final open = _drawn(tester, 'noted');
    for (final style in [closed, open]) {
      expect(style.fontFamily, _flex);
      // 12, by the scale of [_app] and by the note's own.
      expect(_opsz(style), closeTo(27, 1e-9));
    }
    // A plain one is the interface's.
    await tester.pumpWidget(
      _app(
        const SessionLightNote(key: ValueKey(1), text: 'plain', rich: false),
      ),
    );
    expect(_drawn(tester, 'plain').fontFamily, isNot(_flex));
  });

  testWidgets('the speed and time of an answer keep the interface font', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const CanonicalMessageBody(
          source: 'answer',
          complete: true,
          trailingText: '138 tok/s',
          trailingStyle: TextStyle(fontSize: 12),
        ),
      ),
    );
    expect(_drawn(tester, 'answer').fontFamily, _flex);
    expect(_drawn(tester, '138 tok/s').fontFamily, isNot(_flex));
  });

  group('source that cannot be drawn', () {
    for (final (where, body, font) in [
      (
        'the code font in a conversation',
        CanonicalMessageBody(source: _undrawn, complete: true),
        _neon,
      ),
      (
        "the system's in Files",
        MarkdownContent(
          source: _undrawn,
          allowBasicHtml: true,
          enableMath: true,
          enableMermaid: true,
        ),
        'monospace',
      ),
    ]) {
      testWidgets('has $where', (tester) async {
        await tester.pumpWidget(_app(body));
        for (final text in [
          r'\nocommand{a}',
          r'\nocommand{b}',
          r'\nocommand{c}',
          'graph TD',
        ]) {
          expect(_source(tester, text).fontFamily, font, reason: text);
        }
      });
    }
  });

  group('a diagram opened full screen', () {
    const diagram = '```mermaid\ngraph TD\nA-->B\n```';
    MermaidFullscreenPage page(WidgetTester tester) =>
        tester.widget(find.byType(MermaidFullscreenPage));
    RenderScene shown(WidgetTester tester) => tester
        .widget<MermaidFlowchartView>(find.byType(MermaidFlowchartView))
        .scene;

    testWidgets('keeps the conversation fonts and its layout', (tester) async {
      await tester.pumpWidget(
        _app(
          const CanonicalMessageBody(source: diagram, complete: true),
          scale: 1.5,
        ),
      );
      await tester.tap(_fullscreen);
      await tester.pumpAndSettle();
      expect(page(tester).flowTheme!.fontFamily, _flex);
      expect(page(tester).codeFont, ConversationCodeFont.monaspaceNeon);
      expect(shown(tester), same(page(tester).flow));
      // Its bar is the interface's.
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(RichText),
      );
      expect(
        tester
            .widgetList<RichText>(title)
            .map((text) => text.text.style?.fontFamily),
        isNot(contains(_flex)),
      );
    });

    testWidgets('from Files keeps the fonts of Files', (tester) async {
      await tester.pumpWidget(
        _app(const MarkdownContent(source: diagram, enableMermaid: true)),
      );
      await tester.tap(_fullscreen);
      await tester.pumpAndSettle();
      expect(page(tester).flowTheme!.fontFamily, isNot(_flex));
      expect(page(tester).codeFont, ConversationCodeFont.system);
      expect(shown(tester), same(page(tester).flow));
    });

    testWidgets('shows its source in the font it was opened with', (
      tester,
    ) async {
      for (final font in ConversationCodeFont.values) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            home: MermaidFullscreenPage(
              key: ValueKey(font),
              code: 'graph TD\n${'%% long\n' * 1100}',
              codeFont: font,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          _source(tester, 'graph TD').fontFamily,
          font == ConversationCodeFont.system ? 'monospace' : _neon,
        );
      }
    });
  });

  testWidgets("a request's parts have the code font only in a conversation", (
    tester,
  ) async {
    const command = {'command': 'git push'};
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            RequestBlocks(
              keyId: 'r',
              details: RequestDetails.of(
                InteractionRequest(
                  id: const InteractionId('r'),
                  owner: const SessionOwner(
                    SessionRef(HostId('h'), HarnessInstanceId('i'), 's'),
                  ),
                  kind: const OpenValue.known(InteractionKind.permission),
                  title: 'x',
                  subject: CanonicalValue(command),
                ),
              ),
            ),
            ScriptCalls(
              calls: NestedCalls(
                calls: [
                  NestedCall(
                    index: 0,
                    name: 'read',
                    status: ItemStatus.completed,
                    input: CanonicalValue(const {'path': 'notes.txt'}),
                  ),
                ],
                total: 1,
                failed: 0,
              ),
            ),
            // As Manage uses it.
            RequestBlock(
              label: 'Work',
              part: RequestPart('make backup'),
              moreKey: const ValueKey('more'),
            ),
          ],
        ),
      ),
    );
    expect(_drawn(tester, 'git push').fontFamily, _neon);
    expect(_drawn(tester, 'make backup').fontFamily, 'monospace');
    await tester.tap(find.text('read'));
    await tester.pumpAndSettle();
    expect(_drawn(tester, 'notes.txt').fontFamily, _neon);
  });

  testWidgets('a shell row has its command in the code font', (tester) async {
    await tester.pumpWidget(_app(SessionToolResult(item: _shell())));
    expect(_drawn(tester, 'git status').fontFamily, _neon);
  });

  testWidgets('Markdown outside the conversation keeps its fonts', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const MarkdownContent(
          source: 'plain `inline`\n\n```dart\nfinal a = 1;\n```',
          enableCodeHighlight: true,
        ),
      ),
    );
    expect(_drawn(tester, 'plain').fontFamily, isNot(_flex));
    expect(_drawn(tester, 'inline').fontFamily, 'monospace');
    expect(_drawn(tester, 'final').fontFamily, 'monospace');
  });

  group('the bundled files', () {
    setUpAll(() async {
      Future<void> load(String family, Iterable<String> files) {
        final loader = FontLoader(family);
        for (final file in files) {
          final bytes = File(file).readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        return loader.load();
      }

      // Under other names, so the other tests keep the test font.
      for (final MapEntry(key: family, value: files)
          in ConversationFontLoader.files.entries) {
        await load('$family test', files);
      }
    });
    double width(TextStyle style, [String text = 'Handgloves 0123']) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      addTearDown(painter.dispose);
      return painter.width;
    }

    // If Flutter starts applying it, `_optical` can go.
    test('Flutter leaves the optical size to us, not the weight', () {
      const plain = TextStyle(fontFamily: '$_flex test', fontSize: 40);
      TextStyle opsz(double value) =>
          plain.copyWith(fontVariations: [FontVariation.opticalSize(value)]);
      expect(width(plain), width(opsz(14)));
      expect(width(opsz(40)), lessThan(width(plain)));
      expect(
        width(opsz(40).copyWith(fontWeight: FontWeight.w700)),
        greaterThan(width(opsz(40))),
      );
    });

    test('code keeps one width, icons included', () {
      const code = TextStyle(fontFamily: '$_neon test', fontSize: 20);
      final cell = width(code, 'i');
      expect(cell, closeTo(12.4, 0.01));
      expect(width(code, 'W'), cell);
      expect(width(code, '\ue0a0'), cell);
      expect(width(code.copyWith(fontWeight: FontWeight.w700), 'i'), cell);
    });

    test('their licenses are registered', () async {
      registerFontLicenses();
      final entries = await LicenseRegistry.licenses
          .where(
            (entry) =>
                entry.packages.contains(_flex) ||
                entry.packages.contains(_neon),
          )
          .toList();
      expect(entries, hasLength(2));
      for (final entry in entries) {
        expect(
          entry.paragraphs.map((p) => p.text).join(' '),
          contains('SIL OPEN FONT LICENSE Version 1.1'),
        );
      }
    });
  });
}
