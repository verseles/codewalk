final _drive = RegExp(r'^[A-Za-z]:[\\/]');

/// Whether [path] starts at a drive of Windows. A share of another computer
/// does not: only asking for one signs in there.
bool claudeIsWindowsPath(String path) => _drive.hasMatch(path);

/// [path] as the scripts take it: `C:/folder` for one of Windows, any other as
/// it is.
String claudeScriptPath(String path) => claudeIsWindowsPath(path)
    ? '${path[0].toUpperCase()}${path.substring(1).replaceAll(r'\', '/')}'
    : path;

/// [path] as the person sees it and a project is told by: `C:\folder`, which
/// Claude Code itself writes, for one of Windows; any other as it is.
String claudeShownPath(String path) => claudeIsWindowsPath(path)
    ? '${path[0].toUpperCase()}${path.substring(1).replaceAll('/', r'\')}'
    : path;

/// The arguments of a script for a shell of Windows. Only a path starts with a
/// drive: what a person wrote goes through the input, never as an argument.
List<String> claudeScriptArguments(List<String> arguments) => [
  for (final argument in arguments) claudeScriptPath(argument),
];
