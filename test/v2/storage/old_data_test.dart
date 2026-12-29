import 'dart:async';

import 'package:codewalk/app/old_data_gate.dart';
import 'package:codewalk/features/settings/updates_settings_page.dart';
import 'package:codewalk/platform/storage/login_keychain_io.dart';
import 'package:codewalk/platform/storage/old_data_factory.dart';
import 'package:codewalk/platform/storage/secret_storage.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/storage/old_data.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class FakeOldData implements OldDataPort {
  FakeOldData(this.outcomes);

  /// One for each try.
  final List<OldDataOutcome> outcomes;
  Completer<void>? hold;
  bool refuses = false;
  int skips = 0;
  int retries = 0;

  @override
  Future<OldDataOutcome> bring() async {
    await hold?.future;
    return outcomes.removeAt(0);
  }

  @override
  Future<void> startWithout() async {
    if (refuses) throw PlatformException(code: 'refused');
    skips++;
  }

  @override
  Future<void> bringAtNextStart() async {
    if (refuses) throw PlatformException(code: 'refused');
    retries++;
  }
}

void main() {
  const retry = ValueKey('old_data_retry');
  const skip = ValueKey('old_data_skip');
  const confirm = ValueKey('old_data_skip_confirm');

  /// Runs the gate, telling what it settled on.
  Future<List<WaitingOldData?>> open(
    WidgetTester tester,
    OldDataPort port,
  ) async {
    final settled = <WaitingOldData?>[];
    Widget? shown;
    unawaited(
      settleOldData(port, show: (widget) => shown = widget).then(settled.add),
    );
    await tester.idle();
    if (shown != null) await tester.pumpWidget(shown!);
    await tester.pump();
    return settled;
  }

  testWidgets('nothing is shown where no old data stands in the way', (
    tester,
  ) async {
    expect(await settleOldData(null), isNull);
    expect(await open(tester, FakeOldData([OldDataOutcome.settled])), [null]);
    final waiting = await open(tester, FakeOldData([OldDataOutcome.waiting]));
    expect(waiting.single, isNotNull);
    expect(find.byKey(retry), findsNothing);
  });

  testWidgets('a failure holds the app until a try succeeds', (tester) async {
    final port = FakeOldData([
      OldDataOutcome.failed,
      OldDataOutcome.failed,
      OldDataOutcome.settled,
    ]);
    final settled = await open(tester, port);
    expect(find.text('Your data could not be copied'), findsOneWidget);

    port.hold = Completer();
    await tester.tap(find.byKey(retry));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(retry)).onPressed, isNull);
    expect(tester.widget<TextButton>(find.byKey(skip)).onPressed, isNull);
    port.hold!.complete();
    await tester.pumpAndSettle();
    expect(settled, isEmpty);

    await tester.tap(find.byKey(retry));
    await tester.pump();
    expect(settled, [null]);
    expect(port.skips, 0);
  });

  testWidgets('starting without the old data is confirmed and leaves it', (
    tester,
  ) async {
    final port = FakeOldData([OldDataOutcome.failed]);
    final settled = await open(tester, port);
    await tester.tap(find.byKey(skip));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(settled, isEmpty);
    expect(port.skips, 0);

    port.refuses = true;
    await tester.tap(find.byKey(skip));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(confirm));
    await tester.pumpAndSettle();
    expect(settled, isEmpty);

    port.refuses = false;
    await tester.tap(find.byKey(skip));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(confirm));
    await tester.pump();
    await tester.pump();
    expect(port.skips, 1);
    expect(settled.single?.port, port);
  });

  testWidgets('the screen speaks the language of the system and fits', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de', 'DE')];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.view.physicalSize = const Size(400, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    addTearDown(tester.view.reset);
    await open(tester, FakeOldData([OldDataOutcome.failed]));
    expect(
      find.text('Deine Daten konnten nicht kopiert werden'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  group('Settings', () {
    Widget page(WaitingOldData? waiting) => MaterialApp(
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        body: Provider<WaitingOldData?>.value(
          value: waiting,
          child: const UpdatesSettingsPage(),
        ),
      ),
    );
    const card = ValueKey('old_data_card');
    const again = ValueKey('old_data_card_retry');

    testWidgets('offers the data left behind, for the next start', (
      tester,
    ) async {
      final port = FakeOldData([])..refuses = true;
      final waiting = WaitingOldData(port);
      await tester.pumpWidget(page(waiting));
      await tester.tap(find.byKey(again));
      await tester.pump();
      expect(port.retries, 0);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byKey(again), findsOneWidget);

      port.refuses = false;
      await tester.tap(find.byKey(again));
      await tester.pump();
      expect(port.retries, 1);
      expect(find.byKey(again), findsNothing);
      expect(
        find.text('Quit CodeWalk and open it again to copy the data.'),
        findsOneWidget,
      );
      // Remounting keeps showing the scheduled message.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(page(waiting));
      expect(find.byKey(again), findsNothing);
      expect(
        find.text('Quit CodeWalk and open it again to copy the data.'),
        findsOneWidget,
      );
    });

    testWidgets('says nothing when there is none', (tester) async {
      await tester.pumpWidget(page(null));
      expect(find.byKey(card), findsNothing);
    });
  });

  group('on macOS', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const container = MethodChannel(
      'com.verseles.codewalk/v2-container-migration',
    );

    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(container, null);
    });

    test('the container answers, and silence is a failure', () async {
      final port = createOldDataPort()!;
      expect(await port.bring(), OldDataOutcome.failed);
      for (final (answer, outcome) in const [
        ('done', OldDataOutcome.settled),
        ('nothing', OldDataOutcome.settled),
        ('skipped', OldDataOutcome.waiting),
        ('failed', OldDataOutcome.failed),
        (null, OldDataOutcome.failed),
      ]) {
        messenger.setMockMethodCallHandler(container, (_) async => answer);
        expect(await port.bring(), outcome, reason: '$answer');
      }
      final calls = <String>[];
      messenger.setMockMethodCallHandler(container, (call) async {
        calls.add(call.method);
        return null;
      });
      await port.startWithout();
      await port.bringAtNextStart();
      expect(calls, ['skip', 'retry']);
    });

    test('secrets go to the login keychain', () {
      expect(createSecretStorage(), isA<LoginKeychain>());
    });
  });

  test('other systems keep the plugin and have no old data', () {
    for (final platform in TargetPlatform.values) {
      if (platform == TargetPlatform.macOS) continue;
      debugDefaultTargetPlatformOverride = platform;
      expect(createOldDataPort(), isNull);
      expect(createSecretStorage(), isA<PluginSecretStorage>());
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
