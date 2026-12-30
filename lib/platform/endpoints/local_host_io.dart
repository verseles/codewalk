import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:flutter/foundation.dart';

import 'connect_options.dart';

/// This computer, for everything the running app does on it through a POSIX
/// shell. Where the app has none it opens nothing, so a server saved there is
/// only unreachable.
Future<LocalHostConnection> openLocalHost({bool refresh = false}) async =>
    runsHarnessesHere() && defaultTargetPlatform != TargetPlatform.windows
    ? LocalHostConnection.open(refresh: refresh)
    : throw const SshException(SshFailure.unreachable);
