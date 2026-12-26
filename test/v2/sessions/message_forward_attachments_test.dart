import 'dart:typed_data';

import 'package:codewalk/features/sessions/message_forward_attachments.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Facet implements AttachmentFacet {
  _Facet(this.media);
  final Map<String, AttachmentMedia> media;

  @override
  Future<AttachmentMedia?> read(AttachmentRef ref) async => media[ref.id];
}

/// A store where another write evicts the first file before it is pinned.
final class _Crowded extends Fake implements AttachmentBlobRepository {
  final _store = MemoryAttachmentBlobStore(maxBytes: 4);
  bool _crowded = false;

  @override
  Future<({String sha256, int byteSize})> putBytes(Uint8List bytes) =>
      _store.putBytes(bytes);
  @override
  Future<int?> byteSizeOf(String sha256) => _store.byteSizeOf(sha256);
  @override
  Future<void> pin(String ownerId, Iterable<String> digests) async {
    if (!_crowded) await _store.putBytes(Uint8List(4));
    _crowded = true;
    await _store.pin(ownerId, digests);
  }
}

ItemMeta _meta() => ItemMeta(
  id: const ItemId('user'),
  generation: 'test',
  status: const OpenValue.known(ItemStatus.completed),
  source: SourceProvenance(
    harness: const HarnessRef(HostId('h'), HarnessInstanceId('native')),
    version: '2.0.22',
    nativeType: 'test',
  ),
);

AttachmentRef _image(String id) => AttachmentRef(
  id: id,
  name: '$id.png',
  mimeType: 'image/png',
  kind: const OpenValue.known(AttachmentKind.image),
  content: OutputRef(id: 'media:${'a' * 64}', sizeBytes: 3),
);

void main() {
  test('source media is re-staged locally; omissions stay explicit', () async {
    final image = _image('image');
    final missing = _image('missing');
    final location = AttachmentRef(
      id: 'place',
      mimeType: 'application/geo+json',
      kind: const OpenValue.known(AttachmentKind.location),
      location: GeoPoint(latitude: 1, longitude: 2),
      content: OutputRef(id: 'geo:place'),
    );
    final user = UserInput(
      meta: _meta(),
      text: 'look',
      delivery: const OpenValue.known(DeliveryState.delivered),
      confirmed: true,
      attachments: [image, missing, location],
    );
    final blobs = MemoryAttachmentBlobStore();
    final result = await prepareForwardAttachments(
      items: [user],
      facet: _Facet({
        'image': AttachmentMedia(
          bytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
        ),
      }),
      blobs: blobs,
    );
    expect(result.omitted, 1);
    expect(result.refs, hasLength(2));
    expect(result.refs.first.content.id, startsWith('local:'));
    expect(result.refs.first.content.id, isNot(image.content.id));
    expect(result.refs.last, location);
    final digest = result.refs.first.content.id.substring('local:'.length);
    expect(await blobs.readBytes(digest), [1, 2, 3]);
  });

  test(
    'a forward pin keeps earlier blobs alive until the dialog closes',
    () async {
      final first = _image('first');
      final second = _image('second');
      final user = UserInput(
        meta: _meta(),
        text: 'look',
        delivery: const OpenValue.known(DeliveryState.delivered),
        confirmed: true,
        attachments: [first, second],
      );
      final blobs = MemoryAttachmentBlobStore(maxBytes: 4);
      final facet = _Facet({
        for (final id in ['first', 'second'])
          id: AttachmentMedia(
            bytes: Uint8List.fromList([1, 2, 3]),
            mimeType: 'image/png',
          ),
      });
      final result = await prepareForwardAttachments(
        items: [user],
        facet: facet,
        blobs: blobs,
        pinOwner: 'forward:test',
      );
      final digest = result.refs.first.content.id.substring('local:'.length);
      expect(await blobs.readBytes(digest), isNotNull);
      await blobs.unpin('forward:test');
      await blobs.putBytes(Uint8List(4));
      expect(await blobs.readBytes(digest), isNull);
    },
  );

  test('a file evicted on the way leaves out no other', () async {
    final result = await prepareForwardAttachments(
      items: [
        UserInput(
          meta: _meta(),
          text: 'look',
          delivery: const OpenValue.known(DeliveryState.delivered),
          confirmed: true,
          attachments: [_image('first'), _image('second')],
        ),
      ],
      facet: _Facet({
        for (final (i, id) in ['first', 'second'].indexed)
          id: AttachmentMedia(
            bytes: Uint8List.fromList([1, 2, i]),
            mimeType: 'image/png',
          ),
      }),
      blobs: _Crowded(),
      pinOwner: 'forward:test',
    );
    expect(result.refs.map((ref) => ref.id), ['second']);
    expect(result.omitted, 1);
  });

  test('without a media reader no attachment is invented', () async {
    final user = UserInput(
      meta: _meta(),
      text: 'look',
      delivery: const OpenValue.known(DeliveryState.delivered),
      confirmed: true,
      attachments: [_image('missing')],
    );
    final result = await prepareForwardAttachments(
      items: [user],
      facet: null,
      blobs: MemoryAttachmentBlobStore(),
    );
    expect(result.refs, isEmpty);
    expect(result.omitted, 1);
  });
}
