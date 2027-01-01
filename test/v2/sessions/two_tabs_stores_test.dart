import 'dart:convert';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/features/voice/read_aloud_controller.dart';
import 'package:codewalk/features/voice/voice_mode_controller.dart';
import 'package:codewalk/platform/sessions/model_preference_store.dart';
import 'package:codewalk/platform/sessions/permission_mode_store.dart';
import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/sessions/unrestricted_ownership_store.dart';
import 'package:codewalk/platform/sessions/workspace_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk/shared/sessions/voice_instruction.dart';
import 'package:codewalk/shared/shortcuts/shortcut_action.dart';
import 'package:codewalk/shared/voice/memory_speech_keys.dart';
import 'package:codewalk/shared/voice/read_aloud.dart';
import 'package:codewalk/shared/voice/voice_send_words.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import '../voice/read_aloud_controller_test.dart' show FakePlayer, FakeSynth;

/// Each store built here is one browser tab: they share only what is stored,
/// and both read it before either writes (#788).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeMetadataBackend backend;
  setUp(() => backend = FakeMetadataBackend());
  V2MetadataStore metadata() => V2MetadataStore(backend: backend);

  /// [change] is refused, by a record whose read fails as by one that a newer
  /// version wrote, and nothing is written over either.
  Future<void> leaves(String key, Future<void> Function() change) async {
    final kept = backend.values[key];
    backend.failReadOf = key;
    await change();
    expect(backend.values[key], kept);
    backend.failReadOf = null;
    const newer = '{"v":99}';
    backend.values[key] = newer;
    await change();
    expect(backend.values[key], newer);
  }

  group('projects', () {
    const a = 'profile_a';
    Future<ProjectWorkspaceStore> tab() async {
      final store = ProjectWorkspaceStore(store: metadata());
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    test('what another tab did stays, and so does the project here', () async {
      final first = await tab();
      for (final directory in ['/a', '/b', '/c']) {
        await first.open(a, directory);
      }
      await first.activate(a, '/a');
      final old = await tab();
      await first.open(a, '/new');
      await first.setPinned(a, '/a', 'pin', pinned: true);
      await first.addCheckouts(a, '/a', 'repo', ['/a-tree']);
      await first.close(a, '/c');
      await first.setListPreferences(const SessionListPreferences(query: 'x'));
      var told = 0;
      old.addListener(() => told++);
      expect(await old.activate(a, '/b'), ProjectStoreResult.saved);
      expect(told, greaterThan(0));
      for (final store in [old, await tab()]) {
        final state = store.workspace(a);
        expect(state.open, ['/a', '/b', '/new']);
        expect(state.closed, ['/c']);
        expect(state.isPinned('/a', 'pin'), isTrue);
        expect(state.checkouts['/a']!.directories, {'/a-tree'});
        expect(state.active, '/b');
      }
      // A pin in one does not take the other's project on screen.
      await first.setPinned(a, '/b', 'other', pinned: true);
      expect(first.workspace(a).active, '/new');
      expect(first.listPreferences.query, 'x');
      // A refused change shows what was read too.
      await old.open(a, '/later');
      expect(
        await first.setPinned(a, '/b', 'other', pinned: true),
        ProjectStoreResult.unchanged,
      );
      expect(first.workspace(a).open, contains('/later'));
      // Closed in the other tab, it cannot stay the one on screen.
      await old.close(a, '/new');
      await first.setPinned(a, '/a', 'third', pinned: true);
      expect(first.workspace(a).active, '/later');
    });

    test('a record it cannot read is left alone', () async {
      final store = await tab();
      await store.open(a, '/a');
      await leaves(ProjectWorkspaceStore.key, () async {
        expect(await store.open(a, '/b'), ProjectStoreResult.failed);
      });
      expect(store.workspace(a).open, ['/a']);
      expect(store.hasPersistenceError, isTrue);
    });
  });

  group('projects, same search and failed writes', () {
    const a = 'profile_a';
    Future<ProjectWorkspaceStore> tab() async {
      final store = ProjectWorkspaceStore(store: metadata());
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    test('a search cleared in two tabs does not come back', () async {
      final first = await tab();
      await first.open(a, '/a');
      await first.setListPreferences(const SessionListPreferences(query: 'x'));
      final second = await tab();
      for (final store in [first, second]) {
        await store.setListPreferences(const SessionListPreferences());
      }
      expect(second.listPreferences.query, '');
      await second.setPinned(a, '/a', 'pin', pinned: true);
      expect((await tab()).listPreferences.query, '');
    });

    test('a failed write keeps the project and the search here', () async {
      final first = await tab();
      await first.open(a, '/a');
      final second = await tab();
      await second.open(a, '/b');
      await second.setListPreferences(const SessionListPreferences(query: 'x'));
      backend.failWrite = ProjectWorkspaceStore.key;
      expect(
        await first.setPinned(a, '/a', 'pin', pinned: true),
        ProjectStoreResult.failed,
      );
      expect(first.workspace(a).active, '/a');
      expect(first.workspace(a).open, ['/a', '/b']);
      expect(first.listPreferences.query, '');
      expect(first.hasPersistenceError, isTrue);
    });
  });

  group('permissions', () {
    SessionRef ref(String id) =>
        SessionRef(const HostId('h'), const HarnessInstanceId('h'), id);
    Future<PermissionModeStore> tab({bool shared = true}) async {
      final store = PermissionModeStore(store: metadata(), shared: shared);
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    test('an Ask of another tab outlives a choice made here', () async {
      final (old, other) = (await tab(), await tab());
      await other.setSessionMode(ref('asks'), PermissionMode.ask);
      await old.setSessionMode(ref('mine'), PermissionMode.ask);
      for (final store in [old, await tab()]) {
        for (final id in ['asks', 'mine']) {
          expect(store.effectiveFor(ref(id)).mode, PermissionMode.ask);
        }
      }
      await other.clearSessionMode(ref('asks'));
      expect(other.effectiveFor(ref('mine')).mode, PermissionMode.ask);
      expect((await tab()).effectiveFor(ref('mine')).answering, isFalse);
      // None is taken for an Ask from before the single switch.
      expect((await tab()).askedBesideUnrestricted(ref('mine')), isFalse);
    });

    test('a refresh brings what another tab chose, also the default', () async {
      final (old, other) = (await tab(), await tab());
      await other.setSessionMode(ref('asks'), PermissionMode.ask);
      expect(old.effectiveFor(ref('asks')).answering, isTrue);
      var told = 0;
      old.addListener(() => told++);
      expect(await old.refresh(), isTrue);
      expect(old.effectiveFor(ref('asks')).answering, isFalse);
      await other.setDefaultMode(PermissionMode.ask);
      expect(await old.refresh(), isTrue);
      expect(old.effectiveFor(ref('any')).answering, isFalse);
      expect(told, 2);
      expect(await old.refresh(), isTrue);
      expect(told, 2);
      // A native app asks nobody.
      expect((await tab(shared: false)).refresh(), isNull);
    });

    test('a refresh waits for the choice being saved here', () async {
      final store = await tab();
      final saving = store.setSessionMode(ref('asks'), PermissionMode.ask);
      expect(await store.refresh(), isTrue);
      expect(store.effectiveFor(ref('asks')).answering, isFalse);
      expect(await saving, isTrue);
    });

    test('a record that disappears loosens nothing', () async {
      final store = await tab();
      await store.setSessionMode(ref('asks'), PermissionMode.ask);
      backend.values.clear();
      expect(await store.refresh(), isFalse);
      expect(store.effectiveFor(ref('asks')).answering, isFalse);
      // The next choice stores what is known here again.
      await store.setSessionMode(ref('mine'), PermissionMode.ask);
      expect((await tab()).effectiveFor(ref('asks')).answering, isFalse);
      await store.setDefaultMode(PermissionMode.ask);
      backend.values.remove(PermissionModeStore.globalKey);
      expect(await store.refresh(), isFalse);
      expect(store.effectiveFor(ref('any')).answering, isFalse);
    });

    test('a choice that is not saved shows what was read', () async {
      for (final clear in [false, true]) {
        backend = FakeMetadataBackend();
        final (old, other) = (await tab(), await tab());
        await other.setSessionMode(ref('asks'), PermissionMode.ask);
        backend.failWrite = PermissionModeStore.overridesKey;
        expect(
          clear
              ? await old.clearSessionMode(ref('asks'))
              : await old.setSessionMode(ref('mine'), PermissionMode.ask),
          isFalse,
        );
        expect(old.effectiveFor(ref('asks')).mode, PermissionMode.ask);
        expect(old.effectiveFor(ref('mine')).answering, isTrue);
        expect(old.hasPersistenceError, isTrue);
      }
    });

    test('what it cannot read is left alone and approves nothing', () async {
      final store = await tab();
      await store.setSessionMode(ref('asks'), PermissionMode.ask);
      const key = PermissionModeStore.overridesKey;
      for (final failing in [key, PermissionModeStore.globalKey]) {
        backend.failReadOf = failing;
        expect(await store.refresh(), isFalse);
      }
      await leaves(key, () async {
        expect(
          await store.setSessionMode(ref('mine'), PermissionMode.allowAll),
          isFalse,
        );
        expect(await store.clearSessionMode(ref('asks')), isFalse);
      });
      expect(store.effectiveFor(ref('any')).answering, isFalse);
      expect(store.hasPersistenceError, isTrue);
    });
  });

  group('rules CodeWalk added', () {
    final server = UnrestrictedBinding('a' * 64);
    const one = SessionRef(HostId('h'), HarnessInstanceId('h'), 'one');
    const two = SessionRef(HostId('h'), HarnessInstanceId('h'), 'two');
    UnrestrictedOwnership rule(UnrestrictedStage stage, [String base = 'b']) =>
        UnrestrictedOwnership(stage: stage, base: base * 64, owned: 'c' * 64);
    Future<UnrestrictedOwnershipStore> tab() async {
      final store = UnrestrictedOwnershipStore(store: metadata());
      await store.initialize();
      return store;
    }

    test('the record of another tab is kept, and never removed by one that '
        'does not know it', () async {
      final (old, other) = (await tab(), await tab());
      await other.put(server, one, rule(UnrestrictedStage.applying));
      expect(await old.remove(server, one), isTrue);
      await old.put(server, two, rule(UnrestrictedStage.owned));
      expect((await tab()).recordFor(server, one), isNotNull);
      expect((await tab()).recordFor(server, two), isNotNull);
      // Nor one that was made anew since.
      await other.put(server, one, rule(UnrestrictedStage.applying, 'd'));
      await old.remove(server, one);
      expect((await tab()).recordFor(server, one)!.base, 'd' * 64);
      await old.remove(server, one);
      expect((await tab()).recordFor(server, one), isNull);
    });

    test('a record it cannot read is left alone', () async {
      final store = await tab();
      await store.put(server, one, rule(UnrestrictedStage.owned));
      await leaves(UnrestrictedOwnershipStore.key, () async {
        expect(
          await store.put(server, two, rule(UnrestrictedStage.owned)),
          isFalse,
        );
      });
    });
  });

  group('models', () {
    Future<ModelPreferenceStore> tab() async {
      final store = ModelPreferenceStore(store: metadata());
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    test('a model used here keeps the favorites of another tab', () async {
      final (old, other) = (await tab(), await tab());
      await other.setFavorite('s', 'p/star', favorite: true);
      await old.recordRecent('s', '/work', 'p/used');
      await old.setFavorite('s', 'p/mine', favorite: true);
      for (final store in [old, await tab()]) {
        expect(store.favorites('s'), ['p/star', 'p/mine']);
        expect(store.recents('s', '/work'), ['p/used']);
      }
    });

    test('a record it cannot read is left alone', () async {
      final store = await tab();
      await store.setFavorite('s', 'p/star', favorite: true);
      await leaves(ModelPreferenceStore.key, () async {
        expect(await store.recordRecent('s', '/work', 'p/used'), isFalse);
      });
      expect(store.favorites('s'), ['p/star']);
      expect(store.hasPersistenceError, isTrue);
    });
  });

  group('default server', () {
    Future<WorkspaceStore> tab() async {
      final store = WorkspaceStore(store: metadata());
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    test('it outlives a project or server picked in an older tab', () async {
      final old = await tab();
      await old.setActiveProfile('a');
      final other = await tab();
      await other.setDefaultProfile('b');
      await other.setActiveProfile('b');
      await other.setLastProject('b', 'project_b');
      await old.setLastProject('a', 'project_a');
      for (final store in [old, await tab()]) {
        expect(store.defaultProfile, 'b');
        expect(store.activeProfile, 'a');
        expect(store.lastProject('a'), 'project_a');
        expect(store.lastProject('b'), 'project_b');
      }
    });

    test('a record it cannot read is left alone', () async {
      final store = await tab();
      await store.setDefaultProfile('b');
      await leaves(WorkspaceStore.key, () async {
        expect(await store.setActiveProfile('a'), isFalse);
      });
      expect(store.defaultProfile, 'b');
      expect(store.hasPersistenceError, isTrue);
    });
  });

  test('a failed write or a retry keeps the server in use here', () async {
    Future<WorkspaceStore> tab() async {
      final store = WorkspaceStore(store: metadata());
      addTearDown(store.dispose);
      await store.initialize();
      return store;
    }

    final old = await tab();
    await old.setActiveProfile('a');
    final other = await tab();
    await other.setActiveProfile('b');
    await other.setDefaultProfile('b');
    backend.failWrite = WorkspaceStore.key;
    expect(await old.setLastProject('a', 'project'), isFalse);
    expect(old.activeProfile, 'a');
    expect(old.defaultProfile, 'b');
    await old.retry();
    expect(old.activeProfile, 'a');
    expect(old.hasPersistenceError, isFalse);
  });

  group('shortcuts', () {
    const key = 'cw2.settings.shortcuts';
    Future<AppPreferencesController> tab() async {
      final preferences = AppPreferencesController(store: metadata());
      addTearDown(preferences.dispose);
      await preferences.initialize();
      await preferences.flush();
      return preferences;
    }

    test('edits of two tabs are kept, and the last of one action', () async {
      final (a, b) = (await tab(), await tab());
      a.setShortcutBinding(ShortcutAction.openSettings, 'alt+x');
      await a.flush();
      b.setShortcutBinding(ShortcutAction.newChat, 'alt+y');
      await b.flush();
      expect(b.shortcutBindingFor(ShortcutAction.openSettings), 'alt+x');
      b.setShortcutBinding(ShortcutAction.openSettings, 'alt+z');
      await b.flush();
      // An edit already saved is not made again over a later one.
      a.setShortcutBinding(ShortcutAction.refresh, 'alt+w');
      await a.flush();
      for (final tab in [a, await tab()]) {
        expect(tab.shortcutBindingFor(ShortcutAction.openSettings), 'alt+z');
        expect(tab.shortcutBindingFor(ShortcutAction.newChat), 'alt+y');
        expect(tab.shortcutBindingFor(ShortcutAction.refresh), 'alt+w');
      }
    });

    test('the same keys stay with the later edit', () async {
      final (a, b) = (await tab(), await tab());
      a.setShortcutBinding(ShortcutAction.openSettings, 'alt+shift+x');
      await a.flush();
      b.setShortcutBinding(ShortcutAction.refresh, 'shift+alt+x');
      await b.flush();
      for (final tab in [b, await tab()]) {
        expect(tab.shortcutBindingFor(ShortcutAction.refresh), 'shift+alt+x');
        expect(tab.shortcutBindingFor(ShortcutAction.openSettings), '');
      }
      // Also the keys an action has from the start, freed only here.
      final c = await tab();
      final keys = ShortcutAction.newChat.defaultBinding;
      b.setShortcutBinding(ShortcutAction.newChat, 'alt+n');
      b.setShortcutBinding(ShortcutAction.refresh, keys);
      await b.flush();
      c.setShortcutBinding(ShortcutAction.newChat, null);
      c.setShortcutBinding(ShortcutAction.openSettings, 'alt+o');
      await c.flush();
      b.setShortcutBinding(ShortcutAction.refresh, 'alt+r');
      b.setShortcutBinding(ShortcutAction.refresh, keys);
      await b.flush();
      expect(b.shortcutBindingFor(ShortcutAction.refresh), keys);
      expect(b.shortcutBindingFor(ShortcutAction.newChat), '');
    });

    test('a record it cannot read keeps the edit for the retry', () async {
      final preferences = await tab();
      preferences.setShortcutBinding(ShortcutAction.newChat, 'alt+y');
      await preferences.flush();
      final saved = backend.values[key]!;
      for (final broken in [null, '[1]']) {
        broken == null
            ? backend.failReadOf = key
            : backend.values[key] = broken;
        preferences.setShortcutBinding(
          ShortcutAction.refresh,
          broken == null ? 'alt+w' : 'alt+v',
        );
        await preferences.flush();
        expect(backend.values[key], broken ?? saved);
        expect(preferences.hasPersistenceError, isTrue);
        backend.failReadOf = null;
        backend.values[key] = saved;
        await preferences.retryPersistence();
        expect(preferences.hasPersistenceError, isFalse);
      }
      expect(jsonDecode(backend.values[key]! as String), {
        'new_chat': 'alt+y',
        'refresh': 'alt+v',
      });
    });
  });

  group('send words', () {
    Future<VoiceSendWords> tab() async {
      final words = VoiceSendWords(metadata: metadata());
      addTearDown(words.dispose);
      await words.load();
      return words;
    }

    test('those of two tabs are kept', () async {
      final (a, b) = (await tab(), await tab());
      await a.add('over');
      await b.add('enviar');
      expect(b.entries, ['over', 'enviar']);
      await a.remove('over');
      expect(a.entries, ['enviar']);
      expect((await tab()).entries, ['enviar']);
    });

    test('a word that is not saved shows what was read', () async {
      final (a, b) = (await tab(), await tab());
      await a.add('over');
      backend.failWrite = VoiceSendWords.key;
      expect(await b.add('enviar'), isFalse);
      expect(b.entries, ['over']);
    });

    test('a list it cannot read is left alone', () async {
      final words = await tab();
      await words.add('over');
      await leaves(
        VoiceSendWords.key,
        () async => expect(await words.add('enviar'), isFalse),
      );
      expect(words.entries, ['over']);
    });
  });

  group('voice settings', () {
    Future<ReadAloudController> reader() async {
      final reader = ReadAloudController(
        metadata: metadata(),
        keys: MemorySpeechKeys(),
        synthesizer: (_) => FakeSynth(),
        locale: () => 'en',
        player: FakePlayer(),
      );
      addTearDown(reader.dispose);
      await reader.load();
      return reader;
    }

    test('reading aloud keeps each choice, and a voice its service', () async {
      final (a, b) = (await reader(), await reader());
      await a.update(a.settings.copyWith(instructions: 'calm', rate: 0.7));
      await b.update(b.settings.copyWith(testPhrase: 'hello'));
      expect(b.settings.instructions, 'calm');
      expect(b.settings.rate, 0.7);
      await a.update(
        a.settings.copyWith(
          provider: SpeechProvider.nim,
          voice: 'nim-voice',
          model: 'nim-model',
        ),
      );
      await b.update(b.settings.copyWith(voice: 'edge-voice'));
      final stored = (await reader()).settings;
      expect(stored, b.settings);
      expect(stored.provider, SpeechProvider.edge);
      expect((stored.voice, stored.model), ('edge-voice', null));
      expect(stored.testPhrase, 'hello');
      await leaves(
        ReadAloudController.settingsKey,
        () => b
            .update(b.settings.copyWith(rate: b.settings.rate / 2))
            .onError<StateError>((_, _) {}),
      );
    });

    test('the voice mode keeps each choice and who was told', () async {
      Future<VoiceModeController> tab() async {
        final voice = VoiceModeController(
          metadata: metadata(),
          reader: await reader(),
          l10n: () => lookupV2Localizations(const Locale('en')),
        );
        addTearDown(voice.dispose);
        await voice.load();
        return voice;
      }

      SessionRef ref(String id) =>
          SessionRef(const HostId('h'), const HarnessInstanceId('h'), id);
      final (a, b) = (await tab(), await tab());
      a
        ..update(a.settings.copyWith(textScale: 1.5))
        ..setActive(true)
        ..note(ref('one'), VoiceInstruction.on, delivered: true);
      await pumpEventQueue();
      b.note(ref('two'), VoiceInstruction.on, delivered: true);
      await pumpEventQueue();
      expect(b.settings.textScale, 1.5);
      // Only the tab where it was turned on talks.
      expect(b.active, isFalse);
      final next = await tab();
      expect(next.settings.textScale, 1.5);
      expect(next.active, isTrue);
      expect(next.pendingFor(ref('one')), isNull);
      expect(next.pendingFor(ref('two')), isNull);
      await leaves(VoiceModeController.key, () async {
        b.update(b.settings.copyWith(sounds: !b.settings.sounds));
        await pumpEventQueue();
      });
    });
  });
}
