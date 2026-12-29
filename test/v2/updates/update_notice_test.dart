import 'dart:convert';

import 'package:codewalk/features/settings/update_check_controller.dart';
import 'package:codewalk/features/settings/update_discovery_host.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/releases/release_source.dart';
import 'package:codewalk/shared/releases/update_selector.dart';
import 'package:codewalk/shared/widgets/app_snack_bar.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

const _asset = 'codewalk-android-arm64.apk';

class _Source implements ReleaseSource, ReleaseSourceTask {
  @override
  ReleaseSourceTask start({String? until}) => this;
  @override
  void close() {}
  @override
  void cancel() {}
  @override
  Future<ReleaseSourceResult> get result async => ReleaseSourceResult.success(
    jsonEncode([
      for (final v in ['2.3.0', '2.2.0', '2.1.0'])
        {
          'tag_name': 'v$v',
          'draft': false,
          'prerelease': false,
          'published_at': '2026-11-04T12:00:00Z',
          'body': '> 📣 News $v',
          'assets': [
            {
              'name': _asset,
              'browser_download_url':
                  'https://github.com/verseles/codewalk/releases/download/v$v/$_asset',
            },
          ],
        },
    ]),
  );
}

Future<UpdateCheckController> _mount(
  WidgetTester tester, {
  String installed = '2.1.0',
  ValueNotifier<bool>? enabled,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final checks = UpdateCheckController(
    source: _Source(),
    store: V2MetadataStore(backend: FakeMetadataBackend()),
    installedVersion: () async => installed,
    target: UpdateTarget.androidArm64,
  );
  addTearDown(checks.dispose);
  await checks.check(silent: true, force: false);
  await tester.pumpWidget(
    ChangeNotifierProvider<UpdateCheckController>.value(
      value: checks,
      child: MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: enabled ?? ValueNotifier(true),
            builder: (_, on, child) =>
                UpdateDiscoveryHost(enabled: on, child: child!),
            child: const Text('Workspace'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return checks;
}

void main() {
  testWidgets('the notice tells the news before installing (#721)', (
    tester,
  ) async {
    await _mount(tester);
    expect(find.text('Install'), findsOneWidget);
    // Another part of the app clears the bars: it was not answered.
    ScaffoldMessenger.of(
      tester.element(find.text('Workspace')),
    ).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsOneWidget);
    // Nor does it hold back what the app has to say.
    showAppSnackBar(
      ScaffoldMessenger.of(tester.element(find.text('Workspace'))),
      'Copied',
    );
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsOneWidget);
    await tester.tap(find.text("What's new"));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('update-news')), findsOneWidget);
    expect(find.textContaining('News 2.3.0'), findsOneWidget);
    expect(find.textContaining('News 2.2.0'), findsOneWidget);
    expect(find.textContaining('News 2.1.0'), findsNothing);
  });
  testWidgets('news taken away by the assistant comes back after it (#766)', (
    tester,
  ) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await _mount(tester, installed: '2.3.0', enabled: enabled);
    final news = find.textContaining('News 2.3.0');
    expect(news, findsOneWidget);
    enabled.value = false;
    await tester.pump();
    ScaffoldMessenger.of(
      tester.element(find.text('Workspace')),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    expect(news, findsNothing);
    enabled.value = true;
    await tester.pumpAndSettle();
    expect(news, findsOneWidget);
    // On the workspace itself, once taken away it stays so.
    ScaffoldMessenger.of(
      tester.element(find.text('Workspace')),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    expect(news, findsNothing);
  });
  testWidgets('the notice goes with the update it offers (#721)', (
    tester,
  ) async {
    final checks = await _mount(tester);
    expect(find.text('Install'), findsOneWidget);
    await checks.dismissCandidate();
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsNothing);
  });
}
