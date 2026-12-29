import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/detached.dart';

typedef AntigravityShell = HostShell;
typedef AntigravityShellResult = HostShellResult;
typedef AntigravityProcess = HostShellProcess;
typedef SshAntigravityShell = SshHostShell;

Future<Map<String, Uri>> antigravityProjectIcons(
  AntigravityShell shell,
  Iterable<String> projects,
) => readProjectIcons(
  (roots, timeout) async =>
      (await shell.run(projectIconsScript, roots, timeout: timeout)).stdoutText,
  projects,
);
