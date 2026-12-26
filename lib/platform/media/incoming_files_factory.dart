import '../../shared/media/incoming_files.dart';
import 'incoming_files_stub.dart'
    if (dart.library.io) 'incoming_files_io.dart'
    if (dart.library.js_interop) 'incoming_files_web.dart'
    as impl;

/// Null where nothing can be dragged in.
IncomingFilesPort? createIncomingFilesPort() => impl.createIncomingFilesPort();
