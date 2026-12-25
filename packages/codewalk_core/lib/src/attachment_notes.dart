import 'attachments.dart';
import 'credential_text.dart';
import 'timeline.dart';
import 'values.dart';

// Some harnesses take only text and images from the user. CodeWalk puts any
// other file on their machine, in a folder of its own, and names it in a line
// after the user's words; a place goes as a line too. The harness gives those
// lines back as the user's text (#710).

final _file = RegExp(
  r'^\[Attached file: (/[^\n]*/codewalk/[^/\n]+/[^/\n]+/uploads/'
  r'cmd_[0-9a-f]+-([^/\n]+))\]$',
);
final _place = RegExp(
  r'^\[Location: (-?\d+(?:\.\d+)?), (-?\d+(?:\.\d+)?)'
  r'(?: \(±(\d+(?:\.\d+)?) m\))?(?: "([^"\n]*)")?\]$',
);

/// What the user wrote in [text], without the lines CodeWalk added at its end,
/// and those lines as attachments of [messageId]. Only its own folder counts,
/// so a line the user typed stays.
({String text, List<AttachmentRef> attachments}) splitAttachmentNotes(
  String text,
  String messageId,
) {
  if (!text.startsWith('[', text.lastIndexOf('\n') + 1)) {
    return (text: text, attachments: const []);
  }
  final lines = text.split('\n');
  final found = <AttachmentRef>[];
  while (lines.isNotEmpty) {
    final ref = _note(lines.last, '$messageId:note:${lines.length}');
    if (ref == null) break;
    found.add(ref);
    lines.removeLast();
  }
  return found.isEmpty
      ? (text: text, attachments: const [])
      : (text: lines.join('\n'), attachments: [...found.reversed]);
}

AttachmentRef? _note(String line, String id) {
  try {
    if (_file.firstMatch(line)?[2] case final name?) {
      return AttachmentRef(
        id: id,
        mimeType: 'application/octet-stream',
        name: redactCredentialText(name),
        kind: const OpenValue.known(AttachmentKind.file),
        // On the server; the device that sent it still has its own.
        availability: const OpenValue.known(AttachmentAvailability.omitted),
        content: OutputRef(id: 'note:$id'),
      );
    }
    final place = _place.firstMatch(line);
    if (place == null) return null;
    return AttachmentRef(
      id: id,
      mimeType: 'application/geo+json',
      kind: const OpenValue.known(AttachmentKind.location),
      content: OutputRef(id: 'geo:$id'),
      location: GeoPoint(
        latitude: double.parse(place[1]!),
        longitude: double.parse(place[2]!),
        accuracyMeters: double.tryParse(place[3] ?? ''),
        label: place[4],
      ),
    );
  } on ArgumentError {
    // Not what CodeWalk writes: it stays in the text.
    return null;
  }
}

const _titleFile =
    r'\[Attached file: /[^\[\n]*/codewalk/[^/\[\n]+/[^/\[\n]+/uploads/'
    r'cmd_[0-9a-f]+-([^/\n]+?)';
const _titlePlace =
    r'\[Location: -?\d+(?:\.\d+)?, -?\d+(?:\.\d+)?'
    r'(?: \(±\d+(?:\.\d+)? m\))?(?: "[^"\n]*")?\]';
final _titleNote = RegExp('\\s*(?:$_titleFile\\]|$_titlePlace)\\s*\$');
final _titleName = RegExp('$_titleFile(?:\\]|…?\$)');

/// The last one, when the harness cut the title inside it.
final _titleCut = RegExp(r'\s*\[(?:Attached file: /|Location: -?\d)[^\]\n]*$');

/// What a cut leaves right after a complete line: the next one's opening.
final _titleTail = RegExp(r'\]\s*(?:\[[A-Za-z :]{0,16}/?)?…?$');

/// A title taken from a first message, which may come in one line and cut,
/// without those lines at its end; a message of files alone is named by its
/// first one.
String titleWithoutAttachmentNotes(String title) {
  var words = title.replaceFirst(_titleCut, '');
  final whole = words.replaceFirst(_titleTail, ']');
  if (_titleNote.hasMatch(whole)) words = whole;
  for (var match = _titleNote.firstMatch(words); match != null;) {
    words = words.substring(0, match.start);
    match = _titleNote.firstMatch(words);
  }
  if (words.length == title.length) return title;
  return words.trim().isNotEmpty
      ? words
      : _titleName.firstMatch(title)?[1] ?? title;
}
