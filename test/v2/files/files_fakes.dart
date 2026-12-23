import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// A whole 1x1 PNG.
final pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

class FakeRead<T> implements ProjectFileRead<T> {
  FakeRead(this.result, {this.onCancel});
  @override
  final Future<T> result;
  final void Function()? onCancel;
  bool cancelled = false;
  @override
  void cancel() {
    cancelled = true;
    onCancel?.call();
  }
}

/// An in-memory project, whose folders follow from its files' paths.
class ProjectFake implements ProjectFiles {
  ProjectFake(Map<String, Object> files, {this.root = '/app'}) {
    files.forEach(put);
  }

  @override
  final String root;
  @override
  bool canFind = true;
  final contents = <String, Uint8List>{};
  final failures = <String, ProjectFileFailure>{};

  /// Each read: its path and the most bytes it allowed.
  final reads = <(String, int)>[];
  final cancelled = <String>[];

  /// Paths refused as by a server that tells no sizes, over this many bytes.
  final unsized = <String, int>{};

  /// A read of a path here waits for its completer.
  final held = <String, Completer<void>>{};

  void put(String path, Object content) => contents[path] = switch (content) {
    final String text => Uint8List.fromList(utf8.encode(text)),
    final List<int> bytes => Uint8List.fromList(bytes),
    _ => throw ArgumentError(content),
  };

  FileEntry _entry(String path, FileKind kind) => FileEntry(
    ref: FileRef(project: ProjectRef(const HostId('host'), root), path: path),
    kind: OpenValue.known(kind),
  );

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) {
    final prefix = path == null
        ? ''
        : path.endsWith('/')
        ? path
        : '$path/';
    final folders = <String>{};
    final files = <String>[];
    for (final name in contents.keys) {
      if (!name.startsWith(prefix)) continue;
      final rest = name.substring(prefix.length);
      final cut = rest.indexOf('/');
      cut < 0
          ? files.add(name)
          : folders.add('$prefix${rest.substring(0, cut)}/');
    }
    return FakeRead(
      Future.value([
        for (final folder in folders) _entry(folder, FileKind.directory),
        for (final file in files) _entry(file, FileKind.file),
      ]),
    );
  }

  @override
  ProjectFileRead<List<FileEntry>> find(String query) => FakeRead(
    Future.value([
      for (final name in contents.keys)
        if (name.contains(query)) _entry(name, FileKind.file),
    ]),
  );

  @override
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes}) {
    reads.add((path, maxBytes));
    Future<ProjectFileBytes> answer() async {
      await held[path]?.future;
      if (failures[path] case final failure?) {
        throw ProjectFileException(failure);
      }
      if (unsized[path] case final most? when maxBytes > most) {
        throw const ProjectFileException(ProjectFileFailure.incompatible);
      }
      final bytes = contents[path];
      if (bytes == null) {
        throw const ProjectFileException(ProjectFileFailure.notFound);
      }
      if (bytes.length > maxBytes) {
        throw const ProjectFileException(ProjectFileFailure.tooLarge);
      }
      return ProjectFileBytes(bytes: bytes);
    }

    return FakeRead(answer(), onCancel: () => cancelled.add(path));
  }
}

/// Saves into its [files], as a server that accepts every write.
class WriterFake implements ProjectFileWriter {
  WriterFake(this.files);
  final ProjectFake files;
  bool fails = false;

  /// A write waits for it.
  Completer<void>? held;
  @override
  String get root => files.root;

  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) {
    if (fails) {
      return _Write(
        Future.error(
          const ProjectFileWriteException(ProjectFileWriteFailure.unavailable),
        ),
      );
    }
    Future<ProjectFileWriteReceipt> save() async {
      await held?.future;
      files.contents[path] = bytes;
      return ProjectFileWriteReceipt(reconciled: false, bytes: bytes);
    }

    return _Write(save());
  }
}

class _Write implements ProjectFileWriteOperation {
  _Write(this.result);
  @override
  final Future<ProjectFileWriteReceipt> result;
  @override
  void cancel() {}
}

/// Records every picture asked of a host.
class FetcherFake implements ExternalImageFetcher {
  final fetched = <Uri>[];
  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) {
    fetched.add(uri);
    throw StateError('A project file asked for $uri');
  }
}

/// Fails, and records, any HTTP client a test makes.
class NoHttp extends HttpOverrides {
  int clients = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    throw StateError('No network here');
  }
}

void useWindow(WidgetTester tester, {Size size = const Size(1200, 800)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// An app whose page opens a dialog with [open].
Future<void> openFrom(
  WidgetTester tester,
  void Function(BuildContext context) open, {
  List<Provider<Object?>> providers = const [],
}) async {
  final app = MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open'),
          onPressed: () => open(context),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    providers.isEmpty ? app : MultiProvider(providers: providers, child: app),
  );
  await tester.tap(find.byKey(const ValueKey('open')));
  await tester.pumpAndSettle();
}
