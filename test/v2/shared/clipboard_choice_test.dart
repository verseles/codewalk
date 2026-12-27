import 'package:codewalk/shared/media/clipboard_choice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const path = '/home/me/a b.txt';
  for (final (what, text, names, files, image, attaches) in [
    ('nothing', null, <String>[], false, false, false),
    ('text alone', 'hello', <String>[], false, false, false),
    ('a file alone', null, <String>[], true, false, true),
    ('blank text beside a file', ' \r\n\u0000', <String>[], true, false, true),
    ('its path', path, [path], true, false, true),
    ('its name', 'a b.txt', [path], true, false, true),
    ('its address', 'file:///home/me/a%20b.txt', [path], true, false, true),
    (
      'its address, naming this computer',
      'file://localhost/home/me/a%20b.txt',
      [path],
      true,
      false,
      true,
    ),
    (
      'both paths',
      '$path\r\n/x/c.png\n',
      [path, '/x/c.png'],
      true,
      false,
      true,
    ),
    ('a Windows path', r'C:\Me\a.txt', [r'C:\Me\a.txt'], true, false, true),
    ('a Windows name', 'a.txt', [r'C:\Me\a.txt'], true, false, true),
    (
      'a Windows address',
      'file:///C:/Me/a.txt',
      [r'C:\Me\a.txt'],
      true,
      false,
      true,
    ),
    (
      'a shared folder',
      'file://box/s/a.txt',
      [r'\\box\s\a.txt'],
      true,
      false,
      true,
    ),
    ('real text beside a file', 'see this', [path], true, false, false),
    ('a path with words', 'open $path', [path], true, false, false),
    ('a path and another line', '$path\nhello', [path], true, false, false),
    ("another file's path", '/etc/passwd', [path], true, false, false),
    ('a name in another case', 'A B.TXT', [path], true, false, false),
    ('text beside an unnamed file', 'a.txt', [''], true, false, false),
    ('a broken address', 'file:///%zz', [path], true, false, false),
    ('a picture alone', '', <String>[], false, true, true),
    ('its web address', 'https://a.b/c.png', <String>[], false, true, true),
    ('cells drawn too', 'A\tB\n1\t2', <String>[], false, true, false),
    ('one word drawn too', 'hello', <String>[], false, true, false),
    (
      'an address in a sentence',
      'see https://a.b/c.png',
      <String>[],
      false,
      true,
      false,
    ),
    (
      'two addresses',
      'https://a.b/c\nhttps://a.b/d',
      <String>[],
      false,
      true,
      false,
    ),
    ('an address of no web', 'mailto:a@b.c', <String>[], false, true, false),
    ('a file server', 'ftp://a.b/c.png', <String>[], false, true, false),
    (
      'a web address beside a file',
      'https://a.b/c',
      [path],
      true,
      false,
      false,
    ),
    (
      "a picture file's web address",
      'https://a.b/c.png',
      ['x.png'],
      true,
      true,
      true,
    ),
  ]) {
    test('$what ${attaches ? 'attaches' : 'is text'}', () {
      expect(
        clipboardAttaches(text: text, names: names, files: files, image: image),
        attaches,
      );
    });
  }
}
