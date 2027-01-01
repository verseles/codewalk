import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'codex_json.dart';

/// Where the files of messages are: Codex keeps an image inside the message,
/// or as a path on its machine. Canonical state holds neither, so they wait
/// here, the latest ones, for a screen to ask.
final class CodexMedia {
  CodexMedia({this.maxChars = 48 * 1024 * 1024});
  final int maxChars;
  final _kept = <String, String>{};
  int _chars = 0;

  /// What tools returned, apart (#695): their pictures never push out those
  /// the person sent.
  late final _output = CodexMedia(maxChars: maxChars);

  static const _path = 'path:';

  void keep(String id, {String? dataUrl, String? path}) {
    final value = dataUrl ?? '$_path$path';
    _drop(id);
    if (value.length > maxChars) return;
    _kept[id] = value;
    _chars += value.length;
    while (_chars > maxChars) {
      _drop(_kept.keys.first);
    }
  }

  void keepOutput(String id, {String? dataUrl, String? path}) =>
      _output.keep(id, dataUrl: dataUrl, path: path);

  void _drop(String id) => _chars -= _kept.remove(id)?.length ?? 0;

  String? _find(String id) => _kept[id] ?? _output._kept[id];

  bool has(String id) => _find(id) != null;

  String? dataUrlOf(String id) => switch (_find(id)) {
    final value? when !value.startsWith(_path) => value,
    _ => null,
  };

  String? pathOf(String id) => switch (_find(id)) {
    final value? when value.startsWith(_path) => value.substring(_path.length),
    _ => null,
  };
}

// Codex takes only text and images from the user. Anything else is put on its
// machine and named in a text part of its own, which any client can read and
// this one shows as what it is.

// A path of the network stays text: anyone can write a note, and only asking
// about that file makes a Windows server sign in to another computer.
final _fileNote = RegExp(
  r'^\[Attached file: ((?:/(?![/\\])|[A-Za-z]:[\\/])[^\n]+)\]$',
);
final _placeNote = RegExp(
  r'^\[Location: (-?\d+(?:\.\d+)?), (-?\d+(?:\.\d+)?)'
  r'(?: \(±(\d+(?:\.\d+)?) m\))?(?: "([^"\n]*)")?\]$',
);

String codexFileNote(String path) => '[Attached file: $path]';

String codexPlaceNote(GeoPoint point) {
  final accuracy = point.accuracyMeters;
  final label = point.label?.replaceAll('"', "'");
  return '[Location: ${point.latitude}, ${point.longitude}'
      '${accuracy == null ? '' : ' (±$accuracy m)'}'
      '${label == null ? '' : ' "$label"'}]';
}

bool _isNote(Json part) {
  final text = part['text'];
  return text is String &&
      (_fileNote.hasMatch(text) || _placeNote.hasMatch(text));
}

/// What the user wrote, without what travels beside it.
String codexInputText(Iterable<Json> content) => content
    .where((part) => part['type'] == 'text' && !_isNote(part))
    .map((part) => part['text'])
    .whereType<String>()
    .join('\n');

/// The files of one message; [AttachmentRef.content] only says which one of
/// which message, and [media] keeps where it is.
List<AttachmentRef> codexAttachments(
  String nativeId,
  Iterable<Json> content, {
  CodexMedia? media,
}) {
  final out = <AttachmentRef>[];
  var index = -1;
  for (final part in content) {
    index++;
    final id = 'codex:$nativeId:$index';
    AttachmentRef file(String? path, AttachmentKind kind, String mime) =>
        AttachmentRef(
          id: '$nativeId:$index',
          mimeType: mime,
          name: path == null
              ? null
              : safeText(path.split(RegExp(r'[/\\]')).last, 200),
          kind: OpenValue.known(kind),
          content: OutputRef(id: id),
        );
    switch (part['type']) {
      case 'image':
        final url = jsonText(part['url']);
        final mime = RegExp(
          r'^data:(image/[a-z0-9.+-]+)',
        ).firstMatch(url ?? '')?.group(1);
        if (url == null) continue;
        if (mime != null) media?.keep(id, dataUrl: url);
        out.add(file(null, AttachmentKind.image, mime ?? 'image/png'));
      case 'localImage':
        final path = jsonText(part['path']);
        if (path == null) continue;
        media?.keep(id, path: path);
        out.add(file(path, AttachmentKind.image, _mime(path, 'image/png')));
      case 'text' when part['text'] is String:
        final text = part['text']! as String;
        if (_fileNote.firstMatch(text)?.group(1) case final path?) {
          media?.keep(id, path: path);
          out.add(
            file(
              path,
              AttachmentKind.file,
              _mime(path, 'application/octet-stream'),
            ),
          );
        } else if (_placeNote.firstMatch(text) case final place?) {
          try {
            out.add(
              AttachmentRef(
                id: '$nativeId:$index',
                mimeType: 'application/geo+json',
                kind: const OpenValue.known(AttachmentKind.location),
                content: OutputRef(id: 'geo:$nativeId:$index'),
                location: GeoPoint(
                  latitude: double.parse(place.group(1)!),
                  longitude: double.parse(place.group(2)!),
                  accuracyMeters: double.tryParse(place.group(3) ?? ''),
                  label: place.group(4),
                ),
              ),
            );
          } on ArgumentError {
            continue;
          }
        }
    }
  }
  return out;
}

/// The most pictures shown of one tool call, and the longest of them, encoded.
const codexToolImageLimit = 8;
const codexToolImageChars = 12 * 1024 * 1024;

/// The pictures a tool returned, as bare base64, a `data:` address or a path
/// on the server's machine; anything else, such as a remote address, is
/// skipped. Without [media] there is nowhere to read one from.
List<AttachmentRef> codexToolImages(
  String nativeId,
  Iterable<({String? data, String? path})> images, {
  required CodexMedia? media,
}) {
  final out = <AttachmentRef>[];
  if (media == null) return out;
  for (final (:data, :path) in images) {
    if (out.length == codexToolImageLimit) break;
    final id = '$nativeId:output:${out.length}';
    final content = 'codex:$id';
    final String mime;
    if (data != null) {
      final comma = data.startsWith('data:') ? data.indexOf(',') : -1;
      if (data.length > codexToolImageChars ||
          comma >= 0 && !data.substring(0, comma).endsWith(';base64')) {
        continue;
      }
      final bytes = data.substring(comma + 1);
      final type = _imageType(bytes);
      if (type == null) continue;
      mime = type;
      media.keepOutput(content, dataUrl: 'data:$mime;base64,$bytes');
    } else if (path != null) {
      mime = _mime(path, 'image/png');
      if (!mime.startsWith('image/')) continue;
      media.keepOutput(content, path: path);
    } else {
      continue;
    }
    out.add(
      AttachmentRef(
        id: id,
        mimeType: mime,
        name: path == null
            ? null
            : safeText(path.split(RegExp(r'[/\\]')).last, 200),
        kind: const OpenValue.known(AttachmentKind.image),
        content: OutputRef(id: content, mimeType: mime),
      ),
    );
  }
  return out;
}

/// What the first bytes of [encoded], in base64, say it is.
String? _imageType(String encoded) {
  if (encoded.length < 16) return null;
  final List<int> head;
  try {
    head = base64Decode(encoded.substring(0, 16));
  } on FormatException {
    return null;
  }
  final text = latin1.decode(head);
  if (text.startsWith('\x89PNG\r\n\x1a\n')) return 'image/png';
  if (text.startsWith('\xff\xd8\xff')) return 'image/jpeg';
  if (text.startsWith('GIF87a') || text.startsWith('GIF89a')) {
    return 'image/gif';
  }
  return text.startsWith('RIFF') && text.startsWith('WEBP', 8)
      ? 'image/webp'
      : null;
}

String _mime(String path, String otherwise) =>
    switch (path.split('.').last.toLowerCase()) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'pdf' => 'application/pdf',
      'txt' || 'md' || 'log' => 'text/plain',
      _ => otherwise,
    };
