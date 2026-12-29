import 'dart:convert';
import 'dart:io';

typedef Recorded = ({String connection, String direction, Object? message});

/// A recording of omp 19.8.15, from whichever folder the tests run in.
List<Recorded> recording(String name) {
  const path = 'test/fixtures/v19_8_15';
  final near = File('$path/$name.jsonl');
  final file = near.existsSync()
      ? near
      : File('packages/harness_omp/$path/$name.jsonl');
  return [
    for (final line in file.readAsLinesSync())
      if (jsonDecode(line) case {
        'c': final String connection,
        'dir': final String direction,
        'msg': final Object? message,
      })
        (connection: connection, direction: direction, message: message),
  ];
}
