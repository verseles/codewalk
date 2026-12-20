/// Quotes [value] for a POSIX shell: single quotes, with `'\''` for a quote.
String shellQuote(String value) {
  if (value.contains('\u0000')) {
    throw ArgumentError.value(value, 'value', 'NUL cannot cross a shell');
  }
  return "'${value.replaceAll("'", r"'\''")}'";
}

String shellCommand(String script, Iterable<String> args) =>
    ['sh', '-c', shellQuote(script), 'sh', ...args.map(shellQuote)].join(' ');
