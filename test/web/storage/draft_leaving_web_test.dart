@TestOn('browser')
library;

import 'dart:async';

import 'package:codewalk/platform/sessions/session_draft_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/origin_lock.dart';
import 'package:codewalk/platform/storage/storage.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
// The app's own storage on the Web, which tests do not register.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_web/shared_preferences_web.dart';
import 'package:web/web.dart' as web;

void main() {
  test('leaving stores the drafts before the next event (#788)', () async {
    SharedPreferencesAsyncWeb.registerWith(null);
    final metadata = V2MetadataStore(backend: PreferencesMetadataBackend());
    final payloads = createV2PayloadStore(metadata);
    final newChat = WorkspaceDraftStore(payloads: payloads, index: metadata);
    final sessions = SessionDraftStore(payloads: payloads, index: metadata);
    const key = WorkspaceDraftKey(
      profileId: 'web',
      harnessId: 'web',
      canonicalDirectory: '/leaving',
    );
    const session = SessionRef(HostId('web'), HarnessInstanceId('web'), 's');
    final stored = [
      WorkspaceDraftStore.keyFor(key),
      SessionDraftStore.keyFor(session),
    ];
    addTearDown(() {
      for (final name in [
        ...stored,
        WorkspaceDraftStore.indexKey,
        SessionDraftStore.indexKey,
      ]) {
        web.window.localStorage.removeItem(name);
      }
    });
    // Another tab holds both locks.
    final gate = Completer<void>();
    final held = <Future<void>>[];
    for (final name in [WorkspaceDraftStore.indexKey, stored.last]) {
      final holds = Completer<void>();
      held.add(
        runExclusive(name, () {
          holds.complete();
          return gate.future;
        }),
      );
      await holds.future;
    }
    newChat.save(key, 'typed last');
    sessions.save(session, 'typed last');
    for (final leaving in [false, true]) {
      unawaited(newChat.flush(leaving: leaving));
      unawaited(sessions.flush(leaving: leaving));
      await Future<void>.delayed(Duration.zero);
      for (final name in stored) {
        expect(
          web.window.localStorage.getItem(name),
          leaving ? contains('typed last') : isNull,
        );
      }
    }
    gate.complete();
    await Future.wait(held);
  });
}
