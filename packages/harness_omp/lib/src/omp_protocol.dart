import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/projection_json.dart';

/// The most bytes one frame may have once its chunks are joined.
const ompMaxFrameBytes = 64 * 1024 * 1024;

/// One command of the RPC protocol, as a line without its LF.
String ompCommand(String id, String type, [Json fields = const {}]) =>
    jsonEncode({'id': id, 'type': type, ...fields});

/// The answer to the dialog [requestId].
String ompDialogAnswer(String requestId, Json fields) =>
    jsonEncode({'type': 'extension_ui_response', 'id': requestId, ...fields});

/// Reads the lines omp writes. Joins `rpc_chunk` sequences, which must arrive
/// whole and in order; a line that is not an object is skipped, as omp or a
/// library may print text of its own.
final class OmpFrameReader {
  String? _id;
  int _count = 0, _length = 0, _next = 0;
  var _bytes = BytesBuilder(copy: false);

  /// Whether a chunked frame has started and not ended.
  bool get joining => _id != null;

  /// The frame that [line] completes, or null.
  /// Throws a [FormatException] for a broken sequence of chunks.
  Json? add(String line) {
    Object? value;
    try {
      value = jsonDecode(line);
    } on FormatException {
      return null;
    }
    if (value is! Json) return null;
    if (value['type'] != 'rpc_chunk') {
      if (joining) throw const FormatException('Interrupted rpc_chunk');
      return value;
    }
    final id = nonempty(value['chunkId']);
    final index = count(value['index']);
    final total = count(value['count']);
    final length = count(value['byteLength']);
    final data = value['data'];
    if (id == null ||
        index == null ||
        total == null ||
        total == 0 ||
        length == null ||
        length > ompMaxFrameBytes ||
        data is! String) {
      throw const FormatException('Invalid rpc_chunk');
    }
    if (!joining) {
      _id = id;
      _count = total;
      _length = length;
      _next = 0;
      _bytes = BytesBuilder(copy: false);
    }
    if (id != _id || total != _count || length != _length || index != _next) {
      throw const FormatException('rpc_chunk out of order');
    }
    _bytes.add(base64.decode(data));
    if (_bytes.length > _length) {
      throw const FormatException('rpc_chunk too long');
    }
    if (++_next < _count) return null;
    _id = null;
    final joined = _bytes.takeBytes();
    if (joined.length != _length) {
      throw const FormatException('rpc_chunk too short');
    }
    final frame = jsonDecode(utf8.decode(joined));
    if (frame is! Json) throw const FormatException('Invalid joined frame');
    return frame;
  }
}
