part of 'fake_codex.dart';

const _fsMissing = 'No such file or directory (os error 2)';

final class _FsNode {
  _FsNode({
    required this.directory,
    this.bytes,
    this.linkTarget,
    required this.createdMs,
    required this.modifiedMs,
  });
  final bool directory;
  List<int>? bytes;
  final String? linkTarget;
  final int createdMs;
  int modifiedMs;
}

String _normPath(String path) {
  var out = path.replaceAll(RegExp('/+'), '/');
  if (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out.isEmpty ? '/' : out;
}

String _parentPath(String path) {
  if (path == '/') return '/';
  final cut = path.lastIndexOf('/');
  return cut <= 0 ? '/' : path.substring(0, cut);
}

void _fsDir(FakeCodex codex, String path) {
  final at = _normPath(path);
  final now = codex._stamp();
  codex._fs.putIfAbsent(
    at,
    () => _FsNode(directory: true, createdMs: now, modifiedMs: now),
  );
}

void _fsPut(FakeCodex codex, String path, List<int> bytes) {
  final at = _normPath(path);
  final parent = _parentPath(at);
  var dir = '';
  for (final part in parent.split('/')) {
    if (part.isEmpty) continue;
    dir = '$dir/$part';
    _fsDir(codex, dir);
  }
  final now = codex._stamp();
  final existing = codex._fs[at];
  codex._fs[at] = _FsNode(
    directory: false,
    bytes: List<int>.from(bytes),
    createdMs: existing?.createdMs ?? now,
    modifiedMs: now,
  );
}

void _fsLink(FakeCodex codex, String path, String target) {
  final at = _normPath(path);
  final parent = _parentPath(at);
  var dir = '';
  for (final part in parent.split('/')) {
    if (part.isEmpty) continue;
    dir = '$dir/$part';
    _fsDir(codex, dir);
  }
  final now = codex._stamp();
  codex._fs[at] = _FsNode(
    directory: false,
    linkTarget: target,
    createdMs: now,
    modifiedMs: now,
  );
}

void _seedFakeFs(FakeCodex codex) {
  for (final dir in [
    '/fake',
    '/fake/project',
    '/fake/project/.git',
    '/fake/project/sub',
    '/fake/home',
    '/fake/home/skills',
    '/fake/home/skills/demo',
  ]) {
    _fsDir(codex, dir);
  }
  final now = codex._stamp();
  for (final (path, text) in [
    ('/fake/project/a.txt', 'hello\n'),
    ('/fake/project/sub/a.txt', 'in sub\n'),
    ('/fake/project/.git/config', '[core]\n'),
    ('/fake/home/skills/demo/SKILL.md', '---\nname: demo-skill\n---\n'),
  ]) {
    codex._fs[path] = _FsNode(
      directory: false,
      bytes: utf8.encode(text),
      createdMs: now,
      modifiedMs: now,
    );
  }
}

_FsNode? _fsResolve(FakeCodex codex, String path, [int depth = 0]) {
  final node = codex._fs[_normPath(path)];
  if (node == null || node.linkTarget == null || depth > 4) return node;
  final target = node.linkTarget!;
  final resolved = target.startsWith('/')
      ? _normPath(target)
      : _normPath('${_parentPath(_normPath(path))}/$target');
  return _fsResolve(codex, resolved, depth + 1);
}

(List<int>?, bool) _fsReadContent(FakeCodex codex, String path) {
  final node = codex._fs[_normPath(path)];
  if (node == null) return (null, false);
  final resolved = _fsResolve(codex, path);
  if (resolved == null) return (null, true);
  if (resolved.directory) return (null, false);
  return (resolved.bytes, true);
}

void _fsGetMetadata(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final path = _normPath(p['path'] as String? ?? '');
  final node = codex._fs[path];
  if (node == null) {
    conn.error(id, -32600, _fsMissing);
    return;
  }
  final resolved = _fsResolve(codex, path) ?? node;
  codex._reply(conn, id, {
    'isDirectory': resolved.directory,
    'isFile': !resolved.directory && node.linkTarget == null,
    'isSymlink': node.linkTarget != null,
    'createdAtMs': node.createdMs,
    'modifiedAtMs': node.modifiedMs,
    'sizeBytes':
        codex.hidesFileSizes || resolved.directory || resolved.bytes == null
        ? null
        : resolved.bytes!.length,
  });
}

void _fsReadFile(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final path = _normPath(p['path'] as String? ?? '');
  final node = codex._fs[path];
  if (node == null) {
    conn.error(id, -32600, _fsMissing);
    return;
  }
  final resolved = _fsResolve(codex, path);
  if (resolved == null || resolved.directory || resolved.bytes == null) {
    conn.error(id, -32600, 'Is a directory (os error 21)');
    return;
  }
  codex._reply(conn, id, {'dataBase64': base64Encode(resolved.bytes!)});
}

void _fsWriteFile(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final path = _normPath(p['path'] as String? ?? '');
  final List<int> bytes;
  try {
    bytes = base64Decode(p['dataBase64'] as String? ?? '');
  } on FormatException {
    conn.error(id, -32600, 'Invalid request: invalid base64');
    return;
  }
  final parent = codex._fs[_parentPath(path)];
  if (parent == null || !parent.directory) {
    conn.error(id, -32600, _fsMissing);
    return;
  }
  final existing = codex._fs[path];
  if (existing != null && existing.directory) {
    conn.error(id, -32600, 'Is a directory (os error 21)');
    return;
  }
  final now = codex._stamp();
  codex._fs[path] = _FsNode(
    directory: false,
    bytes: bytes,
    createdMs: existing?.createdMs ?? now,
    modifiedMs: now,
  );
  codex._reply(conn, id, const {});
}

void _fsCreateDirectory(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final path = _normPath(p['path'] as String? ?? '');
  final recursive = p['recursive'] != false;
  final existing = codex._fs[path];
  if (existing != null) {
    if (existing.directory) {
      codex._reply(conn, id, const {});
    } else {
      conn.error(id, -32600, 'File exists (os error 17)');
    }
    return;
  }
  final parent = codex._fs[_parentPath(path)];
  if (parent == null) {
    if (!recursive) {
      conn.error(id, -32600, _fsMissing);
      return;
    }
    var dir = '';
    for (final part in _parentPath(path).split('/')) {
      if (part.isEmpty) continue;
      dir = '$dir/$part';
      final node = codex._fs[dir];
      if (node != null && !node.directory) {
        conn.error(id, -32600, 'File exists (os error 17)');
        return;
      }
      _fsDir(codex, dir);
    }
  } else if (!parent.directory) {
    conn.error(id, -32600, 'Not a directory (os error 20)');
    return;
  }
  _fsDir(codex, path);
  codex._reply(conn, id, const {});
}

void _fsReadDirectory(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final path = _normPath(p['path'] as String? ?? '');
  final node = codex._fs[path];
  if (node == null) {
    conn.error(id, -32600, _fsMissing);
    return;
  }
  if (!node.directory) {
    conn.error(id, -32600, 'Not a directory (os error 20)');
    return;
  }
  final prefix = path == '/' ? '/' : '$path/';
  final names = <String>[];
  for (final key in codex._fs.keys) {
    if (!key.startsWith(prefix)) continue;
    final rest = key.substring(prefix.length);
    if (rest.isEmpty || rest.contains('/')) continue;
    names.add(rest);
  }
  names.sort();
  codex._reply(conn, id, {
    'entries': [
      for (final name in names)
        {
          'fileName': name,
          'isDirectory': codex._fs['$prefix$name']!.directory,
          'isFile':
              !codex._fs['$prefix$name']!.directory &&
              codex._fs['$prefix$name']!.linkTarget == null,
        },
    ],
  });
}

void _fuzzyFileSearch(
  FakeCodex codex,
  _FakeConn conn,
  Object? id,
  Map<String, Object?> p,
) {
  final query = (p['query'] as String? ?? '').toLowerCase();
  final roots = switch (p['roots']) {
    final List<Object?> roots => roots.whereType<String>().toList(),
    _ => <String>[codex.project],
  };
  final files = <Map<String, Object?>>[];
  for (final rawRoot in roots) {
    final root = _normPath(rawRoot);
    final prefix = root == '/' ? '/' : '$root/';
    for (final MapEntry(key: path, value: node) in codex._fs.entries) {
      if (!path.startsWith(prefix)) continue;
      final relative = path.substring(prefix.length);
      if (relative.isEmpty) continue;
      final name = relative.split('/').last;
      if (query.isNotEmpty && !name.toLowerCase().contains(query)) continue;
      files.add({
        'root': root,
        'path': relative,
        'match_type': node.directory ? 'directory' : 'file',
        'file_name': name,
        'score': 100,
        'indices': const [0, 1, 2],
      });
    }
  }
  codex._reply(conn, id, {'files': files});
}

String _fsText(FakeCodex codex, String path) {
  final (bytes, exists) = _fsReadContent(codex, path);
  if (!exists || bytes == null) return '';
  return utf8.decode(bytes, allowMalformed: true);
}
