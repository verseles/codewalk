import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/features/sessions/session_attachment_scope.dart';
import 'package:codewalk/features/sessions/session_output_media.dart';
import 'package:codewalk/features/sessions/session_timeline_projection.dart';
import 'package:codewalk/features/sessions/session_timeline_signature.dart';
import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/features/sessions/session_work_group.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:codewalk/shared/media/video_playback.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_scope.dart';
import 'package:codewalk/shared/sessions/session_output_media.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/widgets/image_bytes_lightbox.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../files/files_fakes.dart' show FakeRead;
import '../shared/video_fakes.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAF'
  'AAH/iZk9HQAAAABJRU5ErkJggg==',
);

ItemMeta _meta(String id) => ItemMeta(
  id: ItemId(id),
  generation: 'g',
  status: const OpenValue.known(ItemStatus.completed),
  source: SourceProvenance(
    harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
    version: '2.6.7',
    nativeType: 'test',
  ),
);

AttachmentRef _ref(String id, {String mime = 'image/png', String? name}) =>
    AttachmentRef(
      id: id,
      mimeType: mime,
      name: name,
      content: OutputRef(id: 'x:$id'),
    );

ToolCall _call(
  String id,
  List<AttachmentRef> media, {
  bool generated = false,
}) => ToolCall(
  meta: _meta(id),
  kind: const OpenValue.known(ToolKind.mcp),
  rawName: 'screenshot',
  output: CanonicalValue(const [
    {'type': 'file', 'mime': 'image/png', 'available': false},
  ]),
  media: media,
  generatedMedia: generated,
);

Notice _notice(List<AttachmentRef> media) => Notice(
  meta: _meta('n'),
  kind: const OpenValue.known(NoticeKind.continuation),
  text: 'Saved image.',
  media: media,
);

class _Facet implements AttachmentFacet {
  final answers = <String, Uint8List?>{};
  final reads = <String>[];

  @override
  Future<AttachmentMedia?> read(AttachmentRef ref) async {
    reads.add(ref.id);
    final bytes = answers.containsKey(ref.id) ? answers[ref.id] : _png;
    return bytes == null
        ? null
        : AttachmentMedia(bytes: bytes, mimeType: ref.mimeType);
  }
}

class _Files implements ProjectFiles, ProjectFileExporter {
  Uint8List bytes = _png;
  final reads = <String>[];
  final downloads = <String>[];

  @override
  String get root => '/tmp/opencode';
  @override
  bool get canFind => false;
  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) =>
      throw UnimplementedError();
  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      throw UnimplementedError();
  @override
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes}) {
    reads.add(path);
    return FakeRead(Future.value(ProjectFileBytes(bytes: _png)));
  }

  @override
  int? get maxExportBytes => null;
  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) {
    downloads.add(path);
    return FakeRead(
      Future.value(
        ProjectFileDownload(chunks: Stream.value(bytes), size: bytes.length),
      ),
    );
  }
}

class _Copy implements ReceivedFile {
  _Copy(this.name);
  final String name;
  @override
  Future<void> discard() async {}
}

class _Port implements FileExportPort {
  Set<FileExportAction> actions = FileExportAction.values.toSet();
  final delivered = <(String, FileExportAction)>[];

  @override
  int maxBytesFor(FileExportAction action) => 1 << 30;
  @override
  Set<FileExportAction> actionsFor(String name) => actions;
  @override
  Future<bool> onMobileNetwork() async => false;
  @override
  Future<void> sweep() async {}
  @override
  Future<ReceivedFile> receive(
    Stream<List<int>> chunks, {
    required String name,
    required FileExportAction action,
    void Function(int total)? onReceived,
  }) async {
    await chunks.drain<void>();
    return _Copy(name);
  }

  @override
  Future<FileExportOutcome> deliver(
    ReceivedFile file,
    FileExportAction action, {
    Rect? origin,
    Future<bool?> Function(String name)? confirmReplace,
  }) async {
    delivered.add(((file as _Copy).name, action));
    return FileExportOutcome.handed;
  }
}

void main() {
  late _Facet facet;
  late _Files files;
  late _Port port;
  FakeVideos? videos;
  setUp(() {
    videos = null;
    facet = _Facet();
    files = _Files();
    port = _Port();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    OutputMediaFile? Function(AttachmentRef ref)? outputFile,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cache = MarkdownImageCache();
    addTearDown(cache.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FileExportPort?>.value(value: port),
          Provider<VideoPlaybackPort?>.value(value: videos),
        ],
        child: MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          home: Scaffold(
            body: SessionAttachmentScope(
              facet: facet,
              outputFile: outputFile,
              child: MarkdownImageScope(
                cache: cache,
                child: SingleChildScrollView(child: child),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  OutputMediaFile Function(AttachmentRef) at({
    required bool inProject,
    String path = 'images/a b.png',
  }) =>
      (ref) => (files: files, path: path, inProject: inProject);

  group('the pictures of a tool', () {
    testWidgets('show small, open whole and can be saved', (tester) async {
      await pump(
        tester,
        SessionTimelineTile(item: _call('t', [_ref('1'), _ref('2')])),
      );
      expect(facet.reads, ['1', '2']);
      expect(find.byType(Image), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('output-media-0-1')));
      await tester.pumpAndSettle();
      expect(find.byType(ImageBytesLightbox), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('files-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-action-save')));
      await tester.pumpAndSettle();
      expect(port.delivered, [('image.png', FileExportAction.save)]);
    });

    testWidgets('show in the details of the call too', (tester) async {
      await pump(tester, SessionTimelineTile(item: _call('t', [_ref('1')])));
      await tester.tap(find.byKey(const ValueKey('tool-toggle-t')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Image)),
        findsOneWidget,
      );
    });

    testWidgets('that are none are not drawn, and a failed read retries', (
      tester,
    ) async {
      facet.answers['text'] = Uint8List.fromList(utf8.encode('no picture'));
      facet.answers['lost'] = null;
      await pump(
        tester,
        OutputMediaThumbnails(media: [_ref('text'), _ref('lost')]),
      );
      expect(find.byType(Image), findsNothing);
      facet.answers['lost'] = _png;
      await tester.tap(find.byKey(const ValueKey('output-media-1-lost')));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(facet.reads, ['text', 'lost', 'lost']);
    });

    testWidgets('a closed group shows its newest four and reads no other', (
      tester,
    ) async {
      final row =
          SessionTimelinePresentation().project([
                _call('a', [_ref('1'), _ref('2'), _ref('3')]),
                _call('b', [_ref('4'), _ref('5'), _ref('6')]),
              ], settled: true).single
              as SessionActivityStretchRow;
      var toggled = 0;
      await pump(
        tester,
        SessionActivityStretchHeader(
          row: row,
          inlineStats: const {},
          onToggle: () => toggled++,
        ),
      );
      expect(facet.reads, ['3', '4', '5', '6']);
      await tester.tap(find.text('+2 more'));
      expect(toggled, 1);
    });

    testWidgets('one the call was asked for is no step of the work', (
      tester,
    ) async {
      final made = _call('g', [_ref('1')], generated: true);
      final rows = SessionTimelinePresentation().project(
        [_call('a', const []), made],
        settled: true,
        showToolCalls: false,
      );
      expect(rows.single, isA<SessionItemRow>());
      await pump(tester, SessionTimelineTile(item: made));
      expect(find.byType(GeneratedImage), findsOneWidget);
    });
  });

  group('a generated file', () {
    testWidgets('of the project shows by itself', (tester) async {
      await pump(
        tester,
        SessionTimelineTile(item: _notice([_ref('i', name: 'a b.png')])),
        outputFile: at(inProject: true),
      );
      expect(files.reads, ['images/a b.png']);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('files-notice-share')));
      await tester.pumpAndSettle();
      expect(port.delivered, [('a b.png', FileExportAction.share)]);
    });

    testWidgets('outside it asks the server for nothing before a tap', (
      tester,
    ) async {
      await pump(
        tester,
        SessionTimelineTile(item: _notice([_ref('i', name: 'a b.png')])),
        outputFile: at(inProject: false),
      );
      expect(files.reads, isEmpty);
      expect(find.text('a b.png'), findsWidgets);
    });

    testWidgets('a video plays in the device, or is saved without a player', (
      tester,
    ) async {
      final notice = _notice([_ref('v', mime: 'video/mp4', name: 'a b.mp4')]);
      await pump(
        tester,
        SessionTimelineTile(item: notice),
        outputFile: at(inProject: true),
      );
      expect(files.reads, isEmpty);
      expect(files.downloads, isEmpty);
      await tester.tap(find.byKey(const ValueKey('generated-play')));
      await tester.pumpAndSettle();
      expect(port.delivered.single.$2, FileExportAction.open);
      port
        ..actions = {FileExportAction.save}
        ..delivered.clear();
      await pump(
        tester,
        SessionTimelineTile(key: UniqueKey(), item: notice),
        outputFile: at(inProject: true),
      );
      await tester.tap(find.byKey(const ValueKey('generated-play')));
      await tester.pumpAndSettle();
      expect(port.delivered.single.$2, FileExportAction.save);
    });

    testWidgets('a video plays in its card where the app has a player', (
      tester,
    ) async {
      videos = FakeVideos();
      files.bytes = mp4;
      final notice = _notice([_ref('v', mime: 'video/mp4', name: 'a b.mp4')]);
      await pump(
        tester,
        SessionTimelineTile(item: notice),
        outputFile: at(inProject: false, path: 'videos/a b.mp4'),
      );
      expect(files.downloads, isEmpty);
      expect(find.text('a b.mp4'), findsOneWidget);
      expect(find.byKey(const ValueKey('generated-play')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('video-play-videos/a b.mp4')));
      await tester.pumpAndSettle();
      expect(files.downloads, ['videos/a b.mp4']);
      expect(videos!.last.state.value.playing, isTrue);
      expect(port.delivered, isEmpty);
      // Save, Share and Open stay.
      final share = find.byKey(const ValueKey('files-notice-share'));
      expect(find.byKey(const ValueKey('files-notice-save')), findsOneWidget);
      expect(find.byKey(const ValueKey('files-notice-open')), findsOneWidget);
      await tester.ensureVisible(share);
      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(port.delivered, [('a b.mp4', FileExportAction.share)]);
    });

    testWidgets('in the read-only history has a name only', (tester) async {
      await pump(
        tester,
        SessionTimelineTile(item: _notice([_ref('i', name: 'a b.png')])),
      );
      expect(find.text('a b.png'), findsOneWidget);
      expect(find.text('Preview unavailable on this device'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
    });
  });

  test('media that comes with a re-read is no arrival, new media is', () {
    List<TimelineItemSignature> of(List<String> ids) =>
        timelineSignature([_call('t', ids.map(_ref).toList())]);
    expect(timelineArrived(of(['1']), of(['1'])), isFalse);
    expect(timelineArrived(of(['1']), of(['1', '2'])), isTrue);
  });

  test('where a file is read outlives a reconnect', () {
    final relays = OutputMediaRelays();
    Object? handle;
    OutputMediaFile? read() =>
        relays.of(_ref('i'), handle: () => handle, project: null);
    expect((relays.ready(handle), read()), (false, null));
    handle = _Source(files);
    expect(relays.ready(handle), isTrue);
    final first = read()!;
    handle = null;
    expect(relays.ready(handle), isTrue);
    expect(identical(read()!.files, first.files), isTrue);
    handle = _Source(files);
    expect(identical(read()!.files, first.files), isTrue);
  });
}

class _Source implements SessionOutputMediaSource {
  _Source(this.files);
  final ProjectFiles files;

  @override
  Map<String, Capability> get mediaCapabilities => {
    MediaCapabilities.output: Capability(
      support: const OpenValue.known(Support.native),
      verified: true,
    ),
  };

  @override
  OutputMediaFile? outputMediaFile(AttachmentRef ref) =>
      (files: files, path: 'a.png', inProject: false);
}
