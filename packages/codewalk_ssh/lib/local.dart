/// This computer as the machine a harness runs on. Needs `dart:io`, and a POSIX
/// system for all but `ProcessChannel` and what has Windows in its name, so it
/// stays out of the main library, which every platform compiles.
library;

export 'src/local_connection.dart' show LocalHostConnection;
export 'src/local_environment.dart' show LocalEnvironment;
export 'src/local_windows.dart' show WindowsHost, WindowsProcess;
export 'src/process_channel.dart' show ProcessChannel;
export 'src/windows_shell.dart' show WindowsShellConnection;
