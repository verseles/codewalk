import 'dart:ffi';

import 'package:codewalk_core/codewalk_core.dart';

import 'opencode_installer_io.dart';

/// Only on the systems whose installation was qualified (ADR-092).
HarnessInstaller? createHarnessInstaller() =>
    OpenCodeInstaller.assets.containsKey(Abi.current())
    ? OpenCodeInstaller()
    : null;
