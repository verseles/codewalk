import 'dart:convert';
import 'dart:io';

typedef RecordedFrame = ({
  String client,
  bool sent,
  Map<String, Object?> frame,
});

/// One scenario of the real app-server (`tool/codex/record_codex.py`).
List<RecordedFrame> recording(String scenario, {String version = '0.173.0'}) {
  var root = Directory.current;
  while (!Directory('${root.path}/test/contract/fixtures').existsSync()) {
    root = root.parent;
  }
  final lines = File(
    '${root.path}/test/contract/fixtures/codex/$version/scenarios-linux/'
    '$scenario.jsonl',
  ).readAsLinesSync();
  return [
    for (final line in lines)
      switch (jsonDecode(line)) {
        {
          'c': final String client,
          'd': final String direction,
          'm': final Map<String, Object?> frame,
        } =>
          (client: client, sent: direction == '>', frame: frame),
        _ => throw FormatException('Unreadable recording line', line),
      },
  ];
}
