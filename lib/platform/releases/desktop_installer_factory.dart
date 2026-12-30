import '../../shared/releases/desktop_update.dart';
import 'desktop_installer_stub.dart'
    if (dart.library.io) 'desktop_installer_io.dart'
    as platform;

DesktopUpdateInstaller createDesktopInstaller() =>
    platform.createDesktopInstaller();
