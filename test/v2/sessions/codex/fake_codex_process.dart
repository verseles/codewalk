part of 'fake_codex.dart';

void _dropFakeProcesses(FakeCodex codex, _FakeConn conn) {
  codex._processes.removeWhere((_, process) => identical(process.conn, conn));
}

final class _FakeProcess {
  _FakeProcess({
    required this.id,
    required this.conn,
    required this.cwd,
    required this.cols,
    required this.rows,
  });
  final String id;
  final _FakeConn conn;
  final String cwd;
  int cols;
  int rows;
  final buffer = <int>[];
  bool alive = true;
  int pendingWrites = 0;
}

void _processSpawn(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final handle = p['processHandle'] as String? ?? '';
  if (codex._processes.containsKey(handle)) {
    conn.error(id, -32600, 'process handle already active');
    return;
  }
  final size = p['size'];
  final cols = size is Map ? size['cols'] as int? ?? 80 : 80;
  final rows = size is Map ? size['rows'] as int? ?? 24 : 24;
  void start() {
    codex._processes[handle] = _FakeProcess(
      id: handle,
      conn: conn,
      cwd: p['cwd'] as String? ?? codex.project,
      cols: cols,
      rows: rows,
    );
  }

  final gate = codex.spawnGate;
  if (gate != null) {
    codex.spawnGate = null;
    unawaited(
      gate.future.then((_) {
        if (!conn.closed) {
          start();
          codex._reply(conn, id, const {});
        }
      }),
    );
    return;
  }
  if (codex.spawnExitBeforeAnswer case final exitCode?) {
    codex.spawnExitBeforeAnswer = null;
    codex._notify('process/exited', {
      'processHandle': handle,
      'exitCode': exitCode,
      'stdout': '',
      'stdoutCapReached': false,
      'stderr': '',
      'stderrCapReached': false,
    });
    codex._reply(conn, id, const {});
    return;
  }
  start();
  codex._reply(conn, id, const {});
}

List<({String method, Map<String, Object?> params})> _consumeProcessInput(
  FakeCodex codex,
  _FakeProcess process,
  List<int> bytes,
) {
  final out = <({String method, Map<String, Object?> params})>[];
  if (!process.alive) return out;
  process.buffer.addAll(bytes);
  while (true) {
    final newline = process.buffer.indexOf(10);
    if (newline < 0) break;
    final lineBytes = process.buffer.sublist(0, newline);
    process.buffer.removeRange(0, newline + 1);
    final line = utf8.decode(lineBytes, allowMalformed: true);
    var output = '';
    if (line.startsWith('echo ')) {
      output += '\r${line.substring(5)}\r\n';
    } else if (line.isNotEmpty) {
      output += '\r$line\r\n';
    }
    int? exitCode;
    for (final raw in line.split(';')) {
      final command = raw.trim();
      if (command.isEmpty) continue;
      if (command == 'pwd') {
        output += '${process.cwd}\r\n';
      } else if (command == 'stty size') {
        output += '${process.rows} ${process.cols}\r\n';
      } else if (command.startsWith('echo ')) {
        output += '${_processEcho(command.substring(5))}\r\n';
      } else if (command.startsWith('exit')) {
        exitCode = int.tryParse(command.substring(4).trim()) ?? 0;
        break;
      }
    }
    if (output.isNotEmpty) {
      out.add((
        method: 'process/outputDelta',
        params: {
          'processHandle': process.id,
          'stream': 'stdout',
          'deltaBase64': base64Encode(utf8.encode(output)),
          'capReached': false,
        },
      ));
    }
    if (exitCode != null) {
      process.alive = false;
      out.add((
        method: 'process/exited',
        params: {
          'processHandle': process.id,
          'exitCode': exitCode,
          'stdout': '',
          'stdoutCapReached': false,
          'stderr': '',
          'stderrCapReached': false,
        },
      ));
      break;
    }
  }
  return out;
}

String _processEcho(String raw) {
  var text = raw.trim();
  if (text.length >= 2 &&
      ((text.startsWith('"') && text.endsWith('"')) ||
          (text.startsWith("'") && text.endsWith("'")))) {
    text = text.substring(1, text.length - 1);
  }
  return text.replaceAllMapped(RegExp(r'\$\(\(([^)]+)\)\)'), (match) {
    final expression = match.group(1) ?? '';
    final parts = expression.split('*');
    if (parts.length == 2) {
      final a = int.tryParse(parts[0].trim());
      final b = int.tryParse(parts[1].trim());
      if (a != null && b != null) return '${a * b}';
    }
    return match.group(0)!;
  });
}

void _processWriteStdin(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final handle = p['processHandle'] as String? ?? '';
  final process = codex._processes[handle];
  if (process == null) {
    conn.error(id, -32600, 'process not found');
    return;
  }
  final List<int> bytes;
  try {
    bytes = base64Decode(p['deltaBase64'] as String? ?? '');
  } on FormatException {
    conn.error(id, -32600, 'Invalid request: invalid base64');
    return;
  }
  void finish() {
    final events = _consumeProcessInput(codex, process, bytes);
    codex._reply(conn, id, const {});
    for (final event in events) {
      codex._notify(event.method, event.params);
    }
    if (!process.alive) codex._processes.remove(handle);
  }

  if (process.pendingWrites > 0) {
    // Concurrent input arrives out of order on purpose.
    finish();
    return;
  }
  process.pendingWrites++;
  late final Timer timer;
  timer = Timer(const Duration(milliseconds: 5), () {
    codex._timers.remove(timer);
    process.pendingWrites--;
    finish();
  });
  codex._timers.add(timer);
}

void _processResizePty(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final handle = p['processHandle'] as String? ?? '';
  final process = codex._processes[handle];
  final size = p['size'];
  if (process != null && size is Map) {
    process.cols = size['cols'] as int? ?? process.cols;
    process.rows = size['rows'] as int? ?? process.rows;
  }
  codex._reply(conn, id, const {});
}

void _processKill(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final handle = p['processHandle'] as String? ?? '';
  codex._processes.remove(handle);
  codex._reply(conn, id, const {});
}
