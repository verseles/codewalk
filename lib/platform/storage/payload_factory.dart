import 'metadata_store.dart';
import 'payload_factory_web.dart'
    if (dart.library.io) 'payload_factory_io.dart'
    as implementation;

import 'payload_store.dart';

PayloadStore createV2PayloadStore(V2MetadataStore metadata) =>
    implementation.createPayloadStore(metadata);

/// Where what can be read again from a server is kept (#452), apart from the
/// drafts and out of the device's backups; null in a browser, whose room is
/// left to what exists nowhere else.
PayloadStore? createV2SnapshotPayloadStore(V2MetadataStore metadata) =>
    implementation.createSnapshotPayloadStore(metadata);
