import 'dart:async';

import 'package:codewalk/features/settings/desktop_update_controller.dart';
import 'package:codewalk/features/settings/update_check_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/diagnostics/diagnostics_controller.dart';
import 'package:codewalk/shared/releases/app_version.dart';
import 'package:codewalk/shared/releases/desktop_update.dart';
import 'package:codewalk/shared/releases/update_selector.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'release_announcements_controller_test.dart' show Source;

class Installer implements DesktopUpdateInstaller {
  bool supported = true;
  String? failedTag;
  DesktopUpdateFailure? refusal;
  @override
  bool appliesOnRestart = false;
  @override
  Future<String?> takeFailedTag() async => failedTag;
  int installs = 0;
  final completion = Completer<void>();
  final events = <String>[];
  @override
  Future<bool> available() async => supported;
  @override
  Future<void> install(
    UpdateCandidate candidate, {
    required void Function(DesktopUpdateStatus, double) onProgress,
  }) async {
    installs++;
    onProgress(DesktopUpdateStatus.installing, 1);
    await completion.future;
  }

  @override
  Future<bool> restart() async {
    if (refusal case final why?) throw DesktopUpdateException(why);
    events.add('spawn');
    return true;
  }

  @override
  void close() {}
}

void main() {
  final candidate = UpdateCandidate(
    tag: 'v2.0.0-beta.7',
    version: AppVersion.tryParse('2.0.0-beta.7')!,
    assetUrl: Uri.parse(
      'https://github.com/verseles/codewalk/releases/download/v2.0.0-beta.7/codewalk-linux-x64.tar.gz',
    ),
  );
  test(
    'changing to stable clears failed beta activity and retry target',
    () async {
      final checks = UpdateCheckController(
        source: Source(),
        store: V2MetadataStore(backend: FakeMetadataBackend()),
        installedVersion: () async => '2.0.0-beta.1',
        target: UpdateTarget.linuxX64,
      );
      await checks.setChannel(UpdateChannel.beta);
      final controller = DesktopUpdateController(
        Installer()..supported = false,
        checks: checks,
      );
      addTearDown(() {
        controller.dispose();
        checks.dispose();
      });
      await controller.install(candidate);
      expect(controller.status, DesktopUpdateStatus.failed);
      await checks.setChannel(UpdateChannel.stable);
      expect(controller.status, DesktopUpdateStatus.idle);
      expect(controller.candidate, isNull);
      expect(controller.failure, isNull);
    },
  );
  test('a start tells the update that was not put in place (#770)', () async {
    final checks = UpdateCheckController(
      source: Source(),
      store: V2MetadataStore(backend: FakeMetadataBackend()),
      installedVersion: () async => '2.0.0',
      target: UpdateTarget.windowsX64,
    );
    final controller = DesktopUpdateController(
      Installer()..failedTag = 'v2.9.0',
      checks: checks,
    );
    addTearDown(() {
      controller.dispose();
      checks.dispose();
    });
    await controller.restore();
    expect(controller.status, DesktopUpdateStatus.failed);
    expect(controller.failure, DesktopUpdateFailure.notApplied);
    expect(controller.candidate!.tag, 'v2.9.0');
    expect(
      installCommand(controller.candidate!),
      "\$env:CODEWALK_CHANNEL='stable'; \$env:CODEWALK_VERSION='v2.9.0'; "
      'try { irm https://raw.githubusercontent.com/verseles/codewalk/HEAD/install.ps1 | iex } finally '
      '{ Remove-Item Env:CODEWALK_CHANNEL, Env:CODEWALK_VERSION }',
    );
    // Settings still loading what it saved does not take it away.
    await checks.restore();
    expect(controller.failure, DesktopUpdateFailure.notApplied);
    await checks.setChannel(UpdateChannel.beta);
    expect(controller.status, DesktopUpdateStatus.idle);
  });
  test('another window keeps the app open and the update ready', () async {
    final installer = Installer()
      ..refusal = DesktopUpdateFailure.otherWindow
      ..completion.complete();
    final controller = DesktopUpdateController(
      installer,
      afterRestart: () async => installer.events.add('exit'),
    );
    addTearDown(controller.dispose);
    await controller.install(candidate);
    expect(await controller.restart(), isFalse);
    expect(controller.failure, DesktopUpdateFailure.otherWindow);
    expect(controller.status, DesktopUpdateStatus.ready);
    installer.refusal = null;
    expect(await controller.restart(), isTrue);
    expect(controller.failure, isNull);
    expect(installer.events, ['spawn', 'exit']);
  });
  test('one installer runs and drafts flush before spawn and exit', () async {
    final installer = Installer();
    final controller = DesktopUpdateController(
      installer,
      beforeRestart: () async => installer.events.add('flush'),
      afterRestart: () async => installer.events.add('exit'),
    );
    addTearDown(controller.dispose);
    final first = controller.install(candidate);
    await pumpEventQueue();
    await controller.install(candidate);
    expect(installer.installs, 1);
    expect(await controller.restart(), isFalse);
    installer.completion.complete();
    await first;
    expect(controller.status, DesktopUpdateStatus.ready);
    expect(await controller.restart(), isTrue);
    expect(installer.events, ['flush', 'spawn', 'exit']);
  });
  test('App Logs tell how each update ended, and none before it did', () async {
    final diagnostics = DiagnosticsController()..setEnabled(true);
    addTearDown(diagnostics.dispose);
    Future<List<(DiagnosticOutcome, DiagnosticDetail?)>> told(
      Installer installer,
      Future<void> Function(DesktopUpdateController) act,
    ) async {
      diagnostics.clear();
      final checks = UpdateCheckController(
        source: Source(),
        store: V2MetadataStore(backend: FakeMetadataBackend()),
        installedVersion: () async => '2.0.0',
        target: UpdateTarget.windowsX64,
      );
      final controller = DesktopUpdateController(
        installer,
        checks: checks,
        diagnostics: diagnostics,
      );
      await act(controller);
      controller.dispose();
      checks.dispose();
      return [for (final e in diagnostics.events) (e.outcome, e.detail)];
    }

    Future<void> install(DesktopUpdateController c) => c.install(candidate);
    const failure = DiagnosticOutcome.failure;
    expect(await told(Installer()..completion.complete(), install), [
      (DiagnosticOutcome.success, null),
    ]);
    expect(
      await told(
        Installer()
          ..appliesOnRestart = true
          ..completion.complete(),
        install,
      ),
      isEmpty,
    );
    final broken = Installer();
    expect(
      await told(broken, (controller) async {
        final done = controller.install(candidate);
        broken.completion.completeError(ArgumentError('unsendable'));
        await done;
      }),
      [(failure, DiagnosticDetail.updateInstall)],
    );
    expect(
      await told(
        Installer()
          ..appliesOnRestart = true
          ..refusal = DesktopUpdateFailure.otherWindow
          ..completion.complete(),
        (controller) async {
          await install(controller);
          await controller.restart();
        },
      ),
      [(failure, DiagnosticDetail.updateOtherWindow)],
    );
    expect(await told(Installer()..failedTag = 'v2.9.0', (c) => c.restore()), [
      (failure, DiagnosticDetail.updateNotApplied),
    ]);
  });
  test('unsupported installation never starts a process', () async {
    final installer = Installer()..supported = false;
    final diagnostics = DiagnosticsController()..setEnabled(true);
    addTearDown(diagnostics.dispose);
    final controller = DesktopUpdateController(
      installer,
      diagnostics: diagnostics,
    );
    addTearDown(controller.dispose);
    await controller.install(candidate);
    expect(installer.installs, 0);
    expect(controller.failure, DesktopUpdateFailure.unavailable);
    final event = diagnostics.events.single;
    expect(event.operation, DiagnosticOperation.appUpdate);
    expect(event.outcome, DiagnosticOutcome.failure);
    expect(event.detail, DiagnosticDetail.updateUnavailable);
  });
}
