import 'dart:io';

import 'package:codewalk/platform/licenses/busybox_license_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Only the Windows build carries busybox-w32 (#763).
void main() {
  late Directory temp;
  setUp(() {
    LicenseRegistry.reset();
    temp = Directory.systemTemp.createTempSync('cw license ');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Future<List<LicenseEntry>> entries() => LicenseRegistry.licenses.toList();

  test('on Windows, its terms, version and source', () async {
    File(
      'third_party/busybox-w32/LICENSE',
    ).copySync('${temp.path}${Platform.pathSeparator}LICENSE.txt');
    registerBusyboxLicense(windows: true, folder: temp.path);
    final entry = (await entries()).single;
    expect(entry.packages, ['busybox-w32']);
    final text = entry.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('FRP-6354-g5f09fb446'));
    expect(text, contains('https://github.com/verseles/codewalk/releases'));
    expect(text, contains('GNU GENERAL PUBLIC LICENSE'));
  });

  test('without its text, the other licenses still show', () async {
    registerBusyboxLicense(windows: true, folder: temp.path);
    LicenseRegistry.addLicense(
      () => Stream.value(const LicenseEntryWithLineBreaks(['other'], 'text')),
    );
    expect((await entries()).single.packages, ['other']);
  });

  test('nowhere else', () async {
    registerBusyboxLicense(windows: false, folder: temp.path);
    expect(await entries(), isEmpty);
  });
}
