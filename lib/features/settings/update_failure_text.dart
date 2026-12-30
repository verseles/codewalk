import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/releases/apk_update.dart';
import '../../shared/releases/desktop_update.dart';

String apkUpdateFailureText(V2Localizations l, ApkUpdateFailure? failure) =>
    switch (failure) {
      ApkUpdateFailure.network ||
      ApkUpdateFailure.timeout => l.updatesFailureNetwork,
      ApkUpdateFailure.http => l.updatesFailureHttp,
      ApkUpdateFailure.storage => l.updatesFailureStorage,
      ApkUpdateFailure.checksumUnavailable ||
      ApkUpdateFailure.checksumMismatch ||
      ApkUpdateFailure.manifestInvalid => l.updatesFailureIntegrity,
      ApkUpdateFailure.downgrade => l.updatesFailureDowngrade,
      ApkUpdateFailure.unsupported => l.updatesFailureUnsupported,
      ApkUpdateFailure.installerDenied => l.updatesFailureInstallDenied,
      ApkUpdateFailure.installerUnavailable => l.updatesFailureInstallerMissing,
      ApkUpdateFailure.installerFailed => l.updatesFailureInstaller,
      ApkUpdateFailure.fileMissing => l.updatesFailureFileMissing,
      ApkUpdateFailure.tooLarge => l.updatesFailureTooLarge,
      ApkUpdateFailure.cancelled || null => l.updatesUpdateFailed,
    };

String desktopUpdateFailureText(
  V2Localizations l,
  DesktopUpdateFailure failure,
) => switch (failure) {
  DesktopUpdateFailure.unavailable => l.updatesLinuxUnavailable,
  DesktopUpdateFailure.network => l.updatesFailureNetwork,
  DesktopUpdateFailure.http => l.updatesFailureHttp,
  DesktopUpdateFailure.tooLarge => l.updatesFailureTooLarge,
  DesktopUpdateFailure.integrity => l.updatesFailureIntegrity,
  DesktopUpdateFailure.storage => l.updatesFailureStorage,
  DesktopUpdateFailure.install => l.updatesFailureInstaller,
  DesktopUpdateFailure.restart => l.updatesRestartFailed,
  DesktopUpdateFailure.otherWindow => l.updatesOtherWindow,
  DesktopUpdateFailure.notApplied => l.updatesNotApplied,
};
