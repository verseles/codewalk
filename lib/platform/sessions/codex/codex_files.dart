import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/server_path.dart';
import '../../../shared/sessions/session_project_files.dart';
import 'codex_servers.dart';

/// Whether [root] is a folder of Windows, also as a share told as
/// `//server/share`.
bool _ofWindows(String root) => !root.startsWith('/') || root.startsWith('//');

/// [path] below [root], as Codex tells it, with `/` between its names: a
/// server on Windows puts `\` there, which elsewhere is part of a name.
String codexSlashed(String root, String path) =>
    _ofWindows(root) ? path.replaceAll(r'\', '/') : path;

/// [path] inside [root], or null when it names something outside it.
String? codexProjectPath(String root, String path) {
  path = codexSlashed(root, path);
  final trimmed = path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
  final parts = trimmed.split('/');
  if (trimmed.isEmpty ||
      trimmed.contains('\u0000') ||
      parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
    return null;
  }
  // A drive or a stream of a file, and `.. `, which goes up as `..` does.
  if (_ofWindows(root) && parts.any(RegExp(r':|^[. ]+$').hasMatch)) return null;
  if (!root.startsWith('/')) return resolveServerPath(root, trimmed);
  return '${root.endsWith('/') ? root : '$root/'}$trimmed';
}

/// What the names in the folder [absolute] start with, seen from [directory].
String codexFolderPrefix(String directory, String absolute) {
  if (absolute == directory) return '';
  final root = _opened(directory);
  return absolute.startsWith(root)
      ? '${codexSlashed(directory, absolute.substring(root.length))}/'
      : _opened(absolute);
}

/// [folder] with what comes before a name in it. Codex tells a conversation by
/// its exact folder, so no other separator gets into one of Windows.
String _opened(String folder) {
  final separator = !folder.startsWith('/') && folder.contains(r'\')
      ? r'\'
      : '/';
  return folder.endsWith(separator) ? folder : '$folder$separator';
}

/// The size of the file at [path] and whether it is a link; null for what is
/// no file.
Future<({int? size, bool link})?> codexFileInfo(
  CodexServer server,
  String path,
) async {
  final answer = await server.link.call('fs/getMetadata', {'path': path});
  return answer['isFile'] == true || answer['isSymlink'] == true
      ? (
          size: jsonCount(answer['sizeBytes']),
          link: answer['isSymlink'] == true,
        )
      : null;
}

Future<Uint8List> codexReadFile(CodexServer server, String path) async {
  final answer = await server.link.call('fs/readFile', {
    'path': path,
  }, timeout: const Duration(minutes: 2));
  return base64.decode(answer['dataBase64'] as String? ?? '');
}

/// Codex says only in words why the machine refused a file. A folder missing
/// on the way has a number of its own, on Windows and elsewhere.
bool _missing(CodexCallException error) =>
    error.failure == CodexCallFailure.refused &&
    (error.message ?? '').contains(RegExp(r'os error (2|3|20)\)'));

/// The files of one project over Codex's own file calls.
final class CodexProjectFiles implements ProjectFiles {
  CodexProjectFiles(this._server, this.root, this._usable);
  final CodexServer _server;
  final bool Function() _usable;
  static const _maxUnknownSize = 8 * 1024 * 1024;
  @override
  final String root;
  @override
  bool get canFind => true;

  FileEntry _entry(String path, {required bool directory}) => FileEntry(
    ref: FileRef(project: ProjectRef(_server.harness.host, root), path: path),
    kind: OpenValue.known(directory ? FileKind.directory : FileKind.file),
  );

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) => _Read(
    _usable,
    () async {
      final at = path == null ? root : codexProjectPath(root, path);
      if (at == null) {
        throw const ProjectFileException(ProjectFileFailure.invalid);
      }
      final answer = await _server.link.call('fs/readDirectory', {'path': at});
      final parent = path == null
          ? ''
          : path.endsWith('/')
          ? path
          : '$path/';
      return [
        for (final entry in jsonObjects(answer['entries']))
          if (jsonText(entry['fileName']) case final name?
              when !name.contains('/'))
            _entry('$parent$name', directory: entry['isDirectory'] == true),
      ];
    },
  );

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _Read(_usable, () async {
        final answer = await _server.link.call('fuzzyFileSearch', {
          'query': query,
          'roots': [root],
        });
        return [
          for (final found in jsonObjects(answer['files']))
            if (_told(found) case final path?
                when !path.startsWith('.git/') &&
                    codexProjectPath(root, path) != null)
              _entry(path, directory: found['match_type'] == 'directory'),
        ];
      });

  String? _told(Json found) => switch (jsonText(found['path'])) {
    final path? => codexSlashed(root, path),
    null => null,
  };

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _Read(_usable, () async {
    final at = codexProjectPath(root, path);
    if (at == null) {
      throw const ProjectFileException(ProjectFileFailure.invalid);
    }
    final info = await codexFileInfo(_server, at);
    if (info == null) {
      throw const ProjectFileException(ProjectFileFailure.notFound);
    }
    if ((info.size ?? 0) > maxBytes) {
      throw ProjectFileException(ProjectFileFailure.tooLarge, size: info.size);
    }
    // The file comes whole in one message, and one over 64 MiB ends the link
    // every conversation of the server shares: a size this server does not
    // tell is not risked past what a viewer or a picture reads.
    if (info.size == null && maxBytes > _maxUnknownSize) {
      throw const ProjectFileException(ProjectFileFailure.unknownSize);
    }
    final bytes = await codexReadFile(_server, at);
    if (bytes.length > maxBytes) {
      throw const ProjectFileException(ProjectFileFailure.tooLarge);
    }
    return ProjectFileBytes(bytes: bytes);
  });
}

final class _Read<T> implements ProjectFileRead<T> {
  _Read(bool Function() usable, Future<T> Function() run) {
    result = () async {
      void check() {
        if (_cancelled) {
          throw const ProjectFileException(ProjectFileFailure.cancelled);
        }
        if (!usable()) {
          throw const ProjectFileException(ProjectFileFailure.stale);
        }
      }

      check();
      try {
        final value = await run();
        check();
        return value;
      } on CodexCallException catch (error) {
        check();
        throw ProjectFileException(
          _missing(error)
              ? ProjectFileFailure.notFound
              : switch (error.failure) {
                  CodexCallFailure.refused => ProjectFileFailure.unavailable,
                  CodexCallFailure.unsupported =>
                    ProjectFileFailure.incompatible,
                  CodexCallFailure.disconnected =>
                    ProjectFileFailure.unavailable,
                  CodexCallFailure.unanswered => ProjectFileFailure.timeout,
                },
        );
      } on FormatException {
        throw const ProjectFileException(ProjectFileFailure.incompatible);
      }
    }();
  }
  bool _cancelled = false;
  @override
  late final Future<T> result;
  @override
  void cancel() => _cancelled = true;
}

/// Overwrites a file of the project that is still what the user opened.
final class CodexFileWriter implements ProjectFileWriter {
  CodexFileWriter(this._server, this.root, this._usable);
  final CodexServer _server;
  final bool Function() _usable;
  @override
  final String root;

  static const maxBytes = 8 * 1024 * 1024;

  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) => _Write(_usable, (check) async {
    const invalid = ProjectFileWriteException(ProjectFileWriteFailure.invalid);
    final at = codexProjectPath(root, path);
    if (at == null) throw invalid;
    if (bytes.length > maxBytes) {
      throw const ProjectFileWriteException(ProjectFileWriteFailure.tooLarge);
    }
    final info = await codexFileInfo(_server, at);
    if (info == null) throw invalid;
    // A link may lead out of the project.
    if (info.link) {
      throw const ProjectFileWriteException(ProjectFileWriteFailure.untrusted);
    }
    if ((info.size ?? 0) > maxBytes) {
      throw const ProjectFileWriteException(ProjectFileWriteFailure.tooLarge);
    }
    final now = await codexReadFile(_server, at);
    if (listEquals(now, bytes)) {
      return ProjectFileWriteReceipt(reconciled: true, bytes: bytes);
    }
    if (!forceOverwrite &&
        expectedBaseline != null &&
        !listEquals(now, expectedBaseline)) {
      throw const ProjectFileWriteException(ProjectFileWriteFailure.conflict);
    }
    check();
    await _server.link.call('fs/writeFile', {
      'path': at,
      'dataBase64': base64.encode(bytes),
    }, timeout: const Duration(minutes: 2));
    if (!listEquals(await codexReadFile(_server, at), bytes)) {
      throw const ProjectFileWriteException(ProjectFileWriteFailure.conflict);
    }
    return ProjectFileWriteReceipt(reconciled: false, bytes: bytes);
  });
}

final class _Write implements ProjectFileWriteOperation {
  _Write(
    bool Function() usable,
    Future<ProjectFileWriteReceipt> Function(void Function() check) run,
  ) {
    result = () async {
      void check() {
        if (_cancelled) {
          throw const ProjectFileWriteException(
            ProjectFileWriteFailure.cancelled,
          );
        }
        if (!usable()) {
          throw const ProjectFileWriteException(ProjectFileWriteFailure.stale);
        }
      }

      check();
      try {
        return await run(check);
      } on CodexCallException catch (error) {
        check();
        throw ProjectFileWriteException(
          _missing(error)
              ? ProjectFileWriteFailure.notFound
              : switch (error.failure) {
                  CodexCallFailure.refused =>
                    ProjectFileWriteFailure.unauthorized,
                  CodexCallFailure.unsupported =>
                    ProjectFileWriteFailure.unsupported,
                  CodexCallFailure.disconnected =>
                    ProjectFileWriteFailure.unavailable,
                  CodexCallFailure.unanswered =>
                    ProjectFileWriteFailure.timeout,
                },
        );
      } on FormatException {
        throw const ProjectFileWriteException(
          ProjectFileWriteFailure.incompatible,
        );
      }
    }();
  }
  bool _cancelled = false;
  @override
  late final Future<ProjectFileWriteReceipt> result;
  @override
  void cancel() => _cancelled = true;
}
