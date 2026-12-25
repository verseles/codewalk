import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:codewalk/features/settings/voice_dictionary_section.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/voice/voice_dictionary_remote_io.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/voice/voice_dictionary.dart';
import 'package:codewalk/shared/voice/voice_dictionary_doc.dart';
import 'package:codewalk/shared/voice/voice_dictionary_sync.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

/// The service, as JSON text, so nothing is shared between devices.
final class _Online implements VoiceDictionaryRemote {
  final docs = <String, String>{};
  final calls = <String>[];
  bool down = false;
  Completer<void>? hold;

  Future<void> _answer(String call) async {
    calls.add(call);
    await hold?.future;
    if (down) throw const SocketException('down');
  }

  @override
  Future<({Object? json})?> read(String key) async {
    await _answer('read');
    final doc = docs[key];
    return doc == null ? null : (json: jsonDecode(doc));
  }

  @override
  Future<void> write(String key, Object json) async {
    await _answer('write');
    docs[key] = jsonEncode(json);
  }

  @override
  Future<void> delete(String key) async {
    await _answer('delete');
    docs.remove(key);
  }
}

final class _Device {
  _Device(this.online, {this.clock = 1000, V2MetadataStore? metadata})
    : metadata = metadata ?? V2MetadataStore(backend: FakeMetadataBackend()) {
    words = VoiceDictionary(metadata: this.metadata, now: _now);
    sync = VoiceDictionarySync(
      dictionary: words,
      remote: online,
      metadata: this.metadata,
      now: _now,
      random: Random(clock),
    );
    addTearDown(() {
      sync.dispose();
      words.dispose();
    });
  }

  final _Online online;
  final V2MetadataStore metadata;
  int clock;
  late final VoiceDictionary words;
  late final VoiceDictionarySync sync;

  DateTime _now() => DateTime.fromMillisecondsSinceEpoch(clock++, isUtc: true);

  Map<String, String> get entries => {
    for (final (:heard, :written) in words.entries) heard: written,
  };

  Future<void> join(String key) async {
    expect(await sync.useKey(key), isTrue);
    await sync.sync();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Online online;
  setUp(() => online = _Online());

  test('off it asks nobody, on it makes a random key and keeps it', () async {
    final a = _Device(online);
    await a.words.load();
    await a.sync.load();
    await a.words.add('comete', 'commit');
    expect((a.sync.enabled, a.sync.key), (false, null));
    expect(online.calls, isEmpty);
    expect(await a.sync.setEnabled(true), isTrue);
    await a.sync.sync();
    final key = a.sync.key!;
    expect(key, matches(RegExp(r'^[0-9a-hjkmnp-tv-z]{26}$')));
    expect(a.sync.status, VoiceDictionarySyncStatus.idle);
    expect(a.sync.lastAt, isNotNull);
    expect(online.docs[key], contains('commit'));
    // Kept over a restart, which looks online by itself.
    online.calls.clear();
    final again = _Device(online, metadata: a.metadata);
    await again.words.load();
    await again.sync.load();
    await again.sync.sync();
    expect((again.sync.enabled, again.sync.key), (true, key));
    expect(online.calls, contains('read'));
    // Nothing changed, so nothing is written.
    expect(online.calls, isNot(contains('write')));
    // Off, the key waits for the next time.
    await again.sync.setEnabled(false);
    expect((again.sync.enabled, again.sync.key), (false, key));
    // Another device has another key.
    final b = _Device(online, clock: 5000);
    await b.sync.setEnabled(true);
    expect(b.sync.key, isNot(key));
  });

  test('copies join: additions, changes and removals of each', () async {
    final a = _Device(online);
    final b = _Device(online, clock: 100000);
    await a.words.add('comete', 'commit');
    await a.words.add('gibi', 'Gibi');
    await b.words.add('puxe', 'push');
    await a.join('k');
    await b.join('k');
    expect(b.entries, {'puxe': 'push', 'comete': 'commit', 'gibi': 'Gibi'});
    await a.sync.sync();
    expect(a.entries, b.entries);
    // Each changes something without seeing the other.
    await b.words.remove('Gibi');
    await a.words.add('Puxe', 'git push');
    await a.sync.sync();
    await b.sync.sync();
    await a.sync.sync();
    expect(a.entries, {'comete': 'commit', 'Puxe': 'git push'});
    expect(b.entries, a.entries);
    // Written over what another had just written, nothing is lost.
    await a.words.add('rebase', 'rebase');
    final before = online.docs['k']!;
    await a.sync.sync();
    online.docs['k'] = before;
    await a.sync.sync();
    expect(online.docs['k'], contains('rebase'));
    // Removed and added again, by a clock that runs behind.
    b.clock = 1;
    await b.sync.sync();
    await b.words.add('gibi', 'gibi');
    await b.sync.sync();
    await a.sync.sync();
    expect(a.entries['gibi'], 'gibi');
  });

  test('a change is sent by itself, together with the ones near it', () async {
    final a = _Device(online);
    await a.join('k');
    online.calls.clear();
    await a.words.add('a', 'b');
    await a.words.add('c', 'd');
    expect(online.calls, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(online.calls, ['read', 'write']);
    expect(online.docs['k'], allOf(contains('"b"'), contains('"d"')));
  });

  test('a failure changes nothing and passes', () async {
    final a = _Device(online);
    await a.words.add('a', 'b');
    online.down = true;
    await a.join('k');
    expect(a.sync.status, VoiceDictionarySyncStatus.failed);
    expect(a.entries, {'a': 'b'});
    online.down = false;
    await a.sync.sync();
    expect(a.sync.status, VoiceDictionarySyncStatus.idle);
    expect(online.docs['k'], contains('"b"'));
  });

  test('what is no dictionary is left alone', () async {
    final a = _Device(online);
    await a.words.add('a', 'b');
    for (final doc in [
      '{"mine":1}',
      'null',
      '{"type":"codewalk.voice-dictionary.1","words":[{"heard":1}],"gone":{}}',
      '{"type":"codewalk.voice-dictionary.1","words":[],"gone":{"a":"b"}}',
      '{"type":"codewalk.voice-dictionary.1","gone":{},"words":'
          '[{"heard":"x","written":"${'y' * 121}","at":1}]}',
    ]) {
      online.docs['k'] = doc;
      await a.join('k');
      expect(a.sync.status, VoiceDictionarySyncStatus.foreign, reason: doc);
      expect(online.docs['k'], doc);
      expect(a.entries, {'a': 'b'});
    }
  });

  test('too many words together stops without dropping any', () async {
    final a = _Device(online);
    await a.words.add('mine', 'mine');
    final doc = jsonEncode(
      VoiceDictionaryDoc(
        words: {
          for (var i = 0; i < VoiceDictionary.maxEntries; i++)
            'w$i': (heard: 'w$i', written: 'x', at: 1),
        },
      ).toJson(),
    );
    online.docs['k'] = doc;
    await a.join('k');
    expect(a.sync.status, VoiceDictionarySyncStatus.full);
    expect(a.entries, {'mine': 'mine'});
    expect(online.docs['k'], doc);
  });

  test('turned off or given another key midway, nothing is written', () async {
    final a = _Device(online);
    await a.words.add('a', 'b');
    final hold = online.hold = Completer();
    expect(await a.sync.useKey('one'), isTrue);
    expect(await a.sync.useKey('two'), isTrue);
    online.hold = null;
    hold.complete();
    await a.sync.sync();
    expect(online.docs.keys, ['two']);
    expect(await a.sync.useKey('no spaces'), isFalse);
    expect(a.sync.key, 'two');
    // Deleted online, off here, and the words stay.
    expect(await a.sync.deleteOnline(), isTrue);
    expect(online.docs, isEmpty);
    expect(a.sync.enabled, isFalse);
    expect(a.entries, {'a': 'b'});
    // Not deleted, it stays on, and can be asked for again.
    await a.join('two');
    online.down = true;
    expect(await a.sync.deleteOnline(), isFalse);
    expect(a.sync.enabled, isTrue);
    online.down = false;
    // One on its way ends first and writes nothing; no other starts.
    await a.words.add('c', 'd');
    final slow = online.hold = Completer();
    unawaited(a.sync.sync());
    final deleted = a.sync.deleteOnline();
    expect(a.sync.deleting, isTrue);
    expect(await a.sync.setEnabled(false), isFalse);
    online.calls.clear();
    online.hold = null;
    slow.complete();
    expect(await deleted, isTrue);
    expect(online.calls, ['read', 'delete']);
    expect(online.docs, isEmpty);
    expect((a.sync.enabled, a.sync.deleting), (false, false));
  });

  const theirs = VoiceDictionaryDoc(
    words: {'x': (heard: 'x', written: 'y', at: 5)},
  );

  test('turned off midway, nothing is written nor joined', () async {
    final a = _Device(online);
    await a.words.add('a', 'b');
    final doc = online.docs['k'] = jsonEncode(theirs.toJson());
    final hold = online.hold = Completer();
    await a.sync.useKey('k');
    final running = a.sync.sync();
    expect(a.sync.status, VoiceDictionarySyncStatus.working);
    await a.sync.setEnabled(false);
    hold.complete();
    await running;
    expect(online.docs['k'], doc);
    expect(a.entries, {'a': 'b'});
    expect(a.sync.status, VoiceDictionarySyncStatus.idle);
  });

  testWidgets('asked for again, a write is still checked a minute later', (
    tester,
  ) async {
    final a = _Device(online);
    await a.join('k');
    await a.words.add('a', 'b');
    final running = a.sync.sync();
    unawaited(a.sync.sync());
    await running;
    // Another device that had read the copy before writes over it.
    online.docs['k'] = jsonEncode(theirs.toJson());
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();
    expect(online.docs['k'], allOf(contains('"b"'), contains('"y"')));
    await a.sync.setEnabled(false);
  });

  testWidgets('a word added while the copy fails to go is sent', (
    tester,
  ) async {
    final a = _Device(online);
    await a.join('k');
    online.down = true;
    final hold = online.hold = Completer();
    final deleted = a.sync.deleteOnline();
    await a.words.add('a', 'b');
    online.hold = null;
    hold.complete();
    expect(await deleted, isFalse);
    online.down = false;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(online.docs['k'], contains('"b"'));
    await a.sync.setEnabled(false);
  });

  test('what came from online is not sent back', () async {
    final a = _Device(online);
    online.docs['k'] = jsonEncode(theirs.toJson());
    await a.join('k');
    expect(a.entries, {'x': 'y'});
    online.calls.clear();
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(online.calls, isEmpty);
  });

  test('two that read the same copy and then write lose nothing', () async {
    final a = _Device(online);
    final b = _Device(online, clock: 100000);
    await a.join('k');
    await b.join('k');
    await a.words.add('one', '1');
    await b.words.add('two', '2');
    final hold = online.hold = Completer();
    final both = [a.sync.sync(), b.sync.sync()];
    await Future<void>.delayed(Duration.zero);
    online.hold = null;
    hold.complete();
    await Future.wait(both);
    await a.sync.sync();
    await b.sync.sync();
    await a.sync.sync();
    expect(a.entries, {'one': '1', 'two': '2'});
    expect(b.entries, a.entries);
    // What is removed is not named online.
    await a.words.remove('one');
    await a.sync.sync();
    expect(online.docs['k'], isNot(contains('"one"')));
  });

  test('a list this device cannot read whole is not written over', () async {
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    await metadata.write(VoiceDictionary.key, '{oops');
    final a = _Device(online, metadata: metadata);
    final doc = jsonEncode(const VoiceDictionaryDoc().toJson());
    online.docs['k'] = doc;
    await a.join('k');
    expect(a.sync.status, VoiceDictionarySyncStatus.notSaved);
    expect(online.docs['k'], doc);
    expect(await metadata.read(VoiceDictionary.key), '{oops');
  });

  test('an earlier version still reads the record, and its own is dated '
      'zero', () async {
    final metadata = V2MetadataStore(backend: FakeMetadataBackend());
    await metadata.write(
      VoiceDictionary.key,
      '[{"heard":"a","written":"old"}]',
    );
    final a = _Device(online, metadata: metadata);
    final b = _Device(online, clock: 50);
    await b.words.add('a', 'new');
    await b.join('k');
    await a.words.load();
    await a.join('k');
    expect(a.entries, {'a': 'new'});
    final record =
        jsonDecode(await metadata.read(VoiceDictionary.key) as String) as List;
    expect(record.single, containsPair('written', 'new'));
    expect(record.single, containsPair('heard', 'a'));
  });

  test('the service is asked as it documents', () async {
    // The test's own answers 400 to everything.
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    var status = 200;
    var body = '{"id":"k","version":1,"json":{"a":1}}';
    server.listen((request) async {
      final sent = await utf8.decodeStream(request);
      seen.add('${request.method} ${request.uri.path} $sent');
      request.response.statusCode = status;
      request.response.write(body);
      await request.response.close();
    });
    final remote = KvVoiceDictionaryRemote(
      transport: () => IoEndpointHttpTransport(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
        connectionTimeout: const Duration(seconds: 5),
        headerTimeout: const Duration(seconds: 5),
      ),
    );
    expect((await remote.read('k'))!.json, {'a': 1});
    await remote.write('k', {'a': 'é'});
    await remote.delete('k');
    expect(seen, ['GET /k ', 'PUT /k {"a":"é"}', 'DELETE /k ']);
    body = '<html>';
    await expectLater(remote.read('k'), throwsStateError);
    body = '{"error":"portal"}';
    await expectLater(remote.read('k'), throwsStateError);
    status = 404;
    expect(await remote.read('k'), isNull);
    await remote.delete('k');
    await expectLater(remote.write('k', {}), throwsStateError);
    status = 429;
    await expectLater(remote.read('k'), throwsStateError);
    await expectLater(remote.delete('k'), throwsStateError);
  });

  testWidgets('a write lost to another device is put back by itself', (
    tester,
  ) async {
    final a = _Device(online);
    unawaited(a.words.add('a', 'b'));
    unawaited(a.sync.useKey('k'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(online.docs['k'], contains('"b"'));
    online.docs['k'] = jsonEncode(theirs.toJson());
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(online.docs['k'], allOf(contains('"b"'), contains('"y"')));
    // Then nothing changes, and it stops.
    await tester.pump(const Duration(minutes: 1));
    online.calls.clear();
    await tester.pump(const Duration(minutes: 30));
    expect(online.calls, isEmpty);
  });

  testWidgets('Settings turns it on, copies the key and takes another', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = _Device(online);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: VoiceDictionarySection(dictionary: a.words, sync: a.sync),
        ),
      ),
    );
    Finder key(String name) =>
        find.byKey(ValueKey('voice-dictionary-sync$name'));
    expect(key('-key'), findsNothing);
    // A second device goes straight to the key of the first.
    expect(key('-use-key'), findsOneWidget);
    expect(key('-delete'), findsNothing);
    expect(key('-now'), findsNothing);
    await tester.tap(key(''));
    await tester.pumpAndSettle();
    expect(find.text(a.sync.key!), findsOneWidget);
    expect(find.textContaining('Synced at'), findsOneWidget);
    await tester.tap(key('-copy'));
    await tester.pumpAndSettle();
    expect(copied, [a.sync.key]);
    await tester.tap(key('-use-key'));
    await tester.pumpAndSettle();
    await tester.enterText(key('-key-field'), 'not a key');
    await tester.tap(key('-key-use'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Use 1 to 100'), findsOneWidget);
    await tester.enterText(key('-key-field'), 'other_key');
    await tester.tap(key('-key-use'));
    await tester.pumpAndSettle();
    expect(a.sync.key, 'other_key');
    online.docs['other_key'] = '1';
    await tester.tap(key('-now'));
    await tester.pumpAndSettle();
    expect(find.textContaining("isn't a CodeWalk dictionary"), findsOneWidget);
    await tester.tap(key('-delete'));
    await tester.pumpAndSettle();
    await tester.tap(key('-delete-confirm'));
    await tester.pumpAndSettle();
    // Not a dictionary, so it is not deleted either.
    expect(a.sync.enabled, isTrue);
    expect(online.docs['other_key'], '1');
    expect(find.text("Couldn't delete the online copy."), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
