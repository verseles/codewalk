import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';

import 'connect_options.dart';

/// This computer, for everything the running app does on it. Where the app
/// runs no harness it opens nothing, so a server saved there is only
/// unreachable.
Future<LocalHostConnection> openLocalHost({bool refresh = false}) async =>
    runsHarnessesHere()
    ? LocalHostConnection.open(refresh: refresh)
    : throw const SshException(SshFailure.unreachable);
