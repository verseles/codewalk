import '../../shared/sessions/session_attachments.dart';
import 'attachment_blob_store_stub.dart'
    if (dart.library.io) 'attachment_blob_store_io.dart'
    if (dart.library.js_interop) 'attachment_blob_store_web.dart'
    as impl;

AttachmentBlobRepository createAttachmentBlobStore() =>
    impl.createAttachmentBlobStore();
