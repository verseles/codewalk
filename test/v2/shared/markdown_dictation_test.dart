import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/message_render_budget.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

ItemMeta _meta(String type) => ItemMeta(
  id: ItemId('test/$type'),
  generation: 'g1',
  status: const OpenValue.known(ItemStatus.completed),
  source: SourceProvenance(
    harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
    version: '2.0.22',
    nativeType: type,
  ),
);

UserInput _user(String text) => UserInput(
  meta: _meta('user'),
  text: text,
  delivery: const OpenValue.known(DeliveryState.delivered),
);

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: Scaffold(body: child),
  ),
);

/// All the text drawn, placeholders included.
String _drawn(WidgetTester tester) => tester
    .renderObjectList<RenderParagraph>(find.byType(RichText))
    .map((paragraph) => paragraph.text.toPlainText())
    .join('\n');

/// The user's bubble draws the app's microphone in the place of the mark a
/// dictated message starts with (#659).
void main() {
  final mic = find.byIcon(Symbols.mic);

  testWidgets('the icon takes the place of the emoji, in the text\'s color', (
    tester,
  ) async {
    for (final text in ['🎙️ fix **it**', '\u{1F399} fix it', '🎙️fix it']) {
      await _pump(tester, SessionTimelineTile(item: _user(text)));
      expect(mic, findsOneWidget, reason: text);
      final drawn = _drawn(tester);
      expect(drawn, isNot(contains('\u{1F399}')));
      expect(drawn, isNot(contains('\uE001')));
      expect(drawn, contains('fix it'));
      final body = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(CanonicalMessageBody),
          matching: find.textContaining('fix', findRichText: true),
        ),
      );
      Color? color;
      body.text.visitChildren((span) {
        color ??= span is TextSpan && span.text != null
            ? span.style?.color
            : null;
        return color == null;
      });
      expect(tester.widget<Icon>(mic).color, color);
      expect(tester.widget<Icon>(mic).fill, isNot(1));
    }
  });

  testWidgets('a block after the mark stays a block', (tester) async {
    await _pump(tester, SessionTimelineTile(item: _user('🎙️\n\n> quoted')));
    expect(mic, findsOneWidget);
    expect(_drawn(tester), isNot(contains('> quoted')));
    expect(
      tester.getTopLeft(mic).dy,
      lessThan(
        tester.getTopLeft(find.textContaining('quoted', findRichText: true)).dy,
      ),
    );

    await _pump(
      tester,
      SessionTimelineTile(item: _user('🎙️\n\n- one\n- two')),
    );
    expect(mic, findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));
  });

  testWidgets('a microphone elsewhere or in an answer stays an emoji', (
    tester,
  ) async {
    await _pump(tester, SessionTimelineTile(item: _user('we are on 🎙️ air')));
    expect(mic, findsNothing);
    expect(_drawn(tester), contains('🎙️'));

    await _pump(
      tester,
      SessionTimelineTile(
        item: AssistantText(
          meta: _meta('assistant'),
          text: '🎙️ on air',
          complete: true,
        ),
      ),
    );
    expect(mic, findsNothing);
    expect(_drawn(tester), contains('🎙️'));
  });

  testWidgets('a message too long to draw rich keeps the emoji', (
    tester,
  ) async {
    await _pump(
      tester,
      SingleChildScrollView(
        child: SessionTimelineTile(
          item: _user(
            '🎙️ ${'a' * (MessageRenderBudget.richRenderMaxChars + 1)}',
          ),
        ),
      ),
    );
    expect(mic, findsNothing);
    expect(_drawn(tester), contains('🎙️'));
  });

  testWidgets('a screen reader hears that the message was dictated', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, SessionTimelineTile(item: _user('🎙️ fix it')));
    expect(find.bySemanticsLabel(RegExp('Dictated')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('a selection copies the words alone', (tester) async {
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
    await _pump(
      tester,
      const SelectionArea(
        child: CanonicalMessageBody(
          source: '🎙️ fix it\n\nnow',
          complete: true,
          dictationIcon: true,
        ),
      ),
    );
    expect(mic, findsOneWidget);
    final area = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    area.selectableRegion.selectAll(SelectionChangedCause.keyboard);
    await tester.pump();
    Actions.invoke(
      tester.element(find.textContaining('fix it', findRichText: true)),
      CopySelectionTextIntent.copy,
    );
    await tester.pump();
    expect(copied, startsWith('fix it'));
    expect(copied, endsWith('now'));
    expect(copied, isNot(matches(RegExp('[\uFFFC\uE000-\uF8FF]'))));
  });
}
