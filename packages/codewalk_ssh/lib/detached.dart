/// Runs of a harness that outlive the connection which started them, on any
/// `HostConnection`. Fixed POSIX programs and what reads their files back.
/// `LocalHostShell` needs `dart:io`, so this stays out of the main library.
library;

export 'src/detached/deliver_script.dart';
export 'src/detached/host_facts.dart';
export 'src/detached/host_shell.dart';
export 'src/detached/line_splitter.dart';
export 'src/detached/local_host_shell.dart';
export 'src/detached/run_log.dart';
export 'src/detached/run_scripts.dart';
