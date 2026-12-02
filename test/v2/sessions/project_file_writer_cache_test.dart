import 'dart:typed_data';

import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Op implements ProjectFileWriteOperation {
  _Op(this.result);
  @override
  final Future<ProjectFileWriteReceipt> result;
  @override
  void cancel() {}
}

final class _Writer implements ProjectFileWriter {
  _Writer(this.root);
  @override
  final String root;
  int writes = 0;
  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) {
    writes++;
    return _Op(
      Future.value(ProjectFileWriteReceipt(reconciled: false, bytes: bytes)),
    );
  }
}

final class _Source implements SessionProjectFileWriteSource {
  _Source({required this.writable});
  bool writable;
  final writers = <String, _Writer>{};
  @override
  Map<String, Capability> get fileCapabilities => {
    FileCapabilities.write: Capability(
      support: const OpenValue.known(Support.experimental),
      verified: writable,
    ),
  };
  @override
  ProjectFileWriter? projectFileWriter(String root) =>
      writers.putIfAbsent(root, () => _Writer(root));
}

void main() {
  final bytes = Uint8List.fromList([1]);

  test('no writer without a project, a closed session or files.write', () {
    final cache = ProjectFileWriterCache();
    final source = _Source(writable: false);
    expect(
      cache.kept(project: () => null, handle: () => source, closed: false),
      isNull,
    );
    expect(
      cache.kept(project: () => '/r', handle: () => source, closed: false),
      isNull,
    );
    source.writable = true;
    expect(
      cache.kept(project: () => '/r', handle: () => source, closed: true),
      isNull,
    );
    expect(
      cache.kept(project: () => '/r', handle: Object.new, closed: false),
      isNull,
    );
  });

  test(
    'keeps one relay per root; stale while lease down or project moved',
    () async {
      final cache = ProjectFileWriterCache();
      final source = _Source(writable: true);
      Object? handle = source;
      var project = '/r';
      final writer = cache.kept(
        project: () => project,
        handle: () => handle,
        closed: false,
      )!;
      expect(
        cache.kept(project: () => project, handle: () => handle, closed: false),
        same(writer),
      );
      await writer.write('a.txt', bytes: bytes).result;
      expect(source.writers['/r']!.writes, 1);

      handle = null;
      await expectLater(
        writer.write('a.txt', bytes: bytes).result,
        throwsA(
          isA<ProjectFileWriteException>().having(
            (e) => e.failure,
            'failure',
            ProjectFileWriteFailure.stale,
          ),
        ),
      );
      // The kept relay survives a reconnect window for the same project.
      expect(
        cache.kept(project: () => project, handle: () => handle, closed: false),
        same(writer),
      );

      handle = source;
      project = '/other';
      await expectLater(
        writer.write('a.txt', bytes: bytes).result,
        throwsA(isA<ProjectFileWriteException>()),
      );
      final other = cache.kept(
        project: () => project,
        handle: () => handle,
        closed: false,
      )!;
      expect(other.root, '/other');
    },
  );
}
