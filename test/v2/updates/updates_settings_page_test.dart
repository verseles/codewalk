import 'dart:convert';

import 'package:codewalk/app/composition_root.dart';
import 'package:codewalk/app/v2_bootstrap.dart';
import 'package:codewalk/features/settings/apk_update_controller.dart';
import 'package:codewalk/features/settings/update_check_controller.dart';
import 'package:codewalk/features/settings/updates_settings_page.dart';
import 'package:codewalk/platform/releases/release_source_factory.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/releases/apk_integrity.dart';
import 'package:codewalk/shared/releases/apk_update.dart';
import 'package:codewalk/shared/releases/release_source.dart';
import 'package:codewalk/shared/releases/update_selector.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../storage/storage_fakes.dart';

class ImmediateSource implements ReleaseSource {
  ImmediateSource(this.body, {this.failure = ReleaseSourceFailure.unavailable});
  String? body;
  final ReleaseSourceFailure failure;
  int requests = 0;
  @override
  ReleaseSourceTask start({String? until}) {
    requests++;
    return ImmediateTask(
      body == null
          ? ReleaseSourceResult.failure(failure)
          : ReleaseSourceResult.success(body!),
    );
  }

  @override
  void close() {}
}

class ImmediateTask implements ReleaseSourceTask {
  ImmediateTask(this.value);
  final ReleaseSourceResult value;
  @override
  Future<ReleaseSourceResult> get result async => value;
  @override
  void cancel() {}
}

const _apkSha =
    '64d338107e0175b26d25343ed00af2a01ac009c9286c16c9f1aed32ac7c58f5b';

String _apkManifest() => jsonEncode({
  'schema': 1,
  'tag': 'v2.0.0-beta.2',
  'version': '2.0.0-beta.2',
  'assets': {
    'codewalk-android-arm64.apk': {
      'abi': 'arm64-v8a',
      'application_id': codewalkAndroidApplicationId,
      'sha256': _apkSha,
      'signer_sha256': codewalkAndroidSignerSha256,
      'size': 10,
      'version_code': 2,
      'version_name': '2.0.0-beta.2',
    },
  },
});

class FakeStore implements ApkFileStore {
  final Map<String, String> files = {};

  @override
  Future<String> partPath(String tag) async => '/tmp/$tag.apk.part';

  @override
  Future<String> finalPath(String tag) async => '/tmp/$tag.apk';

  @override
  Future<void> rename(String from, String to) async {
    files[to] = files[from] ?? '';
    files.remove(from);
  }

  @override
  Future<void> delete(String path) async => files.remove(path);

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<String?> sha256(String path) async => files[path];

  @override
  Future<void> writeSidecar(ApkCachedRecord record) async {}

  @override
  Future<ApkCachedRecord?> restoreCached({
    required int installedBuildNumber,
  }) async => null;

  @override
  Future<void> cleanupStale({int? installedBuildNumber}) async {}
}

class FakeFetcher implements ApkAssetFetcher {
  FakeFetcher(this.store);

  final FakeStore store;
  Uri? downloaded;
  int downloads = 0;

  @override
  Future<String> fetchText(Uri uri, {int maxBytes = 256 * 1024}) async {
    if (uri.path.endsWith('SHA256SUMS')) {
      return '$_apkSha  codewalk-android-arm64.apk\n';
    }
    return _apkManifest();
  }

  @override
  Future<ApkDownloadResult> download(
    Uri uri,
    String partPath, {
    required void Function(int received, int? total) onProgress,
    required bool Function() isCancelled,
    int? expectedBytes,
    String? expectedSha256,
  }) async {
    downloaded = uri;
    downloads++;
    store.files[partPath] = _apkSha;
    onProgress(10, 10);
    return const ApkDownloadResult(bytes: 10, sha256: _apkSha);
  }

  @override
  void close() {}

  @override
  void cancelActive() {}
}

class FakeInstaller implements ApkInstaller {
  String? openedPath;

  @override
  Stream<ApkInstallSignal> get signals =>
      const Stream<ApkInstallSignal>.empty();

  @override
  Future<ApkInstallOutcome> open(
    String path, {
    int? versionCode,
    String? tag,
    String? notificationTitle,
    String? notificationBody,
    String? notificationChannel,
  }) async {
    openedPath = path;
    return ApkInstallOutcome.opened;
  }

  @override
  Future<void> clearPendingMarker() async {}
}

String listing(String tag) => jsonEncode([
  {
    'tag_name': tag,
    'draft': false,
    'prerelease': tag.contains('-'),
    'assets': [
      for (final target in UpdateTarget.values)
        {
          'name': target.assetName,
          'browser_download_url':
              'https://github.com/verseles/codewalk/releases/download/$tag/${target.assetName}',
        },
    ],
  },
]);

void main() {
  FakeFetcher? lastFetcher;
  FakeInstaller? lastInstaller;

  Future<UpdateCheckController> mount(
    WidgetTester tester, {
    required UpdateTarget? target,
    String? body,
    ReleaseSourceFailure failure = ReleaseSourceFailure.unavailable,
    bool foreground = false,
  }) async {
    final updates = UpdateCheckController(
      source: ImmediateSource(body, failure: failure),
      store: V2MetadataStore(backend: FakeMetadataBackend()),
      installedVersion: () async => '2.0.0-beta.1',
      target: target,
    );
    addTearDown(updates.dispose);
    ApkUpdateController? install;
    if (target == UpdateTarget.androidArm64) {
      final store = FakeStore();
      final fetcher = lastFetcher = FakeFetcher(store);
      final installer = lastInstaller = FakeInstaller();
      install = ApkUpdateController(
        fetcher: fetcher,
        installer: installer,
        fileStore: store,
        checks: updates,
        installedBuildNumber: () async => '1',
        packageName: () async => codewalkAndroidApplicationId,
        isForeground: () => foreground,
      );
      addTearDown(install.dispose);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiProvider(
            providers: [
              ChangeNotifierProvider<UpdateCheckController?>.value(
                value: updates,
              ),
              if (install != null)
                ChangeNotifierProvider<ApkUpdateController?>.value(
                  value: install,
                ),
            ],
            child: const UpdatesSettingsPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return updates;
  }

  Future<void> optInAndCheck(WidgetTester tester) async {
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    expect(
      find.text('Beta versions are previews and may have problems.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('updates_check')));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Android downloads the exact APK in-app and installs nothing itself',
    (tester) async {
      await mount(
        tester,
        target: UpdateTarget.androidArm64,
        body: listing('v2.0.0-beta.2'),
      );
      await optInAndCheck(tester);
      expect(find.text('Update available: v2.0.0-beta.2'), findsOneWidget);
      expect(find.text('Installed version: 2.0.0-beta.1'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('updates_install_command')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('updates_download')));
      await tester.pumpAndSettle();
      expect(
        lastFetcher!.downloaded,
        Uri.parse(
          'https://github.com/verseles/codewalk/releases/download/v2.0.0-beta.2/codewalk-android-arm64.apk',
        ),
      );
      expect(lastInstaller!.openedPath, isNull);
      expect(find.byKey(const ValueKey('updates_install')), findsOneWidget);
    },
  );

  testWidgets(
    'returning from Android installer can dismiss and unblock channel controls',
    (tester) async {
      final checks = await mount(
        tester,
        target: UpdateTarget.androidArm64,
        body: listing('v2.0.0-beta.2'),
        foreground: true,
      );
      await optInAndCheck(tester);
      await tester.tap(find.byKey(const ValueKey('updates_download')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('updates_install')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('updates_installer_opened')),
        findsOneWidget,
      );
      final channels = find.byType(SegmentedButton<UpdateChannel>);
      expect(
        tester
            .widget<SegmentedButton<UpdateChannel>>(channels)
            .onSelectionChanged,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('updates_dismiss_install')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SegmentedButton<UpdateChannel>>(channels)
            .onSelectionChanged,
        isNotNull,
      );
      expect(lastFetcher!.downloads, 1);
      expect(find.byKey(const ValueKey('updates_install')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('updates_install')));
      await tester.pumpAndSettle();
      expect(lastFetcher!.downloads, 1);
      expect(
        find.byKey(const ValueKey('updates_installer_opened')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('updates_dismiss_install')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stable'));
      await tester.pumpAndSettle();
      expect(checks.channel, UpdateChannel.stable);
      expect(
        find.byKey(const ValueKey('updates_installer_opened')),
        findsNothing,
      );
    },
  );

  for (final (target, command) in [
    (
      UpdateTarget.linuxArm64,
      'curl -fsSL https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.sh | '
          'CODEWALK_CHANNEL=beta CODEWALK_VERSION=v2.0.0-beta.3 sh',
    ),
    (
      UpdateTarget.windowsX64,
      "\$env:CODEWALK_CHANNEL='beta'; \$env:CODEWALK_VERSION='v2.0.0-beta.3'; "
          'try { irm https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.ps1 | iex } finally '
          '{ Remove-Item Env:CODEWALK_CHANNEL, Env:CODEWALK_VERSION }',
    ),
  ]) {
    testWidgets(
      '${target.name} shows and copies the exact-tag installer command',
      (tester) async {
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
        await mount(tester, target: target, body: listing('v2.0.0-beta.3'));
        await optInAndCheck(tester);
        expect(find.text(command), findsOneWidget);
        expect(find.byKey(const ValueKey('updates_download')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('updates_copy_command')));
        await tester.pumpAndSettle();
        expect(copied, command);
        expect(find.text('Command copied'), findsOneWidget);
      },
    );
  }

  testWidgets('stable reports up to date and a failure is shown', (
    tester,
  ) async {
    final updates = await mount(
      tester,
      target: UpdateTarget.linuxX64,
      body: listing('v2.0.0-beta.9'),
    );
    await tester.tap(find.byKey(const ValueKey('updates_check')));
    await tester.pumpAndSettle();
    expect(updates.channel, UpdateChannel.stable);
    expect(find.byKey(const ValueKey('updates_up_to_date')), findsOneWidget);

    final failing = await mount(tester, target: UpdateTarget.linuxX64);
    await tester.tap(find.byKey(const ValueKey('updates_check')));
    await tester.pumpAndSettle();
    expect(failing.status, UpdateCheckStatus.failed);
    expect(find.byKey(const ValueKey('updates_failed')), findsOneWidget);
    expect(
      find.text(
        'Unable to check for updates. Check your connection and try again.',
      ),
      findsOneWidget,
    );

    await mount(
      tester,
      target: UpdateTarget.linuxX64,
      failure: ReleaseSourceFailure.invalidResponse,
    );
    await tester.tap(find.byKey(const ValueKey('updates_check')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'GitHub sent an update answer CodeWalk could not read. Try again later.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an unsupported platform offers no check', (tester) async {
    await mount(tester, target: null);
    expect(find.byKey(const ValueKey('updates_unsupported')), findsOneWidget);
    expect(find.byKey(const ValueKey('updates_check')), findsNothing);
  });

  testWidgets('Settings Help wires a manual native beta check', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    final source = ImmediateSource(listing('v2.0.0-beta.2'));
    final graph = createAppDependencies(
      initialLink: Uri(path: '/settings'),
      metadataStore: V2MetadataStore(backend: FakeMetadataBackend()),
      updateSource: source,
      installedVersion: () async => '2.0.0-beta.1',
    );
    if (currentUpdateTarget() != UpdateTarget.androidArm64) {
      expect(graph.apkUpdates, isNull);
    }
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
    // Whole, or a row cut by the bottom edge takes no tap.
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings_updates_page')), findsOneWidget);
    if (currentUpdateTarget() != null) {
      expect(source.requests, 1, reason: 'startup checks silently');
      expect(find.byKey(const ValueKey('updates_up_to_date')), findsNothing);
      expect(find.byKey(const ValueKey('updates_check')), findsOneWidget);
      expect(find.byKey(const ValueKey('updates_unsupported')), findsNothing);
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('updates_check')));
      await tester.pumpAndSettle();
      expect(source.requests, 2);
      expect(find.byKey(const ValueKey('updates_available')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings_detail_back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('updates_available')), findsOneWidget);
      await tester.tap(find.text('Dismiss'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('updates_available')), findsNothing);
    }
  });
}
