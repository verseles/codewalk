import 'dart:convert';
import 'dart:io';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/hosts/endpoint_status_view.dart';
import 'package:codewalk/features/settings/release_history_controller.dart';
import 'package:codewalk/features/settings/update_check_controller.dart';
import 'package:codewalk/features/settings/updates_settings_page.dart';
import 'package:codewalk/platform/media/attachment_picker_io.dart';
import 'package:codewalk/platform/media/file_export_io.dart';
import 'package:codewalk/platform/releases/release_source_factory.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:codewalk/shared/releases/play_build.dart';
import 'package:codewalk/shared/releases/release_source.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

class _Source implements ReleaseSource, ReleaseSourceTask {
  _Source(this.body);
  final String body;
  int requests = 0;
  @override
  ReleaseSourceTask start({String? until}) {
    requests++;
    return this;
  }

  @override
  Future<ReleaseSourceResult> get result async =>
      ReleaseSourceResult.success(body);
  @override
  void cancel() {}
  @override
  void close() {}
}

const _changelog = '''
# Changelog

## v2.107.0 - 2026-12-28

Not on Play yet

## v2.106.0 - 2026-12-27

The installed one

## v2.105.0 - 2026-12-26

An older one
''';

/// A catalog the GitHub build saved on this device before Play took over.
String _savedCatalog() => jsonEncode({
  'schema': 1,
  'releases': [
    for (final (tag, date) in [
      ('v2.108.0', '2026-12-29'),
      ('v2.104.0', '2026-12-25'),
    ])
      {
        'tag_name': tag,
        'draft': false,
        'prerelease': false,
        'published_at': '${date}T00:00:00Z',
        'body': 'Notes of $tag',
        'assets': const <Object>[],
      },
  ],
});

/// The define of the Google Play build (#737): the workflow runs this file
/// with `--dart-define=CODEWALK_PLAY=true`.
const _onlyPlay = kPlayBuild ? false : 'needs CODEWALK_PLAY=true';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> page(WidgetTester tester, {required String installed}) async {
    final store = V2MetadataStore(backend: FakeMetadataBackend());
    await store.ensureSchema();
    await store.write(UpdateCheckController.catalogKey, _savedCatalog());
    final history = ReleaseHistoryController(
      source: _Source(_changelog),
      store: store,
    );
    final updates = UpdateCheckController(
      source: _Source('[]'),
      store: store,
      installedVersion: () async => installed,
      installedBuild: () async => '1795202001',
      target: null,
    );
    addTearDown(history.dispose);
    addTearDown(updates.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiProvider(
            providers: [
              ChangeNotifierProvider<ReleaseHistoryController?>.value(
                value: history,
              ),
              ChangeNotifierProvider<UpdateCheckController?>.value(
                value: updates,
              ),
            ],
            child: const UpdatesSettingsPage(playBuild: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(updates.catalog, hasLength(2), reason: 'the saved catalog is read');
  }

  testWidgets('the Play page tells what is installed and nothing newer', (
    tester,
  ) async {
    await page(tester, installed: '2.106.0');
    expect(
      find.text('Installed version: 2.106.0 (1795202001)'),
      findsOneWidget,
    );
    for (final version in ['v2.106.0', 'v2.105.0', 'v2.104.0']) {
      expect(find.text(version), findsOneWidget, reason: version);
    }
    for (final version in ['v2.107.0', 'v2.108.0']) {
      expect(find.text(version), findsNothing, reason: version);
    }
    expect(find.text('Check for new CodeWalk versions'), findsNothing);
    for (final key in [
      'updates_unsupported',
      'updates_check_on_open',
      'updates_channel',
      'updates_check',
      'updates_available',
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
    }
  });

  testWidgets('the Play page names no release while its own is unknown', (
    tester,
  ) async {
    await page(tester, installed: 'unknown');
    expect(find.textContaining(RegExp(r'^v2\.')), findsNothing);
  });

  testWidgets('the Play build explains OpenCode 1 without a download', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: LegacyEndpointPage(downloadUrl: null)),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('This server runs OpenCode 1. CodeWalk 2 needs OpenCode 2.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('legacy-download')), findsNothing);
    expect(find.textContaining('github.com'), findsNothing);
  });

  test('Android packages are told by name or type', () {
    for (final name in ['a.apk', 'a.APKS', 'a.b.xapk', 'a.ApkM', 'a.apk. ']) {
      expect(isAndroidPackage(name), isTrue, reason: name);
    }
    for (final type in [
      'application/vnd.android.package-archive',
      'Application/Vnd.Android.Package-Archive ; charset=binary',
    ]) {
      expect(isAndroidPackage('a', mimeType: type), isTrue, reason: type);
    }
    for (final name in ['a.pdf', 'apk', 'a.apk.txt', 'a.apkx']) {
      expect(
        isAndroidPackage(name, mimeType: 'text/plain; charset=utf-8'),
        isFalse,
        reason: name,
      );
    }
  });

  test(
    'the Play build saves and shares a package but never opens it',
    () async {
      final temp = await Directory.systemTemp.createTemp('codewalk-play-');
      addTearDown(() => temp.delete(recursive: true));
      final port = NativeFileExport(
        platform: 'android',
        base: () async => temp,
        playBuild: true,
      );
      expect(port.actionsFor('a.APK'), {
        FileExportAction.save,
        FileExportAction.share,
      }, reason: 'not offered, or it would be downloaded only to be refused');
      expect(port.actionsFor('a.pdf'), FileExportAction.values.toSet());
      final copy = await port.receive(
        Stream.value([1]),
        name: 'App.APK',
        action: FileExportAction.open,
      );
      expect(
        await port.deliver(copy, FileExportAction.open),
        FileExportOutcome.noApp,
      );
    },
  );

  test('the Play build opens no attached package', () async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    var copies = 0;
    messenger.setMockMethodCallHandler(paths, (call) async {
      copies++;
      throw PlatformException(code: 'no folder in this test');
    });
    Future<bool> open(bool play, String name, String type) =>
        createAttachmentFileOpener(
          playBuild: play,
        ).openBytes(bytes: Uint8List(1), filename: name, mimeType: type);
    const package = 'application/vnd.android.package-archive';
    expect(await open(true, 'a.apk', 'application/octet-stream'), isFalse);
    expect(await open(true, 'a', package), isFalse);
    // Names that only become a package once cleaned or cut to 120 characters.
    const binary = 'application/octet-stream';
    expect(await open(true, 'app.apk\n', binary), isFalse);
    expect(await open(true, '${'a' * 116}.apk.bin', binary), isFalse);
    expect(copies, 0, reason: 'refused before a copy is made');
    await open(true, 'a.pdf', 'application/pdf');
    await open(false, 'a.apk', package);
    expect(copies, 2, reason: 'other files, and the GitHub build, go on');
  });

  test('the define leaves no update source, target or download', () async {
    expect(currentUpdateTarget(), isNull);
    expect(legacyDownloadUrl, isNull);
    final result = await createUpdateSource().start().result;
    expect(result.failure, ReleaseSourceFailure.unavailable);
  }, skip: _onlyPlay);

  testWidgets('the define builds an app without its updater', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    final updates = _Source('[]');
    final graph = createAppDependencies(
      initialLink: Uri(path: '/settings'),
      metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
      updateSource: updates,
      releaseSource: _Source(_changelog),
      installedVersion: () async => '2.106.0',
    );
    expect(graph.apkUpdates, isNull);
    expect(graph.desktopUpdates, isNull);
    expect(graph.updateScheduler, isNull);
    await graph.preferences.initialize();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      graph.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      CodeWalkV2Bootstrap(
        dependencies: graph,
        dynamicColors: (builder) => builder(null, null),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('settings_destination_updates'));
    await tester.scrollUntilVisible(
      row,
      150,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings_destinations')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: row,
        matching: find.text('Recent announcements and changelogs'),
      ),
      findsOneWidget,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('v2.106.0'), findsOneWidget);
    expect(find.text('v2.107.0'), findsNothing);
    expect(find.byKey(const ValueKey('updates_check')), findsNothing);
    expect(updates.requests, 0);
  }, skip: !kPlayBuild);
}
