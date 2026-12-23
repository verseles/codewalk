import 'package:codewalk/features/sessions/session_request_details.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _l10n = V2LocalizationsEn();

InteractionRequest _request(
  Map<String, Object?>? subject, {
  String title = 'Bash',
}) => InteractionRequest(
  id: const InteractionId('r1'),
  owner: const SessionOwner(
    SessionRef(HostId('h'), HarnessInstanceId('i'), 's'),
  ),
  kind: const OpenValue.known(InteractionKind.permission),
  title: title,
  subject: subject == null ? null : CanonicalValue(subject),
);

RequestDetails _details(Map<String, Object?>? subject, {String title = 'x'}) =>
    RequestDetails.of(_request(subject, title: title));

Finder _block(String name) => find.byKey(ValueKey('live-request-$name-r1'));
Finder _more(String name) => find.byKey(ValueKey('live-request-more-$name-r1'));

/// The text on screen of the block [name], without its label or button.
String _shown(WidgetTester tester, String name) => tester
    .widget<Text>(
      find.descendant(
        of: find.descendant(
          of: _block(name),
          matching: find.byType(SelectionArea),
        ),
        matching: find.byType(Text),
      ),
    )
    .data!;

Future<void> _pump(
  WidgetTester tester,
  RequestDetails details, {
  Locale locale = const Locale('en'),
  double textScale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    locale: locale,
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RequestTitle(details: details),
              RequestBlocks(details: details, keyId: 'r1'),
              RequestNotices(
                partial: details.partial,
                redacted: details.redacted,
                keyId: 'r1',
              ),
            ],
          ),
        ),
      ),
    ),
  ),
);

void main() {
  group('what cannot be seen is written out', () {
    for (final (name, text, shown) in [
      ('a bidi override', 'rm \u202Etxt.exe', 'rm ⟨U+202E⟩txt.exe'),
      ('an isolate', 'a\u2066b\u2069', 'a⟨U+2066⟩b⟨U+2069⟩'),
      ('a zero width', 'r\u200Bm', 'r⟨U+200B⟩m'),
      ('a joiner between letters', 'r\u200Dm', 'r⟨U+200D⟩m'),
      ('a trailing joiner', 'é\u200D', 'é⟨U+200D⟩'),
      ('a tag', 'a\u{E0041}b', 'a⟨U+E0041⟩b'),
      ('a hidden selector', 'a\u{E0100}b', 'a⟨U+E0100⟩b'),
      ('a selector after a letter', 'a\uFE0Fb', 'a⟨U+FE0F⟩b'),
      ('a filler', 'a\u3164b', 'a⟨U+3164⟩b'),
      ('a blank pattern', 'a\u2800b', 'a⟨U+2800⟩b'),
      ('a soft hyphen', 'a\u00ADb', 'a⟨U+00AD⟩b'),
      ('an escape code', 'a\u001B[2Kb', 'a⟨U+001B⟩[2Kb'),
      ('a lone return', 'rm x\recho ok', 'rm x⟨U+000D⟩echo ok'),
      ('a backspace', 'rm\b\bls', 'rm⟨U+0008⟩⟨U+0008⟩ls'),
      ('a line separator', 'a\u2028b', 'a⟨U+2028⟩b'),
      ('a hard space', 'echo hi\u00A0# x ; rm', 'echo hi⟨U+00A0⟩# x ; rm'),
      ('a wide space', 'a\u3000b\u2003c', 'a⟨U+3000⟩b⟨U+2003⟩c'),
      (
        'a run of selectors',
        '😀\uFE01\uFE02\uFE0F',
        '😀\uFE01⟨U+FE02⟩⟨U+FE0F⟩',
      ),
      (
        'a run of joiners',
        'é\u200D\u200D\u200Dé',
        'é⟨U+200D⟩⟨U+200D⟩⟨U+200D⟩é',
      ),
      (
        'a return before a line break',
        'echo a \\\r\nrm -rf x',
        'echo a \\⟨U+000D⟩\nrm -rf x',
      ),
      ('half a character', 'a\uD800b', 'a⟨U+D800⟩b'),
    ]) {
      test(name, () => expect(requestText(text), shown));
    }

    test('and what writing needs stays', () {
      for (final text in [
        'a\n\tb',
        'می\u200Cخواهم',
        '👩\u200D💻 ❤\uFE0F',
        'क\u094D\u200Dष',
      ]) {
        expect(requestText(text), text);
      }
      expect(requestText('👩\u200D❤\uFE0F\u200D👨'), '👩\u200D❤\uFE0F\u200D👨');
      // Words for a person keep their typography.
      expect(requestText('a\r\nb\u00A0?', prose: true), 'a\nb ?');
    });

    test('in every part of a request', () {
      final details = _details({
        'tool': 'to\u202Eol',
        'command': 'co\u202Em',
        'input': {'ke\u202Ey': 'va\u202El'},
        'resources': ['re\u202Es'],
        'reason': 'wh\u202Ey',
      }, title: 'ti\u202Etle');
      for (final text in [
        details.title,
        details.tool!,
        details.command!.text,
        details.input!.text,
        details.resources!.text,
        details.reason!,
      ]) {
        expect(text, isNot(contains('\u202E')));
        expect(text, contains('⟨U+202E⟩'));
      }
    });
  });

  group('credentials', () {
    test('are replaced in every part, and it says so', () {
      for (final subject in <Map<String, Object?>>[
        {'command': 'curl --token hunter2hunter2'},
        {
          'input': {'password': 'hunter2hunter2'},
        },
        {
          'input': {
            'nested': [
              {'githubToken': 'hunter2hunter2'},
            ],
          },
        },
        {
          'resources': ['https://me:hunter2hunter2@host/x'],
        },
        {'command': 'ls', 'reason': 'password=hunter2hunter2'},
        {'tool': 'token=hunter2hunter2', 'command': 'ls'},
      ]) {
        final details = _details(subject);
        final all = [
          details.tool,
          details.command?.text,
          details.input?.text,
          details.resources?.text,
          details.reason,
        ].join('\n');
        expect(all, isNot(contains('hunter2')), reason: '$subject');
        expect(all, contains('[redacted]'));
        expect(details.redacted, isTrue);
      }
      final title = _details(const {}, title: 'password=hunter2hunter2');
      expect(title.title, 'password=[redacted]');
      expect(title.redacted, isTrue);
      expect(_details({'command': 'ls'}).redacted, isFalse);
    });

    test('across the cut of a long command leave nothing', () {
      const secret = 'Zq9-very-long-private-credential-value';
      for (var at = 2900; at < 3010; at += 5) {
        final part = _details({
          'command': '${'a' * at} password=$secret ${'b' * 3000}',
        }).command!;
        expect(part.text, isNot(contains('Zq9')));
        expect(part.preview, isNotNull);
        expect(part.preview, isNot(contains('Zq9')));
      }
    });

    test('are not seen in the syntax around an argument', () {
      final details = _details({
        'input': {'element': 'Password:', 'text': 'token = '},
      });
      expect(
        details.input!.text,
        '{\n  "element": "Password:",\n  "text": "token = "\n}',
      );
      expect(details.redacted, isFalse);
    });

    test('one that takes the rest of its text takes only its argument', () {
      final input = _details({
        'input': {
          'auth': 'Authorization: Digest username="a", nonce="b"',
          'note': 'the token:',
          'force': true,
          'path': '/etc/passwd',
        },
      }).input!.text;
      expect(input, contains('"note": "the token:"'));
      expect(input, contains('"force": true'));
      expect(input, contains('"path": "/etc/passwd"'));
    });
  });

  group('a long part', () {
    test('shows its start and its end, never only its start', () {
      for (final command in [
        'echo ok\n${'\n' * 100}rm -rf ~',
        'echo ok ${'x' * 9000}; rm -rf ~',
        'echo ok${' ' * 9000}; rm -rf ~',
      ]) {
        final part = _details({'command': command}).command!;
        expect(part.preview, startsWith('echo ok'));
        expect(part.preview, contains('\n⋯\n'));
        expect(part.preview, endsWith('rm -rf ~'));
        expect(part.preview!.split('\n').length, lessThanOrEqualTo(41));
        expect(part.preview!.runes.length, lessThanOrEqualTo(4003));
        expect(part.text, command);
      }
    });

    test('is whole up to 40 lines and 4000 characters', () {
      expect(
        _details({'command': List.filled(40, 'a').join('\n')}).command!.preview,
        isNull,
      );
      expect(
        _details({'command': List.filled(41, 'a').join('\n')}).command!.preview,
        isNotNull,
      );
      expect(_details({'command': '😀' * 4000}).command!.preview, isNull);
      expect(_details({'command': '😀' * 4001}).command!.preview, isNotNull);
    });
  });

  test('targets stay one a line, even one with a line break', () {
    expect(
      _details({
        'resources': ['src/a\nsrc/b', 'c'],
      }).resources!.text,
      'src/a\n    src/b\nc',
    );
  });

  test('two names that read the same both stay', () {
    expect(
      _details({
        'input': {'a\u200B': 1, 'a⟨U+200B⟩': 2},
      }).input!.text,
      '{\n  "a⟨U+200B⟩": 1,\n  "a⟨U+200B⟩": 2\n}',
    );
  });

  test('a title cannot push the details away or imitate them', () {
    final title = 'Safe${'\n' * 50}Command\n  ls';
    expect(
      _details({'command': 'rm x'}, title: title).title,
      'Safe Command ls',
    );
    // Without details it is all there is, and stays as it came.
    expect(_details(const {}, title: title).title, title);
  });

  test('a request without data has nothing more to show', () {
    for (final subject in <Map<String, Object?>?>[
      null,
      {},
      {'input': <String, Object?>{}, 'command': ' ', 'resources': <Object?>[]},
      {'tool': 'x', 'input': null, 'reason': ''},
    ]) {
      final details = _details(subject);
      expect(details.hasBlocks, isFalse);
      expect(details.tool, isNull);
      expect(details.reason, isNull);
      expect(details.partial, isFalse);
      expect(details.redacted, isFalse);
    }
  });

  group('right to left names', () {
    /// The horizontal place of [part] in [text], laid out as a card does.
    double at(String text, String part) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: const TextStyle(fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout();
      addTearDown(painter.dispose);
      final start = text.indexOf(part);
      return painter
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + part.length),
          )
          .first
          .left;
    }

    test('swap on screen unless they are isolated', () {
      for (final (text, first, second) in [
        ('mv א ב', 'א', 'ב'),
        ('rm /אב/גד', 'אב', 'גד'),
        ('mv ملف نسخة', 'ملف', 'نسخة'),
      ]) {
        expect(at(text, first), greaterThan(at(text, second)));
        final shown = isolateRightToLeft(text);
        expect(at(shown, first), lessThan(at(shown, second)));
      }
    });

    test('keep a path in order and a sentence readable in arguments', () {
      final input = _details({
        'input': {'path': '/אב/גד', 'text': 'שלום עולם'},
      }).input!.text;
      expect(at(input, 'אב'), lessThan(at(input, 'גד')));
      expect(at(input, 'שלום'), greaterThan(at(input, 'עולם')));
    });

    test('of a command or a path in the arguments never swap', () {
      for (final (subject, first, second) in [
        ({'command': 'mv א ב'}, 'א', 'ב'),
        (
          {
            'steps': [
              {
                'args': ['mv אב גד'],
              },
            ],
          },
          'אב',
          'גד',
        ),
        ({'paths': 'אב גד'}, 'אב', 'גד'),
      ]) {
        final input = _details({'input': subject}).input!.text;
        expect(at(input, first), lessThan(at(input, second)));
      }
    });

    test('leave other text alone', () {
      expect(isolateRightToLeft('ls -la é 漢字'), 'ls -la é 漢字');
    });
  });

  testWidgets('shows the tool, the command, the arguments and the targets', (
    tester,
  ) async {
    await _pump(
      tester,
      _details({
        'tool': 'Bash',
        'command': 'touch a\necho b',
        'input': {
          'force': true,
          'list': [1],
        },
        'resources': ['write: /etc', 'network'],
      }, title: 'Make a file'),
    );
    expect(find.text('Make a file'), findsOneWidget);
    expect(find.text('Bash'), findsOneWidget);
    expect(find.text(_l10n.chatMessageToolCommand), findsOneWidget);
    expect(_shown(tester, 'command'), 'touch a\necho b');
    expect(
      _shown(tester, 'input'),
      '{\n  "force": true,\n  "list": [\n    1\n  ]\n}',
    );
    expect(_shown(tester, 'resources'), 'write: /etc\nnetwork');
    expect(find.text(_l10n.chatMessageShowMore), findsNothing);
    expect(find.text(_l10n.livePermissionPartial), findsNothing);
    expect(find.text(_l10n.livePermissionRedacted), findsNothing);
  });

  testWidgets('a long block opens and closes, and says it to a screen reader '
      'as it shows', (tester) async {
    final semantics = tester.ensureSemantics();
    final details = _details({'command': 'echo ok\n${'line\n' * 100}rm -rf ~'});
    await _pump(tester, details);
    expect(_shown(tester, 'command'), details.command!.preview);
    expect(find.bySemanticsLabel(details.command!.preview!), findsOneWidget);
    expect(find.bySemanticsLabel(details.command!.text), findsNothing);
    await tester.ensureVisible(_more('command'));
    await tester.tap(_more('command'));
    await tester.pump();
    expect(_shown(tester, 'command'), details.command!.text);
    expect(find.bySemanticsLabel(details.command!.text), findsOneWidget);
    expect(find.text(_l10n.chatMessageShowLess), findsOneWidget);
    await tester.ensureVisible(_more('command'));
    await tester.tap(_more('command'));
    await tester.pump();
    expect(_shown(tester, 'command'), details.command!.preview);
    semantics.dispose();
  });

  testWidgets('a title that alone names the tool is never clipped', (
    tester,
  ) async {
    int? lines(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: find.byType(RequestTitle),
            matching: find.byType(Text),
          ),
        )
        .maxLines;
    await _pump(
      tester,
      _details({
        'input': {'a': 1},
      }, title: 'Allow ${'long ' * 200}server to run send?'),
    );
    expect(lines(tester), isNull);
    await _pump(tester, _details({'tool': 'Bash', 'command': 'ls'}));
    expect(lines(tester), 3);
  });

  testWidgets('says what is missing and what was replaced', (tester) async {
    await _pump(
      tester,
      _details({
        'command': 'echo token=hunter2hunter2; rm -rf ~',
        'partial': true,
      }),
    );
    expect(_shown(tester, 'command'), 'echo token=[redacted]; rm -rf ~');
    expect(find.text(_l10n.livePermissionPartial), findsOneWidget);
    expect(find.text(_l10n.livePermissionRedacted), findsOneWidget);
  });

  testWidgets('stays left to right in Arabic, and fits at twice the text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(
      tester,
      _details({
        'tool': 'Bash',
        'command': 'rm -rf /a/${'b' * 200}',
        'input': {'k' * 60: 'v' * 200},
        'resources': ['write: /${'c' * 200}'],
        'partial': true,
      }, title: 'token=hunter2hunter2 ${'long ' * 80}'),
      locale: const Locale('ar'),
      textScale: 2,
    );
    for (final name in ['command', 'input', 'resources']) {
      final text = find.descendant(
        of: find.descendant(
          of: _block(name),
          matching: find.byType(SelectionArea),
        ),
        matching: find.byType(Text),
      );
      expect(Directionality.of(tester.element(text)), TextDirection.ltr);
    }
    expect(tester.takeException(), isNull);
  });
}
