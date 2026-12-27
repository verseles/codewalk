import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/render_code_block.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

/// Long lines of code blocks wrap where the reader asks for it.
void main() {
  final long = 'final value = ${List.filled(12, 'compute()').join(' + ')};';
  const short = 'final x = 1;';
  String fenced(String code) => '```dart\n$code\n```';
  final wrapButton = find.byKey(const ValueKey('code-wrap'));
  final blocks = find.byType(RenderScrollableCodeBlock);
  Finder buttonOf(Finder block) =>
      find.descendant(of: block, matching: wrapButton);
  double height(WidgetTester tester, Finder block) =>
      tester.getSize(block).height;

  Future<AppPreferencesController> show(
    WidgetTester tester,
    Widget child, {
    FakeMetadataBackend? backend,
    Size size = const Size(360, 700),
    Locale? locale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final preferences = AppPreferencesController(
      store: V2MetadataStore(backend: backend ?? FakeMetadataBackend()),
    );
    addTearDown(preferences.dispose);
    await preferences.initialize();
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        builder: (context, child) => ListenableBuilder(
          listenable: preferences,
          builder: (context, _) => ChatAppearance(
            mathRendering: true,
            conversationTextScale: 1,
            wrapCode: preferences.wrapCode,
            onWrapCode: preferences.setWrapCode,
            child: child!,
          ),
        ),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
    return preferences;
  }

  Widget message(String source) => SingleChildScrollView(
    child: CanonicalMessageBody(source: source, complete: true),
  );

  testWidgets('only a block with a line that does not fit offers it', (
    tester,
  ) async {
    await show(tester, message('${fenced(long)}\n\n${fenced(short)}'));
    expect(buttonOf(blocks.first), findsOneWidget);
    expect(
      find.descendant(of: blocks.last, matching: find.byType(IconButton)),
      findsNWidgets(2),
    );
    expect(buttonOf(blocks.last), findsNothing);
    final copy = find.descendant(
      of: blocks.first,
      matching: find.byType(IconButton),
    );
    expect(tester.getSize(wrapButton), tester.getSize(copy.last));
    expect(tester.takeException(), isNull);
  });

  testWidgets('one tap wraps every block, is remembered and can be undone', (
    tester,
  ) async {
    final backend = FakeMetadataBackend();
    final source = [long, '$long // two', short].map(fenced).join('\n\n');
    final preferences = await show(tester, message(source), backend: backend);
    final l10n = V2Localizations.of(tester.element(blocks.first));
    final before = [for (var i = 0; i < 3; i++) height(tester, blocks.at(i))];
    expect(find.byTooltip(l10n.codeWrapLines), findsNWidgets(2));

    await tester.tap(wrapButton.first);
    await tester.pumpAndSettle();
    expect(height(tester, blocks.at(0)), greaterThan(before[0]));
    expect(height(tester, blocks.at(1)), greaterThan(before[1]));
    // The block that fits keeps its header and size.
    expect(height(tester, blocks.at(2)), before[2]);
    expect(buttonOf(blocks.at(2)), findsNothing);
    expect(find.byTooltip(l10n.codeUnwrapLines), findsNWidgets(2));
    await preferences.flush();
    expect(backend.values['cw2.settings.wrapCode'], isTrue);

    // Another run starts wrapped, and its button goes back.
    await tester.pumpWidget(const SizedBox.shrink());
    final again = await show(tester, message(source), backend: backend);
    expect(height(tester, blocks.at(0)), greaterThan(before[0]));
    await tester.tap(find.byTooltip(l10n.codeUnwrapLines).last);
    await tester.pumpAndSettle();
    expect([for (var i = 0; i < 3; i++) height(tester, blocks.at(i))], before);
    await again.flush();
    expect(backend.values.containsKey('cw2.settings.wrapCode'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wrapped code keeps its text, its colors and what Copy gives', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(tester, message(fenced(long)));
    TextSpan code() =>
        tester
                .widget<RichText>(
                  find.descendant(
                    of: find.byType(HighlightedCode),
                    matching: find.byType(RichText),
                  ),
                )
                .text
            as TextSpan;
    final before = code();
    // The keyword has its own color.
    Set<Color?> colors(InlineSpan span) => {
      span.style?.color,
      if (span case TextSpan(:final children?))
        for (final child in children) ...colors(child),
    };
    expect(colors(before).whereType<Color>().length, greaterThan(1));
    await tester.tap(wrapButton);
    await tester.pumpAndSettle();
    expect(code(), before);
    expect(code().toPlainText().trimRight(), long);
    await tester.tap(
      find.descendant(of: blocks, matching: find.byType(IconButton)).last,
    );
    await tester.pump();
    expect(copied?.trimRight(), long);
  });

  testWidgets('selected text of wrapped code has no added breaks', (
    tester,
  ) async {
    String? selected;
    await show(
      tester,
      SelectionArea(
        onSelectionChanged: (content) => selected = content?.plainText,
        child: message(fenced(long)),
      ),
    );
    await tester.tap(wrapButton);
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(HighlightedCode));
    final drag = await tester.startGesture(
      box.topLeft + const Offset(1, 4),
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(drag.removePointer);
    await tester.pump();
    await drag.moveTo(box.bottomRight - const Offset(1, 4));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(selected, isNotNull);
    // Only the break that ends the block's own text.
    expect(selected!.trim(), isNot(contains('\n')));
    expect(long, contains(selected!.trim()));
    expect(selected!.length, greaterThan(long.length ~/ 2));
  });

  testWidgets('a wider window that fits the lines drops the button', (
    tester,
  ) async {
    const code = 'final value = compute(1, 2, 3);';
    final preferences = await show(
      tester,
      message(fenced(code)),
      size: const Size(240, 700),
    );
    preferences.setWrapCode(true);
    await tester.pumpAndSettle();
    expect(wrapButton, findsOneWidget);
    tester.view.physicalSize = const Size(900, 700);
    await tester.pumpAndSettle();
    expect(wrapButton, findsNothing);
    tester.view.physicalSize = const Size(240, 700);
    await tester.pumpAndSettle();
    expect(wrapButton, findsOneWidget);
  });

  testWidgets('wrapped code reads left to right in Arabic', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, message(fenced(long)), locale: const Locale('ar'));
    final l10n = V2Localizations.of(tester.element(blocks));
    expect(l10n.codeWrapLines, isNot('Wrap lines'));
    // The tooltip is the button's name for a screen reader.
    expect(
      tester.getSemantics(wrapButton),
      isSemantics(isButton: true, tooltip: l10n.codeWrapLines),
    );
    await tester.tap(wrapButton);
    await tester.pumpAndSettle();
    expect(
      Directionality.of(tester.element(find.byType(HighlightedCode))),
      TextDirection.ltr,
    );
    expect(
      tester.getSemantics(wrapButton),
      isSemantics(isButton: true, tooltip: l10n.codeUnwrapLines),
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('the keyboard wraps, keeps its place and then skips the code', (
    tester,
  ) async {
    await show(tester, message(fenced(long)));
    final icon = find.descendant(of: wrapButton, matching: find.byType(Icon));
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(icon)).hasPrimaryFocus, isTrue);
    final code = Focus.of(
      tester.element(
        find.descendant(of: blocks, matching: find.byType(MouseRegion)).first,
      ),
    );
    expect(code.skipTraversal, isTrue);
  });

  group('the pressed block stays where it is', () {
    Widget list(ScrollController controller, List<String> sources) =>
        ListView.builder(
          controller: controller,
          itemCount: sources.length,
          itemBuilder: (context, index) => CanonicalMessageBody(
            key: ValueKey('m$index'),
            source: sources[index],
            complete: true,
          ),
        );
    Finder block(int index) =>
        find.descendant(of: find.byKey(ValueKey('m$index')), matching: blocks);

    testWidgets('while the blocks above it change height', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await show(
        tester,
        list(controller, [for (var i = 0; i < 20; i++) fenced('$long // $i')]),
      );
      controller.jumpTo(400);
      await tester.pumpAndSettle();
      final row = [
        for (var i = 0; i < 20; i++)
          if (block(i).evaluate().isNotEmpty &&
              tester.getTopLeft(block(i)).dy > 250)
            i,
      ].first;
      final top = tester.getTopLeft(block(row)).dy;
      await tester.tap(buttonOf(block(row)));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(401));
      expect(tester.getTopLeft(block(row)).dy, moreOrLessEquals(top));
      await tester.tap(buttonOf(block(row)));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(block(row)).dy, moreOrLessEquals(top));
    });

    testWidgets('also when their growth pushes it out of the list', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final tall = List.filled(4, long).join('\n');
      await show(
        tester,
        list(controller, [for (var i = 0; i < 20; i++) fenced('$tall // $i')]),
      );
      final row = [
        for (var i = 0; i < 20; i++)
          if (buttonOf(block(i)).evaluate().isNotEmpty &&
              tester.getBottomLeft(block(i)).dy < 700)
            i,
      ].last;
      final top = tester.getTopLeft(block(row)).dy;
      await tester.tap(buttonOf(block(row)));
      await tester.pumpAndSettle();
      // The three blocks above it grew by more than the window.
      expect(controller.offset, greaterThan(700));
      expect(tester.getTopLeft(block(row)).dy, moreOrLessEquals(top));
    });
  });
}
