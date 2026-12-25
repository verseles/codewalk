@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:codewalk/platform/notifications/attention_notices.dart';
import 'package:codewalk/shared/attention/attention.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

@JS('eval')
external JSAny? _eval(String code);

/// Stands in for the browser's notifications, which a test browser refuses.
void _standIn(String permission) => _eval('''
  window.shown = [];
  window.Notification = class {
    constructor(title, options) {
      this.title = title;
      this.options = options;
      window.shown.push(this);
    }
    close() { this.closed = true; }
    static permission = '$permission';
    static requestPermission() {
      window.Notification.permission = 'granted';
      return Promise.resolve('granted');
    }
  };
''');

T _read<T>(String expression) => _eval(expression).dartify() as T;

AttentionNotice _notice(String id, {bool sound = true}) => AttentionNotice(
  id: id,
  kind: AttentionKind.approval,
  title: 'Title $id',
  body: 'Body',
  route: '/s/server/ses_$id',
  sound: sound,
);

void main() {
  late JSAny? original;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    original = globalContext['Notification'];
  });
  tearDown(() {
    globalContext['Notification'] = original;
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'a browser asks from a tap, shows, replaces, closes and opens',
    () async {
      _standIn('default');
      final port = platformAttentionNotices()!;
      expect(port.surface, AttentionSurface.browser);
      expect(await port.permission(), AttentionPermission.needsGesture);
      expect(await port.request(), AttentionPermission.granted);
      await port.show(_notice('a'));
      await port.show(_notice('b', sound: false));
      expect(_read<String>('shown[0].title'), 'Title a');
      expect(_read<String>('shown[0].options.body'), 'Body');
      expect(_read<String>('shown[0].options.tag'), 'a');
      expect(_read<bool>('shown[0].options.silent'), isFalse);
      expect(_read<bool>('shown[1].options.silent'), isTrue);
      await port.withdraw('b');
      expect(_read<bool>('shown[1].closed'), isTrue);
      final tapped = port.taps.first;
      _eval('shown[0].onclick(new Event("click"))');
      expect((await tapped).route, '/s/server/ses_a');
      expect(_read<bool>('shown[0].closed'), isTrue);
      port.dispose();
    },
  );

  test('a refusal says so', () async {
    _standIn('denied');
    final port = platformAttentionNotices()!;
    expect(await port.permission(), AttentionPermission.denied);
    port.dispose();
  });
}
