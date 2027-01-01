import 'dart:async';
import 'dart:io';

/// Tells its number, and gives back what it reads until its input ends. Told
/// to be `deaf`, it goes on after that; told to `quit`, it ends by itself.
Future<void> main(List<String> arguments) async {
  stdout.writeln('pid $pid');
  await stdout.flush();
  // More than a pipe holds.
  stderr.write('x' * 200000);
  await stderr.flush();
  if (arguments.contains('quit')) exit(3);
  await stdin.forEach(stdout.add);
  await stdout.flush();
  if (arguments.contains('deaf')) {
    await Future<void>.delayed(const Duration(minutes: 2));
  }
}
