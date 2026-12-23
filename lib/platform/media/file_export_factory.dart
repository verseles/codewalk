import '../../shared/media/file_export.dart';
import 'file_export_stub.dart'
    if (dart.library.io) 'file_export_io.dart'
    if (dart.library.js_interop) 'file_export_web.dart'
    as impl;

FileExportPort? createFileExportPort() => impl.createFileExportPort();
