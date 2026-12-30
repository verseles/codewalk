import '../../shared/releases/desktop_update.dart';
import '../../shared/releases/update_selector.dart';

final class UnsupportedDesktopInstaller implements DesktopUpdateInstaller {
  @override
  bool get appliesOnRestart => false;
  @override
  Future<String?> takeFailedTag() async => null;
  @override
  Future<bool> available() async => false;
  @override
  Future<void> install(
    UpdateCandidate candidate, {
    required void Function(DesktopUpdateStatus, double) onProgress,
  }) async =>
      throw const DesktopUpdateException(DesktopUpdateFailure.unavailable);
  @override
  Future<bool> restart() async => false;
  @override
  void close() {}
}

DesktopUpdateInstaller createDesktopInstaller() =>
    UnsupportedDesktopInstaller();
