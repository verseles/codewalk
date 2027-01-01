import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:flutter/foundation.dart';

/// Tells Flutter's license registry the terms of the busybox-w32 that comes
/// with the app on Windows, read from the files beside the executable: as an
/// asset its text would go to every platform.
void registerBusyboxLicense({bool? windows, String? folder}) {
  if (!(windows ?? Platform.isWindows)) return;
  LicenseRegistry.addLicense(() async* {
    final String text;
    try {
      text = await File(
        '${folder ?? bundledShellFolder}${Platform.pathSeparator}LICENSE.txt',
      ).readAsString();
    } on IOException {
      // An error here would hide every other license.
      return;
    }
    yield LicenseEntryWithLineBreaks(
      const ['busybox-w32'],
      'busybox-w32 $bundledShellVersion, a separate program that comes with '
      'CodeWalk for Windows, unmodified.\n\n'
      'Its complete source is in third_party/busybox-w32 of the source code '
      'of this release: https://github.com/verseles/codewalk/releases\n\n'
      '$text',
    );
  });
}
