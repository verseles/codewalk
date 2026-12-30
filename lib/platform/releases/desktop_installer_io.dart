import 'dart:io';

import '../../shared/releases/desktop_update.dart';
import 'linux_installer_io.dart';
import 'windows_installer_io.dart';

DesktopUpdateInstaller createDesktopInstaller() =>
    Platform.isWindows ? WindowsInstallerIo() : LinuxInstallerIo();
