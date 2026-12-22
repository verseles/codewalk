import 'package:codewalk/features/sessions/session_form_card.dart';
import 'package:codewalk/features/sessions/session_live_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' hide FormField;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'live_fakes.dart';

const _long =
    'Keeps every value in one local file, so nothing has to be installed on '
    'the server, backups are a copy of that file, and a project moved to '
    'another machine brings its data along without any export or import step.';

const _options = [
  FormOption(value: 'sqlite', label: 'SQLite', description: _long),
  FormOption(value: 'pg', label: 'Postgres', description: 'A real server'),
  // Says nothing its label does not.
  FormOption(value: 'none', label: 'None', description: 'None'),
  FormOption(value: 'later', label: 'Later'),
];

/// Too many to stay in sight, so they wait behind a menu.
final _many = [
  ..._options,
  for (var i = 0; i < 5; i++) FormOption(value: 'more$i', label: 'More $i'),
];

FormField _field(
  FormFieldKind kind, {
  bool custom = false,
  bool required = false,
  Map<String, Object?>? bounds,
  List<FormOption> options = _options,
  FormAnswer? initial,
}) => FormField(
  key: 'q',
  kind: OpenValue.known(kind),
  title: 'Storage',
  description: 'Which storage should the project use from now on?',
  options: options,
  acceptsCustom: custom,
  required: required,
  constraints: bounds == null ? null : CanonicalValue(bounds),
  defaultAnswer: initial,
);

Finder _option(String value) => find.byKey(ValueKey('form-option-q-$value'));
final _custom = find.byKey(const ValueKey('form-field-q-custom'));

void main() {
  final l10n = V2LocalizationsEn();
  late CatalogRig rig;
  late LiveDirectory directory;
  late SessionLiveController live;
  late SessionRef ref;
  late LiveHandle handle;

  setUp(() async {
    rig = CatalogRig();
    await rig.save('a');
    await rig.sessions.initialize();
    directory = LiveDirectory();
    final summary = CatalogSource(profile('a')).row('one');
    ref = summary.info.ref;
    live = SessionLiveController(
      hosts: rig.hosts,
      profile: profile('a'),
      summary: summary,
      directory: directory,
    );
  });
  tearDown(() {
    live.dispose();
    rig.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> mount(WidgetTester tester, {double maxHeight = 1200}) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: SessionFormCards(live: live, maxHeight: maxHeight),
        ),
      ),
    );
    await settle(tester);
  }

  /// Shows a form with [field] alone, in a window [size] large.
  Future<void> show(
    WidgetTester tester,
    FormField? field, {
    Size size = const Size(360, 1200),
    InteractionKind kind = InteractionKind.form,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opening = live.start();
    handle = directory.grant(ref)..replyAvailable = true;
    await opening;
    handle.emit(
      SessionLiveView(
        session: ref,
        phase: SessionLivePhase.live,
        state: liveState(
          ref,
          interactions: [
            InteractionRequest(
              id: const InteractionId('f'),
              owner: SessionOwner(ref),
              kind: OpenValue.known(kind),
              title: 'Setup',
              form: field == null ? null : FormSpec(fields: [field]),
            ),
          ],
        ),
      ),
    );
    await mount(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> submit(WidgetTester tester) =>
      tap(tester, find.byKey(const ValueKey('form-submit-f')));

  Object? sent() => handle.formReplies.single.$2.answers['q']?.toJson();

  void expectWhole(WidgetTester tester, String text) {
    final paragraph = tester.renderObject<RenderBox>(find.text(text));
    final widget = tester.widget<Text>(find.text(text));
    expect(widget.maxLines, isNull);
    expect(widget.overflow, isNot(TextOverflow.ellipsis));
    expect(paragraph.size.height, greaterThan(40), reason: 'wrapped');
  }

  // Codex names what its agent asks a question; the others name it a form.
  testWidgets('a question with fields is answered like a form', (tester) async {
    await show(
      tester,
      _field(FormFieldKind.singleSelect, custom: true, required: true),
      kind: InteractionKind.question,
    );
    expect(find.text('A real server'), findsOneWidget);
    await tap(tester, _option('pg'));
    await submit(tester);
    expect(sent(), 'pg');
  });

  testWidgets('a question without fields shows no card', (tester) async {
    await show(tester, null, kind: InteractionKind.question);
    expect(find.byType(SessionFormCard), findsNothing);
  });

  for (final kind in [
    FormFieldKind.string,
    FormFieldKind.singleSelect,
    FormFieldKind.multiSelect,
  ]) {
    testWidgets('${kind.name} options show descriptions whole at 360 dp', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await show(tester, _field(kind));
      expectWhole(tester, _long);
      expect(find.text('A real server'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(_long)).dy,
        greaterThan(tester.getBottomLeft(find.text('SQLite')).dy - 1),
      );
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label.contains('Postgres') &&
              node.label.contains('A real server') &&
              node.getSemanticsData().hasAction(SemanticsAction.tap),
        ),
        findsOne,
      );
      await tap(tester, _option('pg'));
      await submit(tester);
      expect(sent(), kind == FormFieldKind.multiSelect ? ['pg'] : 'pg');
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets('a second tap takes a single choice back', (tester) async {
    await show(tester, _field(FormFieldKind.string));
    await tap(tester, _option('pg'));
    await tap(tester, _option('pg'));
    await submit(tester);
    expect(sent(), isNull);
  });

  testWidgets('options with labels only stay chips', (tester) async {
    await show(
      tester,
      _field(
        FormFieldKind.multiSelect,
        options: const [FormOption(value: 'a', label: 'A')],
      ),
    );
    expect(find.byType(FilterChip), findsOneWidget);
  });

  testWidgets('the menu shows descriptions, the closed field the chosen one', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(tester, _field(FormFieldKind.singleSelect, options: _many));
    expect(
      find.text('Which storage should the project use from now on?'),
      findsOneWidget,
    );
    expect(find.text(_long), findsNothing);
    await tap(tester, find.byKey(const ValueKey('form-field-q')));
    expectWhole(tester, _long);
    expect(
      find.semantics.byPredicate(
        (node) =>
            node.label.contains('SQLite') &&
            node.label.contains(_long) &&
            node.getSemanticsData().hasAction(SemanticsAction.tap),
      ),
      findsOne,
    );
    await tester.tap(find.text(_long));
    await settle(tester);
    // The menu is gone: the label in the field, its description below.
    final description = find.byKey(const ValueKey('form-field-q-description'));
    expect(tester.widget<Text>(description).data, _long);
    expect(
      tester.getTopLeft(description).dy,
      greaterThan(
        tester.getCenter(find.byKey(const ValueKey('form-field-q'))).dy,
      ),
    );
    await submit(tester);
    expect(sent(), 'sqlite');
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('a long explained list is behind a menu for every harness', (
    tester,
  ) async {
    await show(tester, _field(FormFieldKind.string, options: _many));
    expect(find.text('A real server'), findsNothing);
    await tap(tester, find.byKey(const ValueKey('form-field-q')));
    await tester.tap(find.text('A real server'));
    await settle(tester);
    await submit(tester);
    expect(sent(), 'pg');
  });

  for (final kind in [
    FormFieldKind.string,
    FormFieldKind.secret,
    FormFieldKind.integer,
  ]) {
    testWidgets('a long ${kind.name} question is read whole', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(
        tester,
        FormField(
          key: 'q',
          kind: OpenValue.known(kind),
          title: _long,
          description: 'Header',
          required: false,
        ),
      );
      expectWhole(tester, _long);
      expect(find.text('Header'), findsOneWidget);
      // A screen reader hears the question on the field itself, once.
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.label.contains(_long) &&
              node.label.contains('Header') &&
              node.getSemanticsData().flagsCollection.isTextField,
        ),
        findsOne,
      );
      expect(find.semantics.byLabel(RegExp(RegExp.escape(_long))), findsOne);
      semantics.dispose();
      await tester.enterText(find.byKey(const ValueKey('form-field-q')), '42');
      await settle(tester);
      await submit(tester);
      expect(sent(), kind == FormFieldKind.integer ? 42 : '42');
    });
  }

  testWidgets('a picked option replaces the typed answer and back', (
    tester,
  ) async {
    await show(
      tester,
      _field(FormFieldKind.singleSelect, custom: true, options: _many),
    );
    await tester.enterText(_custom, ' DuckDB, in memory ');
    await settle(tester);
    expect(live.formDraft(const InteractionId('f'))['q'], 'DuckDB, in memory');
    await tap(tester, find.byKey(const ValueKey('form-field-q')));
    await tester.tap(find.text('A real server'));
    await settle(tester);
    expect(tester.widget<TextFormField>(_custom).controller!.text, isEmpty);
    await tester.enterText(_custom, 'DuckDB');
    await settle(tester);
    expect(
      find.byKey(const ValueKey('form-field-q-description')),
      findsNothing,
    );
    expect(find.text('Postgres').hitTestable(), findsNothing);
    await submit(tester);
    expect(sent(), 'DuckDB');
  });

  group('a multi select with a typed answer', () {
    testWidgets('sends it trimmed and whole after the picked options', (
      tester,
    ) async {
      await show(tester, _field(FormFieldKind.multiSelect, custom: true));
      await tap(tester, _option('pg'));
      await tester.enterText(_custom, '  Redis, for the cache ');
      await settle(tester);
      await submit(tester);
      expect(sent(), ['pg', 'Redis, for the cache']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('selects the option it names, never twice', (tester) async {
      await show(tester, _field(FormFieldKind.multiSelect, custom: true));
      bool checked(String value) =>
          tester.widget<CheckboxListTile>(_option(value)).value!;
      await tester.enterText(_custom, 'Postgres');
      await settle(tester);
      expect(checked('pg'), isTrue);
      await tap(tester, _option('pg'));
      expect(checked('pg'), isFalse, reason: 'unticking clears the text');
      expect(tester.widget<TextFormField>(_custom).controller!.text, isEmpty);
      await tap(tester, _option('pg'));
      await tester.enterText(_custom, 'pg');
      await settle(tester);
      await submit(tester);
      expect(sent(), ['pg']);
    });

    testWidgets('blank text is no answer', (tester) async {
      await show(
        tester,
        _field(FormFieldKind.multiSelect, custom: true, required: true),
      );
      await tester.enterText(_custom, '   ');
      await settle(tester);
      await submit(tester);
      expect(find.text(l10n.liveFormRequiredField), findsOneWidget);
      expect(handle.formReplies, isEmpty);
    });

    testWidgets('unticking all of a required field leaves it unanswered', (
      tester,
    ) async {
      await show(
        tester,
        _field(
          FormFieldKind.multiSelect,
          required: true,
          initial: MultiSelectAnswer(const ['pg']),
        ),
      );
      await tap(tester, _option('pg'));
      await submit(tester);
      expect(find.text(l10n.liveFormRequiredField), findsOneWidget);
      expect(handle.formReplies, isEmpty);
    });

    testWidgets('counts for the least and the most selections', (tester) async {
      await show(
        tester,
        _field(
          FormFieldKind.multiSelect,
          custom: true,
          bounds: {'minItems': 2, 'maxItems': 2},
        ),
      );
      await tap(tester, _option('pg'));
      await submit(tester);
      expect(find.text(l10n.liveFormMinSelections(2)), findsOneWidget);
      await tap(tester, _option('sqlite'));
      await tester.enterText(_custom, 'Redis');
      await settle(tester);
      await submit(tester);
      expect(find.text(l10n.liveFormMaxSelections(2)), findsOneWidget);
      expect(handle.formReplies, isEmpty);
      await tap(tester, _option('sqlite'));
      await submit(tester);
      expect(sent(), ['pg', 'Redis']);
    });

    testWidgets('keeps it as a draft when the card is built again', (
      tester,
    ) async {
      await show(tester, _field(FormFieldKind.multiSelect, custom: true));
      await tap(tester, _option('pg'));
      await tester.enterText(_custom, 'Redis');
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      await mount(tester);
      expect(tester.widget<TextFormField>(_custom).controller!.text, 'Redis');
      await submit(tester);
      expect(sent(), ['pg', 'Redis']);
    });

    testWidgets('a default that is no option can be seen and taken off', (
      tester,
    ) async {
      await show(
        tester,
        _field(
          FormFieldKind.multiSelect,
          custom: true,
          initial: MultiSelectAnswer(const ['pg', 'Redis']),
        ),
      );
      expect(find.text('Redis'), findsOneWidget);
      await tap(tester, _option('Redis'));
      expect(find.text('Redis'), findsNothing);
      await submit(tester);
      expect(sent(), ['pg']);
    });
  });
}
