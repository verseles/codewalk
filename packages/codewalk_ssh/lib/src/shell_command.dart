/// Quotes [value] for a POSIX shell and for fish, which may be the user's own:
/// single quotes, with quotes and backslashes outside of them. Inside, fish
/// reads two backslashes as one, and one before a quote as part of the text.
String shellQuote(String value) {
  if (value.contains('\u0000')) {
    throw ArgumentError.value(value, 'value', 'NUL cannot cross a shell');
  }
  final quoted = value.replaceAllMapped(
    RegExp(r"\\+|'"),
    (match) => "'${match[0]!.split('').map((char) => '\\$char').join()}'",
  );
  return "'$quoted'";
}

String shellCommand(String script, Iterable<String> args) =>
    ['sh', '-c', shellQuote(script), 'sh', ...args.map(shellQuote)].join(' ');
