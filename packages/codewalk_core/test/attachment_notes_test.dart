import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  const folder = '/home/me/.local/state/codewalk/claude/a-session/uploads';
  const id = 'cmd_0123456789abcdef0123456789abcdef';
  const file = '[Attached file: $folder/$id-notes v2.md]';
  const place = '[Location: -23.5, 46.25 (±12.0 m) "Praça da Sé"]';

  test('the lines added after the words are attachments (#710)', () {
    final said = splitAttachmentNotes('who is next?\n$file\n$place', 'm1');
    expect(said.text, 'who is next?');
    final [first, second] = said.attachments;
    expect(first.name, 'notes v2.md');
    expect(first.kind.known, AttachmentKind.file);
    expect(first.availability.known, AttachmentAvailability.omitted);
    expect('${first.id} ${first.content.id}', isNot(contains('/home')));
    expect(second.location?.latitude, -23.5);
    expect(second.location?.label, 'Praça da Sé');
    expect(first.id, isNot(second.id));
    // Files alone leave no text.
    expect(splitAttachmentNotes(file, 'm1').text, isEmpty);
  });

  test('what the user wrote stays', () {
    for (final text in [
      'plain',
      '',
      '$file\nand then words',
      'look:\n[Attached file: /home/me/notes.md]',
      'say [Location: 1, 2]',
      '[Location: 200, 2]',
      'x\n',
    ]) {
      final said = splitAttachmentNotes(text, 'm1');
      expect(said.text, text);
      expect(said.attachments, isEmpty);
    }
  });

  test('a title has none of them, whole, in one line or cut', () {
    for (final title in [
      'who is next?\n$file',
      'who is next? $file $file',
      'who is next? $place',
      for (var cut = 17; cut < file.length; cut++)
        'who is next? ${file.substring(0, cut)}',
      for (var cut = 0; cut < file.length; cut++) ...[
        'who is next? $file ${file.substring(0, cut)}',
        'who is next? $file ${file.substring(0, cut)}…',
      ],
      'who is next? $file…',
    ]) {
      expect(sessionTitleText(title), 'who is next?');
    }
    expect(sessionTitleText('$file $place'), 'notes v2.md');
    final cut = file.substring(0, file.length - 4);
    expect(sessionTitleText('$cut…'), 'notes v2');
    for (final typed in [
      'Fix [Attached file: x]',
      'Fix [Location: 3] parsing crash',
      'Compare [Attached file: /home/me/codewalk/a.md] with b',
      '$file is what I sent',
    ]) {
      expect(sessionTitleText(typed), typed);
    }
  });
}
