import 'dart:convert';

import 'package:codewalk/shared/media/file_export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a crafted name never leaves its folder nor hides its end', () {
    for (final (name, safe) in [
      ('report.pdf', 'report.pdf'),
      ('Relatório final.pdf', 'Relatório final.pdf'),
      ('.env', '.env'),
      ('../../x', 'x'),
      (r'..\..\x.txt', 'x.txt'),
      ('/etc/passwd', 'passwd'),
      ('a:b', 'a_b'),
      ('a.txt:evil.exe', 'a.txt_evil.exe'),
      ('a<b>|?*".txt', 'a_b_____.txt'),
      ('a\n\u0000.txt', 'a__.txt'),
      // Would read as "invoiceexe.pdf".
      ('invoice\u202efdp.exe', 'invoice_fdp.exe'),
      ('a\u200b.txt', 'a_.txt'),
      ('a\ud800.txt', 'a.txt'),
      ('evil.bat. ', 'evil.bat'),
      ('CON.txt', '_CON.txt'),
      ('com1', '_com1'),
      ('nul .txt', '_nul .txt'),
      ('console.txt', 'console.txt'),
      ('..', 'file'),
      ('. .', 'file'),
      ('', 'file'),
    ]) {
      expect(exportFileName(name), safe, reason: jsonEncode(name));
    }
  });

  test('a long name is cut before its extension', () {
    final cut = exportFileName('${'é' * 300}.pdf');
    expect(utf8.encode(cut).length, lessThanOrEqualTo(200));
    expect(cut, endsWith('é.pdf'));
    // No cut may make up an extension that was not the last one.
    for (var stem = 170; stem <= 200; stem++) {
      final name = exportFileName('${'a' * stem}.bat.${'x' * 60}');
      expect(name, isNot(contains('.')), reason: '$stem');
    }
  });

  test('a desktop opens documents, by the name it will see', () {
    bool opens(String name) => desktopMayOpen(openFileName(name));
    for (final name in ['a.pdf', 'A.PDF', 'é.png', 'a.tar.gz', 'a.exe.txt']) {
      expect(opens(name), isTrue, reason: name);
    }
    for (final name in [
      ...['a.exe', 'a.bat', 'a.cmd', 'a.ps1', 'a.vbs', 'a.js', 'a.jar'],
      ...['a.sh', 'a.py', 'a.desktop', 'a.command', 'a.app', 'a.dmg'],
      ...['a.lnk', 'a.url', 'a.msi', 'a.apk', 'a.html', 'a.svg', 'a.xml'],
      ...['a.doc', 'a.docm', 'a.xlsm', 'a', 'pdf', 'a.txt:b.exe'],
      ...['a.bat.', 'a.bat. .', 'a.pdf/evil.exe', 'a.pdf\u202e.exe'],
    ]) {
      expect(opens(name), isFalse, reason: name);
    }
    // The name is judged and kept whole: 120 characters would end in ".bat".
    final tricky = '${'a' * 116}.bat.txt';
    expect(openFileName(tricky), tricky);
    expect(openFileName('-rf .txt'), '_-rf_.txt');
    expect(openFileName('é.pdf'), '_.pdf');
  });
}
