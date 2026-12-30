import 'dart:ffi';

import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/releases/play_build.dart';
import 'opencode_installer_io.dart';

/// Only on the systems whose installation was qualified (ADR-092). The Google
/// Play build may not even hold the code that downloads programs (ADR-083).
HarnessInstaller? createHarnessInstaller() =>
    !kPlayBuild && OpenCodeInstaller.assets.containsKey(Abi.current())
    ? OpenCodeInstaller()
    : null;
